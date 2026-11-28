#!/bin/sh
# Offline test of the kid clock patches: pulls KID_CLOCK_RESTORE out of the patched S99muos.sh
# and the kid block out of the patched halt.sh, points /opt/muos/config at a temp dir, and
# stubs date / hwclock / GET_VAR so nothing on this PC is changed.
S99=$1; HALT=$2
T=$(mktemp -d)
mkdir -p "$T/config"
touch "$T/rtc0"

awk 'index($0, "KID_CLOCK_RESTORE() {") == 1 { on = 1 } on { print } on && $0 == "}" { on = 0 }' "$S99" |
	sed "s|/opt/muos/config|$T/config|g" >"$T/restore.sh"
awk 'index($0, "# Kid mode (kid-mode install): remember the time") == 1 { on = 1 }
	on && index($0, "# hwclock can hang") == 1 { on = 0 }
	on { print }' "$HALT" | sed "s|/opt/muos/config|$T/config|g" >"$T/halt.sh"

cat >"$T/stubs.sh" <<EOF
date() {
	case "\$1" in
		+%s) echo "\$NOW" ;;
		-s) echo "date -s \$2" >>"$T/log" ;;
	esac
}
hwclock() { echo "hwclock \$*" >>"$T/log"; }
timeout() { shift; "\$@"; }
GET_VAR() { [ "\$2" = board/rtc_clock ] && echo "$T/rtc0"; }
EOF

run_restore() { # <kidmode yes|no> <saved or -> <now>
	rm -f "$T/log" "$T/config/kidmode" "$T/config/kid_clock"
	[ "$1" = yes ] && touch "$T/config/kidmode"
	[ "$2" = - ] || printf '%s\n' "$2" >"$T/config/kid_clock"
	NOW=$3 sh -c ". '$T/stubs.sh'; . '$T/restore.sh'; KID_CLOCK_RESTORE; echo rc=\$?" >"$T/out"
	printf '    restore kid=%-3s saved=%-11s now=%-10s -> %s %s\n' "$1" "$2" "$3" "$(cat "$T/out")" \
		"$(tr '\n' ';' <"$T/log" 2>/dev/null || echo 'no change')"
}
run_halt() { # <kidmode yes|no> <existing saved or -> <now>
	rm -f "$T/config/kidmode" "$T/config/kid_clock" "$T/config/kid_clock.tmp"
	[ "$1" = yes ] && touch "$T/config/kidmode"
	[ "$2" = - ] || printf '%s\n' "$2" >"$T/config/kid_clock"
	NOW=$3 sh -c ". '$T/stubs.sh'; . '$T/halt.sh'"
	printf '    halt    kid=%-3s before=%-11s now=%-10s -> kid_clock=%s tmp_left=%s\n' "$1" "$2" "$3" \
		"$(cat "$T/config/kid_clock" 2>/dev/null || echo none)" "$([ -e "$T/config/kid_clock.tmp" ] && echo yes || echo no)"
}

echo "== S99muos.sh KID_CLOCK_RESTORE"
run_restore yes 1764000000 946684800   # drained: clock at 2000, saved Nov 2025 -> move forward
run_restore yes 1764000000 1764999999  # clock already ahead -> leave alone
run_restore yes 1764000000 1764000000  # equal -> leave alone
run_restore yes 1700000000 946684800   # saved before 2025 -> ignore
run_restore yes garbage 946684800      # unreadable -> ignore
run_restore yes - 946684800            # no saved file -> ignore
run_restore no 1764000000 946684800    # not kid mode -> ignore
echo "== halt.sh kid block"
run_halt yes - 1764000000               # saves the time
run_halt yes 1764000000 1765000000      # updates it
run_halt yes 1764000000 946684800       # clock in the past -> keeps the good saved value
run_halt no - 1764000000                # not kid mode -> nothing
rm -rf "$T"
