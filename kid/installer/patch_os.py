import sys

which, src, dst = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(src, encoding="utf-8").read()

if which == "audio":
    anchor = 'GET_BOOT_AUDIO_VOLUME() {\n\tcase "$(GET_VAR "config" "settings/advanced/volume")" in\n'
    assert s.count(anchor) == 1, "audio anchor"
    block = '''GET_BOOT_AUDIO_VOLUME() {
\t# Kid mode (kid-mode install): start at 20% unless the device was muted (volume 0),
\t# in which case it stays muted. Parent mode (/tmp/kid_parent) uses the normal policy.
\tif [ -e /opt/muos/config/kidmode ] && [ ! -e /tmp/kid_parent ]; then
\t\tif [ "$(GET_SAVED_AUDIO_VOLUME)" -eq 0 ] 2>/dev/null; then
\t\t\tprintf "0\\n"
\t\telse
\t\t\tprintf "20\\n"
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
	# this output, so the device never comes up louder than 20% (or unmuted).
	if [ -e /opt/muos/config/kidmode ] && [ ! -e /tmp/kid_parent ]; then
		return 1
	fi
	NAME=$1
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
    s = s.replace(anchor3, """# Kid mode (kid-mode install): put the live volume at the kid boot level (20%, or 0 when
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
