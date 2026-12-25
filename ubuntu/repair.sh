setting='settings --user 0'
key_name=MILLET_NO_RESTRICT_APP
declare -a entries=() chosen=()
parse_list() {
    local item list=$1
    entries=()
    [[ $list != *[[:cntrl:]]* ]] || return 1
    [[ $list != null && -n ${list// /} ]] || return 0
    [[ $list != *, ]] || return 1
    local -a fields=()
    IFS=, read -ra fields <<< "$list"
    for item in "${fields[@]}"; do
        item=${item#"${item%%[! ]*}"}
        item=${item%"${item##*[! ]}"}
        valid_package "$item" || return 1
        entries+=("$item")
    done
}
read_state() {
    raw=$(phone "$setting get system $key_name") || fail 'Cannot read Xiaomi whitelist.'
    stored_ok=1
    if ! parse_list "$raw"; then stored_ok=0; entries=(); fi
    dump=$(phone 'dumpsys greezer') || fail 'Cannot read Greezer. Check USB.'
    limit=$(awk '/mGmsLimitEnabled[[:space:]]*[:=][[:space:]]*(true|false)/ {
        sub(/^.*mGmsLimitEnabled[[:space:]]*[:=][[:space:]]*/, "")
        if ($1=="true" || $1=="false") flags[$1]=1
    } END {if (length(flags)==1) for (v in flags) print v; else print "Unknown"}' <<< "$dump")
    if [[ ${1:-} == strict ]]; then
        ((stored_ok)) || fail 'Malformed whitelist. Repair stopped.'
        [[ $limit != Unknown ]] || fail 'This firmware did not report a clear Greezer GMS limiter state. Repair stopped.'
    fi
}
membership() {
    if ((!stored_ok)); then echo Unknown
    elif contains "$1" "${entries[@]}"; then echo Present
    else echo Missing; fi
}
toggle() { case $1 in true) echo Enabled ;; false) echo Disabled ;; *) echo Unknown ;; esac; }
merge_list() {
    local value=$1 p
    shift
    parse_list "$value" || fail 'Malformed whitelist.'
    for p in "$@"; do
        valid_package "$p" || fail 'Invalid package.'
        contains "$p" "${entries[@]}" && continue
        if ((${#entries[@]})); then value+=", $p"; else value=$p; fi
        entries+=("$p")
    done
    printf %s "$value"
}
sha() { local checksum; checksum=$(printf %s "$1" | sha256sum); printf %s "${checksum%% *}"; }
save_record() {
    local kind=$1 payload=$2 stamp
    stamp=$(date -u +%Y%m%dT%H%M%S.%NZ)
    record_path="$folder/$stamp-$kind.state"
    (set -C; printf '%s\n%s\n' "$(sha "$payload")" "$payload" > "$record_path") || fail 'Backup creation failed.'
    sync -f "$record_path" || fail 'Backup flush failed.'
    load_record "$record_path"
    [[ $record == "$payload" ]] || fail 'Backup verification failed.'
}
load_record() {
    local path=$1 checksum data
    if [[ $path == *.json ]]; then
        # Earlier releases used a canonical JSON envelope. Verify it before extracting fields.
        data=$(cat -- "$path")
        local legacy_re='^\{[[:space:]]*"checksum": "([a-f0-9]{64})",[[:space:]]*"data": (\{.*\})[[:space:]]*\}$'
        [[ $data =~ $legacy_re ]] || fail 'Invalid legacy backup.'
        checksum=${BASH_REMATCH[1]}
        data=${BASH_REMATCH[2]}
        data=$(awk -f ubuntu/legacy.awk <<< "$data") || fail "Unrecognized older settings record."
        [[ $(sha "$data") == "$checksum" ]] || fail 'Cannot verify the older settings record. No settings were changed.'
        local serial_re='"serial": "([^"]+)"' build_re='"build": "([^"]+)"' boot_re='"boot": "([^"]+)"'
        [[ $data =~ $serial_re && ${BASH_REMATCH[1]} == "$serial" && $data =~ $build_re && ${BASH_REMATCH[1]} == "$build" && $data == *'"user": 0'* ]] || fail 'Backup belongs to another device.'
        [[ $data =~ $boot_re ]] || fail 'Invalid boot record.'
        local old_boot=${BASH_REMATCH[1]} app_re='"apps": \[([^]]*)\]' raw_re='"raw": (null|"[^"]*")' limit_re='"limit": (true|false)' action_re='"action": "([^"]+)"'
        if [[ $data =~ $app_re ]]; then
            local apps=${BASH_REMATCH[1]//\"/}
            record="selection|$serial|$build|$old_boot|$apps"
        else
            [[ $data =~ $action_re ]] || fail 'Invalid legacy action.'
            local action=${BASH_REMATCH[1]} section value flag
            record="$action|$serial|$build|$old_boot"
            for section in before target; do
                local piece=${data#*\"$section\": \{}
                piece=${piece%%\}*}
                [[ $piece =~ $raw_re ]] || fail 'Invalid legacy whitelist.'
                value=${BASH_REMATCH[1]//\"/}
                [[ $piece =~ $limit_re ]] || fail 'Invalid legacy limiter.'
                flag=${BASH_REMATCH[1]}
                record+="|$value|$flag"
            done
        fi
    else
        { IFS= read -r checksum; IFS= read -r record; } < "$path" || fail 'Cannot read backup.'
        [[ $(sha "$record") == "$checksum" ]] || fail 'Invalid backup checksum.'
    fi
    IFS='|' read -r saved_action saved_serial saved_build saved_boot saved_raw saved_limit saved_target saved_new extra <<< "$record"
    [[ $saved_serial == "$serial" && $saved_build == "$build" && -z $extra ]] || fail 'Mismatched device or backup.'
    parse_list "$saved_raw" || fail 'Invalid backup whitelist.'
    if [[ $saved_action != selection ]]; then
        parse_list "$saved_target" || fail 'Invalid backup target.'
        [[ $saved_limit =~ ^(true|false)$ && $saved_new =~ ^(true|false)$ ]] || fail 'Invalid backup limiter.'
    fi
}
list_records() {
    local kind=$1 path
    records=()
    for path in "$folder"/*-"$kind".{state,json}; do records+=("$path"); done
    if ((${#records[@]})); then mapfile -t records < <(printf '%s\n' "${records[@]}" | sort); fi
}
restore_one() {
    local path=$1 marker=${1%.*} p item
    [[ $path != *.state ]] || marker=$path
    load_record "$path"
    if [[ -f $marker.limit && ! -f $marker.limit.failed && $target_limit == "$saved_new" ]]; then target_limit=$saved_limit; fi
    [[ -f $marker.raw && ! -f $marker.raw.failed && $saved_target != "$saved_raw" ]] || return 0
    if [[ $target == "$saved_target" ]]; then target=$saved_raw; return 0; fi
    parse_list "$saved_raw"
    local -a before=("${entries[@]}") removed=() parts=() remaining=()
    parse_list "$saved_target"
    local -a after=("${entries[@]}")
    for p in "${before[@]}"; do contains "$p" "${after[@]}" || removed+=("$p"); done
    if [[ $target != null ]]; then IFS=, read -ra parts <<< "$target"; fi
    for item in "${parts[@]}"; do
        p=${item// /}
        if contains "$p" "${after[@]}" && ! contains "$p" "${before[@]}"; then continue; fi
        remaining+=("$item")
    done
    local IFS=,
    target="${remaining[*]}"
    target=${target#"${target%%[! ]*}"}
    if [[ -z $target && $saved_raw == null ]]; then target=null; fi
    target=$(merge_list "$target" "${removed[@]}")
}
restore_plan() {
    list_records backup
    local count=${#records[@]} index path i
    ((count)) || fail 'No backups for this device.'
    index=$((count-1))
    if [[ -n $snapshot ]]; then
        index=-1
        for i in "${!records[@]}"; do [[ ${records[i]##*/} != "$snapshot" ]] || index=$i; done
        ((index >= 0)) || fail 'Unknown backup filename.'
    elif ((interactive)); then
        for i in "${!records[@]}"; do printf '[%d] %s\n' "$((i+1))" "${records[i]##*/}"; done
        ask "Settings backup number [latest]"
        if [[ -n $answer ]]; then
            [[ $answer =~ ^[0-9]{1,6}$ ]] && ((10#$answer > 0 && 10#$answer <= count)) || fail 'Invalid backup number.'
            index=$((10#$answer-1))
        fi
    fi
    path=${records[index]}
    load_record "$path"
    field 'Restore from' "${path##*/}"
    if [[ $saved_action == snapshot ]]; then
        for ((i=count-1; i>index; i--)); do restore_one "${records[i]}"; done
    else restore_one "$path"; fi
    field Current "$raw"
    field Proposed "$target"
}
apply_changes() {
    local action=$1 expected=$raw expected_limit=$limit step cmd marker
    if [[ $raw == "$target" && $limit == "$target_limit" ]]; then return 0; fi
    parse_list "$target" || fail 'Malformed target.'
    save_record backup "$action|$serial|$build|$boot|$raw|$limit|$target|$target_limit"
    field "Settings backup" "$record_path"
    for step in limit raw; do
        if [[ $step == limit ]]; then
            [[ $expected_limit != "$target_limit" ]] || continue
            cmd='dumpsys greezer IM GMS disable'
            [[ $target_limit != true ]] || cmd='dumpsys greezer IM GMS enable'
        else
            [[ $expected != "$target" ]] || continue
            cmd="$setting put system $key_name '$target'"
            [[ $target != null ]] || cmd="$setting delete system $key_name"
        fi
        guard
        read_state strict
        [[ $raw == "$expected" && $limit == "$expected_limit" ]] || fail 'Settings changed during repair.'
        marker=$record_path.$step
        (set -C; : > "$marker")
        phone "$cmd" >/dev/null || fail 'Write interrupted. Review the backup.'
        read_state strict
        if [[ $step == limit ]]; then
            [[ $limit != "$expected_limit" ]] || : > "$marker.failed"
            expected_limit=$target_limit
        else
            [[ $raw != "$expected" ]] || : > "$marker.failed"
            expected=$target
        fi
        [[ $raw == "$expected" && $limit == "$expected_limit" ]] || fail "Failed read-back for $step. Review backup."
        if [[ $step == limit ]]; then field 'GMS limiter' 'Done (verified)'; else field 'Stored whitelist' 'Done (verified)'; fi
    done
}
repair() {
    local action=$1 p pending=0
    guard
    mkdir -p -- "$folder" || fail 'Cannot create backup folder.'
    exec 9>"$folder/lock"
    flock -n 9 || fail 'Another repair is running.'
    read_state strict
    local target=$raw target_limit=$limit
    local -a old=("${entries[@]}") wanted=() add=() already=() missing=()
    say "Backup includes the Xiaomi whitelist and GMS limiter only. Photos and files are untouched."
    field "Saved on this PC" "$folder"
    if [[ $action == save-named || $action == apply-named ]]; then
        field "Named backups" "$backup_dir"
        if [[ $action == save-named ]]; then save_named; return 0; fi
    fi
    if [[ $action == backup ]]; then
        save_record backup "snapshot|$serial|$build|$boot|$raw|$limit|$raw|$limit"
        field "Settings backup saved" "$record_path"
        return 0
    fi
    if ((dry)); then title "Preview changes"; elif [[ $action == apply-named ]]; then title "Apply backup"; else title "Notification repair"; fi
    say "$model  $serial  $build  User 0"
    if [[ $build != OS4.0.5.0.XOBCNXM || $code != haotian ]]; then
        say 'This build may handle background protection differently. Check runtime status after repair.' 33
    fi
    if [[ $action == apply-named ]]; then
        select_named || return 0
    elif [[ $action == restore ]]; then
        restore_plan
    else
        inventory 0 || fail 'Cannot read installed apps.'
        [[ -n ${installed[0:$gms]} ]] || fail 'Google Play services missing.'
        case $action in
            fix)
                wanted=("${quick[@]}")
                list_records selection
                if ((${#records[@]})); then
                    load_record "${records[-1]}"
                    wanted=("${entries[@]}")
                fi ;;
            fix-all) wanted=("${catalog[@]}") ;;
            manual) choose 0; wanted=("${chosen[@]}"); ((${#wanted[@]})) || return 0 ;;
        esac
        chosen=("$gms")
        for p in "${wanted[@]}"; do
            if [[ -z ${installed[0:$p]} ]]; then missing+=("${names[$p]:-$p}"); continue; fi
            contains "$p" "${chosen[@]}" || chosen+=("$p")
        done
        for p in "${chosen[@]}"; do
            if contains "$p" "${old[@]}"; then already+=("$p"); else add+=("$p"); fi
        done
        target=$(merge_list "$raw" "${chosen[@]}")
        target_limit=false
        field Add "${add[*]:-None}"
        field 'Already stored' "${already[*]:-None}"
        field Skipped "${missing[*]:-None}"
        say 'Protecting more apps may increase battery use. Quick Repair saves your selection.' 33
    fi
    field 'GMS limiter' "$(toggle "$limit") -> $(toggle "$target_limit")"
    if ((dry)); then return 0; fi
    if ((!yes)) && ! confirm 'Apply this configuration?'; then return 0; fi
    apply_changes "$action"
    read_state strict
    [[ $raw == "$target" && $limit == "$target_limit" ]] || fail 'Final verification failed.'
    if [[ $action == apply-named ]]; then say "Backup applied and verified." 32; return 0; fi
    if [[ $action == restore ]]; then say 'Restore verified.' 32; return 0; fi
    collect_apps 0 "${chosen[@]}"
    for p in "${chosen[@]}"; do
        if [[ ${runtime[0:$p]} != Active ]]; then
            sleep 1
            read_state strict
            [[ $raw == "$target" && $limit == "$target_limit" ]] || fail 'Settings changed during runtime verification.'
            for p in "${chosen[@]}"; do runtime_info "0:$p"; done
            break
        fi
    done
    local IFS=,
    save_record selection "selection|$serial|$build|$boot|${chosen[*]}"
    unset IFS
    local -a review=()
    for p in "${chosen[@]}"; do
        local label='Already configured'
        if ! contains "$p" "${old[@]}"; then label=Done; fi
        if [[ ${runtime[0:$p]} != Active ]]; then ((++pending)); fi
        if [[ ${permission[0:$p]} == Blocked || ${enabled[0:$p]} == No || ${channels[0:$p]} == Muted* ]]; then review+=("${names[$p]:-$p}"); fi
        field "${names[$p]:-$p}" "$label / runtime ${runtime[0:$p]}"
    done
    field 'Modified packages' "${#add[@]}"
    field 'Already configured' "${#already[@]}"
    field Skipped "${#missing[@]}"
    field 'Failed writes' 0
    field 'Manual review' "${review[*]:-None}"
    field 'Runtime pending' "$pending"
    say 'Limiter disabled. Delivery unverified.' 33
}
