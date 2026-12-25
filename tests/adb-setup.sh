#!/bin/bash
# Exercise the real launcher in an isolated folder with no system ADB on PATH.
set -eo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/bin" "$work/fixture" "$work/fixture/platform-tools"
cp -r ubuntu apps.json xiaomi-notify-ubuntu "$work/"
cp tests/adb "$work/fixture/platform-tools/adb"
for utility in bash dirname cat mktemp rm mkdir mv chmod unzip timeout sha256sum; do
    ln -s "$(type -P "$utility")" "$work/bin/$utility"
done
archive=platform-tools-latest-linux.zip
(cd "$work/fixture" && zip -q "../$archive" platform-tools/adb)
cd "$work"
export PATH="$work/bin" XIAOMI_STATE_DIR="$work/state" XIAOMI_TEST_DIR="$work"
./xiaomi-notify-ubuntu <<< $'\nq' > output
[[ ! -e platform-tools/adb && $(/usr/bin/grep -c 'Extract platform-tools' output) == 2 ]]
./xiaomi-notify-ubuntu <<< $'1\n0' > output
[[ -x platform-tools/adb && -f $archive ]]
/usr/bin/grep -q 'USB Connected' output
/usr/bin/grep -q 'Check Device Status' output
/usr/bin/cmp platform-tools/adb fixture/platform-tools/adb
echo 'PASS Offline ZIP extraction and automatic rescan'
rm -f platform-tools/adb
printf 'invalid ZIP' > "$archive"
./xiaomi-notify-ubuntu <<< $'1\n\nq' > output 2>&1
[[ ! -e platform-tools/adb ]]
/usr/bin/grep -q 'Invalid Linux ZIP' output
echo 'PASS Invalid ZIP rejected'
rm -f "$archive"
cat > bin/curl <<'DOWNLOAD'
#!/bin/bash
[[ ${!#} == https://dl.google.com/android/repository/platform-tools-latest-linux.zip ]] || exit 1
while [[ $1 != -o ]]; do shift; done
cd fixture
/usr/bin/zip -q "$2" platform-tools/adb
DOWNLOAD
chmod +x bin/curl
./xiaomi-notify-ubuntu <<< $'1\n0' > output
[[ -f $archive && -x platform-tools/adb ]]
/usr/bin/grep -q 'USB Connected' output
echo 'PASS Simulated download and rescan'
