#!/usr/bin/env bash
# Pending pacman + AUR updates, for the waybar counter and one swaync entry.
#
#   updates.sh check     look for updates (network), refresh cache, bar and notification
#   updates.sh bar       print waybar JSON from the cache (no network); starts a
#                        background check if pacman has run since the last one
#   updates.sh upgrade   open kitty running `yay -Syu`, then re-check
#
# `check` runs from sys-updates.timer (systemd user). Nothing here needs root:
# checkupdates syncs into its own private database copy.
set -u

STALE_DAYS=7        # nag once the last full upgrade is this old ...
MANY=50             # ... or this many packages are waiting
RENOTIFY_HOURS=24   # the swaync entry pops up again at most this often
TOOLTIP_LINES=25

CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/sys-updates"
UNIT=sys-updates-notify
SELF=$(readlink -f "$0")
ICON=$(printf '\U000F0BAF')   # nf-md-pac_man
mkdir -p "$CACHE"

count() { [ -s "$CACHE/$1.list" ] && grep -c . "$CACHE/$1.list" || echo 0; }

# Calendar days since the last full upgrade that actually installed something:
# a "starting full system upgrade" followed by a completed transaction before
# the next pacman command (so an upgrade aborted at the prompt does not count).
# Sets DAYS (computed once per run; the log is read only the first time).
DAYS=
days_since_upgrade() {
    if [ -z "$DAYS" ]; then
        local last
        last=$(awk '
            { ts = substr($1, 2, length($1) - 2) }
            /\[PACMAN\] Running /              { pending = "" }
            /starting full system upgrade/     { pending = ts }
            /\[ALPM\] transaction completed/ && pending != "" { last = pending; pending = "" }
            END { print last }' /var/log/pacman.log 2>/dev/null)
        if [ -z "$last" ]; then
            DAYS=0
        else   # midnight to midnight, rounded so a DST day (23 h / 25 h) still counts as 1
            DAYS=$(( ($(date -d "$(date +%F)" +%s) - $(date -d "$(date -d "$last" +%F)" +%s) + 43200) / 86400 ))
        fi
    fi
}

summary() {  # "12 official, 3 AUR · last upgraded 9 days ago"
    days_since_upgrade
    local d=$DAYS when="$DAYS days ago"
    [ "$d" -eq 0 ] && when="today"
    [ "$d" -eq 1 ] && when="yesterday"
    echo "$(count repo) official, $(count aur) AUR · last upgraded $when"
}

is_stale() {
    days_since_upgrade
    [ "$DAYS" -ge "$STALE_DAYS" ] || [ $(( $(count repo) + $(count aur) )) -ge "$MANY" ]
}

# Timer and notification jobs start outside the Hyprland session: find its sockets.
gui_env() {
    export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    if [ -z "${WAYLAND_DISPLAY:-}" ]; then
        local sock
        sock=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -type s -name 'wayland-*' ! -name '*.lock' 2>/dev/null | head -n1)
        [ -n "$sock" ] && export WAYLAND_DISPLAY="${sock##*/}"
    fi
    if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [ -d "$XDG_RUNTIME_DIR/hypr" ]; then
        HYPRLAND_INSTANCE_SIGNATURE=$(ls -t "$XDG_RUNTIME_DIR/hypr" | head -n1)
        export HYPRLAND_INSTANCE_SIGNATURE
    fi
}

close_notification() {
    systemctl --user stop "$UNIT.service" 2>/dev/null
    if [ -s "$CACHE/notify.id" ] && pgrep -x swaync >/dev/null; then
        gdbus call --session --dest org.freedesktop.Notifications \
            --object-path /org/freedesktop/Notifications \
            --method org.freedesktop.Notifications.CloseNotification \
            "$(cat "$CACHE/notify.id")" >/dev/null 2>&1
    fi
    rm -f "$CACHE/notify.id" "$CACHE/notified"
}

# One entry in swaync, replaced in place. $1 = force: skip the once-a-day limit.
notify_maybe() {
    local total=$(( $(count repo) + $(count aur) ))
    exec 8>"$CACHE/notify.lock"; flock -n 8 || return 0
    if [ "$total" -eq 0 ]; then
        [ -e "$CACHE/notified" ] && close_notification
        return 0
    fi
    is_stale || return 0
    pgrep -x Hyprland >/dev/null || return 0      # nobody logged in to see it
    local now last
    now=$(date +%s); last=$(cat "$CACHE/notified" 2>/dev/null || echo 0)
    [ "${1:-}" = force ] || [ $(( now - last )) -ge $(( RENOTIFY_HOURS * 3600 )) ] || return 0
    echo "$now" > "$CACHE/notified"
    systemctl --user stop "$UNIT.service" 2>/dev/null
    gui_env
    systemd-run --user --quiet --collect --unit="$UNIT" \
        -E WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-}" \
        -E HYPRLAND_INSTANCE_SIGNATURE="${HYPRLAND_INSTANCE_SIGNATURE:-}" \
        "$SELF" notify-wait
}

# Runs as its own transient unit: stays alive until the entry is clicked or dismissed.
notify_wait() {
    local total=$(( $(count repo) + $(count aur) ))
    notify-send -p -r "$(cat "$CACHE/notify.id" 2>/dev/null || echo 0)" \
        -a "System Updates" -u normal \
        -A "update=Update now" \
        "$total updates available" "$(summary)" |
    while read -r line; do
        case "$line" in
            update) systemd-run --user --quiet --collect \
                        -E WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-}" \
                        -E HYPRLAND_INSTANCE_SIGNATURE="${HYPRLAND_INSTANCE_SIGNATURE:-}" \
                        "$SELF" upgrade ;;
            [0-9]*) echo "$line" > "$CACHE/notify.id" ;;
        esac
    done
}

check() {
    exec 9>"$CACHE/check.lock"; flock -n 9 || return 0
    local repo rc
    repo=$(checkupdates 2>/dev/null); rc=$?      # 0 = updates, 2 = none, 1 = failed (offline)
    if [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]; then
        printf '%s' "${repo:+$repo$'\n'}" > "$CACHE/repo.list"
        # yay -Qua exits 1 both for "no AUR updates" and for "AUR unreachable";
        # only the latter prints "request failed": then keep the previous list.
        local aur err
        err=$(mktemp)
        aur=$(yay -Qua 2>"$err")
        if [ -n "$aur" ] || ! grep -qi 'request failed' "$err"; then
            printf '%s' "${aur:+$aur$'\n'}" > "$CACHE/aur.list"
        fi
        rm -f "$err"
        date +%s > "$CACHE/checked"
    fi
    flock -u 9
    pkill -RTMIN+8 -x waybar 2>/dev/null
    notify_maybe "${1:-}"
}

# pacman ran since the last check (e.g. `yay -Syu` typed in a terminal): re-check
# in the background so the count catches up on the next bar refresh. checkupdates
# logs to /dev/null, so a check never touches pacman.log and cannot retrigger this.
refresh_after_pacman() {
    local log=/var/log/pacman.log checked
    [ -e /var/lib/pacman/db.lck ] && return 0       # pacman still running: wait for it
    checked=$(cat "$CACHE/checked" 2>/dev/null || echo 0)
    [ "$(stat -c %Y "$log" 2>/dev/null || echo 0)" -gt "$checked" ] || return 0
    setsid -f "$SELF" check >/dev/null 2>&1 </dev/null
}

bar() {
    refresh_after_pacman
    local total=$(( $(count repo) + $(count aur) ))
    if [ "$total" -eq 0 ]; then
        echo '{"text":"","tooltip":"","class":"none"}'      # empty text hides the module
    else
        local class=pending tip more
        is_stale && class=stale
        tip=$(cat "$CACHE/repo.list" "$CACHE/aur.list" 2>/dev/null | head -n "$TOOLTIP_LINES")
        more=$(( total - TOOLTIP_LINES ))
        [ "$more" -gt 0 ] && tip+=$'\n'"… and $more more"
        tip="$(summary)"$'\n\n'"$tip"$'\n\n'"click: update · right-click: re-check"
        tip=${tip//&/\&amp;}; tip=${tip//</\&lt;}; tip=${tip//>/\&gt;}
        jq -cn --arg text "$ICON $total" --arg tooltip "$tip" --arg class "$class" \
            '{text:$text, tooltip:$tooltip, class:$class}'
    fi
    notify_maybe >/dev/null 2>&1
}

upgrade() {
    gui_env
    # One upgrade window at a time: a second click focuses the open one instead
    # of starting another yay -Syu that would fail on pacman's database lock.
    exec 7>"$CACHE/upgrade.lock"
    if ! flock -n 7; then
        hyprctl dispatch focuswindow class:sys-updates >/dev/null 2>&1
        return 0
    fi
    kitty --class sys-updates --title "System update" \
        bash -c 'yay -Syu; echo; read -n1 -rsp "Finished. Press any key to close."'
    check
}

case "${1:-bar}" in
    check)       check "${2:-}" ;;
    bar)         bar ;;
    upgrade)     upgrade ;;
    notify)      notify_maybe force ;;   # show the swaync entry now, from the cache
    notify-wait) notify_wait ;;
    *) echo "usage: $0 {check [force]|bar|upgrade}" >&2; exit 2 ;;
esac
