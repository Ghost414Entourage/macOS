#!/bin/bash
# macOS process selector. Run as your regular user.
set -o pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
list="$HOME/.process-kill-list"
stop="$list.stop"
lock="$list.running"
fail() { echo "$*" >&2; exit 1; }

case "${1:-}" in
  --stop) touch "$stop" || exit 1; echo "Stop requested. Saved entries remain."; exit 0 ;;
  --list) if [[ -f "$list" ]]; then cat "$list"; else echo "No saved entries."; fi; exit 0 ;;
  --watch|'') ;;
  *) fail "Usage: $0 [--list | --stop]" ;;
esac
[[ $(uname -s) == Darwin ]] || fail "This script requires macOS."
(( EUID != 0 )) || fail "Run without sudo."
if [[ $1 == --watch ]]; then
    mkdir "$lock" 2>/dev/null || exit 1
    trap 'rmdir "$lock" 2>/dev/null' EXIT
    trap 'exit' INT TERM
    while [[ ! -f "$stop" ]]; do
        # Compare complete ps names literally. Never use a path as a regex.
        ps -axww -o uid=,pid=,comm= |
        awk -v user="$EUID" '
            FILENAME != "-" { if (length) targets[$0]=1; next }
            $1 == user && $2 > 1 {
                pid=$2
                sub(/^[[:space:]]*[0-9]+[[:space:]]+[0-9]+[[:space:]]+/, "")
                if ($0 in targets) print pid
            }' "$list" - |
        while read -r pid; do
            [[ -f "$stop" ]] && break
            [[ $pid == "$$" ]] || kill -9 "$pid"
        done
        sleep 1
    done
    exit 0
fi

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' INT TERM
echo "Collecting processes and thread counts..."
ps -axww -o pid=,comm= > "$tmp/ps" || fail "Cannot read processes."
while read -r pid cmd; do
    if count=$(ps -M -p "$pid" 2>/dev/null | awk 'END {print NR-1}'); then
        (( count >= 0 )) || count=-1
    else
        count=-1
    fi
    printf '%s\t%s\t%s\n' "$count" "$pid" "$cmd"
done < "$tmp/ps" | sort -rn > "$tmp/rows" || exit 1

awk -F '\t' '
    BEGIN {printf "%-7s %-9s %-8s %s\n","NO.","THREADS","PID","PROCESS"}
    {printf "%-7d %-9s %-8s %s\n",NR,($1<0?"?":$1),$2,$3}
    END {print "Total processes:",NR}' "$tmp/rows"
printf 'Select numbers (e.g. 2,5 8-11) or press Return to cancel: '
IFS= read -r choices || exit 0
[[ -n $choices ]] || exit 0
awk -v input="$choices" '
    {sub(/^[^\t]*\t[^\t]*\t/,""); names[NR]=$0}
    END {
        n=split(input,a,/[[:space:],]+/)
        for(i=1;i<=n;i++){
            if(!length(a[i])) continue
            if(a[i] !~ /^[0-9]+(-[0-9]+)?$/) exit 1
            k=split(a[i],b,"-"); lo=b[1]+0; hi=b[k]+0
            if(lo<1 || hi>NR || hi<lo) exit 1
            for(j=lo;j<=hi;j++) chosen[j]=1
        }
        for(j=1;j<=NR;j++) if(chosen[j] && length(names[j])) print names[j]
    }' "$tmp/rows" > "$tmp/new" || fail "Invalid selection. Nothing changed."
[[ -s "$tmp/new" ]] || exit 0
echo "New selections:"
sort -u "$tmp/new"
if [[ -s "$list" ]]; then
    echo "Previously saved entries will also be active:"
    cat "$list" || exit 1
fi
echo "All matching processes owned by you will be repeatedly force-quit."
echo "Unsaved work may be lost. Selecting your shell can close Terminal sessions."
printf 'Type YES to activate the list: '
IFS= read -r answer || exit 0
[[ $answer == YES ]] || { echo "Cancelled."; exit 0; }
touch "$list" || exit 1
awk 'length && !seen[$0]++' "$list" "$tmp/new" > "$tmp/all" || exit 1
mv "$tmp/all" "$list" || exit 1
if [[ -d "$lock" ]]; then
    [[ ! -f "$stop" ]] || fail "List saved. Watcher is stopping or lock is stale."
    echo "List saved. Watcher lock already exists. No second watcher started."
else
    rm -f "$stop" || exit 1
    nohup /bin/bash "$0" --watch </dev/null >/dev/null 2>&1 &
    watcher=$!
    sleep 1
    kill -0 "$watcher" 2>/dev/null || fail "Watcher exited. Check the saved list."
    echo "Watcher running (PID $watcher)."
fi
echo "To stop, run: $0 --stop"
