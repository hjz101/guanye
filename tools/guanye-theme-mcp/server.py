#!/usr/bin/env python3
"""
Guanye (观页) Live Theme Studio MCP Server (stdio JSON-RPC 2.0, zero third-party deps).
Connects any MCP client (Antigravity / Claude Desktop / Cursor / Codex) to the iOS app's
LAN ThemeLiveBridgeServer for real-time theme patching, asset uploads, contrast checks, and .qtheme export.
"""

import base64
import ipaddress
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from typing import Any, Dict, List, Optional, Tuple

SERVER_NAME = "guanye-theme"
SERVER_VERSION = "1.0.0"
PROTOCOL_VERSION = "2024-11-05"

STATE: Dict[str, str] = {
    "url": os.environ.get("GUANYE_LIVE_URL", "").strip().rstrip("/"),
    "token": os.environ.get("GUANYE_LIVE_TOKEN", "").strip(),
}

HEX_RE = re.compile(r"^#?([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$")


# MARK: - WCAG Contrast & Schema Validation

def parse_hex_rgb(raw: Optional[str]) -> Optional[Tuple[int, int, int]]:
    if not isinstance(raw, str):
        return None
    s = raw.strip()
    m = HEX_RE.match(s)
    if not m:
        return None
    h = m.group(1)
    # 6-digit RRGGBB or 8-digit RRGGBBAA (Swift Color hex convention in NovelReader)
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def relative_luminance(rgb: Tuple[int, int, int]) -> float:
    def channel(c: int) -> float:
        v = c / 255.0
        return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4

    r, g, b = rgb
    return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)


def contrast_ratio(c1: Tuple[int, int, int], c2: Tuple[int, int, int]) -> float:
    l1 = relative_luminance(c1)
    l2 = relative_luminance(c2)
    hi, lo = max(l1, l2), min(l1, l2)
    return (hi + 0.05) / (lo + 0.05)


def validate_theme_pack(pack: Dict[str, Any]) -> Dict[str, Any]:
    errors: List[str] = []
    warnings: List[str] = []
    metrics: Dict[str, float] = {}

    if not isinstance(pack, dict):
        return {"valid": False, "errors": ["Theme payload must be a JSON object"], "warnings": [], "metrics": {}}

    chrome = pack.get("chrome") if isinstance(pack.get("chrome"), dict) else {}
    paper = pack.get("readerPaper") if isinstance(pack.get("readerPaper"), dict) else {}

    hex_fields = [
        ("chrome.accentHex", chrome.get("accentHex")),
        ("chrome.canvasTintHex", chrome.get("canvasTintHex")),
        ("chrome.cardSurfaceHex", chrome.get("cardSurfaceHex")),
        ("chrome.inkPrimaryHex", chrome.get("inkPrimaryHex")),
        ("chrome.darkAccentHex", chrome.get("darkAccentHex")),
        ("chrome.darkCanvasTintHex", chrome.get("darkCanvasTintHex")),
        ("chrome.darkCardSurfaceHex", chrome.get("darkCardSurfaceHex")),
        ("chrome.darkInkPrimaryHex", chrome.get("darkInkPrimaryHex")),
        ("readerPaper.lightBackgroundHex", paper.get("lightBackgroundHex")),
        ("readerPaper.lightTextHex", paper.get("lightTextHex")),
        ("readerPaper.backgroundHex", paper.get("backgroundHex")),
        ("readerPaper.textHex", paper.get("textHex")),
        ("readerPaper.darkBackgroundHex", paper.get("darkBackgroundHex")),
        ("readerPaper.darkTextHex", paper.get("darkTextHex")),
    ]
    for field_name, value in hex_fields:
        if value is not None and value != "" and parse_hex_rgb(value) is None:
            errors.append(f"Invalid hex color in {field_name}: {value!r}")

    def check_pair(label: str, fg_raw: Optional[str], bg_raw: Optional[str], min_ratio: float = 4.5):
        fg = parse_hex_rgb(fg_raw)
        bg = parse_hex_rgb(bg_raw)
        if fg and bg:
            ratio = round(contrast_ratio(fg, bg), 2)
            metrics[label] = ratio
            if ratio < min_ratio:
                warnings.append(
                    f"Low contrast {label}: {ratio}:1 (< {min_ratio}:1) between {fg_raw} and {bg_raw}"
                )

    light_paper_text = paper.get("lightTextHex") or paper.get("textHex")
    light_paper_bg = paper.get("lightBackgroundHex") or paper.get("backgroundHex")

    check_pair("light.ink_on_canvas", chrome.get("inkPrimaryHex"), chrome.get("canvasTintHex"), 4.5)
    check_pair("light.ink_on_card", chrome.get("inkPrimaryHex"), chrome.get("cardSurfaceHex"), 4.5)
    check_pair("dark.ink_on_canvas", chrome.get("darkInkPrimaryHex"), chrome.get("darkCanvasTintHex"), 4.5)
    check_pair("dark.ink_on_card", chrome.get("darkInkPrimaryHex"), chrome.get("darkCardSurfaceHex"), 4.5)
    check_pair("reader.light_text", light_paper_text, light_paper_bg, 4.5)
    check_pair("reader.dark_text", paper.get("darkTextHex"), paper.get("darkBackgroundHex"), 4.5)
    check_pair("light.accent_on_card", chrome.get("accentHex"), chrome.get("cardSurfaceHex"), 3.0)
    check_pair("dark.accent_on_card", chrome.get("darkAccentHex"), chrome.get("darkCardSurfaceHex"), 3.0)

    return {
        "valid": len(errors) == 0,
        "wcagPass": len(errors) == 0 and len(warnings) == 0,
        "errors": errors,
        "warnings": warnings,
        "metrics": metrics,
    }


validate_theme_dict = validate_theme_pack


# MARK: - HTTP Client to iOS App LAN Bridge

class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        try:
            fp.close()
        except Exception:
            pass
        raise ValueError(f"Refusing to follow HTTP {code} redirect from LAN bridge")


_NO_REDIRECT_OPENER = urllib.request.build_opener(_NoRedirectHandler())


def require_connection() -> Tuple[str, str]:
    raw_url = STATE["url"].strip()
    token = STATE["token"].strip()
    if not raw_url or not token:
        raise ValueError(
            "Not connected to Guanye iOS app. Ask the user to enable '主题工坊 -> AI 实时主题联调' "
            "and call guanye_connect(url, token) first."
        )
    url = validate_lan_bridge_url(raw_url)
    return url, token


def bridge_request(
    method: str,
    path: str,
    payload: Optional[Dict[str, Any]] = None,
    raw_bytes: bool = False,
    url_override: Optional[str] = None,
    token_override: Optional[str] = None,
) -> Any:
    if url_override is not None or token_override is not None:
        if not url_override or not token_override or not token_override.strip():
            raise ValueError("Both bridge URL and pairing token are required")
        base_url = validate_lan_bridge_url(url_override)
        token = token_override.strip()
    else:
        base_url, token = require_connection()

    full_url = f"{base_url}{path}"
    data = None
    headers = {"Authorization": f"Bearer {token}"}
    if payload is not None:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        headers["Content-Type"] = "application/json; charset=utf-8"

    req = urllib.request.Request(full_url, data=data, headers=headers, method=method)
    try:
        with _NO_REDIRECT_OPENER.open(req, timeout=20) as resp:
            body = resp.read()
            if raw_bytes:
                return body
            return json.loads(body.decode("utf-8"))
    except urllib.error.HTTPError as e:
        err_body = e.read().decode("utf-8", errors="replace")
        try:
            parsed = json.loads(err_body)
            msg = parsed.get("error", err_body)
        except Exception:
            msg = err_body or str(e)
        raise RuntimeError(f"HTTP {e.code}: {msg}")
    except urllib.error.URLError as e:
        raise RuntimeError(f"Cannot reach Guanye iOS app at {base_url}: {e.reason}")


def collect_referenced_assets(
    pack: Dict[str, Any], extra_names: Optional[List[str]] = None
) -> List[str]:
    names: List[str] = []
    seen = set()

    def add(val: Any) -> None:
        if isinstance(val, str):
            leaf = os.path.basename(val.strip())
            if leaf and leaf not in (".", "..") and leaf not in seen:
                seen.add(leaf)
                names.append(leaf)

    chrome = pack.get("chrome") if isinstance(pack.get("chrome"), dict) else {}
    add(chrome.get("backgroundImageFilename"))
    add(chrome.get("darkBackgroundImageFilename"))
    add(chrome.get("landscapeBackgroundImageFilename"))
    add(chrome.get("darkLandscapeBackgroundImageFilename"))
    add(chrome.get("themeBadgeImageFilename"))

    tab_overrides = chrome.get("tabWallpaperOverrides")
    if isinstance(tab_overrides, dict):
        for tab_key in sorted(tab_overrides.keys()):
            ov = tab_overrides.get(tab_key)
            if isinstance(ov, dict):
                add(ov.get("lightImageFilename"))
                add(ov.get("darkImageFilename"))

    sc = chrome.get("settingsCard") if isinstance(chrome.get("settingsCard"), dict) else {}
    add(sc.get("backgroundImageFilename"))
    nine_slice = sc.get("nineSlice") if isinstance(sc.get("nineSlice"), dict) else {}
    add(nine_slice.get("lightImageFilename"))
    add(nine_slice.get("darkImageFilename"))

    for cover_key in ("defaultCoverLightFilenames", "defaultCoverDarkFilenames"):
        covers = chrome.get(cover_key)
        if isinstance(covers, list):
            for cover in covers:
                add(cover)

    paper = pack.get("readerPaper") if isinstance(pack.get("readerPaper"), dict) else {}
    add(paper.get("backgroundImageFilename"))
    add(paper.get("darkBackgroundImageFilename"))

    icons = pack.get("iconOverrides") if isinstance(pack.get("iconOverrides"), dict) else {}
    for slot_key in sorted(icons.keys()):
        ov = icons.get(slot_key)
        if isinstance(ov, dict):
            add(ov.get("imageFilename"))
            add(ov.get("selectedImageFilename"))
            add(ov.get("darkImageFilename"))
            add(ov.get("darkSelectedImageFilename"))

    if isinstance(extra_names, list):
        for extra in extra_names:
            add(extra)

    return names


# MARK: - MCP Tool Definitions & Handlers

TOOLS: List[Dict[str, Any]] = [
    {
        "name": "guanye_connect",
        "description": "Connect and authenticate to the Guanye (观页) iOS app LAN live theme bridge using the URL and 6-digit pairing token shown in '主题工坊 -> AI 实时主题联调'.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "url": {"type": "string", "description": "LAN server URL shown in app, e.g. http://192.168.1.25:8765"},
                "token": {"type": "string", "description": "6-digit pairing token shown in app"},
            },
            "required": ["url", "token"],
        },
    },
    {
        "name": "guanye_get_theme",
        "description": "Read the currently active ThemePack JSON and appearance mode (light/dark/system) from the connected Guanye iOS app.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "guanye_validate_theme",
        "description": "Validate a ThemePack JSON or patch offline for hex syntax and WCAG 2.1 light/dark contrast ratios (>= 4.5:1 text, >= 3.0:1 accent) before applying to device.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "pack_json": {
                    "type": "object",
                    "description": "Full ThemePack or partial patch object containing chrome / readerPaper color fields.",
                }
            },
            "required": ["pack_json"],
        },
    },
    {
        "name": "guanye_apply_theme_patch",
        "description": "Hot-reload a partial JSON patch (or full ThemePack) live onto the connected Guanye iOS app (<50ms). Automatically forks built-in themes into an editable live draft.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "patch_json": {
                    "type": "object",
                    "description": "Partial ThemePack JSON to deep-merge into active theme (e.g. {\"chrome\":{\"accentHex\":\"#A65242\",\"glassStyle\":\"clear\"}}).",
                },
                "full_pack_json": {
                    "type": "object",
                    "description": "Optional complete ThemePack JSON to replace instead of patching.",
                },
                "name": {"type": "string", "description": "Optional theme display name"},
                "activate": {"type": "boolean", "description": "Whether to activate immediately (default true)"},
            },
        },
    },
    {
        "name": "guanye_upload_asset",
        "description": "Upload a local PNG/JPG/WebP image file to the connected Guanye iOS app and bind it live to a wallpaper, paper texture, settings card cover, or icon slot.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "slot": {
                    "type": "string",
                    "description": "Target slot: chrome_bg, chrome_dark_bg, reader_bg, reader_dark_bg, settings_card_bg, or icon:<ThemeIconSlotKey>",
                },
                "file_path": {"type": "string", "description": "Absolute local file path to the image on Mac"},
            },
            "required": ["slot", "file_path"],
        },
    },
    {
        "name": "guanye_set_appearance",
        "description": "Switch the connected Guanye iOS app live between light, dark, or system appearance mode to verify dual-mode visual contrast.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "mode": {"type": "string", "enum": ["light", "dark", "system"]},
            },
            "required": ["mode"],
        },
    },
    {
        "name": "guanye_save_theme",
        "description": "Finalize and persist the current live-edited theme on the connected Guanye iOS app with its final name, tagline, and author.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "name": {"type": "string", "description": "Final theme name"},
                "tagline": {"type": "string", "description": "Optional theme subtitle / tagline"},
                "author": {"type": "string", "description": "Optional author name"},
            },
        },
    },
    {
        "name": "guanye_export_qtheme",
        "description": "Save the current theme on device and export a complete standalone .qtheme archive (theme.json + all referenced wallpapers/icons) to a local Mac path.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "output_path": {"type": "string", "description": "Absolute .qtheme destination path on Mac"},
                "name": {"type": "string", "description": "Optional final theme name before export"},
                "tagline": {"type": "string", "description": "Optional theme subtitle / tagline"},
                "author": {"type": "string", "description": "Optional author name"},
            },
            "required": ["output_path"],
        },
    },
]


_CLOUD_METADATA_IPV4 = ipaddress.IPv4Address("169.254.169.254")


def validate_lan_bridge_url(raw_url: str) -> str:
    s = raw_url.strip()
    if not s or any(ch.isspace() or ord(ch) < 0x20 for ch in s):
        raise ValueError(f"Invalid bridge URL: {raw_url!r}")
    if "://" in s:
        if not s.lower().startswith(("http://", "https://")):
            raise ValueError(f"Invalid bridge URL scheme in {raw_url!r}")
        url = s
    elif s.startswith("//"):
        raise ValueError(f"Invalid bridge URL: {raw_url!r}")
    else:
        url = "http://" + s

    parsed = urllib.parse.urlparse(url)
    scheme = parsed.scheme.lower()
    if scheme not in ("http", "https") or not parsed.hostname:
        raise ValueError(f"Invalid bridge URL: {raw_url!r}")
    if parsed.username is not None or parsed.password is not None or "@" in parsed.netloc:
        raise ValueError(f"Bridge URL must not include userinfo credentials: {raw_url!r}")
    if parsed.path not in ("", "/") or parsed.params or parsed.query or parsed.fragment:
        raise ValueError(f"Bridge URL must not include path, query, or fragment: {raw_url!r}")

    port = parsed.port
    if port is not None and (port <= 0 or port > 65535):
        raise ValueError(f"Invalid port in bridge URL: {raw_url!r}")

    host = parsed.hostname.lower()
    allowed_lan = False
    if host == "localhost" or (host.endswith(".local") and len(host) > len(".local")):
        allowed_lan = True
    else:
        try:
            ip = ipaddress.ip_address(host)
        except ValueError:
            ip = None
        if ip is not None:
            mapped_v4 = getattr(ip, "ipv4_mapped", None)
            if ip == _CLOUD_METADATA_IPV4 or mapped_v4 == _CLOUD_METADATA_IPV4:
                raise ValueError("Refusing to connect to cloud metadata endpoint 169.254.169.254")
            if ip.is_unspecified or ip.is_multicast:
                raise ValueError(f"Refusing to connect to non-unicast IP {host!r}")
            if ip.is_private or ip.is_loopback or ip.is_link_local:
                allowed_lan = True
                host = str(ip)

    if not allowed_lan:
        raise ValueError(
            f"Refusing to connect to non-LAN host {host!r}. Only private/loopback/mDNS (.local) addresses are allowed."
        )

    fmt_host = f"[{host}]" if ":" in host else host
    host_port = f"{fmt_host}:{port}" if port is not None else fmt_host
    return f"{scheme}://{host_port}"


def has_valid_image_magic(raw: bytes) -> bool:
    if len(raw) < 12:
        return False
    if raw[:4] == b"\x89PNG":
        return True
    if raw[:3] == b"\xff\xd8\xff":
        return True
    if raw[:4] == b"RIFF" and raw[8:12] == b"WEBP":
        return True
    return False


def handle_tool_call(name: str, args: Dict[str, Any]) -> Dict[str, Any]:
    if name == "guanye_connect":
        url = validate_lan_bridge_url(str(args.get("url", "")))
        token = str(args.get("token", "")).strip()
        res = bridge_request("GET", "/api/ping", url_override=url, token_override=token)
        if not isinstance(res, dict) or res.get("ok") is not True or res.get("app") != "观页":
            raise ValueError("Remote endpoint is not a valid Guanye iOS Live Theme Bridge")
        STATE["url"] = url
        STATE["token"] = token
        return {"connected": True, "url": url, "device": res}

    if name == "guanye_get_theme":
        return bridge_request("GET", "/api/theme/current")

    if name == "guanye_validate_theme":
        return validate_theme_pack(args.get("pack_json", {}))

    if name == "guanye_apply_theme_patch":
        body: Dict[str, Any] = {"activate": bool(args.get("activate", True))}
        if args.get("name"):
            body["name"] = str(args["name"])
        if isinstance(args.get("full_pack_json"), dict):
            validation = validate_theme_pack(args["full_pack_json"])
            body["pack"] = args["full_pack_json"]
        elif isinstance(args.get("patch_json"), dict):
            validation = validate_theme_pack(args["patch_json"])
            body["patch"] = args["patch_json"]
        else:
            raise ValueError("Provide either patch_json or full_pack_json")
        if not validation["valid"]:
            raise ValueError("Theme validation failed: " + "; ".join(validation["errors"]))
        res = bridge_request("POST", "/api/theme/apply", payload=body)
        res["validation"] = validation
        return res

    if name == "guanye_upload_asset":
        slot = str(args.get("slot", "")).strip()
        file_path = os.path.expanduser(str(args.get("file_path", "")).strip())
        if not os.path.isfile(file_path):
            raise ValueError(f"Image file not found: {file_path}")
        ext = os.path.splitext(file_path)[1].lower()
        if ext not in (".png", ".jpg", ".jpeg", ".webp"):
            raise ValueError(f"Only PNG/JPG/WebP image files can be uploaded (got {ext or 'no extension'})")
        if os.path.getsize(file_path) > 12 * 1024 * 1024:
            raise ValueError("Asset exceeds 12MB limit")
        with open(file_path, "rb") as f:
            raw = f.read()
        if not has_valid_image_magic(raw):
            raise ValueError("File contents do not match PNG/JPEG/WebP image headers")
        payload = {
            "slot": slot,
            "filename": os.path.basename(file_path),
            "dataBase64": base64.b64encode(raw).decode("ascii"),
        }
        return bridge_request("POST", "/api/theme/asset", payload=payload)

    if name == "guanye_set_appearance":
        mode = str(args.get("mode", "")).strip().lower()
        return bridge_request("POST", "/api/theme/appearance", payload={"mode": mode})

    if name == "guanye_save_theme":
        payload = {}
        if args.get("name"):
            payload["name"] = str(args["name"])
        if args.get("tagline"):
            payload["tagline"] = str(args["tagline"])
        if args.get("author"):
            payload["author"] = str(args["author"])
        return bridge_request("POST", "/api/theme/save", payload=payload)

    if name == "guanye_export_qtheme":
        out_path = os.path.expanduser(str(args.get("output_path", "")).strip())
        if not out_path:
            raise ValueError("output_path is required")
        if os.path.islink(out_path):
            raise ValueError(f"Refusing to write to symlink output_path: {out_path}")
        if not out_path.endswith(".qtheme"):
            out_path += ".qtheme"
        if os.path.islink(out_path):
            raise ValueError(f"Refusing to write to symlink output_path: {out_path}")
        if args.get("name") or args.get("tagline") or args.get("author"):
            save_payload = {}
            if args.get("name"):
                save_payload["name"] = str(args["name"])
            if args.get("tagline"):
                save_payload["tagline"] = str(args["tagline"])
            if args.get("author"):
                save_payload["author"] = str(args["author"])
            bridge_request("POST", "/api/theme/save", payload=save_payload)
        current = bridge_request("GET", "/api/theme/current")
        pack = current.get("pack", {})
        raw_refs = current.get("referencedAssets")
        assets = collect_referenced_assets(pack, raw_refs if isinstance(raw_refs, list) else None)
        fetched_assets: List[Tuple[str, bytes]] = []
        for fname in assets:
            try:
                q = urllib.parse.urlencode({"name": fname})
                raw = bridge_request("GET", f"/api/theme/asset?{q}", raw_bytes=True)
                fetched_assets.append((fname, raw))
            except Exception as e:
                raise RuntimeError(f"Failed to export referenced theme asset {fname!r}: {e}") from e
        os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
        if os.path.islink(out_path):
            raise ValueError(f"Refusing to write to symlink output_path: {out_path}")
        with zipfile.ZipFile(out_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            zf.writestr("theme.json", json.dumps(pack, ensure_ascii=False, indent=2).encode("utf-8"))
            for fname, raw in fetched_assets:
                zf.writestr(f"assets/{fname}", raw)
        packed_assets = [fname for fname, _ in fetched_assets]
        return {
            "ok": True,
            "output_path": out_path,
            "packName": pack.get("name", ""),
            "assetCount": len(packed_assets),
            "assets": packed_assets,
        }

    raise ValueError(f"Unknown tool: {name}")


# MARK: - Stdio JSON-RPC 2.0 Loop

def write_message(msg: Dict[str, Any]) -> None:
    sys.stdout.write(json.dumps(msg, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def handle_rpc(req: Dict[str, Any]) -> Optional[Dict[str, Any]]:
    method = req.get("method")
    req_id = req.get("id")
    params = req.get("params") or {}

    if method == "notifications/initialized" or req_id is None:
        return None

    if method == "initialize":
        client_proto = params.get("protocolVersion") or PROTOCOL_VERSION
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "protocolVersion": client_proto,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
            },
        }

    if method == "ping":
        return {"jsonrpc": "2.0", "id": req_id, "result": {}}

    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}}

    if method == "tools/call":
        tool_name = params.get("name", "")
        tool_args = params.get("arguments") or {}
        try:
            result = handle_tool_call(tool_name, tool_args)
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "content": [{"type": "text", "text": json.dumps(result, ensure_ascii=False, indent=2)}],
                    "isError": False,
                },
            }
        except Exception as e:
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "content": [{"type": "text", "text": json.dumps({"ok": False, "error": str(e)}, ensure_ascii=False)}],
                    "isError": True,
                },
            }

    return {
        "jsonrpc": "2.0",
        "id": req_id,
        "error": {"code": -32601, "message": f"Method not found: {method}"},
    }


def main() -> None:
    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except json.JSONDecodeError as e:
            write_message({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": str(e)}})
            continue
        resp = handle_rpc(req)
        if resp is not None:
            write_message(resp)


if __name__ == "__main__":
    main()
