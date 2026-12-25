#!/bin/bash
# Exercise the real launcher in an isolated folder with no system ADB on PATH.
set -eo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/bin" "$work/fixture" "$work/fixture/platform-tools"
cp -r ubuntu apps.json xiaomi-notify-ubuntu "$work/"
cp tests/adb "$work/fixture/platform-tools/adb"
for utility in bash dirname cat mktemp rm mkdir mv chmod unzip timeout sha256sum stdbuf tr awk; do
    ln -s "$(type -P "$utility")" "$work/bin/$utility"
done
archive=platform-tools_r37.0.3-linux.zip
(cd "$work/fixture" && zip -q "../$archive" platform-tools/adb)
fixture_hash=$(sha256sum "$work/$archive")
sed -i "s/^expected=.*/expected=${fixture_hash%% *}/" "$work/ubuntu/adb-setup.sh"
cd "$work"
export PATH="$work/bin" XIAOMI_STATE_DIR="$work/state" XIAOMI_TEST_DIR="$work"
./xiaomi-notify-ubuntu <<< $'\nq' > output
[[ ! -e platform-tools/adb && $(/usr/bin/grep -c 'Extract Platform Tools' output) == 2 ]]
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
/usr/bin/grep -q 'ZIP checksum mismatch' output
echo 'PASS Invalid ZIP rejected'
rm -f "$archive"
cat > bin/curl <<'DOWNLOAD'
#!/bin/bash
[[ ${!#} == https://dl.google.com/android/repository/platform-tools_r37.0.3-linux.zip ]] || exit 1
while [[ $1 != -o ]]; do shift; done
cd fixture
printf " 50  100k  50  50k  0  0  51200  0  0:02:00  0:01:00  0:01:00  50k\r100 100k 100 100k 0 0 51200 0 0:02:00 0:02:00 --:--:-- 50k\r" >&2
/usr/bin/zip -q "$2" platform-tools/adb
DOWNLOAD
chmod +x bin/curl
./xiaomi-notify-ubuntu <<< $'1\n0' > output
[[ -f $archive && -x platform-tools/adb ]]
/usr/bin/grep -q 'USB Connected' output
/usr/bin/grep -Fq "50%  50kB/s" output
/usr/bin/grep -Fq "[#########################] 100%  50kB/s" output
echo 'PASS Simulated download and rescan'
