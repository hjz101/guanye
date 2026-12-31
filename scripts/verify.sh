#!/bin/bash
set -euo pipefail

project_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"

# Select an installed iPhone instead of depending on a machine-specific device name.
simulator_id="$(xcrun simctl list devices available --json | python3 -c '
import json, re, sys
candidates = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    match = re.search(r"iOS-(\d+)-(\d+)(?:-(\d+))?", runtime)
    if not match or int(match[1]) < 26:
        continue
    version = (int(match[1]), int(match[2]), int(match[3] or 0))
    for device in devices:
        name = device.get("name", "")
        if device.get("isAvailable") and name.startswith("iPhone"):
            candidates.append((version, device.get("state") == "Booted", "SE" not in name, "Pro" in name, name, device["udid"]))
if not candidates:
    sys.exit("No available iPhone simulator with iOS 26 or later. Install a runtime in Xcode Settings > Components.")
print(max(candidates)[-1])
')"

verification_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/guanye-verify.XXXXXX")"
printf 'Simulator: %s\nResults: %s\n' "$simulator_id" "$verification_dir/Tests.xcresult"
xcodebuild -version
xcodebuild test \
  -project NovelReader.xcodeproj \
  -scheme NovelReader \
  -destination "platform=iOS Simulator,id=$simulator_id" \
  -parallel-testing-enabled NO \
  -resultBundlePath "$verification_dir/Tests.xcresult" \
  ONLY_ACTIVE_ARCH=YES \
  "$@"
