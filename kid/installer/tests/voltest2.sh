#!/bin/sh
# Offline test of the kid volume fixes: the halt.sh block that sets the live volume before the
# audio state is stored, and LOAD_SINK_VOLUME skipping the per-output level in kid mode.
# Uses the real patched functions with stubbed wpctl / GET_VAR / SET_VAR.
AUDIO=$1; HALT=$2
T=$(mktemp -d)

awk 'index($0, "GET_SAVED_AUDIO_VOLUME() {") == 1 || index($0, "GET_BOOT_AUDIO_VOLUME() {") == 1 ||
	index($0, "SET_SAVED_AUDIO_VOLUME() {") == 1 || index($0, "LOAD_SINK_VOLUME() {") == 1 { on = 1 }
	on { print }
	on && $0 == "}" { on = 0 }' "$AUDIO" | sed "s|/opt/muos/config/kidmode|$T/kidmode|; s|/tmp/kid_parent|$T/kid_parent|" >"$T/funcs.sh"
awk 'index($0, "# Kid mode (kid-mode install): put the live volume") == 1 { on = 1 }
	on && index($0, "/opt/muos/script/init/S80pipewire.sh store") == 1 { on = 0 }
	on { print }' "$HALT" | sed "s|/opt/muos/config/kidmode|$T/kidmode|; s|/tmp/kid_parent|$T/kid_parent|" >"$T/halt.sh"

cat >"$T/stubs.sh" <<EOF
GET_VAR() {
	case "\$2" in
		settings/general/volume) cat "$T/saved" ;;
		settings/advanced/volume) echo 0 ;;
		audio/min) echo 0 ;;
		audio/max) echo 100 ;;
	esac
}
SET_VAR() { [ "\$2" = settings/general/volume ] && printf '%s' "\$3" >"$T/saved"; }
wpctl() { echo "wpctl \$*" >>"$T/log"; }
LOG_INFO() { :; }
KID_LIMIT_VOLUME() { echo "\$1"; }
KID_BOOT_VOLUME() { echo 24; }
OUTPUT_VOLUME_NAME() { echo speaker; }
CURRENT_SINK_NAME() { echo speaker; }
AUDIO_SINK_SLOT() { echo slot1; }
AUDIO_VOLUME_DIR="$T/vol"
EOF
mkdir -p "$T/vol"

case_() { # <kid yes|no> <parent yes|no> <saved> <per-output level>
	rm -f "$T/kidmode" "$T/kid_parent" "$T/log"
	[ "$1" = yes ] && touch "$T/kidmode"
	[ "$2" = yes ] && touch "$T/kid_parent"
	printf '%s' "$3" >"$T/saved"
	printf '%s' "$4" >"$T/vol/slot1"
	sh -c ". '$T/stubs.sh'; . '$T/funcs.sh'; . '$T/halt.sh'"
	H=$(cat "$T/log" 2>/dev/null || echo "no wpctl")
	rm -f "$T/log"
	sh -c ". '$T/stubs.sh'; . '$T/funcs.sh'; LOAD_SINK_VOLUME speaker; echo \$?" >"$T/rc"
	printf '    kid=%-3s parent=%-3s saved=%-3s per-output=%-3s | halt: %-38s | boot per-output restore rc=%s, saved after=%s\n' \
		"$1" "$2" "$3" "$4" "$H" "$(cat "$T/rc")" "$(cat "$T/saved")"
}

case_ yes no 45 45    # kid: live volume set to 24 before store; per-output 45 not restored
case_ yes no 0 45     # kid muted: live volume 0; per-output 45 must not unmute it
case_ yes yes 45 60   # parent mode: normal behaviour
case_ no no 45 60     # not kid: normal behaviour
rm -rf "$T"
