# Keep the official ZIP next to the launcher for future offline setup.
archive=platform-tools-latest-linux.zip
find_adb() {
    if [[ -x $PWD/platform-tools/adb ]]; then
        adb_path=$PWD/platform-tools/adb
    else
        adb_path=$(type -P adb) || return 1
    fi
}

setup_adb() (
    set -e
    command -v unzip >/dev/null || fail 'Install unzip or extract the archive with Ubuntu Archive Manager.'
    local stage
    stage=$(mktemp -d "$PWD/.adb-setup.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    if [[ ! -f $archive ]]; then
        command -v curl >/dev/null || fail "Place $archive beside the launcher and try again."
        say 'Downloading Android Platform Tools from Google...'
        curl -fLSs --proto '=https' --max-time 120 -o "$stage/download.zip" \
            "https://dl.google.com/android/repository/$archive" || fail "Download failed. Place $archive here and try again."
        mv -n -- "$stage/download.zip" "$archive"
    fi
    unzip -p "$archive" platform-tools/adb > "$stage/adb" || fail 'Invalid Linux ZIP. Check the downloaded file.'
    [[ -s $stage/adb ]] || fail 'ADB is missing from this ZIP.'
    chmod 700 "$stage/adb"
    mkdir -p platform-tools
    mv -n -- "$stage/adb" platform-tools/adb
    [[ ! -e $stage/adb ]] || fail 'platform-tools/adb already exists. Check its file permissions.'
    say 'ADB extracted. Scanning for your phone...' 32
)

adb_startup() {
    while ! find_adb; do
        ((interactive)) || fail 'ADB missing. Start the app without arguments and select option 1.'
        clear_screen
        title 'Xiaomi Notification Manager'
        say 'ADB is required to connect to your phone.' 33
        if [[ -f $archive ]]; then
            say "[1] Extract $archive and scan"
        else
            say '[1] Download Android Platform Tools from Google, extract ADB and scan'
            say "For offline setup, put $archive beside this launcher."
        fi
        say '[2] Rescan (Enter)'
        say '[0] Exit'
        ask Select
        case $answer in
            q|Q|0) exit 0 ;;
            1)
                set +e
                setup_adb
                local result=$?
                set -e
                if ((result)); then read -r -p 'Press Enter to try again ' || exit 1; fi ;;
        esac
    done
}
