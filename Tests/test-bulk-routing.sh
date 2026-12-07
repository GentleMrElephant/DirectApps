#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if pgrep -x DirectApps >/dev/null; then
    echo 'Quit DirectApps before running the live routing test.' >&2
    exit 1
fi
qa="$(mktemp -d "$PWD/build/.bulk-qa.XXXXXX")"
python3 - "$qa" <<'PY'
import sys,plistlib
from pathlib import Path
root=Path(sys.argv[1])
for name,identifier,executable in [
    ('BulkProbeA','local.directapps.bulk-probe-a','BulkProbe'),
    ('BulkProbeB','local.directapps.bulk-probe-b','BulkProbe'),
    ('应用直连','local.directapps.bulk-qa','DirectApps')
]:
    app=root/(name+'.app')/'Contents'
    (app/'MacOS').mkdir(parents=True)
    (app/'Info.plist').write_bytes(plistlib.dumps(dict(
        CFBundleIdentifier=identifier,CFBundleExecutable=executable,
        CFBundleName=name,CFBundlePackageType='APPL')))
PY
xcrun swiftc -O -target "$(uname -m)-apple-macos13.0" Tests/BulkProbe.swift \
    -o "$qa/BulkProbeA.app/Contents/MacOS/BulkProbe"
cp "$qa/BulkProbeA.app/Contents/MacOS/BulkProbe" "$qa/BulkProbeB.app/Contents/MacOS/BulkProbe"
codesign --force --sign - --timestamp=none "$qa/BulkProbeA.app" "$qa/BulkProbeB.app"
model_sources=()
for source in Sources/App/*.swift; do
    case "$source" in */DirectApps.swift|*/AppLifecycle.swift) continue ;; esac
    model_sources+=("$source")
done
xcrun swiftc -O -target "$(uname -m)-apple-macos13.0" -import-objc-header Config/DNSBridge.h \
    Sources/Shared/*.swift Sources/Proxy/*.swift "${model_sources[@]}" Tests/BulkRoutingHarness.swift \
    -o "$qa/应用直连.app/Contents/MacOS/DirectApps"
codesign --force --sign - --timestamp=none "$qa/应用直连.app"
"$qa/应用直连.app/Contents/MacOS/DirectApps" "$qa/BulkProbeA.app" "$qa/BulkProbeB.app" "${1:-en1}" "${2:-}" \
    | tee "$qa/results.log"
printf 'Routing test artifacts: %s\n' "$qa"
