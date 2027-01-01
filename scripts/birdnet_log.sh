#!/usr/bin/env bash
journalctl --no-hostname -q -o short -fu birdnet_analysis -u birdnet_recording | sed -u -E -f "$HOME/BirdNET-Pi/scripts/hide_secrets.sed" -e "s/$(date "+%b %d ")//g;s/${HOME//\//\\/}\///g;/Line/d;/find/d;/systemd/d;s/ .*\[.*\]: /---/"
