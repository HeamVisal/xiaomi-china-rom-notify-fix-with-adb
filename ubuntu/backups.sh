# Portable settings snapshots. Windows PowerShell uses the same UTF-8, LF-only format.
valid_name() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_\ -]{0,47}$ ]]; }

load_named() {
    local path=$1 checksum payload tag device_id firmware user label flag list
    [[ -f $path && ! -L $path ]] || fail 'Invalid backup file.'
    { IFS= read -r checksum; IFS= read -r payload; } < "$path" || fail 'Incomplete backup.'
    [[ $(sha "$payload") == "$checksum" ]] || fail 'Backup checksum mismatch.'
    cmp -s "$path" <(printf '%s\n%s\n' "$checksum" "$payload") || fail 'Unexpected backup data.'
    IFS='|' read -r tag device_id firmware user label flag list <<< "$payload"
    [[ $tag == XNB1 && $device_id == "$serial" && $firmware == "$build" && $user == 0 ]] || fail 'Backup belongs to another phone, profile or firmware.'
    valid_name "$label" && [[ $flag == true || $flag == false ]] && parse_list "$list" || fail 'Invalid settings in backup.'
    [[ $payload == "XNB1|$serial|$build|0|$label|$flag|$list" ]] || fail 'Invalid backup format.'
    named_label=$label
    named_raw=$list
    named_limit=$flag
}

save_named() {
    local label path payload
    label=$(date '+Backup %Y-%m-%d %H-%M-%S')
    path="$backup_dir/$label.xnb"
    while [[ -e $path || -L $path ]]; do
        ask "Backup already exists. Enter a different name (Enter cancels)"
        label=${answer%"${answer##*[! ]}"}
        [[ -n $label ]] || return 0
        valid_name "$label" || fail 'Start with a letter or number. Use up to 48 letters, numbers, spaces, hyphens or underscores.'
        path="$backup_dir/$label.xnb"
    done
    guard
    read_state strict
    payload="XNB1|$serial|$build|0|$label|$limit|$raw"
    (set -C; printf '%s\n%s\n' "$(sha "$payload")" "$payload" > "$path") || fail 'Cannot create backup.'
    sync -f "$path" || fail 'Cannot flush backup.'
    load_named "$path"
    [[ $named_raw == "$raw" && $named_limit == "$limit" && $named_label == "$label" ]] || fail 'Backup verification failed.'
    field 'Backup saved' "$label"
    field File "$path"
}

select_named() {
    local path index date label
    local -a choices=()
    for path in "$backup_dir"/*.xnb; do
        [[ -f $path && ! -L $path ]] || continue
        if ! (load_named "$path") 2>/dev/null; then
            say "Skipped unreadable or incompatible backup ${path##*/}" 33
            continue
        fi
        choices+=("$path")
    done
    ((${#choices[@]})) || fail 'No compatible named backups. Use option 4 then 1 to create one.'
    printf '    %-20s %s\n' 'Last updated (local)' 'Backup name'
    for index in "${!choices[@]}"; do
        path=${choices[index]}
        load_named "$path"
        date=$(stat -c %Y -- "$path")
        printf '[%d] %(%Y-%m-%d %H:%M:%S)T  %s\n' "$((index+1))" "$date" "$named_label"
    done
    ask 'Backup number (Enter cancels)'
    [[ -n $answer ]] || return 1
    [[ $answer =~ ^[0-9]{1,6}$ ]] && ((10#$answer > 0 && 10#$answer <= ${#choices[@]})) || fail 'Invalid backup number.'
    load_named "${choices[10#$answer-1]}"
    target=$named_raw
    target_limit=$named_limit
    field 'Apply backup' "$named_label"
    field 'Current whitelist' "$raw"
    field 'Saved whitelist' "$target"
    say 'Applying this backup replaces the entire Xiaomi whitelist and restores the saved limiter setting.' 33
}
