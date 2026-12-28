#!/bin/sh
# Kid mode volume and brightness limits, shared by the patched muOS scripts:
#   script/var/audio.sh, script/device/audio.sh, script/device/headphone.sh, script/device/bright.sh
# Installed as /opt/muos/share/kid/limits.sh. Only defines functions and constants.
#
# The speaker limits are one number each, in percent of full volume, in speaker_max (games and the
# home screen) and speaker_max_shows (shows and movies) next to this file. The volume bar
# (common/config/kidmode.c) reads the same two files.
#
# Limits apply while the child uses the console. Parent mode (/tmp/kid_parent) lifts them until the
# next start.

KID_DIR=/opt/muos/share/kid
KID_FLAG=/opt/muos/config/kidmode
KID_PARENT=/tmp/kid_parent
KID_SHOW=/run/muos/kid_show

# Volume stops from silent to full on the speaker. Headphones have no limit and move in tens.
KID_VOLUME_STOPS=5

# Brightness levels (0-255): about 1, 4, 10, 25, 50, 75 and 90 percent. Same list as
# kid_bright_levels in common/config/kidmode.h.
KID_BRIGHT_LEVELS="3 10 26 64 128 191 230"

KID_CHILD() {
	[ -e "$KID_FLAG" ] && [ ! -e "$KID_PARENT" ]
}

# <file> <default>: a whole number from 1 to 100
KID_PERCENT() {
	KID_N=
	[ -r "$1" ] && read -r KID_N <"$1"
	case "$KID_N" in
		'' | *[!0-9]*) KID_N=$2 ;;
	esac
	{ [ "$KID_N" -ge 1 ] && [ "$KID_N" -le 100 ]; } || KID_N=$2
	printf "%s\n" "$KID_N"
}

# The video player leaves its process number while it runs, so a crash can't leave the other limit on.
KID_SHOW_PLAYING() {
	KID_PID=
	[ -r "$KID_SHOW" ] && read -r KID_PID <"$KID_SHOW"
	case "$KID_PID" in
		'' | *[!0-9]*) return 1 ;;
	esac
	kill -0 "$KID_PID" 2>/dev/null
}

# Prints the speaker limit in force, or fails when there is none: not the child, or not the speaker.
# Only headphones in the jack or a USB output lift it, so an unknown output counts as the speaker.
KID_SPEAKER_CAP() {
	KID_CHILD || return 1
	[ -e "$HEADPHONE_FLAG" ] && return 1
	case "$(CURRENT_SINK_NAME)" in
		*[Uu][Ss][Bb]*) return 1 ;;
	esac

	if KID_SHOW_PLAYING; then
		KID_PERCENT "$KID_DIR/speaker_max_shows" 40
	else
		KID_PERCENT "$KID_DIR/speaker_max" 40
	fi
}

# <volume>: the same volume, or the limit if it is lower
KID_LIMIT_VOLUME() {
	KID_V=$1
	if KID_CAP=$(KID_SPEAKER_CAP) && [ "$KID_V" -gt "$KID_CAP" ]; then KID_V=$KID_CAP; fi
	printf "%s\n" "$KID_V"
}

# <volume> <1 up | -1 down>: the next stop on the current output
KID_NEXT_VOLUME() {
	KID_STOPS=$KID_VOLUME_STOPS
	KID_TOP=$(KID_SPEAKER_CAP) || { KID_TOP=100; KID_STOPS=10; }

	KID_I=0
	KID_BELOW=0
	while [ "$KID_I" -le "$KID_STOPS" ]; do
		KID_S=$((KID_TOP * KID_I / KID_STOPS))
		if [ "$2" -gt 0 ] && [ "$KID_S" -gt "$1" ]; then
			printf "%s\n" "$KID_S"
			return 0
		fi
		[ "$KID_S" -lt "$1" ] && KID_BELOW=$KID_S
		KID_I=$((KID_I + 1))
	done

	if [ "$2" -gt 0 ]; then printf "%s\n" "$KID_TOP"; else printf "%s\n" "$KID_BELOW"; fi
}

# <volume>: the speaker stop at or just below it (unchanged when there is no limit)
KID_SNAP_VOLUME() {
	if KID_CAP=$(KID_SPEAKER_CAP); then
		KID_NEXT_VOLUME $(($1 + 1)) -1
	else
		printf "%s\n" "$1"
	fi
}

# Kid volume after a start: the third of the five stops
KID_BOOT_VOLUME() {
	printf "%s\n" $(($(KID_PERCENT "$KID_DIR/speaker_max" 40) * 3 / KID_VOLUME_STOPS))
}

# <brightness>: the nearest kid level
KID_NEAREST_BRIGHT() {
	KID_BEST=
	for KID_L in $KID_BRIGHT_LEVELS; do
		KID_D=$((KID_L - $1))
		[ "$KID_D" -lt 0 ] && KID_D=$((-KID_D))
		if [ -z "$KID_BEST" ] || [ "$KID_D" -lt "$KID_BEST_D" ]; then
			KID_BEST=$KID_L
			KID_BEST_D=$KID_D
		fi
	done
	printf "%s\n" "$KID_BEST"
}

# <brightness> <U|D>: the next kid level, or the end one
KID_NEXT_BRIGHT() {
	KID_PREV=${KID_BRIGHT_LEVELS%% *}
	for KID_L in $KID_BRIGHT_LEVELS; do
		if [ "$2" = U ]; then
			[ "$KID_L" -gt "$1" ] && break
		else
			[ "$KID_L" -ge "$1" ] && break
			KID_PREV=$KID_L
		fi
	done
	if [ "$2" = U ]; then printf "%s\n" "$KID_L"; else printf "%s\n" "$KID_PREV"; fi
}
