#!/usr/bin/env bash
# Workspace selector for waybar (replaces the built-in hyprland/workspaces
# module, whose click handler still sends pre-Lua dispatch commands).
#
# Each bar shows one custom/ws-N module per split-monitor-workspaces slot.
# State comes from a snapshot written by `workspaces.sh listen` (started from
# hyprland.lua), which also signals waybar (SIGRTMIN+8) whenever it changes.
#
#   workspaces.sh listen       watch Hyprland events, refresh snapshot, signal waybar
#   workspaces.sh slot N       JSON for slot N on this bar's monitor ($WAYBAR_OUTPUT_NAME)
#   workspaces.sh go N         switch to slot N on the monitor under the cursor
#   workspaces.sh scroll +1|-1 previous/next slot on the monitor under the cursor

SNAP="${XDG_RUNTIME_DIR:-/tmp}/waybar-workspaces.json"
SIGNAL=8

snapshot() {
    local tmp="$SNAP.$$"
    jq -n --argjson m "$(hyprctl -j monitors)" \
          --argjson w "$(hyprctl -j workspaces)" \
          --argjson c "$(hyprctl -j clients)" '
        {
          monitors: [$m[] | {name, focused, active: .activeWorkspace.id,
                             x, y, width, height, scale, transform}],
          # per monitor: its normal workspaces in id order (slot 1 = lowest id)
          slots: ($w | map(select(.id > 0)) | group_by(.monitor)
                     | map({key: .[0].monitor, value: (sort_by(.id) | map({id, windows}))})
                     | from_entries),
          apps: ($c | map(select(.workspace.id > 0 and .mapped))
                    | group_by(.workspace.id)
                    | map({key: (.[0].workspace.id | tostring), value: map(.class)})
                    | from_entries)
        }' > "$tmp" && mv "$tmp" "$SNAP"
}

# Monitor under the cursor (falls back to the focused one)
cursor_monitor() {
    hyprctl -j monitors | jq -r --argjson cur "$(hyprctl -j cursorpos)" '
        def lw: (if (.transform % 2) == 1 then .height else .width  end) / .scale;
        def lh: (if (.transform % 2) == 1 then .width  else .height end) / .scale;
        ((map(select($cur.x >= .x and $cur.x < .x + lw and $cur.y >= .y and $cur.y < .y + lh)) | first)
          // (map(select(.focused)) | first)).name'
}

focus_id() {
    [[ "$1" =~ ^[0-9]+$ ]] && hyprctl dispatch "hl.dsp.focus({ workspace = $1 })" >/dev/null
}

case "$1" in
    listen)
        snapshot
        pkill -RTMIN+$SIGNAL -x waybar
        # Reconnect if Hyprland's socket drops; debounce bursts of events
        sock="$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock"
        while true; do
            socat -u "UNIX-CONNECT:$sock" - 2>/dev/null |
            while read -r line; do
                case "$line" in
                    workspace*|focusedmon*|openwindow*|closewindow*|movewindow*|createworkspace*|destroyworkspace*|moveworkspace*|monitoradded*|monitorremoved*|urgent*)
                        # drain anything else queued in the next 30ms, then refresh once
                        while read -r -t 0.03 _; do :; done
                        snapshot
                        pkill -RTMIN+$SIGNAL -x waybar
                        ;;
                esac
            done
            sleep 1
        done
        ;;

    slot)
        n=$2
        [[ -s "$SNAP" ]] || snapshot
        jq -c --arg out "$WAYBAR_OUTPUT_NAME" --argjson n "$n" '
            (.monitors[] | select(.name == $out)) as $mon
            | (.slots[$out] // [])[$n - 1] as $ws
            | if $ws == null then {text: ""} else
                (.apps[$ws.id | tostring] // []) as $apps
                | {
                    text: "\($n)",
                    class: ([ "ws", (if $ws.id == $mon.active then "active" else empty end),
                              (if $mon.focused then "focused" else empty end),
                              (if $ws.windows > 0 then "occupied" else "empty" end) ]),
                    tooltip: ("Workspace \($n)"
                              + (if ($apps | length) > 0
                                 then "\n" + ($apps | group_by(.) | map("  \(.[0])" + (if length > 1 then " ×\(length)" else "" end)) | join("\n"))
                                 else "  (empty)" end))
                  }
              end' "$SNAP"
        ;;

    go)
        snapshot
        mon=$(cursor_monitor)
        focus_id "$(jq -r --arg m "$mon" --argjson n "$2" '(.slots[$m] // [])[$n - 1].id // empty' "$SNAP")"
        ;;

    scroll)
        snapshot
        mon=$(cursor_monitor)
        focus_id "$(jq -r --arg m "$mon" --argjson d "${2:-1}" '
            (.monitors[] | select(.name == $m).active) as $a
            | (.slots[$m] // []) as $s
            | ($s | map(.id) | index($a)) as $i
            | if $i == null or ($s | length) == 0 then empty
              else $s[(($i + $d) % ($s | length) + ($s | length)) % ($s | length)].id end' "$SNAP")"
        ;;

    *)
        echo "Usage: $0 {listen|slot N|go N|scroll +1|-1}" >&2
        exit 1
        ;;
esac
