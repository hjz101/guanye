#!/bin/bash
set -euo pipefail

project_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"

# Select an installed iPhone instead of depending on a machine-specific device name.
simulator_id="$(xcrun simctl list devices available --json | python3 -c '
import json, re, sys
candidates = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    match = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not match or int(match[1]) < 26:
        continue
    for device in devices:
        if device.get("isAvailable") and device["name"].startswith("iPhone"):
            candidates.append(((int(match[1]), int(match[2])), device["state"] == "Booted", device["name"], device["udid"]))
if not candidates:
    sys.exit("No available iPhone simulator with iOS 26 or later. Install a runtime in Xcode Settings > Components.")
print(max(candidates)[-1])
')"

verification_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/guanye-verify.XXXXXX")"
printf 'Simulator: %s\nResults: %s\n' "$simulator_id" "$verification_dir/Tests.xcresult"
xcodebuild -version
# Build first with a generic destination so the simulator does not boot
# (and compete for CPU) while the app and tests are still compiling.
xcodebuild build-for-testing \
  -project NovelReader.xcodeproj \
  -scheme NovelReader \
  -destination "generic/platform=iOS Simulator" \
  ARCHS="$(uname -m)" \
  "$@"
xcodebuild test-without-building \
  -project NovelReader.xcodeproj \
  -scheme NovelReader \
  -destination "platform=iOS Simulator,id=$simulator_id" \
  -parallel-testing-enabled NO \
  -resultBundlePath "$verification_dir/Tests.xcresult" \
  "$@"
