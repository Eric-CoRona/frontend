#!/bin/bash
# Offline test of the kid volume and brightness limits (kid/limits.sh and the four patched scripts).
# usage: limitstest.sh <stock script dir with var/audio.sh device/{audio,headphone,bright}.sh> [repo]
# Runs the real patched scripts in dash against a fake console: stubbed wpctl, amixer, GET_VAR/SET_VAR.
set -u
STOCK=$1; REPO=${2:-$(cd "$(dirname "$0")/../../.." && pwd)}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
R=$T/root; O=$R/opt/muos; RUN=$R/run/muos
mkdir -p "$O"/script/{var,device} "$O"/{bin,share/kid,share/volume,config} "$RUN" "$T/bin" "$R/tmp" "$T/v"
P="$REPO/kid/installer/patch_os.py"
fake() { sed -e "s#/tmp/#@TMP@/#g; s#/opt/muos#$O#g; s#/run/muos#$RUN#g; s#/sys/kernel/debug/gpio#$T/gpio#g; s#/sys/class/graphics/fb0/blank#$T/blank#g; s#@TMP@#$R/tmp#g" "$1" >"$2"; chmod +x "$2"; }
gen() { python3 "$P" "$1" "$STOCK/$2" "$T/p" >/dev/null || exit 1; sh -n "$T/p" || exit 1; fake "$T/p" "$O/script/$2"; }
gen audio var/audio.sh; gen device-audio device/audio.sh; gen headphone device/headphone.sh; gen device-bright device/bright.sh
fake "$REPO/kid/limits.sh" "$O/share/kid/limits.sh"
cat >"$O/script/var/config.sh" <<E
MUOS_CONFIG_LOADED=1; MUOS_LOG_LOADED=1; MUOS_RUN_DIR=$RUN
GET_VAR() { cat "$T/v/\$(echo "\$1/\$2" | tr / -)" 2>/dev/null; }
SET_VAR() { printf '%s' "\$3" >"$T/v/\$(echo "\$1/\$2" | tr / -)"; }
LOG_INFO() { :; }; LOG_WARN() { :; }
E
printf '. %s/script/var/config.sh\nDISPLAY_WRITE() { echo "$3" >%s/light; }\nLCD_ENABLE() { :; }\nLCD_DISABLE() { :; }\n' "$O" "$T" >"$O/script/var/display.sh"
printf '#!/bin/sh\necho slot\n' >"$O/bin/fnv1a"
cat >"$T/bin/wpctl" <<E
#!/bin/sh
case "\$1" in
	get-volume) awk -v m="\$(cat $T/mute)" '{printf "Volume: %.2f%s\n", \$1/100, m == 1 ? " [MUTED]" : ""}' $T/live ;;
	set-mute) echo "\$3" >$T/mute ;;
	set-volume) echo "\$3" | tr -d % >$T/live; echo "vol \$3" >>$T/log ;;
esac
E
cat >"$T/bin/amixer" <<E
#!/bin/sh
case "\$*" in
	*"sset SPK on"*) echo on >$T/spk; echo "spk on" >>$T/log ;;
	*"sset SPK off"*) echo off >$T/spk; echo "spk off" >>$T/log ;;
	*"sget SPK"*) echo "[\$(cat $T/spk)]" ;;
	*"sget LINEOUT"*) echo "[on]" ;;
esac
E
chmod +x "$T"/bin/* "$O/bin/fnv1a"
export PATH="$T/bin:$PATH" MUOS_VAR_DIR="$O/script/var"
v() { printf '%s' "$2" >"$T/v/$(echo "$1" | tr / -)"; }
v device/board/name rg34xx-h; v device/audio/min 0; v device/audio/max 100; v device/screen/bright 255
v config/boot/device_mode 0; v config/settings/advanced/incvolume 8; v config/settings/advanced/incbright 16
v config/settings/general/audiosink 0; v config/settings/advanced/volume 0
echo "Built-in Audio Stereo" >"$RUN/audio_builtin"; printf 'Built-in Audio Stereo\nUSB Audio\n' >"$RUN/audio_sinks"
touch "$O/config/kidmode"; echo on >"$T/spk"; echo 0 >"$T/mute"
caps() { echo "$1" >"$O/share/kid/speaker_max"; echo "$2" >"$O/share/kid/speaker_max_shows"; }
vol() { echo "$1" >"$T/live"; v config/settings/general/volume "$1"; }
live() { cat "$T/live"; }
A() { dash "$O/script/device/audio.sh" "$@"; }
B() { dash "$O/script/device/bright.sh" "$@"; }
lib() { dash -c ". $O/script/var/audio.sh; $1"; }
saved() { cat "$T/v/config-settings-general-brightness"; }
walk() { local o=; for _ in $(seq "$2"); do A "$1"; o="$o $(live)"; done; echo $o; }
bwalk() { local o=; for _ in $(seq "$2"); do B "$1"; o="$o $(saved)"; done; echo $o; }
N=0; BAD=0
is() { N=$((N + 1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else BAD=$((BAD + 1)); echo "FAIL $1: got '$2', want '$3'"; fi; }

caps 40 40
vol 0; is "speaker up" "$(walk U 7)" "8 16 24 32 40 40 40"
is "speaker down" "$(walk D 6)" "32 24 16 8 0 0"
vol 20; A U; is "old level moves to a stop" "$(live)" 24
A 90; is "a set level is limited" "$(live)" 40
vol 72; is "saved 72 reads as the limit" "$(lib GET_SAVED_AUDIO_VOLUME)" 40
lib "RESTORE_AUDIO_VOLUME"; is "late boot restore is limited" "$(live)" 40
echo 0 >"$T/live"; v config/settings/general/volume 72; lib "VOLUME_RAMP up"; is "ramp after wake is limited" "$(live)" 40
is "start volume" "$(lib GET_BOOT_AUDIO_VOLUME)" 24
vol 0; is "muted stays muted at start" "$(lib GET_BOOT_AUDIO_VOLUME)" 0

vol 24; echo 0 >"$T/live"; echo 1 >"$T/mute"; A D
is "volume down while falling asleep changes nothing" "$(live) $(cat "$T/v/config-settings-general-volume") $(cat "$T/mute")" "0 24 1"
A U; is "volume up brings the sound back from there" "$(live) $(cat "$T/mute")" "32 0"
vol 0; echo 1 >"$T/mute"; A U; is "volume up from silent" "$(live)" 8; echo 0 >"$T/mute"

touch "$RUN/headphones"; vol 40
is "headphones up" "$(walk U 8)" "50 60 70 80 90 100 100 100"
vol 24; is "headphones down from 24" "$(walk D 4)" "20 10 0 0"
echo on >"$T/spk"; lib "ENSURE_AUDIO_OUTPUT 0"; is "wake or restart keeps the speaker off" "$(cat "$T/spk")" off
rm -f "$RUN/headphones"; lib "ENSURE_AUDIO_OUTPUT 0"; is "and on without headphones" "$(cat "$T/spk")" on

v config/settings/general/audiosink 1; vol 40; A U; is "USB output has no limit" "$(live)" 50
v config/settings/general/audiosink 0

# the real detection loop with a fake sensor
gpio() { printf ' gpio-259 (                    |Headphone detection ) in  %s \n' "$1" >"$T/gpio.n"; mv "$T/gpio.n" "$T/gpio"; }
gpio lo; vol 24; : >"$T/log"; dash "$O/script/device/headphone.sh" & HP=$!
sleep 0.8; is "start unplugged: speaker on, volume untouched" "$(cat "$T/spk") $(live)" "on 24"
gpio hi; sleep 1; is "plug in: speaker off, volume kept" "$(cat "$T/spk") $(live)" "off 24"
A 100; is "headphones to full" "$(live)" 100
: >"$T/log"; gpio lo; sleep 1; is "unplug: limit first, speaker second" "$(paste -sd, "$T/log")" "vol 40%,spk on"
gpio hi; sleep 1; vol 30; gpio lo; sleep 1; is "unplug at 30 lands on a stop" "$(live)" 24

# headphones out around a sleep: the fades run as suspend.sh runs them, given the volume from before
loud() { awk '/^spk/ { on = $2 == "on" } /^vol/ { v = $2 + 0 } on && v > 40 { bad = 1 } END { print bad ? "loud" : "safe" }' "$T/log"; }
now() { echo "$(loud) $(cat "$T/spk") $(live) $(cat "$T/v/config-settings-general-volume") $(cat "$T/mute")"; }
asleep() { gpio hi; sleep 1; vol "$1"; : >"$T/log"; lib "VOLUME_RAMP down 0"; }
asleep 100; gpio lo; sleep 1; is "unplug asleep: volume remembered, still silent" "$(now)" "safe on 0 40 1"
lib "ENSURE_AUDIO_OUTPUT 0; VOLUME_RAMP up 100"; is "sensor first, then wake" "$(now)" "safe on 40 40 0"
asleep 100; lib "ENSURE_AUDIO_OUTPUT 0; VOLUME_RAMP up 100"; gpio lo; sleep 1; is "wake first, then sensor" "$(now)" "safe on 40 40 0"
asleep 100; lib "VOLUME_RAMP up 100 5 0.1" & sleep 0.6; gpio lo; wait $!; sleep 1.5; is "unplug during the fade in" "$(now)" "safe on 40 40 0"
gpio hi; sleep 1; vol 100; : >"$T/log"; lib "VOLUME_RAMP down 0 5 0.1" & sleep 0.6; gpio lo; wait $!; sleep 1.5
is "unplug during the fade out" "$(now)" "safe on 0 40 1"; lib "VOLUME_RAMP up 100"; is "and waking after it" "$(now)" "safe on 40 40 0"
# dimmed: the sound is muted but the volume stays where it was
gpio hi; sleep 1; vol 100; : >"$T/log"; echo 1 >"$T/mute"; gpio lo; sleep 1; echo 0 >"$T/mute"
is "unplug while dimmed, then wake" "$(now)" "safe on 40 40 0"
asleep 30; gpio lo; sleep 1; lib "VOLUME_RAMP up 30"; is "30 on headphones wakes at a stop" "$(now)" "safe on 24 24 0"
asleep 0; gpio lo; sleep 1; lib "VOLUME_RAMP up 0"; is "silent before the sleep stays silent" "$(live) $(cat "$T/v/config-settings-general-volume")" "0 0"
asleep 70; lib "VOLUME_RAMP up 70"; is "headphones stay in: volume comes back unchanged" "$(now)" "safe off 70 70 0"
gpio lo; sleep 1
caps 40 60; sleep 60 & S=$!
vol 40; A KID_SHOW $S; is "show at 60: full stays full" "$(live)" 60
gpio hi; sleep 1; A 100; : >"$T/log"; gpio lo; sleep 1; is "unplug in a show: show limit first, speaker second" "$(paste -sd, "$T/log")" "vol 60%,spk on"
kill $S; wait $S 2>/dev/null; sleep 1; is "player crashed: volume comes down by itself" "$(live) $([ -e "$RUN/kid_show" ] && echo left)" "40 "
sleep 60 & S=$!
gpio hi; sleep 1; A KID_SHOW $S; vol 70; kill $S; wait $S 2>/dev/null; sleep 1; is "crash with headphones in: volume kept" "$(live)" 70
gpio lo; sleep 1; caps 40 40
gpio hi; sleep 1; touch "$R/tmp/kid_parent"; gpio lo; sleep 1; is "parent mode: unplug still turns the speaker on" "$(cat "$T/spk")" on
kill $HP
vol 40; A U; is "parent mode: no limit, stock step" "$(live)" 48
rm -f "$R/tmp/kid_parent" "$RUN/headphones"

caps 40 60; sleep 60 & S=$!
vol 40; A KID_SHOW $S; is "show opens: full stays full" "$(live)" 60
is "show stops" "$(walk D 5)" "48 36 24 12 0"
vol 36; A KID_SHOW 0; is "show ends: same place on the bar" "$(live)" 24
vol 40; A KID_SHOW $S; kill $S; wait $S 2>/dev/null; A U; is "player crashed: back to the game limit" "$(live)" 40
touch "$RUN/headphones"; vol 70; A KID_SHOW $$; is "headphones: a show changes nothing" "$(live)" 70
rm -f "$RUN/headphones"; A KID_FIT; is "unplug in a show: show limit" "$(live)" 60; A KID_SHOW 0
echo junk >"$O/share/kid/speaker_max"; vol 90; is "unreadable limit falls back to 40" "$(lib GET_SAVED_AUDIO_VOLUME)" 40; caps 40 40

v config/settings/general/brightness 3; is "brightness up" "$(bwalk U 8)" "10 26 64 128 191 230 230 230"
is "brightness down" "$(bwalk D 8)" "191 128 64 26 10 3 3 3"
B R; is "wake keeps the darkest level" "$(saved)" 3
B 122; is "old 122 becomes 128" "$(saved) $(cat "$T/light")" "128 128"
B 255; is "old 255 becomes 230" "$(saved)" 230
B 10 transient; is "idle dim is not saved" "$(saved) $(cat "$T/light")" "230 10"
B 0; is "0 is not saved" "$(saved)" 230
touch "$R/tmp/kid_parent"; B 255; is "parent mode: full brightness" "$(saved)" 255; rm -f "$R/tmp/kid_parent"

rm -f "$O/config/kidmode"; vol 72; A U; is "no kid mode: stock volume" "$(live)" 80
B 100; is "no kid mode: stock brightness" "$(saved)" 100
is "same brightness list in C" "$(grep -o 'kid_bright_levels\[\] = {[^}]*' "$REPO/common/config/kidmode.h" | sed 's/.*{//; s/,//g')" "$(sed -n 's/^KID_BRIGHT_LEVELS="\(.*\)"/\1/p' "$REPO/kid/limits.sh")"
echo "$((N - BAD)) of $N passed"; [ "$BAD" = 0 ]
