#!/usr/bin/env bash
# Weather for waybar (Open-Meteo, no API key).
#
# Every bar (one per monitor) runs this script, so the forecast is cached and
# only re-fetched when it is older than CACHE_TTL. A lock makes sure only one
# instance hits the network at a time; the rest read the cache. On a failed
# fetch the last good forecast is kept (shown with a "stale" class).

LAT="25.649196"
LON="-80.391326"
CACHE_TTL=900   # seconds (15 min) -> at most ~96 requests/day

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/waybar"
CACHE="$CACHE_DIR/weather.json"
LOCK="$CACHE_DIR/weather.lock"
mkdir -p "$CACHE_DIR"

URL="https://api.open-meteo.com/v1/forecast?latitude=${LAT}&longitude=${LON}\
&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,is_day,wind_speed_10m\
&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset\
&forecast_days=1&timezone=auto&temperature_unit=fahrenheit&wind_speed_unit=mph"

cache_age() {
    [[ -s "$CACHE" ]] || { echo 999999; return; }
    echo $(( $(date +%s) - $(stat -c %Y "$CACHE") ))
}

refresh() {
    local tmp
    tmp=$(mktemp "$CACHE_DIR/weather.XXXXXX")
    if curl -sf --max-time 10 "$URL" -o "$tmp" && jq -e '.current' "$tmp" >/dev/null 2>&1; then
        mv "$tmp" "$CACHE"
    else
        rm -f "$tmp"
        # Back off: bump the cache mtime so we don't retry every interval
        [[ -s "$CACHE" ]] && touch "$CACHE"
        return 1
    fi
}

STALE=0
if (( $(cache_age) >= CACHE_TTL )); then
    (
        flock -n 9 || exit 0                 # another bar is already fetching
        (( $(cache_age) >= CACHE_TTL )) && refresh
    ) 9>"$LOCK" || STALE=1
fi

if [[ ! -s "$CACHE" ]]; then
    echo '{"text": "󰖐 --", "tooltip": "Weather unavailable", "class": "error"}'
    exit 0
fi

read -r TEMP FEELS HUMID CODE IS_DAY WIND HI LO RAIN SUNRISE SUNSET < <(
    jq -r '[.current.temperature_2m, .current.apparent_temperature,
            .current.relative_humidity_2m, .current.weather_code,
            .current.is_day, .current.wind_speed_10m,
            .daily.temperature_2m_max[0], .daily.temperature_2m_min[0],
            .daily.precipitation_probability_max[0],
            (.daily.sunrise[0] | split("T")[1]), (.daily.sunset[0] | split("T")[1])]
           | map(tostring) | join(" ")' "$CACHE"
)

# Icon + CSS class (colors come from the theme in style.css)
case "$CODE" in
    0)              if (( IS_DAY )); then ICON="󰖙"; CLASS="clear-day"; else ICON="󰖔"; CLASS="clear-night"; fi; DESC="Clear" ;;
    1|2)            if (( IS_DAY )); then ICON="󰖕"; else ICON="󰼱"; fi; CLASS="partly-cloudy"; DESC="Partly cloudy" ;;
    3)              ICON="󰖐"; CLASS="cloudy"; DESC="Overcast" ;;
    45|48)          ICON="󰖑"; CLASS="fog";    DESC="Fog" ;;
    51|53|55|56|57) ICON="󰖗"; CLASS="rain";   DESC="Drizzle" ;;
    61|63|65|66|67) ICON="󰖖"; CLASS="rain";   DESC="Rain" ;;
    80|81|82)       ICON="󰖖"; CLASS="rain";   DESC="Rain showers" ;;
    71|73|75|77|85|86) ICON="󰖘"; CLASS="snow"; DESC="Snow" ;;
    95|96|99)       ICON="󰖓"; CLASS="storm";  DESC="Thunderstorm" ;;
    *)              ICON="󰖐"; CLASS="cloudy"; DESC="Cloudy" ;;
esac

(( STALE )) && CLASS="$CLASS stale"
UPDATED=$(date -d "@$(stat -c %Y "$CACHE")" +%H:%M)

TOOLTIP="<b>${DESC}</b>  ${TEMP%.*}°F (feels ${FEELS%.*}°F)
󰔏  High ${HI%.*}° / Low ${LO%.*}°
󰖗  Rain ${RAIN}%    󰖎  Humidity ${HUMID}%
󰖝  Wind ${WIND%.*} mph
󰖜  ${SUNRISE}    󰖛  ${SUNSET}
<small>Updated ${UPDATED}</small>"

jq -cn --arg text "$ICON ${TEMP%.*}°" --arg tooltip "$TOOLTIP" --arg class "$CLASS" \
    '{text: $text, tooltip: $tooltip, class: ($class | split(" "))}'
