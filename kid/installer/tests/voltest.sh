#!/bin/sh
# usage: voltest.sh <patched audio.sh> <workdir> <saved volume> <advanced/volume>
# Pulls only GET_SAVED_AUDIO_VOLUME and GET_BOOT_AUDIO_VOLUME out of audio.sh and runs them
# with stubbed config, pointing the kid flag files at the work directory.
A=$1; T=$2; SAVED=$3; ADV=$4
GET_VAR() {
	case "$2" in
		settings/general/volume) echo "$SAVED" ;;
		settings/advanced/volume) echo "$ADV" ;;
		audio/min) echo 0 ;;
		audio/max) echo 100 ;;
	esac
}
KID_LIMIT_VOLUME() { echo "$1"; } # the limit itself is tested in limitstest.sh
KID_BOOT_VOLUME() { echo 24; }
awk 'index($0, "GET_SAVED_AUDIO_VOLUME() {") == 1 || index($0, "GET_BOOT_AUDIO_VOLUME() {") == 1 { on = 1 }
	on { print }
	on && $0 == "}" { on = 0 }' "$A" |
	sed -e "s|/opt/muos/config/kidmode|$T/kidmode|; s|/tmp/kid_parent|$T/kid_parent|" >"$T/a.sh"
. "$T/a.sh"
GET_BOOT_AUDIO_VOLUME
