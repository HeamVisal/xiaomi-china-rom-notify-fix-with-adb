source ubuntu/filters.sh
declare -A runtime=() frozen=() seconds=() events=() permission=() enabled=() channels=() standby=() background=() autostart=() net=() pids=() posts=() receipts=() result=() doze=()
declare -a rows=() profiles=()
match() {
    local pattern=$1 subject=$2
    if [[ $subject =~ $pattern ]]; then printf %s "${BASH_REMATCH[1]}"; else printf Unknown; fi
}
read_doze() {
    local line p
    doze=()
    while IFS= read -r line; do
        if [[ $line =~ ^(system-excidle|system|user),([A-Za-z0-9_.]+),[0-9]+$ ]]; then
            p=${BASH_REMATCH[2]}
            valid_package "$p" && doze[$p]=1
        fi
    done < <(optional 'cmd deviceidle whitelist' | tr ' ' '\n')
}
scan_profiles() {
    local user line
    installed=()
    inventory 0 || fail 'Cannot read primary apps.'
    profiles=(0)
    users=$(optional 'pm list users')
    while IFS= read -r line; do
        [[ $line =~ UserInfo\{([0-9]+): ]] || continue
        user=${BASH_REMATCH[1]}
        [[ $user != 0 ]] || continue
        if inventory "$user"; then profiles+=("$user"); else say "Profile $user unavailable." 33; fi
    done < <(grep -oE 'UserInfo\{[0-9]+:' <<< "$users" || :)
}
runtime_info() {
    local item=$1 uid=${installed[$1]} line stamp duration value unit total=0
    local re='(frozen|freeze|freezing)[ _]?(time|duration)[ ]*[:=][ ]*(([0-9]+(\.[0-9]+)?(ms|[dhms])[ ]*)+)'
    local uid_pattern="(^|[^[:alnum:]_])[uU][iI][dD][[:space:]]*[:= ]+[[:space:]]*$uid([^0-9]|$)"
    runtime[$item]=Unknown frozen[$item]=Unknown seconds[$item]=Unknown events[$item]=Unknown
    [[ -n $uid ]] || return 0
    while IFS= read -r line; do
        [[ $line =~ $uid_pattern ]] || continue
        if [[ $line =~ ([0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?) ]]; then
            stamp=${BASH_REMATCH[1]}
            if [[ $line =~ (freeze|thaw|frozen|unfreeze|thawed) ]]; then events[$item]="$stamp ${BASH_REMATCH[1]}"; fi
            continue
        fi
        if [[ $line =~ NO_RESTRICT_APP[[:space:]]*[:=][[:space:]]*(false|0) ]]; then runtime[$item]=Inactive
        elif [[ $line =~ (^|[^[:alnum:]_])NO_RESTRICT_APP([^[:alnum:]_]|$) ]]; then runtime[$item]=Active; fi
        if [[ $line =~ (isFrozen|mFrozen|frozen)[[:space:]]*[:=][[:space:]]*(true|false) ]]; then
            value=${BASH_REMATCH[2]}
            frozen[$item]=${value^}
        fi
        if [[ ${line,,} =~ $re ]]; then
            duration=${BASH_REMATCH[3]}
            seconds[$item]=$(awk '{
                while (match($0,/^[0-9.]+(ms|[dhms])[ ]*/)) {
                    part=substr($0,1,RLENGTH); $0=substr($0,RLENGTH+1)
                    factor=part~/ms/?0.001:part~/d/?86400:part~/h/?3600:part~/m/?60:1
                    total+=part*factor
                }
                printf "%.1f",total
            }' <<< "$duration")
        fi
    done <<< "$dump"
}
whitelist_view() {
    title 'Whitelist membership - user 0'
    local p xiaomi idle label
    local -a list=("${catalog[@]}") extra=()
    for p in "${entries[@]}" "${!doze[@]}"; do
        contains "$p" "${list[@]}" || list+=("$p")
    done
    if ((width>=65)); then printf '%-32s %-17s %s\n' Application 'Xiaomi whitelist' 'Doze whitelist'; fi
    for p in "${list[@]}"; do
        label=${names[$p]:-$p}
        xiaomi='Not Installed' idle='Not Installed'
        if [[ -n ${installed[0:$p]} ]]; then
            xiaomi=$(membership "$p")
            [[ $xiaomi != Present ]] || xiaomi=Have
            idle=Unknown
            if ((${#doze[@]})); then idle=Missing; [[ -z ${doze[$p]} ]] || idle=Have; fi
        fi
        if ((width<65 || ${#label}>32)); then
            say "$label" 36
            field 'Xiaomi whitelist' "$xiaomi"
            field 'Doze whitelist' "$idle"
        else
            printf '%-32s ' "$label"
            paint "$(printf '%-17s' "$xiaomi")" "$(tone "$xiaomi")"
            printf ' '
            say "$idle" "$(tone "$idle")"
        fi
    done
}
status() {
    read_state
    scan_profiles
    read_doze
    local battery uptime connection network netid idle saver gcm fcm=Unknown version_name overall=Unknown p item
    battery=$(optional 'dumpsys battery')
    uptime=$(optional 'cat /proc/uptime')
    network=$(optional "dumpsys connectivity | sed -nE 's/^.*(Active default network: *[0-9]+).*$/\\1/p; s/^.*(network\\{[0-9]+\\}).*(Transports: *[A-Z_|]+).*$/\\1 \\2/p'")
    netid=$(match 'Active default network: *([0-9]+)' "$network")
    idle=$(optional 'dumpsys deviceidle')
    saver=$(optional 'settings get global low_power')
    gcm=$(optional "$GCM")
    if [[ $gcm =~ (^|[[:space:]])[Cc]onnected:[[:space:]]*(true|false|[Cc]onnected|[Dd]isconnected) ]]; then
        case ${BASH_REMATCH[2],,} in true|connected) fcm=Connected ;; *) fcm=Disconnected ;; esac
    fi
    title 'Device status'
    field Manufacturer "$(prop ro.product.manufacturer)"
    field Model "$model"
    field Codename "$code"
    field HyperOS "$build"
    field 'Android / API' "$android / $api"
    field ROM "$region"
    field 'Uptime seconds' "${uptime%%.*}"
    field 'Battery %' "$(match 'level: *([0-9]+)' "$battery")"
    case $(match 'status: *([0-9]+)' "$battery") in
        2) field Charging Charging ;; 3) field Charging Discharging ;; 4) field Charging 'Not charging' ;; 5) field Charging Full ;; *) field Charging Unknown ;;
    esac
    field Network "$(match "network\{$netid\}.*Transports: *([A-Z_|]+)" "$network")"
    field Users "${profiles[*]}"
    field ADB Authorized
    if compatible && ((stored_ok)) && [[ $limit != Unknown && -n ${installed[0:$gms]} ]]; then
        field 'Repair support' 'Supported (settings detected)'
    else
        field 'Repair support' 'Unsupported or settings unavailable'
    fi
    title 'Notification system'
    item=0:$gms
    runtime_info "$item"
    if [[ -n ${installed[$item]} ]]; then
        version_name=$(optional "dumpsys package $gms | sed -n '/versionName=/p'")
        field 'Google Play services' "Installed $(match 'versionName=([^[:space:]]+)' "$version_name")"
    else field 'Google Play services' Missing; fi
    field 'FCM connection' "$fcm"
    field 'FCM events' "$(grep -E '^[0-9]{2}:' <<< "$gcm" | tail -4 | paste -sd, || :)"
    field 'GMS limiter' "$(toggle "$limit")"
    field Greezer "$(match '[Gg]reezerEnabled[ ]*[:=][ ]*(true|false)' "$dump")"
    field 'Google stored' "$(membership "$gms")"
    field 'Google runtime' "${runtime[$item]}"
    field 'Google frozen' "${frozen[$item]}"
    field 'Frozen seconds' "${seconds[$item]}"
    field 'Google events' "${events[$item]}"
    case $saver in 1) field 'Battery saver' Enabled ;; 0) field 'Battery saver' Disabled ;; *) field 'Battery saver' Unknown ;; esac
    field 'Doze state' "$(match 'mState=([A-Za-z_]+)' "$idle")"
    field 'Data saver' "$(match 'status: *(enabled|disabled)' "$(optional 'cmd netpolicy get restrict-background')")"
    for p in org.telegram.messenger org.telegram.messenger.web; do
        [[ -n ${installed[0:$p]} ]] || continue
        runtime_info "0:$p"
        field "${names[$p]}" "$(membership "$p") / ${runtime[0:$p]}"
    done
    list_records selection
    if ((${#records[@]})) && ! (load_record "${records[-1]}") 2>/dev/null; then
        field 'Last repair' 'Saved app selection could not be verified. Check it before Quick Repair.'
    elif ((${#records[@]})); then
        local last=Unknown
        local -a original_entries=("${entries[@]}")
        load_record "${records[-1]}"
        if [[ $boot == "$saved_boot" ]]; then last='Same boot'; else last='After reboot'; fi
        local intact=1
        [[ $limit == false ]] || intact=0
        for p in "${entries[@]}"; do contains "$p" "${original_entries[@]}" || intact=0; done
        entries=("${original_entries[@]}")
        if ((intact)); then field 'Last repair' "$last / stored and limiter intact"; else field 'Last repair' "$last / settings changed"; fi
    fi
    if [[ -z ${installed[$item]} || ${frozen[$item]} == True ]]; then overall='Failure detected'
    elif [[ $limit == true || $(membership "$gms") == Missing || ${runtime[$item]} == Inactive || $saver == 1 || $fcm == Disconnected ]]; then overall='Potential restriction'
    elif [[ $limit == false && $(membership "$gms") == Present && ${runtime[$item]} == Active && $saver == 0 && $fcm == Connected && ${frozen[$item]} == False ]]; then overall='Healthy configuration'; fi
    field Overall "$overall"
    say 'Actual notification delivery unverified.' 33
    if ((advanced)) || { ((interactive)) && confirm 'Show advanced details?'; }; then
        whitelist_view
        field 'Light Doze' "$(match 'mLightState=([A-Za-z_]+)' "$idle")"
        field 'Saver threshold' "$(optional 'settings get global low_power_trigger_level')"
        field 'Recent events' "$(grep -Eo '[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?.*(freeze|thaw|unfreeze|thawed)' <<< "$dump" | tail -4 | paste -sd, || :)"
    fi
}
collect_apps() {
    local user=$1
    shift
    local -a apps=("$@")
    (("${#apps[@]}")) || return 0
    local group data line key p tag uid blocked allowed saver disabled pidlist i
    local -A blocks=()
    local channel_data post_data fcm_data process_data
    channel_data=$(optional "$CHANNELS")
    post_data=$(optional "$POSTS")
    fcm_data=$(optional "$RECEIPTS")
    process_data=$(optional 'ps -A -o UID,PID,NAME')
    blocked=$(optional 'cmd netpolicy list restrict-background-blacklist')
    allowed=$(optional 'cmd netpolicy list restrict-background-whitelist')
    saver=$(optional 'cmd netpolicy get restrict-background')
    disabled=$(optional "pm list packages -d --user $user")
    read_doze
    for ((i=0; i<${#apps[@]}; i+=8)); do
        group=("${apps[@]:i:8}")
        for p in "${group[@]}"; do valid_package "$p" || fail 'Invalid package.'; done
        data=$(optional "for p in ${group[*]}; do
echo \"=== \$p\"
dumpsys package \"\$p\" | sed -n '/^ *User $user:/,/^ *User [0-9][0-9]*:/ {
 /^ *User $user:/p
 /android.permission.POST_NOTIFICATIONS:/p
}'
cmd appops get --user $user \"\$p\"
echo \"BUCKET \$(am get-standby-bucket --user $user \"\$p\")\"
done")
        p=
        while IFS= read -r line; do
            if [[ $line == '=== '* ]]; then
                p=${line#=== }
                valid_package "$p" || p=
            elif [[ -n $p ]]; then blocks[$p]+="$line"$'\n'; fi
        done <<< "$data"
    done
    for p in "${apps[@]}"; do
        key=$user:$p
        uid=${installed[$key]}
        tag="$p $uid "
        data=${blocks[$p]}
        runtime_info "$key"
        permission[$key]=Unknown enabled[$key]=Unknown channels[$key]=Unknown net[$key]=Unknown
        if [[ $data == *'POST_NOTIFICATIONS: granted=true'* ]]; then permission[$key]=Allowed; fi
        if [[ $data == *'POST_NOTIFICATIONS: granted=false'* || $data =~ POST_NOTIFICATION:[[:space:]]*(ignore|deny) || $channel_data == *"${tag}blocked"* ]]; then permission[$key]=Blocked; fi
        if [[ $data =~ enabled=[01]([^0-9]|$) ]]; then enabled[$key]=Yes; fi
        if [[ $data =~ enabled=[234]([^0-9]|$) || $'\n'$disabled$'\n' == *$'\n'"package:$p"$'\n'* ]]; then enabled[$key]=No; fi
        if [[ $channel_data == *"${tag}seen"* ]]; then channels[$key]='No zero importance seen'; fi
        if [[ $channel_data == *"${tag}muted"* ]]; then channels[$key]=Muted; fi
        standby[$key]=$(match 'BUCKET ([0-9]+)' "$data")
        background[$key]=$(match 'RUN_IN_BACKGROUND:[ ]*([a-z]+)' "$data")
        if [[ $data =~ (MIUIOP_AUTO_START|AUTO_START|AUTOSTART):[[:space:]]*([a-z]+) ]]; then autostart[$key]=${BASH_REMATCH[2]}; else autostart[$key]=Unknown; fi
        if [[ " $blocked " == *" $uid "* ]]; then net[$key]='Restricted on metered networks'
        elif [[ " $allowed " == *" $uid "* ]]; then net[$key]='Data saver exception'
        elif [[ $saver == *disabled* && ${blocked,,} == *uids* ]]; then net[$key]='No listed metered block'
        elif [[ $saver == *enabled* && ${allowed,,} == *uids* ]]; then net[$key]='Restricted by data saver'; fi
        pidlist=$(awk -v uid="$uid" -v p="$p" '$1==uid && ($3==p || index($3,p":")==1) {print $2}' <<< "$process_data" | paste -sd,)
        pids[$key]=${pidlist:-Unknown}
        posts[$key]=$(awk -v p="$p" -v uid="$uid" '$1==p && $2==uid && $3~/^[0-9]+\.[0-9]+$/ {v=$3} END {print v?v:"Unknown"}' <<< "$post_data")
        receipts[$key]=Unknown
        if [[ $users == *'UserInfo{0:'* && $users != *'UserInfo{999:'* && ${#profiles[@]} == 1 && $user == 0 ]]; then
            receipts[$key]=$(awk -v p="$p" '$1==p && $2~/^[0-9]+\.[0-9]+$/ {v=$2} END {print v?v:"Unknown"}' <<< "$fcm_data")
        fi
        local stored=Unknown
        if [[ $user == 0 ]]; then stored=$(membership "$p"); fi
        result[$key]=Review
        if [[ ${permission[$key]} == Allowed && ${enabled[$key]} == Yes && ${runtime[$key]} == Active && ${frozen[$key]} == False && $stored == Present ]]; then result[$key]=Ready; fi
        if [[ $stored == Missing || ${runtime[$key]} == Inactive || ${frozen[$key]} == True || ${net[$key]} == Restricted* || ${standby[$key]} == 45 || ${standby[$key]} == 50 || ${channels[$key]} == Muted || $data =~ (RUN_(ANY_)?IN_BACKGROUND|AUTO_START|AUTOSTART):[[:space:]]*(deny|ignore|foreground) ]]; then result[$key]=Warning; fi
        if [[ ${permission[$key]} == Blocked || ${enabled[$key]} == No ]]; then result[$key]=Blocked; fi
        contains "$key" "${rows[@]}" || rows+=("$key")
    done
}
detail() {
    local item=$1 p=${1#*:} user=${1%%:*} idle=Unknown stored=Unknown
    if [[ $user == 0 ]]; then stored=$(membership "$p"); fi
    if ((${#doze[@]})); then idle=Unlisted; [[ -z ${doze[$p]} ]] || idle=Listed; fi
    field Package "$p"
    field Profile "$user"
    field UID "${installed[$item]}"
    field PIDs "${pids[$item]}"
    field Enabled "${enabled[$item]}"
    field Notification "${permission[$item]}"
    field Channels "${channels[$item]}"
    field Background "${background[$item]}"
    field 'Background data' "${net[$item]}"
    field Standby "${standby[$item]}"
    field Autostart "${autostart[$item]}"
    field 'Doze exemption' "$idle"
    field Whitelist "$stored"
    field Runtime "${runtime[$item]}"
    field Frozen "${frozen[$item]}"
    field 'Frozen seconds' "${seconds[$item]}"
    field 'Freeze events' "${events[$item]}"
    field 'FCM receipt hint' "${receipts[$item]}"
    field 'Post attempt' "${posts[$item]}"
    field Status "${result[$item]}"
    if [[ $user != 0 ]]; then say 'Clone settings are read-only.' 33; fi
    if [[ ${permission[$item]} == Blocked || ${channels[$item]} == Muted ]]; then say 'Review notification permissions and channels on your phone.'; fi
    if [[ $stored == Missing ]]; then say 'Option 3 can add this app to the Xiaomi whitelist.'; fi
    say 'Delivery unverified. Log times use Unix seconds.' 33
}
summary() {
    local item p user label stored account value idx=0 room=$((width-54))
    local -A counts=([Ready]=0 [Warning]=0 [Blocked]=0 [Review]=0)
    title 'Application notification status'
    if ((room>=12)); then printf '%3s %-*s Profile Notification Whitelist Runtime  Status\n' 'No.' "$room" Application; fi
    for item in "${rows[@]}"; do
        ((++idx))
        p=${item#*:} user=${item%%:*}
        label=${names[$p]:-$p}
        account=$(profile "$user")
        stored=Unknown
        if [[ $user == 0 ]]; then stored=$(membership "$p"); fi
        value=${result[$item]}
        ((++counts[$value]))
        if ((room<12 || ${#label}>room)); then
            say "$idx. $label ($account)" 36
            field Notification "${permission[$item]}"
            field Whitelist "$stored"
            field Runtime "${runtime[$item]}"
            field Status "$value"
        else
            paint "$(printf '%3d' "$idx")" 96
            printf ' %-*s %-7s ' "$room" "$label" "$account"
            paint "$(printf '%-12s' "${permission[$item]}")" "$(tone "${permission[$item]}")"
            printf ' '
            paint "$(printf '%-9s' "$stored")" "$(tone "$stored")"
            printf ' '
            paint "$(printf '%-8s' "${runtime[$item]}")" "$(tone "${runtime[$item]}")"
            printf ' '
            say "$value" "$(tone "$value")"
        fi
    done
    say "$idx app entries   Ready: ${counts[Ready]}  Warning: ${counts[Warning]}  Blocked: ${counts[Blocked]}  Review: ${counts[Review]}"
    say 'Main = user 0. Clone = Dual Apps (999). Notification = permission to post alerts.'
    say 'Whitelist = saved Xiaomi entry. Runtime = current protection from freezing.'
    say 'Ready = core checks passed. Warning = possible restriction.'
    say 'Blocked = app or notifications disabled. Review = incomplete evidence.'
    say 'Unknown means unverified. Actual delivery requires a real message test.' 33
}
real_test() {
    local item=$1 user=${1%%:*} p=${1#*:} old_boot=$boot old_serial=$serial old_uid=${installed[$1]}
    read_state
    collect_apps "$user" "$p"
    local before=${seconds[$item]} start_time start_receipt=${receipts[$item]} start_post=${posts[$item]}
    start_time=$(optional 'date +%s')
    say 'Baseline recorded. Disconnect USB, lock the phone, receive a real message and reconnect.'
    while :; do
        ask 'Enter to compare, q to cancel'
        [[ $answer != q ]] || return 0
        if connect && [[ $serial == "$old_serial" ]]; then break; fi
        say 'Reconnect the original phone.' 33
    done
    scan_profiles
    [[ -n $boot && $boot == "$old_boot" && ${installed[$item]} == "$old_uid" ]] || fail 'Boot or UID changed. Comparison cancelled.'
    read_state
    collect_apps "$user" "$p"
    field 'Phone time' "$start_time -> $(optional 'date +%s')"
    field 'Frozen seconds' "$before -> ${seconds[$item]}"
    if [[ $before != Unknown && ${seconds[$item]} != Unknown ]]; then
        awk -v start="$before" -v end="${seconds[$item]}" 'BEGIN {if (end>=start) print "Additional frozen seconds", end-start; else print "Counter reset. Inconclusive."}'
    fi
    field 'FCM receipt hint' "$start_receipt -> ${receipts[$item]}"
    field 'Post attempt' "$start_post -> ${posts[$item]}"
    ask 'Did you see the test notification while locked? [y/n/unknown]'
    case ${answer,,} in y) say 'Visible delivery reported by you for this test only.' ;; n) say 'You reported no visible notification.' ;; *) say 'Visible delivery unverified.' ;; esac
    if ((tty)); then read -r -p "Press enter to back to menu " || :; fi
}
apps() {
    local user p item idx choice example=0
    local -a selected=() matches=()
    read_state
    scan_profiles
    for user in "${profiles[@]}"; do
        selected=()
        for p in "${catalog[@]}"; do [[ -z ${installed[$user:$p]} ]] || selected+=("$p"); done
        for item in "${!installed[@]}"; do
            p=${item#*:}
            if [[ $item == "$user:"* && ${p,,} == *jobplify* && -z ${names[$p]} ]]; then names[$p]="Jobplify candidate $p"; fi
            if [[ $item == "$user:"* && ${p,,} == *jobplify* ]] && ! contains "$p" "${selected[@]}"; then selected+=("$p"); fi
        done
        collect_apps "$user" "${selected[@]}"
    done
    while :; do
        clear_screen
        summary
        if ((advanced)); then for item in "${rows[@]}"; do detail "$item"; done; fi
        ((interactive)) || return 0
        if ((${#rows[@]})); then
            for idx in "${!rows[@]}"; do [[ ${rows[idx]} != 0:org.telegram.messenger ]] || example=$idx; done
            item=${rows[example]}
            say "Enter a row number (1-${#rows[@]}) to view details, or type an app name." 36
            say "Example: type $((example+1)) and press Enter for ${names[${item#*:}]} ($(profile "${item%%:*}"))."
        fi
        say '[+] Check another installed app    [Enter] Main menu'
        while :; do
            ask 'Your choice'
            choice=$answer
            if [[ -z $choice || $choice == 0 ]]; then return 0; fi
            if [[ $choice == + ]]; then
                clear_screen
                user=0
                if ((${#profiles[@]}>1)); then
                    ask 'Profile number (0 main, 999 clone) [0]'
                    user=${answer:-0}
                    contains "$user" "${profiles[@]}" || break
                fi
                choose "$user"
                collect_apps "$user" "${chosen[@]}"
                break
            fi
            if [[ $choice =~ ^[0-9]{1,6}$ ]] && ((10#$choice>0 && 10#$choice<=${#rows[@]})); then
                item=${rows[10#$choice-1]}
            else
                matches=()
                for idx in "${!rows[@]}"; do
                    p=${rows[idx]#*:}
                    if [[ ${choice,,} == "${names[$p],,}" || ${choice,,} == "${p,,}" ]]; then matches+=("$idx"); fi
                done
                if ((${#matches[@]}>1)); then
                    say 'Choose a profile by row number:' 36
                    for idx in "${matches[@]}"; do
                        item=${rows[idx]}
                        say "[$((idx+1))] ${names[${item#*:}]} ($(profile "${item%%:*}"))"
                    done
                    continue
                fi
                if ((!${#matches[@]})); then say "Choose a row from 1 to ${#rows[@]}, type +, or press Enter to return." 33; continue; fi
                item=${rows[${matches[0]}]}
            fi
            clear_screen
            p=${item#*:}
            title "${names[$p]:-$p} - $(profile "${item%%:*}")"
            detail "$item"
            if confirm 'Run a real-message test? Press Enter to return to the app list.'; then real_test "$item"; return 0; fi
            break
        done
    done
}
