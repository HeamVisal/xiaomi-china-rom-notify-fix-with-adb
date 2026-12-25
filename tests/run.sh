#!/bin/bash
set -eo pipefail
shopt -s nullglob
cd "$(dirname "$0")/.."
export PATH="$PWD/tests:$PATH"
export XIAOMI_TEST_DIR=$(mktemp -d)
export XIAOMI_STATE_DIR="$XIAOMI_TEST_DIR/state"
trap 'rm -rf -- "$XIAOMI_TEST_DIR"' EXIT
dir=$XIAOMI_TEST_DIR
gms=com.google.android.gms
tg=org.telegram.messenger
original='com.old,  com.other '
out=$dir/output
count=0
reset_phone() {
    rm -rf -- "$dir"/{state,writes,fail,unplug,lost,multiple}
    printf %s "$original" > "$dir/raw"
    echo true > "$dir/limit"
}
run() {
    if ! timeout 20 ./xiaomi-notify-ubuntu "$@" > "$out" 2>&1; then
        cat "$out"
        exit 1
    fi
}
reject() {
    if timeout 20 ./xiaomi-notify-ubuntu "$@" > "$out" 2>&1; then cat "$out"; exit 1; fi
}
has() { grep -Eq "$1" "$out" || { cat "$out"; echo "Expected $1"; exit 1; }; }
done_test() { ((++count)); printf 'PASS %s\n' "$1"; reset_phone; }
reset_phone
echo false > "$dir/limit"
printf '%s, %s' "$gms" "$tg" > "$dir/raw"
run --status
has 'Healthy configuration'
run --fix --yes
[[ ! -e $dir/writes ]]
done_test 'Healthy and already repaired'
FCM=false run --status
has 'Google stored +Missing'
has 'GMS limiter +Enabled'
has 'FCM connection +Disconnected'
done_test 'Missing Google and disconnected FCM'
PERMISSION=false FROZEN=true run --apps --advanced
has Blocked
has 99910555
has 'Frozen +True'
has 'Frozen +False'
has '1187.0'
done_test 'Profile separation and frozen Telegram'
run --backup
run --fix --yes
[[ $(cat "$dir/raw") == "$original, $gms, $tg" ]]
run --fix --yes
[[ $(wc -l < "$dir/writes") == 2 ]]
run --restore --yes
[[ $(cat "$dir/raw") == "$original" && $(cat "$dir/limit") == true ]]
done_test 'Repeated repair and exact restore'
run --fix-all --yes
printf ', com.new' >> "$dir/raw"
run --restore --yes
[[ $(cat "$dir/raw") == "$original, com.new" ]]
done_test 'Preserve unrelated additions'
for blank in null ''; do
    printf %s "$blank" > "$dir/raw"
    run --fix --yes
    run --restore --yes
    [[ $(cat "$dir/raw") == "$blank" ]]
done
done_test 'Absent and empty lists'
touch "$dir/fail"
reject --fix --yes
has 'Failed read-back'
run --restore --yes
[[ $(cat "$dir/limit") == true ]]
done_test 'Partial write'
touch "$dir/unplug"
reject --fix --yes
paths=("$dir"/state/*/*-backup.state)
[[ ${#paths[@]} == 1 ]]
rm -- "$dir/lost" "$dir/unplug"
printf %s "$tg" > "$dir/raw"
run --restore --yes
[[ $(cat "$dir/raw") == "$tg" && $(cat "$dir/limit") == true ]]
done_test 'USB interruption and restore'
BUILD=other reject --fix --yes
MAKER=Other reject --fix --yes
NO_LIMITER=1 reject --fix --yes
has 'Greezer GMS limiter state'
STATE=unauthorized reject --fix --yes
STATE=offline reject --fix --yes
touch "$dir/multiple"
reject --fix --yes
[[ ! -e $dir/writes ]]
done_test 'Device safety checks'
ultra() {
    MODEL=25010PN30C DEVICE_CODE=xuanyuan BUILD=OS2.0.1.0.VOACNXM ANDROID_VERSION=15 SDK=35 "$@"
}
ultra run --status
has 'Repair support +Supported'
ultra run --dry-run
[[ ! -e $dir/writes ]]
ultra run --fix --yes
[[ $(cat "$dir/raw") == "$original, $gms, $tg" && $(cat "$dir/limit") == false ]]
ultra run --restore --yes
[[ $(cat "$dir/raw") == "$original" && $(cat "$dir/limit") == true ]]
done_test 'Simulated Xiaomi 15 Ultra repair and restore'
for raw in 'a,,b' 'a b' 'a|b' '"' 'com.bad;rm' 'a.b,'; do
    printf %s "$raw" > "$dir/raw"
    reject --fix --yes
done
[[ ! -e $dir/writes ]]
done_test 'Invalid lists'
printf 'a.b, a.b' > "$dir/raw"
run --fix --yes
[[ $(cat "$dir/raw") == "a.b, a.b, $gms, $tg" ]]
done_test 'Preserve existing duplicates'
run <<< $'1\ny\n\n2\n2\ny\n\ny\n3\n5\n\n3\n0\n0'
has 'Doze whitelist'
has 'Visible delivery reported'
has 'PREVIEW CHANGES'
[[ ! -e $dir/writes ]]
done_test 'Interactive diagnostics and message test'
run <<< $'3\n3\nextra\n1\ny\n\n3\n2\nn\n\n3\n1\ny\n\n3\n4\n\ny\n\n0'
has 'Restore verified'
run --dry-run
has 'com.example.extra'
[[ $(cat "$dir/raw") != *com.example.extra* ]]
done_test 'Manual selection and preferences'
touch "$dir/fail"
reject --fix --yes
printf %s "$tg" > "$dir/raw"
run --restore --yes
[[ $(cat "$dir/raw") == "$tg" ]]
done_test 'Failed write leaves later changes alone'
run --backup
paths=("$dir"/state/*/*-backup.state)
printf '{}' > "${paths[0]}"
reject --restore --yes
[[ ! -e $dir/writes ]]
done_test 'Damaged backup'
run --backup
paths=("$dir"/state/*/*-backup.state)
run --fix --yes
run --restore --snapshot "${paths[0]##*/}" --yes
[[ $(cat "$dir/raw") == "$original" ]]
done_test 'Baseline restore'
run --fix-all --yes --dry-run
[[ ! -e $dir/writes ]]
done_test 'Read-only preview'
source ubuntu/filters.sh
filter() {
    local pipeline=${1#* | }
    [[ $(printf '%s\n' "$2" | sh -c "$pipeline") == "$3" ]]
}
filter "$GCM" $'Connected: true secret\nToken: secret\n09:15:30 disconnected secret' $'Connected: true\n09:15:30 disconnected'
filter "$CHANNELS" $'PackagePreferences: app.example (10234) importance=NONE\n NotificationChannel{mName=secret, mImportance=0, mDeleted=false}' $'app.example 10234 seen\napp.example 10234 blocked\napp.example 10234 muted'
filter "$POSTS" '1777000000.123 I notification_enqueue: [10234,88,app.example,secret]' 'app.example 10234 1777000000.123'
filter "$RECEIPTS" '1777000000.234 I GCM: Received message for app.example secret' 'app.example 1777000000.234'
done_test 'Privacy filters'
TERM=dumb COLUMNS=35 run --apps
has Status
! grep -q $'\033' "$out"
done_test 'Narrow screen'
touch "$dir/state"
reject --fix --yes
[[ ! -e $dir/writes ]]
done_test 'Backup storage unavailable'
run <<< $'3\n3\n\norg.telegram.messenger;id\n\n0'
has 'Invalid package'
[[ ! -e $dir/writes ]]
done_test 'Unsafe selection'
DOZE="system-excidle,$gms,10132 system,$gms,10132 user,$tg,10347" run --status --advanced
has 'Google Play services +Missing +Have'
has 'Telegram Direct +Not Installed +Not Installed'
done_test 'Whitelist display'
run <<< $'2\n99\nTelegram\n3\n\n\n0'
has 'Example: type 2'
has 'Choose a row from 1 to 3'
has '\[2\] Telegram \(Main\)'
has '\[3\] Telegram \(Clone\)'
has 'TELEGRAM - CLONE'
done_test 'App name and profile picker'
run <<< $'2\n+\n\nextra\n1\n4\n\n\n0'
has 'COM.EXAMPLE.EXTRA - MAIN'
done_test 'Additional installed package'
printf %s 'com.old, com.google.android.gms, com.example.extra' > "$XIAOMI_TEST_DIR/raw"
echo false > "$XIAOMI_TEST_DIR/limit"
run --dry-run
folder=$(echo "$XIAOMI_STATE_DIR"/*)
boot=12345678-1234-1234-1234-123456789abc
payload='{"apps": ["com.google.android.gms", "com.example.extra"], "boot": "'$boot'", "build": "OS4.0.5.0.XOBCNXM", "serial": "TEST", "user": 0}'
digest=$(printf %s "$payload" | sha256sum)
cat > "$folder/20261224T112814.165198Z-selection.json" <<END
{
  "checksum": "${digest%% *}",
  "data": {
    "apps": [
      "com.google.android.gms",
      "com.example.extra"
    ],
    "boot": "$boot",
    "build": "OS4.0.5.0.XOBCNXM",
    "serial": "TEST",
    "user": 0
  }
}
END
run --dry-run
has com.example.extra
payload='{"action": "fix", "before": {"limit": true, "raw": "com.old"}, "boot": "'$boot'", "build": "OS4.0.5.0.XOBCNXM", "serial": "TEST", "target": {"limit": false, "raw": "com.old, com.google.android.gms, com.example.extra"}, "user": 0}'
digest=$(printf %s "$payload" | sha256sum)
file="$folder/20261224T112814.165198Z-backup"
cat > "$file.json" <<END
{
  "checksum": "${digest%% *}",
  "data": {
    "action": "fix",
    "before": {
      "limit": true,
      "raw": "com.old"
    },
    "boot": "$boot",
    "build": "OS4.0.5.0.XOBCNXM",
    "serial": "TEST",
    "target": {
      "limit": false,
      "raw": "com.old, com.google.android.gms, com.example.extra"
    },
    "user": 0
  }
}
END
touch "$file.limit" "$file.raw"
run --restore --yes
[[ $(cat "$XIAOMI_TEST_DIR/raw") == com.old ]]
sed -i 's/"checksum": "./"checksum": X/' "$folder"/*-selection.json
run --status
has 'Saved app selection could not be verified'
has Overall
reject --fix --yes
done_test 'Legacy JSON selection and backup'
cat > "$dir/date" <<'EOF'
#!/bin/bash
if [[ $1 == "+Backup "* ]]; then echo "Backup 2026-12-24 18-30-45"; else exec /usr/bin/date "$@"; fi
EOF
chmod +x "$dir/date"
export PATH="$dir:$PATH"
run <<< $'4\n1\n\n4\n1\nZ After reboot\n\n0'
has 'Backup saved +Backup 2026-12-24 18-30-45'
has 'Backup saved +Z After reboot'
has "Backup already exists"
paths=("$dir"/state/*.xnb)
[[ ${#paths[@]} == 2 && ! -e $dir/writes ]]
printf 'com.new' > "$dir/raw"
echo false > "$dir/limit"
run <<< $'4\n2\n1\nn\n\n0'
has 'Last updated'
has '[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}  Backup 2026-12-24 18-30-45'
has 'Z After reboot'
[[ ! -e $dir/writes ]]
run <<< $'4\n2\n1\ny\n\n0'
has 'Backup applied and verified'
[[ $(cat "$dir/raw") == "$original" && $(cat "$dir/limit") == true ]]
run --restore --yes
[[ $(cat "$dir/raw") == com.new && $(cat "$dir/limit") == false ]]
done_test 'Named backups, date list, confirmation, apply and undo'
run <<< $'4\n1\n\n0'
run <<< $'4\n1\n../not-allowed\n\n0'
has "Start with a letter"
paths=("$dir"/state/*.xnb)
printf 'bad' >> "${paths[0]}"
run <<< $'4\n2\n\n0'
has 'Skipped unreadable'
[[ ! -e $dir/writes ]]
done_test 'Invalid names and damaged backups'
run <<< $'4\n1\n\n0'
paths=("$dir"/state/*.xnb)
payload="XNB1|OTHER|OS4.0.5.0.XOBCNXM|0|Other phone|false|$tg"
digest=$(printf %s "$payload" | sha256sum)
printf '%s\n%s\n' "${digest%% *}" "$payload" > "${paths[0]}"
run <<< $'4\n2\n\n0'
has 'Skipped unreadable'
[[ ! -e $dir/writes ]]
done_test 'Reject a backup for a different phone'
printf '%d checks passed.\n' "$count"
