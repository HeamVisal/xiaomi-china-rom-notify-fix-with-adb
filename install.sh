#!/bin/sh
set -eu
cd "$(dirname "$0")"
python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3,10) else "Python 3.10+ required")'
command -v adb >/dev/null || { echo 'Install adb using Ubuntu packages first.'; exit 1; }
chmod +x xiaomi-notify tests/adb
./xiaomi-notify --help >/dev/null
echo 'Ready. Run ./xiaomi-notify'
