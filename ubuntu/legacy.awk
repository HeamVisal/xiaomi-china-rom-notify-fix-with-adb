# Recreate the canonical JSON used for the original checksum.
# Legacy records contain only objects, arrays of package IDs and simple scalars.
function invalid() { exit 1 }
function object(    names, values, count, name, item, i, j, text) {
    if (tokens[pos++] != "{") invalid()
    while (tokens[pos] != "}") {
        name = tokens[pos++]
        if (name !~ /^"[a-z_]+"$/ || name in values || tokens[pos++] != ":") invalid()
        item = value()
        values[name] = item
        for (i = ++count; i > 1 && names[i-1] > name; i--) names[i] = names[i-1]
        names[i] = name
        if (tokens[pos] == "}") break
        if (tokens[pos++] != ",") invalid()
    }
    pos++
    text = "{"
    for (j = 1; j <= count; j++) text = text (j > 1 ? ", " : "") names[j] ": " values[names[j]]
    return text "}"
}
function value(    text, token) {
    if (tokens[pos] == "{") return object()
    if (tokens[pos] == "[") {
        pos++
        text = "["
        while (tokens[pos] != "]") {
            if (tokens[pos] !~ /^"[A-Za-z0-9_.]+"$/) invalid()
            text = text tokens[pos++]
            if (tokens[pos] == "]") break
            if (tokens[pos++] != ",") invalid()
            text = text ", "
        }
        pos++
        return text "]"
    }
    token = tokens[pos++]
    if (token !~ /^("[A-Za-z0-9_. ,:-]*"|true|false|null|0)$/) invalid()
    return token
}
{
    while (length($0)) {
        sub(/^[[:space:]]+/, "")
        if (!length($0)) break
        if (!match($0, /^("[^"\\]*"|[{}\[\],:]|true|false|null|0)/)) invalid()
        tokens[++n] = substr($0, 1, RLENGTH)
        $0 = substr($0, RLENGTH+1)
    }
}
END {
    pos = 1
    data = object()
    if (pos != n+1) invalid()
    print data
}
