import sys

which, src, dst = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(src, encoding="utf-8").read()

# Loads the kid limits (kid/limits.sh). Without them, or without kid mode, the script behaves as stock.
LIMITS = r'''# Kid mode (kid-mode install): volume and brightness limits, see share/kid/limits.sh
KID_CHILD() { return 1; }
KID_LIMIT_VOLUME() { printf "%s\n" "$1"; }
KID_BOOT_VOLUME() { printf "20\n"; }
[ -r /opt/muos/share/kid/limits.sh ] && . /opt/muos/share/kid/limits.sh

'''


def edit(old, new):
    global s
    assert s.count(old) == 1, (which, old)
    s = s.replace(old, new)


if which == "audio":
    anchor = 'GET_BOOT_AUDIO_VOLUME() {\n\tcase "$(GET_VAR "config" "settings/advanced/volume")" in\n'
    assert s.count(anchor) == 1, "audio anchor"
    block = '''GET_BOOT_AUDIO_VOLUME() {
\t# Kid mode (kid-mode install): start at the third stop unless the device was muted (volume 0),
\t# in which case it stays muted. Parent mode (/tmp/kid_parent) uses the normal policy.
\tif [ -e /opt/muos/config/kidmode ] && [ ! -e /tmp/kid_parent ]; then
\t\tif [ "$(GET_SAVED_AUDIO_VOLUME)" -eq 0 ] 2>/dev/null; then
\t\t\tprintf "0\\n"
\t\telse
\t\t\tKID_BOOT_VOLUME
\t\tfi
\t\treturn 0
\tfi

\tcase "$(GET_VAR "config" "settings/advanced/volume")" in
'''
    s = s.replace(anchor, block)
    anchor2 = 'LOAD_SINK_VOLUME() {\n\tNAME=$1\n'
    assert s.count(anchor2) == 1, "audio anchor2"
    s = s.replace(anchor2, '''LOAD_SINK_VOLUME() {
	# Kid mode (kid-mode install): the kid boot volume wins over the level remembered for
	# this output, so the device never comes up louder than that (or unmuted).
	if [ -e /opt/muos/config/kidmode ] && [ ! -e /tmp/kid_parent ]; then
		return 1
	fi
	NAME=$1
''')
    boot = "KID_BOOT_VOLUME() {"
    snap = 'KID_SNAP_VOLUME() { printf "%s\\n" "$1"; }\n'
    edit("GET_SAVED_AUDIO_VOLUME() {\n", LIMITS.replace(boot, snap + boot) + "GET_SAVED_AUDIO_VOLUME() {\n")
    # Everything that restores or ramps to the saved volume reads it here, so the limit holds there too
    edit(r'''	[ "$SAVED_VOL" -gt "$MAX_VOL" ] && SAVED_VOL=$MAX_VOL

	printf "%s\n" "$SAVED_VOL"
''', r'''	[ "$SAVED_VOL" -gt "$MAX_VOL" ] && SAVED_VOL=$MAX_VOL

	KID_LIMIT_VOLUME "$SAVED_VOL"
''')
    edit('''	for AUDIO_SWITCH in LINEOUT SPK; do
''', '''	for AUDIO_SWITCH in LINEOUT SPK; do
		# Kid mode: the speaker stays off while headphones are in (script/device/headphone.sh)
		if [ "$AUDIO_SWITCH" = SPK ] && KID_CHILD && [ -e "$HEADPHONE_FLAG" ]; then
			amixer -q -c "$AUDIO_CARD" sset SPK off 2>/dev/null
			continue
		fi

''')

    # A fade (sleep, wake, start) sets the volume itself, step by step. It holds the volume lock from
    # its first step to its last, so an unplug can't lower the volume and turn the speaker on halfway
    # through: KID_FIT waits for the fade, and a fade that starts after it sees the speaker limit.
    edit('''VOLUME_RAMP() {
''', '''VOLUME_RAMP() {
	# Kid mode: one fade or volume change at a time (script/device/audio.sh takes the same lock)
	if KID_CHILD; then
		(
			flock -x 8
			KID_VOLUME_RAMP "$@"
		) 8>"$MUOS_RUN_DIR/volume.lock"
	else
		KID_VOLUME_RAMP "$@"
	fi
}

KID_VOLUME_RAMP() {
''')
    edit('''			[ -z "$TARGET" ] && TARGET=$(GET_SAVED_AUDIO_VOLUME)
''', '''			[ -z "$TARGET" ] && TARGET=$(GET_SAVED_AUDIO_VOLUME)
			# Kid mode: waking passes the volume from before the sleep, maybe set on headphones
			TARGET=$(KID_SNAP_VOLUME "$TARGET")
''')

elif which == "device-audio":
    edit(r'''	[ "$VALUE" -gt "$MAX" ] && VALUE=$MAX

	printf "%s\n" "$VALUE"
''', r'''	[ "$VALUE" -gt "$MAX" ] && VALUE=$MAX

	KID_LIMIT_VOLUME "$VALUE"
''')
    edit('''	SET_CURRENT $((CUR + $1)) "$MUTED"
}
''', r'''	# Kid mode: even stops up to the limit
	if KID_CHILD; then
		KID_WAY=1
		[ "$1" -lt 0 ] && KID_WAY=-1

		# Faded out for sleep: 0 is not what the child chose, so don't count or save from there
		if [ "$MUTED" = 1 ] && [ "$CUR" -eq 0 ]; then
			CUR=$(GET_SAVED_AUDIO_VOLUME)
			[ "$CUR" -gt 0 ] && [ "$KID_WAY" -lt 0 ] && return
		fi

		SET_CURRENT "$(KID_NEXT_VOLUME "$CUR" "$KID_WAY")" "$MUTED"
		return
	fi

	SET_CURRENT $((CUR + $1)) "$MUTED"
}

# Kid mode: bring the volume down to a stop on the speaker (headphones just came out)
KID_FIT() {
	KID_CHILD || return 0
	STATE=$(GET_STATE)
	CUR=${STATE% *}

	# Muted: the sound stays off and the saved volume is the one to fit. Asleep, the live volume is
	# already 0 and the fade in on waking applies the limit. With the screen dimmed it is unchanged
	# and waking only unmutes, so it has to come down here.
	if [ -z "$STATE" ] || [ "${STATE#* }" = 1 ]; then
		FIT=$(KID_SNAP_VOLUME "$(GET_SAVED_AUDIO_VOLUME)")
		SET_SAVED_AUDIO_VOLUME "$FIT"
		SAVE_SINK_VOLUME
		[ "${CUR:-0}" -le "$FIT" ] || wpctl set-volume @DEFAULT_AUDIO_SINK@ "$FIT%" >/dev/null 2>&1
		return
	fi

	SET_CURRENT "$(KID_SNAP_VOLUME "$CUR")" 0
}

# Kid mode: a show starts (process number of the player) or ends (0). Shows can have their own
# speaker limit; the volume keeps its place on the bar.
KID_SET_SHOW() {
	KID_CHILD || return 0
	OLD_CAP=$(KID_SPEAKER_CAP) || OLD_CAP=0
	if [ "$1" -gt 0 ] 2>/dev/null; then printf "%s\n" "$1" >"$KID_SHOW"; else rm -f "$KID_SHOW"; fi
	NEW_CAP=$(KID_SPEAKER_CAP) || NEW_CAP=0

	[ "$NEW_CAP" -gt 0 ] || return 0
	STATE=$(GET_STATE)
	[ -n "$STATE" ] || return 0
	CUR=${STATE% *}

	# Same limit as before, or the player crashed and its limit is already gone: only bring it down
	if [ "$OLD_CAP" -eq 0 ] || [ "$OLD_CAP" -eq "$NEW_CAP" ]; then
		[ "$CUR" -le "$NEW_CAP" ] || SET_CURRENT "$NEW_CAP" 0
		return 0
	fi

	STOP=$(((CUR * KID_VOLUME_STOPS + OLD_CAP / 2) / OLD_CAP))
	SET_CURRENT $((NEW_CAP * STOP / KID_VOLUME_STOPS)) 0
}
''')
    edit('''	I) VOL_INFO ;;
''', '''	I) VOL_INFO ;;
	KID_FIT) KID_FIT ;;
	KID_SHOW) KID_SET_SHOW "${2:-0}" ;;
''')

elif which == "headphone":
    edit('''	[ "$ON_BUILTIN" -eq 1 ] || return 0

	if LOAD_SINK_VOLUME; then
''', '''	# Kid mode (kid-mode install): the speaker is off while headphones are in. When they come out,
	# the volume drops to the speaker limit first and the speaker comes back on after that, so it is
	# never loud in between. At boot the start volume is already within the limit.
	if [ -e /opt/muos/config/kidmode ]; then
		if [ "$WANT" -eq 0 ]; then
			[ "$FIRST" -eq 1 ] || /opt/muos/script/device/audio.sh KID_FIT >/dev/null 2>&1
			amixer -q -c 0 sset SPK on >/dev/null 2>&1
		elif KID_CHILD; then
			amixer -q -c 0 sset SPK off >/dev/null 2>&1
		fi
		KID_CHILD && return 0
	fi

	[ "$ON_BUILTIN" -eq 1 ] || return 0

	if LOAD_SINK_VOLUME; then
''')

    edit('''		HP_PLUGGED_LEVEL=hi
		LAST=""

		while true; do
''', '''		HP_PLUGGED_LEVEL=hi
		LAST=""

		while true; do
			# Kid mode: the video player is gone without saying so (a crash). End the show for it, so
			# the volume comes down to the limit for games and the home screen.
			if KID_CHILD && [ -e "$KID_SHOW" ] && ! KID_SHOW_PLAYING; then
				/opt/muos/script/device/audio.sh KID_SHOW 0 >/dev/null 2>&1
			fi

''')

elif which == "device-bright":
    edit("BRIGHT_INFO() {\n", LIMITS + "BRIGHT_INFO() {\n")
    edit('''case "$1" in
	R)
''', '''# Kid mode: only the kid levels are ever saved, so older ones move to the nearest. 0 (screen off)
# and transient values (idle dimming) pass through. R keeps the dark levels instead of raising them.
if KID_CHILD; then
	case "$1" in
		R)
			SET_CURRENT "$(KID_NEAREST_BRIGHT "${CURR_BRIGHT:-128}")" 1
			exit 0
			;;
		U | D)
			SET_CURRENT "$(KID_NEXT_BRIGHT "${CURR_BRIGHT:-128}" "$1")"
			exit 0
			;;
		*[!0-9]* | 0) ;;
		*) [ "$TRANSIENT" -eq 1 ] || set -- "$(KID_NEAREST_BRIGHT "$1")" ;;
	esac
fi

case "$1" in
	R)
''')

elif which == "bluetooth":
    anchor = '''case "${1:-start}" in
\tstart | restart)
\t\tif IN_SAFE_MODE; then
\t\t\tSET_STATE unavailable
\t\t\texit 0
\t\tfi
'''
    assert s.count(anchor) == 1, "bluetooth anchor"
    block = anchor + '''\t\t# Kid mode (kid-mode install): Bluetooth stays off. Not checked for stop, so it can
\t\t# still be shut down cleanly. Parent mode is not considered: it only exists after boot.
\t\tif [ -e /opt/muos/config/kidmode ]; then
\t\t\tcommand -v rfkill >/dev/null 2>&1 && rfkill block bluetooth 2>/dev/null
\t\t\tSET_STATE unavailable
\t\t\texit 0
\t\tfi
'''
    s = s.replace(anchor, block)
elif which == "halt":
    anchor = "# hwclock can hang if the RTC I2C bus is in a bad state apparently\n"
    assert s.count(anchor) == 1, "halt anchor"
    block = """# Kid mode (kid-mode install): remember the time at shutdown, so a fully drained battery
# cannot send the clock back to the past (S99muos.sh restores it). Only sane times are kept.
if [ -e /opt/muos/config/kidmode ]; then
	KID_NOW=$(date +%s 2>/dev/null)
	case "$KID_NOW" in
		'' | *[!0-9]*) ;;
		*)
			if [ "$KID_NOW" -gt 1735689600 ]; then
				printf '%s\\n' "$KID_NOW" >/opt/muos/config/kid_clock.halt.tmp 2>/dev/null &&
					mv -f /opt/muos/config/kid_clock.halt.tmp /opt/muos/config/kid_clock 2>/dev/null
			fi
			;;
	esac
fi

"""
    s = s.replace(anchor, block + anchor)
    anchor3 = "/opt/muos/script/init/S80pipewire.sh store\n"
    assert s.count(anchor3) == 1, "halt anchor3"
    s = s.replace(anchor3, """# Kid mode (kid-mode install): put the live volume at the kid boot level (or 0 when
# muted) before the audio state is stored, so the next boot starts there before any sound.
if [ -e /opt/muos/config/kidmode ] && [ ! -e /tmp/kid_parent ]; then
	KID_VOL=$(GET_BOOT_AUDIO_VOLUME 2>/dev/null)
	case "$KID_VOL" in
		'' | *[!0-9]*) ;;
		*) wpctl set-volume @DEFAULT_AUDIO_SINK@ "${KID_VOL}%" >/dev/null 2>&1 ;;
	esac
fi
""" + anchor3)

elif which == "s99":
    anchor = "DO_START() {\n\tCAPTURE_G350_PSTORE\n"
    assert s.count(anchor) == 1, "s99 anchor"
    func = """# Kid mode (kid-mode install): if the clock is behind the last time kid mode saved
# (muhotkey every 10 minutes, halt.sh at shutdown), move it forward to that time and
# write it to the RTC. Runs before muhotkey and chrony start. Silent and never fatal.
KID_CLOCK_RESTORE() {
	[ -e /opt/muos/config/kidmode ] || return 0
	[ -r /opt/muos/config/kid_clock ] || return 0

	KID_SAVED=
	read -r KID_SAVED </opt/muos/config/kid_clock 2>/dev/null
	case "$KID_SAVED" in '' | *[!0-9]*) return 0 ;; esac
	[ "$KID_SAVED" -gt 1735689600 ] || return 0

	KID_NOW=$(date +%s 2>/dev/null)
	case "$KID_NOW" in '' | *[!0-9]*) return 0 ;; esac
	[ "$KID_NOW" -lt "$KID_SAVED" ] || return 0

	date -s "@$KID_SAVED" >/dev/null 2>&1 || return 0

	KID_RTC=$(GET_VAR "device" "board/rtc_clock" 2>/dev/null)
	if command -v hwclock >/dev/null 2>&1 && [ -n "$KID_RTC" ] && [ -e "$KID_RTC" ]; then
		if command -v timeout >/dev/null 2>&1; then
			timeout 5 hwclock -f "$KID_RTC" --systohc --utc >/dev/null 2>&1
		else
			hwclock -f "$KID_RTC" --systohc --utc >/dev/null 2>&1
		fi
	fi
	return 0
}

"""
    s = s.replace(anchor, func + "DO_START() {\n\tKID_CLOCK_RESTORE\n\tCAPTURE_G350_PSTORE\n")
    # Background maintenance waits for the menu's first frame; give the first moves a head start too.
    anchor4 = '\tdone\n\n\tionice -c 3 nice -n 10 "$INIT_SELF" maintenance '
    assert s.count(anchor4) == 1, "s99 anchor4"
    s = s.replace(anchor4, '''\tdone

\t# Kid mode (kid-mode install): a few seconds more, so this doesn't compete for the card
\t# with the first moves in the carousel.
\t[ ! -e /opt/muos/config/kidmode ] || sleep 5

\tionice -c 3 nice -n 10 "$INIT_SELF" maintenance ''')
else:
    raise SystemExit("unknown patch")

open(dst, "w", encoding="utf-8", newline="\n").write(s)
print("patched", which, dst)
