#!/usr/bin/env bash

LAST_WIN=""
LAST_WS=""
TRIGGER_TIME=0
LAST_OUTPUT=""

while true; do
    NOW=$(date +%s)

    WIN_JSON=$(niri msg -j focused-window 2>/dev/null)
    CUR_WIN=$(echo "$WIN_JSON" | jq -r '.id // empty')
    CUR_APP=$(echo "$WIN_JSON" | jq -r '.app_id // empty')
    CUR_WS=$(niri msg -j workspaces 2>/dev/null | jq -r '.[] | select(.is_focused == true) | .id // empty')

    if [ "$CUR_WIN" != "$LAST_WIN" ] || [ "$CUR_WS" != "$LAST_WS" ]; then
        if [ -n "$LAST_WIN" ] || [ -n "$LAST_WS" ]; then
            TRIGGER_TIME=$NOW
        fi
        LAST_WIN="$CUR_WIN"
        LAST_WS="$CUR_WS"
    fi

    DIFF=$((NOW - TRIGGER_TIME))

    if [ "$DIFF" -lt 3 ] && [ -n "$CUR_APP" ]; then
        TEXT="$CUR_APP"
        CLASS="active-app"
    elif playerctl status 2>/dev/null | grep -q 'Playing'; then
        URL=$(playerctl metadata xesam:url 2>/dev/null)
        TITLE=$(playerctl metadata title 2>/dev/null)
        ARTIST=$(playerctl metadata artist 2>/dev/null)

        ICON="  "
        [[ "$URL" =~ youtube || "$TITLE" =~ YouTube ]] && ICON="  "
        [[ "$URL" =~ reddit || "$TITLE" =~ Reddit ]] && ICON="  "
        [[ "$URL" =~ spotify || "$TITLE" =~ Spotify ]] && ICON=""
        [[ "$URL" =~ monochrome || "$TITLE" =~ Monochrome ]] && ICON=""

        if [ -n "$ARTIST" ] && [ -n "$TITLE" ]; then
            TEXT="$ICON $ARTIST - $TITLE"
        else
            TEXT="$ICON $TITLE"
        fi
        TEXT="${TEXT//&/&amp;}"
        CLASS="media"
    else
        TEXT=$(date +%H:%M)
        CLASS="clock"
    fi

    CAL_MONTH=$(date "+%Y %B")
    TODAY=$(date +%e | tr -d ' ')
    CAL_BODY=$(cal --color=never | col -b | sed '1d' | sed -E "s/(^|[^0-9])($TODAY)([^0-9]|$)/\1<span color='#ffffff'><b><u>\2<\/u><\/b><\/span>\3/")
    TOOLTIP="<span size='large' color='#ffffff'><b>$CAL_MONTH</b></span>\n<tt><span size='large'>$CAL_BODY</span></tt>"

    OUTPUT=$(jq -nc --arg text "$TEXT" --arg class "$CLASS" --arg tooltip "$TOOLTIP" '{"text": $text, "class": $class, "tooltip": $tooltip}')

    # Only emit output when text/minute/state actually changes so GTK tooltips don't reset!
    if [ "$OUTPUT" != "$LAST_OUTPUT" ]; then
        echo "$OUTPUT"
        LAST_OUTPUT="$OUTPUT"
    fi

    sleep 0.3
done
