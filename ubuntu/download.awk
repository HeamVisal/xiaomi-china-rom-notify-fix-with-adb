# curl's default meter provides percent received, bytes received and current speed.
function bar(percent,    i, filled, line) {
    filled = int(percent / 4)
    for (i = 0; i < 25; i++) line = line (i < filled ? "#" : "-")
    return "[" line "]"
}
$1 ~ /^[0-9]+$/ && NF >= 12 {
    if ($2 == "0") printf "\rDownloaded %s  %sB/s", $4, $12
    else printf "\r%s %3d%%  %sB/s", bar($3), $3, $12
    fflush()
    next
}
/^curl:/ { print "\n" $0 }
END { print "" }
