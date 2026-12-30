#!/bin/bash

set -u
umask 077

# Locate the script's own directory
DIR="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" || exit 1
SELF="$DIR/$(basename -- "${BASH_SOURCE[0]}")"

# All files are stored alongside this script
LIST="$DIR/process-list.txt"
LOGFILE="$DIR/process-killer.log"
PIDFILE="$DIR/.process-killer.pid"

# Interval between scans, in seconds
INTERVAL=1

create_list() {
    if [[ ! -e "$LIST" ]]; then
        (
            set -o noclobber
            printf '%s\n' \
                '# One full executable path per line.' \
                '# Remove the leading # to enable an entry.' \
                '# /System/Library/PrivateFrameworks/CloudKitDaemon.framework/Support/cloudd' \
                > "$LIST"
        ) || return 1
    fi
}

running_pid() {
    local pid cmd

    [[ -f "$PIDFILE" ]] || return 1
    IFS= read -r pid < "$PIDFILE" || return 1
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1

    cmd="$(/bin/ps -ww -p "$pid" -o command= 2>/dev/null)" || return 1

    [[ "$cmd" == "/bin/bash $SELF --worker" ]] || return 1

    printf '%s\n' "$pid"
}

cleanup() {
    local owner=''

    if [[ -f "$PIDFILE" ]]; then
        IFS= read -r owner < "$PIDFILE" || true
        [[ "$owner" != "$$" ]] || /bin/rm -f -- "$PIDFILE"
    fi
}

worker() {
    local path pattern

    (
        set -o noclobber
        printf '%s\n' "$$" > "$PIDFILE"
    ) || exit 1

    trap cleanup EXIT
    trap 'exit 0' TERM INT
    trap '' HUP

    printf '[%s] Process killer started.\n' \
        "$(date '+%Y-%m-%d %H:%M:%S')"

    while true; do

        if [[ -f "$LIST" && -r "$LIST" ]]; then

            while IFS= read -r path || [[ -n "$path" ]]; do

                # Remove Windows-style carriage returns
                path="${path%$'\r'}"

                # Ignore blank lines, comments and non-absolute paths
                [[ "$path" == /* && "$path" != / ]] || continue

                # Escape regex special characters
                pattern="$(printf '%s' "$path" | /usr/bin/sed 's/[][\\.^$*+?(){}|]/\\&/g')"

                # Display the full executable path
                printf '[%s] Killing %s ... ' \
                    "$(date '+%Y-%m-%d %H:%M:%S')" "$path"

                # Force kill matching processes
                if /usr/bin/pkill -9 -f "^${pattern}([[:space:]]|$)" 2>/dev/null; then
                    printf 'SIGKILL SENT\n'
                else
                    printf 'NOT FOUND OR SIGNAL FAILED\n'
                fi

            done < "$LIST"

        fi

        /bin/sleep "$INTERVAL"

    done
}

case "${1:-start}" in

    start)
        create_list || exit 1

        if pid="$(running_pid)"; then
            printf 'Already running (PID %s).\n' "$pid"
            exit 0
        fi

        /bin/rm -f -- "$PIDFILE"

        /usr/bin/nohup /bin/bash "$SELF" --worker \
            </dev/null >>"$LOGFILE" 2>&1 &

        /bin/sleep 0.3

        if pid="$(running_pid)"; then
            printf 'Running in background (PID %s).\n' "$pid"
            printf 'Process list: %s\n' "$LIST"
            printf 'Log file: %s\n' "$LOGFILE"
            printf 'Use the watch command to view live output.\n'
        else
            printf 'Could not start worker.\n' >&2
            exit 1
        fi
        ;;

    stop)
        if pid="$(running_pid)"; then

            kill -TERM "$pid" || exit 1

            for ((i=0; i<30; i++)); do

                if ! running_pid >/dev/null; then
                    printf 'Stopped.\n'
                    exit 0
                fi

                /bin/sleep 0.1

            done

            printf 'Stop signal sent; worker has not exited yet.\n'

        else
            /bin/rm -f -- "$PIDFILE"
            printf 'Not running.\n'
        fi
        ;;

    status)
        if pid="$(running_pid)"; then
            printf 'Running (PID %s).\n' "$pid"
            printf 'Process list: %s\n' "$LIST"
            printf 'Log file: %s\n' "$LOGFILE"
        else
            printf 'Not running.\n'
        fi
        ;;

    edit)
        create_list || exit 1
        /usr/bin/nano "$LIST"
        ;;

    watch)
        if [[ -f "$LOGFILE" ]]; then
            /usr/bin/tail -n 20 -f "$LOGFILE"
        else
            printf 'No log file yet. Start the script first.\n'
        fi
        ;;

    --worker)
        worker
        ;;

    *)
        printf 'Usage: %s [start|stop|status|edit|watch]\n' "$SELF"
        exit 2
        ;;

esac
