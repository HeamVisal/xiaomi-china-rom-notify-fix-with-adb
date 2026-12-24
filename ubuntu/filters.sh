GCM=$(cat <<'END'
dumpsys activity service com.google.android.gms/.gcm.GcmService | sed -nE '
s/^[[:space:]]*([mM]?[Cc]onnected|[Cc]onnection( [Ss]tate)?|[Ss]tate|isConnected)[[:space:]]*[:=][[:space:]]*([Cc][Oo][Nn][Nn][Ee][Cc][Tt][Ee][Dd]|[Dd][Ii][Ss][Cc][Oo][Nn][Nn][Ee][Cc][Tt][Ee][Dd]|true|false)([^[:alnum:]_].*)?$/Connected: \3/p
s/^.*([0-9]{2}:[0-9]{2}:[0-9]{2}).*[^a-zA-Z]([Dd]isconnected|[Cc]onnected|[Rr]econnect(ed|ing)?)([^a-zA-Z].*)?$/\1 \2/p
'
END
)
CHANNELS=$(cat <<'END'
dumpsys notification | sed -nE '
/PackagePreferences:|AppSettings:/ {
  h
  s/^.*(PackagePreferences:|AppSettings:) *([A-Za-z0-9_.]+) +\(([0-9]+)\).*$/\2 \3 seen/p
  g
  s/^.*(PackagePreferences:|AppSettings:) *([A-Za-z0-9_.]+) +\(([0-9]+)\).*importance=(NONE|0)([, ].*)?$/\2 \3 blocked/p
  b
}
/^ *(Ranking Config|Zen Mode|Notification listeners|Notification List):/h
/^ *NotificationChannel\{/ {
  /mDeleted=true/b
  /mImportance=0[,}]/ {
    g
    s/^.*(PackagePreferences:|AppSettings:) *([A-Za-z0-9_.]+) +\(([0-9]+)\).*$/\2 \3 muted/p
  }
}
'
END
)
POSTS=$(cat <<'END'
logcat -b events -d -t 2000 -v epoch notification_enqueue:I '*:S' | sed -nE '
s/^ *([0-9]+\.[0-9]+).*notification_enqueue: *\[([0-9]+),[0-9]+,([a-zA-Z0-9_.]+),.*$/\3 \2 \1/p'
END
)
RECEIPTS=$(cat <<'END'
logcat -d -t 2000 -v epoch GCM-DMM:I GCM:I '*:S' | sed -nE '
s/^ *([0-9]+\.[0-9]+).* [Rr]eceived (message )?for ([a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+)( .*)?$/\3 \1/p'
END
)


