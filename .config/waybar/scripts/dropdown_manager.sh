#!/usr/bin/env bash
# Waybar dropdowns: opens a small floating terminal app centered under the
# icon that was clicked (i.e. under the cursor), clamped to the monitor.
# Clicking the same icon again closes it; opening one closes any other.
#
# Usage: dropdown_manager.sh {wifi|bluetooth|sound-mixer|system-monitor|close}

GAP=8   # px between the bar and the dropdown, and min distance from screen edges

# name -> "TITLE|WIDTH|HEIGHT|COMMAND"
declare -A DROPDOWNS=(
    [wifi]="NetMan|500|350|$HOME/.config/waybar/scripts/run_network_manager.sh"
    [bluetooth]="BluetoothMan|600|300|$HOME/.config/waybar/scripts/run_bluetooth.sh"
    [sound-mixer]="SoundMan|600|300|$HOME/.config/waybar/scripts/run_sound_mixer.sh"
    [system-monitor]="SystemMonitor|900|600|$HOME/.config/waybar/scripts/run_system_monitor.sh"
)

is_open()   { pgrep -f "kitty --title $1( |\$)" >/dev/null; }
close_one() { pkill -f "kitty --title $1( |\$)"; }
close_all() {
    for spec in "${DROPDOWNS[@]}"; do close_one "${spec%%|*}"; done
}

# Prints "X Y" (monitor-local) for a WIDTH-wide window centered under the cursor
position_for() {
    local width=$1
    hyprctl -j monitors | jq -r --argjson cur "$(hyprctl -j cursorpos)" \
                                --argjson w "$width" --argjson gap "$GAP" '
        # logical size (scale + rotation aware)
        def lw: (if (.transform % 2) == 1 then .height else .width  end) / .scale;
        def lh: (if (.transform % 2) == 1 then .width  else .height end) / .scale;
        (map(select($cur.x >= .x and $cur.x < .x + lw and
                    $cur.y >= .y and $cur.y < .y + lh)) | first)
          // (map(select(.focused)) | first)
        | ($cur.x - .x - $w / 2) as $x
        | [ ([[$x, lw - $w - $gap] | min, $gap] | max | floor),
            ((.reserved[1] // 0) + $gap | floor) ]
        | "\(.[0]) \(.[1])"'
}

open_dropdown() {
    local title width height cmd
    IFS='|' read -r title width height cmd <<<"$1"

    if is_open "$title"; then
        close_one "$title"          # toggle off
        return
    fi
    close_all

    local x y
    read -r x y < <(position_for "$width")

    hyprctl dispatch "hl.dsp.exec_cmd('$cmd', {
        float = true, pin = true,
        size = { $width, $height },
        move = { $x, $y },
    })" >/dev/null
}

case "$1" in
    close) close_all ;;
    *)
        if [[ -n "${DROPDOWNS[$1]}" ]]; then
            open_dropdown "${DROPDOWNS[$1]}"
        else
            echo "Usage: $0 {${!DROPDOWNS[*]}|close}" | tr ' ' '|'
            exit 1
        fi
        ;;
esac
