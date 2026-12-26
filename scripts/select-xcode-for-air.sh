#!/bin/bash
set -euo pipefail

# Air UI testing requires Xcode/iOS 26 support. Use the runner's installed
# stable toolchains; never download Xcode or silently test a different device.
selection="$(python3 - <<'PY'
import os
import re
import subprocess
from pathlib import Path

candidates = []
seen = set()
for app in Path('/Applications').glob('Xcode*.app'):
    resolved = app.resolve()
    if resolved in seen or re.search(r'beta|rc|candidate', resolved.name, re.IGNORECASE):
        continue
    seen.add(resolved)
    developer = resolved / 'Contents/Developer'
    env = dict(os.environ, DEVELOPER_DIR=str(developer))
    result = subprocess.run(['/usr/bin/xcodebuild', '-version'], env=env,
                            capture_output=True, text=True, timeout=45)
    match = re.search(r'^Xcode (\d+(?:\.\d+)*)\s*$', result.stdout, re.MULTILINE)
    if result.returncode == 0 and match:
        version = tuple(map(int, match.group(1).split('.')))
        if version[0] >= 26:
            candidates.append((version, developer))
if not candidates:
    raise SystemExit('No installed stable Xcode 26+ supports the requested iPhone Air UI test.')
preferred = [entry for entry in candidates if entry[0][:2] == (27, 2)]
_, selected = max(preferred or candidates, key=lambda entry: entry[0])
print(selected)
PY
)"

export DEVELOPER_DIR="$selection"
if [[ -n "${GITHUB_ENV:-}" ]]; then
    printf 'DEVELOPER_DIR=%s\n' "$selection" >> "$GITHUB_ENV"
fi
echo "Selected installed developer directory: $DEVELOPER_DIR"
xcodebuild -version
