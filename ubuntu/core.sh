# Terminal and device helpers shared by all screens.
width=${COLUMNS:-$(tput cols 2>/dev/null || echo 80)}
[[ $width =~ ^[0-9]+$ ]] || width=80
((width >= 24)) || width=24
((width <= 100)) || width=100
tty=0 color=0
if [[ -t 1 && ${TERM:-} != dumb ]]; then
    tty=1
    [[ -v NO_COLOR ]] || color=1
fi
clear_screen() { if ((tty)); then printf '\033[2J\033[H'; fi; }
paint() {
    if ((color)) && [[ $2 != 0 ]]; then printf '\033[%sm%s\033[0m' "$2" "$1"; else printf '%s' "$1"; fi
}
say() { paint "$1" "${2:-0}"; printf '\n'; }
fail() { say "Failed: $1" 31 >&2; exit 1; }
title() {
    local bar
    printf -v bar '%*s' "$((width < 60 ? width : 60))" ''
    say "${bar// /=}" 36
    say "${1^^}" 36
    say "${bar// /=}" 36
}
tone() {
    case $1 in
        Allowed|Present|Have|Ready|Active|Connected|Disabled|Done) echo 32 ;;
        Failed*|Blocked|Failure*) echo 31 ;;
        Unknown|Review) echo 94 ;;
        Missing|Warning|Inactive|Disconnected|Potential*|Enabled) echo 33 ;;
        *) echo 0 ;;
    esac
}
field() {
    local label=$1 value=${2:-Unknown} margin=$((width < 48 ? width/2 : 23))
    if ((${#label} >= margin)); then say "$label"; label=; fi
    printf '%-*s' "$margin" "$label"
    say "$value" "$(tone "$value")"
}
ask() { printf '%s > ' "$1"; IFS= read -r answer || exit 130; }
confirm() { ask "$1 [y/N]"; [[ ${answer,,} == y || ${answer,,} == yes ]]; }
profile() { case $1 in 0) echo Main ;; 999) echo Clone ;; *) echo "$1" ;; esac; }
valid_package() { [[ $1 =~ ^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)*$ ]]; }
contains() { local item; for item in "${@:2}"; do [[ $item == "$1" ]] && return 0; done; return 1; }
gms=com.google.android.gms
declare -A names=() installed=()
declare -a catalog=() quick=()
load_catalog() {
    # Read the shared, line-oriented app catalog as data, never shell code.
    local line id name
    local app_re='^[[:space:]]*"([^"]+)"[[:space:]]*:[[:space:]]*"([^"]+)"[[:space:]]*,?[[:space:]]*$'
    local quick_re='^[[:space:]]*"quick"[[:space:]]*:[[:space:]]*\[([^]]*)\]'
    while IFS= read -r line; do
        if [[ $line =~ $quick_re ]]; then
            line=${BASH_REMATCH[1]//\"/}
            IFS=, read -ra quick <<< "${line// /}"
        elif [[ $line =~ $app_re ]]; then
            id=${BASH_REMATCH[1]} name=${BASH_REMATCH[2]}
            valid_package "$id" || fail 'Invalid package in apps.json.'
            catalog+=("$id")
            names[$id]=$name
        fi
    done < apps.json
    [[ -n ${names[$gms]} && ${#quick[@]} -gt 0 ]] || fail 'Invalid apps.json.'
    for id in "${quick[@]}"; do valid_package "$id" || fail 'Invalid quick selection.'; done
    names[com.paypal.android.p2pmobile]=PayPal
    names[com.google.android.gsf]='Google Services Framework'
}
adb_run() { timeout 20 "$adb_path" "$@" 2>/dev/null; }
phone() { adb_run -s "$serial" shell "$1"; }
optional() { phone "$1" || :; }
transport() {
    local listing line state rest actual
    listing=$(adb_run devices -l) || { say 'ADB unavailable. Check the USB cable and local ADB server.' 33; return 1; }
    local -a rows=()
    while IFS= read -r line; do
        [[ -z $line || $line == 'List of'* || $line == \** ]] || rows+=("$line")
    done <<< "$listing"
    if ((${#rows[@]} != 1)); then say 'Connect exactly one phone by USB.' 33; return 1; fi
    read -r actual state rest <<< "${rows[0]}"
    if [[ $state != device ]]; then say "ADB $state. Unlock and authorize USB debugging." 33; return 1; fi
    if [[ ! $actual =~ ^[a-zA-Z0-9_.-]+$ || $actual == emulator-* ]]; then say 'Use a physical USB phone.' 33; return 1; fi
    if [[ $rest != *usb:* && $(adb_run -d get-serialno) != "$actual" ]]; then say 'USB connection unverified.' 33; return 1; fi
    detected=$actual
}
prop() {
    local key=${1//./\\.}
    if [[ $properties =~ \[$key\]:\ \[([^]]*)\] ]]; then printf '%s' "${BASH_REMATCH[1]}"; fi
}
connect() {
    transport || return 1
    serial=$detected
    properties=$(phone "getprop | sed -nE '/^\[ro\.(product\.(manufacturer|model|device)|miui\.region|mi\.os\.version\.incremental|build\.version\.(incremental|release|sdk))\]/p'") || return 1
    model=$(prop ro.product.model)
    manufacturer=$(prop ro.product.manufacturer)
    code=$(prop ro.product.device)
    build=$(prop ro.mi.os.version.incremental)
    [[ -n $build ]] || build=$(prop ro.build.version.incremental)
    version=${build#OS}
    android=$(prop ro.build.version.release)
    api=$(prop ro.build.version.sdk)
    boot=$(optional 'cat /proc/sys/kernel/random/boot_id')
    device=$model
    [[ $code != haotian ]] || device='Xiaomi 15 Pro'
    case $build in
        *CNXM) region=China ;; *MIXM) region=Global ;; *EUXM) region=EEA ;;
        *INXM) region=India ;; *IDXM) region=Indonesia ;; *RUXM) region=Russia ;;
        *TWXM) region=Taiwan ;; *TRXM) region=Turkey ;; *) region=Unknown ;;
    esac
    local hash
    hash=$(printf %s "$serial" | sha256sum)
    backup_dir=${XIAOMI_STATE_DIR:-$PWD/backup}
    folder="$backup_dir/${hash%% *}-0"
    if [[ ! -v XIAOMI_STATE_DIR && ! -d $folder ]]; then
        local previous="$HOME/.local/state/xiaomi-notify/${hash%% *}-0"
        if [[ -d $previous ]]; then
            mkdir -p -- "$folder" || return 1
            local file
            for file in "$previous"/*-backup.* "$previous"/*-selection.{state,json}; do
                [[ -f $file && ! -L $file ]] || continue
                cp -p --update=none -- "$file" "$folder/" || return 1
            done
            for file in "$previous"/backup/*.xnb; do
                [[ -f $file && ! -L $file ]] || continue
                cp -p --update=none -- "$file" "$backup_dir/" || return 1
            done
        fi
    fi
}
compatible() {
    [[ ${manufacturer,,} == xiaomi && -n $model && -n $code &&
       $build =~ ^OS[0-9]+(\.[0-9]+){2,4}(\.[A-Z0-9]+)?$ &&
       $android =~ ^[0-9]+(\.[0-9]+)*$ && $api =~ ^[0-9]+$ ]]
}
guard() {
    compatible || fail 'Repair requires a Xiaomi phone with a recognized HyperOS build.'
    transport && [[ $detected == "$serial" ]] || fail 'USB selection changed.'
    [[ $boot =~ ^[a-f0-9-]{36}$ && $(phone 'cat /proc/sys/kernel/random/boot_id') == "$boot" ]] || fail 'Boot identity unavailable or changed.'
    [[ $(phone 'am get-current-user') == 0 ]] || fail 'Switch to primary user 0.'
}
inventory() {
    local user=$1 data p uid line count=0
    data=$(phone "pm list packages -U --user $user") || return 1
    while IFS= read -r line; do
        [[ $line =~ ^package:([^[:space:]]+)[[:space:]]+uid:([0-9]+)$ ]] || continue
        p=${BASH_REMATCH[1]} uid=${BASH_REMATCH[2]}
        valid_package "$p" || continue
        ((10#$uid / 100000 == user)) || continue
        installed[$user:$p]=$uid
        ((++count))
    done <<< "$data"
    ((count > 0))
}
choose() {
    local user=$1 key p token
    local -a options=() tokens=()
    chosen=()
    ask 'Filter by name or package (Enter lists all)'
    local filter=${answer,,}
    for key in "${!installed[@]}"; do
        [[ $key == "$user:"* ]] || continue
        p=${key#*:}
        [[ ${p,,} == *"$filter"* || ${names[$p],,} == *"$filter"* ]] && options+=("$p")
    done
    if ((${#options[@]})); then
        mapfile -t options < <(printf '%s\n' "${options[@]}" | sort)
        for p in "${!options[@]}"; do
            printf '[%d] %s %s\n' "$((p+1))" "${names[${options[p]}]}" "${options[p]}"
        done
    fi
    ask 'Numbers or package IDs separated by spaces (Enter cancels)'
    read -ra tokens <<< "${answer//,/ }"
    for token in "${tokens[@]}"; do
        if [[ $token =~ ^[0-9]{1,6}$ ]] && ((10#$token > 0 && 10#$token <= ${#options[@]})); then
            token=${options[10#$token-1]}
        fi
        valid_package "$token" || fail 'Invalid package ID.'
        [[ -n ${installed[$user:$token]} ]] || fail 'App is not installed on this profile.'
        contains "$token" "${chosen[@]}" || chosen+=("$token")
    done
}
