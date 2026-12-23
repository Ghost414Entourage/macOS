#!/bin/bash

set -euo pipefail

URL="https://team-cymru.org/Services/Bogons/fullbogons-ipv4.txt"
OUTPUT="fullbogons.pf"

TMP=$(mktemp "${OUTPUT}.XXXXXX")
trap 'rm -f "$TMP"' EXIT

curl -fsSL "$URL" | awk '
/^[[:space:]]*#/ || NF == 0 { next }

$1 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/[0-9]+$/ {
    print "block drop in quick from " $1 " to any"
    print "block drop out quick from any to " $1
}
' > "$TMP"

if [[ ! -s "$TMP" ]]; then
    echo "Error: No rules generated." >&2
    exit 1
fi

mv "$TMP" "$OUTPUT"

echo "Generated $(wc -l < "$OUTPUT" | tr -d " ") rules in $OUTPUT"
