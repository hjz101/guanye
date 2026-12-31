import http.server
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from typing import Any, Dict, List, Tuple

THIS_DIR = Path(__file__).resolve().parent
REPO_ROOT = THIS_DIR.parent.parent
SERVER_PATH = THIS_DIR / "server.py"

spec = importlib.util.spec_from_file_location("guanye_theme_mcp_server", SERVER_PATH)
assert spec and spec.loader
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)


class RedirectTestHandler(http.server.BaseHTTPRequestHandler):
    hits: List[str] = []

    def do_GET(self) -> None:  # noqa: N802
        RedirectTestHandler.hits.append(self.path)
        if self.path == "/api/ping":
            self.send_response(302)
            self.send_header("Location", f"http://127.0.0.1:{self.server.server_port}/redirect-target")
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps({"ok": True, "app": "观页"}).encode("utf-8"))

    def log_message(self, fmt: str, *args: Any) -> None:
        return


class CaptureBridgeHandler(http.server.BaseHTTPRequestHandler):
    requests_log: List[Tuple[str, str, Dict[str, Any]]] = []

    def do_GET(self) -> None:  # noqa: N802
        if self.path == "/api/theme/current":
            body = json.dumps({"pack": {"name": "寒梅", "chrome": {}, "readerPaper": {}}, "referencedAssets": []})
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(body.encode("utf-8"))
            return
        self.send_response(404)
        self.end_headers()

    def do_POST(self) -> None:  # noqa: N802
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length).decode("utf-8") if length > 0 else "{}"
        parsed = json.loads(raw)
        CaptureBridgeHandler.requests_log.append((self.command, self.path, parsed))
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps({"ok": True}).encode("utf-8"))

    def log_message(self, fmt: str, *args: Any) -> None:
        return


class GuanyeThemeMcpTests(unittest.TestCase):
    def setUp(self) -> None:
        self._saved_state = dict(server.STATE)

    def tearDown(self) -> None:
        server.STATE.clear()
        server.STATE.update(self._saved_state)

    def test_validate_lan_bridge_url_hardening(self) -> None:
        self.assertEqual(
            server.validate_lan_bridge_url("http://192.168.1.25:8765/"),
            "http://192.168.1.25:8765",
        )
        self.assertEqual(
            server.validate_lan_bridge_url("192.168.1.25:8765"),
            "http://192.168.1.25:8765",
        )
        self.assertEqual(
            server.validate_lan_bridge_url("http://Iphone.LOCAL:8765/"),
            "http://iphone.local:8765",
        )

        # Must block cloud metadata endpoint 169.254.169.254
        with self.assertRaises(ValueError):
            server.validate_lan_bridge_url("http://169.254.169.254")
        with self.assertRaises(ValueError):
            server.validate_lan_bridge_url("http://169.254.169.254:80/")

        # Must block userinfo, non-root paths, query strings, fragments, and public hosts
        for bad_url in [
            "http://user:pass@192.168.1.25:8765",
            "http://user@192.168.1.25:8765",
            "http://192.168.1.25:8765/api/evil",
            "http://192.168.1.25:8765?foo=bar",
            "http://192.168.1.25:8765#frag",
            "http://example.com:8765",
            "ftp://192.168.1.25:8765",
        ]:
            with self.subTest(bad_url=bad_url):
                with self.assertRaises(ValueError):
                    server.validate_lan_bridge_url(bad_url)

    def test_require_connection_and_url_override_validate_lan_url(self) -> None:
        server.STATE["url"] = "http://evil.example.com:8765"
        server.STATE["token"] = "123456"
        with self.assertRaises(ValueError):
            server.require_connection()

        with self.assertRaises(ValueError):
            server.bridge_request(
                "GET",
                "/api/ping",
                url_override="http://169.254.169.254",
                token_override="123456",
            )

    def test_bridge_request_blocks_http_30x_redirects(self) -> None:
        RedirectTestHandler.hits = []
        httpd = http.server.HTTPServer(("127.0.0.1", 0), RedirectTestHandler)
        port = httpd.server_port
        thread = threading.Thread(target=httpd.serve_forever, daemon=True)
        thread.start()
        try:
            with self.assertRaises((ValueError, RuntimeError)):
                server.bridge_request(
                    "GET",
                    "/api/ping",
                    url_override=f"http://127.0.0.1:{port}",
                    token_override="123456",
                )
            self.assertEqual(RedirectTestHandler.hits, ["/api/ping"])
        finally:
            httpd.shutdown()
            httpd.server_close()

    def test_export_qtheme_rejects_symlink_destination(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            victim_file = Path(tmpdir) / "victim.txt"
            victim_file.write_text("KEEP_SAFE", encoding="utf-8")
            symlink_out = Path(tmpdir) / "malicious.qtheme"
            os.symlink(victim_file, symlink_out)

            server.STATE["url"] = "http://127.0.0.1:9"
            server.STATE["token"] = "123456"
            with self.assertRaises(ValueError):
                server.handle_tool_call("guanye_export_qtheme", {"output_path": str(symlink_out)})
            self.assertEqual(victim_file.read_text(encoding="utf-8"), "KEEP_SAFE")

    def test_validate_theme_pack_checks_schema_v5_reader_light_colors(self) -> None:
        bad_v5 = {
            "readerPaper": {
                "lightBackgroundHex": "#FFFFFF",
                "lightTextHex": "#E8E8E8",
                "darkBackgroundHex": "#141518",
                "darkTextHex": "#ECEAE4",
            }
        }
        res = server.validate_theme_pack(bad_v5)
        self.assertTrue(res["valid"])
        self.assertFalse(res["wcagPass"])
        self.assertIn("reader.light_text", res["metrics"])
        self.assertLess(res["metrics"]["reader.light_text"], 4.5)

        invalid_hex_v5 = {
            "readerPaper": {
                "lightBackgroundHex": "not-a-hex",
                "lightTextHex": "#1F1D1A",
            }
        }
        invalid_res = server.validate_theme_pack(invalid_hex_v5)
        self.assertFalse(invalid_res["valid"])

    def test_save_and_export_tools_send_distinct_tagline_and_author(self) -> None:
        tools_by_name = {t["name"]: t for t in server.TOOLS}
        self.assertIn("tagline", tools_by_name["guanye_save_theme"]["inputSchema"]["properties"])
        self.assertIn("tagline", tools_by_name["guanye_export_qtheme"]["inputSchema"]["properties"])

        CaptureBridgeHandler.requests_log = []
        httpd = http.server.HTTPServer(("127.0.0.1", 0), CaptureBridgeHandler)
        port = httpd.server_port
        thread = threading.Thread(target=httpd.serve_forever, daemon=True)
        thread.start()
        try:
            server.STATE["url"] = f"http://127.0.0.1:{port}"
            server.STATE["token"] = "654321"
            server.handle_tool_call(
                "guanye_save_theme",
                {"name": "寒梅映雪", "tagline": "宣纸红梅 · 浅深双模", "author": "墨客"},
            )
            self.assertEqual(len(CaptureBridgeHandler.requests_log), 1)
            _, path, payload = CaptureBridgeHandler.requests_log[0]
            self.assertEqual(path, "/api/theme/save")
            self.assertEqual(
                payload,
                {"name": "寒梅映雪", "tagline": "宣纸红梅 · 浅深双模", "author": "墨客"},
            )

            with tempfile.TemporaryDirectory() as tmpdir:
                CaptureBridgeHandler.requests_log = []
                out_file = Path(tmpdir) / "hanmei.qtheme"
                export_res = server.handle_tool_call(
                    "guanye_export_qtheme",
                    {
                        "output_path": str(out_file),
                        "name": "寒梅映雪",
                        "tagline": "独立副标题",
                        "author": "墨客",
                    },
                )
                self.assertTrue(export_res["ok"])
                self.assertEqual(
                    CaptureBridgeHandler.requests_log[0][2],
                    {"name": "寒梅映雪", "tagline": "独立副标题", "author": "墨客"},
                )
        finally:
            httpd.shutdown()
            httpd.server_close()

    def test_verify_sh_simulator_selection_prefers_3part_version_and_pro_over_se(self) -> None:
        verify_sh = (REPO_ROOT / "scripts" / "verify.sh").read_text(encoding="utf-8")
        m = re.search(r"python3 -c '([\s\S]*?)'", verify_sh)
        self.assertIsNotNone(m, "Could not locate python3 simulator selector in scripts/verify.sh")
        py_snippet = m.group(1)  # type: ignore[union-attr]

        fixture = {
            "devices": {
                "com.apple.CoreSimulator.SimRuntime.iOS-26-0": [
                    {"name": "iPhone 17 Pro", "udid": "UDID-26-0-PRO", "isAvailable": True, "state": "Shutdown"},
                ],
                "com.apple.CoreSimulator.SimRuntime.iOS-26-0-1": [
                    {"name": "iPhone SE (3rd generation)", "udid": "UDID-26-0-1-SE", "isAvailable": True, "state": "Shutdown"},
                    {"name": "iPhone 17", "udid": "UDID-26-0-1-STD", "isAvailable": True, "state": "Shutdown"},
                    {"name": "iPhone 17 Pro", "udid": "UDID-26-0-1-PRO", "isAvailable": True, "state": "Shutdown"},
                ],
            }
        }
        proc = subprocess.run(
            [sys.executable, "-c", py_snippet],
            input=json.dumps(fixture),
            text=True,
            capture_output=True,
            check=True,
        )
        self.assertEqual(proc.stdout.strip(), "UDID-26-0-1-PRO")
        self.assertIn("ONLY_ACTIVE_ARCH=YES", verify_sh)


if __name__ == "__main__":
    unittest.main()
