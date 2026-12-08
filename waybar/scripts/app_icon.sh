#!/usr/bin/env bash

app_id=$(niri msg -j focused-window 2>/dev/null | jq -r '.app_id // empty')

case "${app_id,,}" in
    "")
        echo "  "
        ;;
    *alacritty*)
        echo ""
        ;;
    *code*)
        echo "  "
        ;;
    *firefox*)
        echo ""
        ;;
    *thunar*)
        echo ""
        ;;
    *rofi*)
        echo ""
        ;;
    *pavucontrol*)
        echo ""
        ;;
    *blueman*)
        echo ""
        ;;
    *tuned*)
        echo "  "
        ;;
    *readest*)
        echo ""
        ;;
    *org.gnome.*|*xdg-desktop-portal*)
        echo ""
        ;;
    *)
        echo ""
        ;;
esac
