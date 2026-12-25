# Keep the official ZIP next to the launcher for future offline setup.
archive=platform-tools_r37.0.3-linux.zip
expected=214548146cadb2ca3508143d8a1d4be4c59de5bb837253e3ede89ed74cf450d1
legacy=platform-tools-latest-linux.zip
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
    local stage source=$archive checksum
    if [[ ! -f $source && -f $legacy ]]; then source=$legacy; fi
    stage=$(mktemp -d "$PWD/.adb-setup.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    if [[ ! -f $source ]]; then
        command -v curl >/dev/null || fail "Place $archive beside the launcher and try again."
        say "Downloading Android Platform Tools 37.0.3 from Google..."
        source="$stage/download.zip"
        curl -fL --proto "=https" --max-time 120 -o "$source" \
            "https://dl.google.com/android/repository/$archive" 2>&1 | stdbuf -o0 tr "\r" "\n" | stdbuf -i0 awk -f ubuntu/download.awk || fail "Download failed. Place $archive here and try again."
    fi
    checksum=$(sha256sum -- "$source")
    [[ ${checksum%% *} == "$expected" ]] || fail "ZIP checksum mismatch. Use the official $archive."
    if [[ $source == "$stage/download.zip" ]]; then
        mv --update=none -- "$source" "$archive"
        [[ ! -e $source ]] || fail "ZIP already exists. Please rescan."
        source=$archive
    fi
    unzip -p "$source" platform-tools/adb > "$stage/adb" || fail "Invalid Linux ZIP. Check the downloaded file."
    [[ -s $stage/adb ]] || fail 'ADB is missing from this ZIP.'
    chmod 700 "$stage/adb"
    mkdir -p platform-tools
    mv --update=none -- "$stage/adb" platform-tools/adb
    [[ ! -e $stage/adb ]] || fail 'platform-tools/adb already exists. Check its file permissions.'
    say 'ADB extracted. Scanning for your phone...' 32
)

adb_startup() {
    while ! find_adb; do
        ((interactive)) || fail 'ADB missing. Start the app without arguments and select option 1.'
        clear_screen
        title 'Xiaomi Notification Manager'
        say 'ADB is required to connect to your phone.' 33
        if [[ -f $archive || -f $legacy ]]; then
            say "[1] Extract Platform Tools 37.0.3 and scan"
        else
            say '[1] Download Platform Tools 37.0.3, extract ADB and scan'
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
