#!/bin/bash
set -euo pipefail

project_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"

version="$(python3 -c '
import pathlib, re, sys
text = pathlib.Path("NovelReader.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
versions = sorted(set(re.findall(r"MARKETING_VERSION\s*=\s*([0-9A-Za-z._-]+)\s*;", text)))
if len(versions) != 1:
    sys.exit(f"Expected a single MARKETING_VERSION in project.pbxproj, found: {versions}")
print(versions[0])
')"

output_dir="${OUTPUT_DIR:-$project_root/build}"
mkdir -p "$output_dir"

work_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/guanye-ipa.XXXXXX")"
trap 'rm -rf "$work_dir"' EXIT

derived_data="$work_dir/DerivedData"
stage_dir="$work_dir/stage"

printf 'Packaging Guanye v%s (Release / iphoneos / unsigned)\n' "$version"
xcodebuild -version

xcodebuild build \
  -project NovelReader.xcodeproj \
  -scheme NovelReader \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$derived_data" \
  SWIFT_COMPILATION_MODE=singlefile \
  SWIFT_OPTIMIZATION_LEVEL=-Onone \
  DEBUG_INFORMATION_FORMAT=dwarf \
  COMPILER_INDEX_STORE_ENABLE=NO \
  ENABLE_PREVIEWS=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO

app_path="$derived_data/Build/Products/Release-iphoneos/NovelReader.app"
if [[ ! -f "$app_path/NovelReader" ]]; then
  echo "Error: built app executable not found at $app_path/NovelReader" >&2
  exit 1
fi
for ext in NovelReaderWidgets.appex NovelReaderShareExtension.appex; do
  if [[ ! -d "$app_path/PlugIns/$ext" ]]; then
    echo "Error: expected embedded app extension missing: $app_path/PlugIns/$ext" >&2
    exit 1
  fi
done

plist_version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app_path/Info.plist")"
if [[ "$plist_version" != "$version" ]]; then
  echo "Error: Info.plist CFBundleShortVersionString ($plist_version) != MARKETING_VERSION ($version)" >&2
  exit 1
fi

mkdir -p "$stage_dir/Payload"
cp -R "$app_path" "$stage_dir/Payload/NovelReader.app"
find "$stage_dir/Payload/NovelReader.app" \( -name "_CodeSignature" -o -name "embedded.mobileprovision" \) -exec rm -rf {} +

ipa_name="Guanye-v${version}-unsigned.ipa"
ipa_path="$output_dir/$ipa_name"
rm -f "$ipa_path" "$ipa_path.sha256"

(
  cd "$stage_dir"
  ditto -c -k --norsrc --keepParent Payload "$ipa_path"
)

sha256="$(shasum -a 256 "$ipa_path" | awk '{print $1}')"
size_bytes="$(stat -f%z "$ipa_path")"
printf '%s  %s\n' "$sha256" "$ipa_name" > "$ipa_path.sha256"

printf 'Built: %s (%s bytes)\nSHA-256: %s\n' "$ipa_path" "$size_bytes" "$sha256"

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    printf 'version=%s\n' "$version"
    printf 'ipa_name=%s\n' "$ipa_name"
    printf 'ipa_path=%s\n' "$ipa_path"
    printf 'sha256=%s\n' "$sha256"
    printf 'size_bytes=%s\n' "$size_bytes"
  } >> "$GITHUB_OUTPUT"
fi
