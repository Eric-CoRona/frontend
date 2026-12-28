#!/bin/bash
# Look for the cause of in-game slowdown on a kid card, and copy the game saves to the PC.
#
#   sudo bash ~/muos-build/check-lag.sh          READ-ONLY: both partitions are mounted with -o ro
#   sudo bash ~/muos-build/check-lag.sh --fix    also gives every GBA game folder that has a core
#                                                assignment but no CPU setting muOS's own mGBA value
#                                                ("performance"). Existing settings are left alone.
#
# Why the CPU setting matters: muOS lists mGBA as a "performance" core, but only applies that when
# info/content/GBA/<Game>/core.gov (or <rom>.gov) exists. There is no fallback to the parent
# folder, so a game folder without it runs on the on-demand default (schedutil).
#
# The report and saves go to Documents\muOS-save-backups\<date>-lagcheck\ on the PC.
set -eu
[ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo bash $0" >&2; exit 1; }
FIX=0
case "${1:-}" in
	'') ;;
	--fix) FIX=1 ;;
	*) echo "usage: sudo bash $0 [--fix]" >&2; exit 2 ;;
esac

WIN_HOME=${KID_WIN_HOME:-}
if [ -z "$WIN_HOME" ]; then
	for d in /mnt/c/Users/*/; do [ -d "${d}Downloads/kidmode-2606" ] && WIN_HOME=${d%/}; done
fi
[ -n "$WIN_HOME" ] || { echo "Can't find Downloads/kidmode-2606 under /mnt/c/Users; set KID_WIN_HOME=/mnt/c/Users/<you>." >&2; exit 1; }

# --- find and mount the card ---
PART=""
for dev in $(blkid -c /dev/null -o device -t LABEL=ROOTFS 2>/dev/null || true); do
	[ "$(blkid -c /dev/null -o value -s TYPE "$dev")" = ext4 ] || continue
	[ -z "$PART" ] || { echo "More than one ROOTFS partition found. Stopping." >&2; exit 1; }
	PART=$dev
done
[ -n "$PART" ] || { echo "Card not found. Attach it first: usbipd attach --wsl --busid <BUSID>" >&2; exit 1; }
DISK=/dev/$(lsblk -no PKNAME "$PART")
SIZE_GB=$(($(lsblk -bdno SIZE "$DISK") / 1000000000))
[ "$SIZE_GB" -ge 100 ] && [ "$SIZE_GB" -le 140 ] || { echo "$DISK is not the ~128 GB card. Stopping." >&2; exit 1; }
STOREPART=""
for dev in $(blkid -c /dev/null -o device -t TYPE=exfat 2>/dev/null || true); do
	[ "/dev/$(lsblk -no PKNAME "$dev")" = "$DISK" ] && STOREPART=$dev
done
[ -n "$STOREPART" ] || { echo "No exFAT storage partition on $DISK. Stopping." >&2; exit 1; }

MNT=$(mktemp -d /mnt/kidlag-root.XXXXXX)
STOREMNT=$(mktemp -d /mnt/kidlag-store.XXXXXX)
trap 'sync; for m in "$STOREMNT" "$MNT"; do mountpoint -q "$m" && umount "$m"; rmdir "$m" 2>/dev/null || true; done' EXIT
modprobe exfat 2>/dev/null || true
# noload: never replay the journal, so the card really is untouched
mount -o ro,noload "$PART" "$MNT"
mount -t exfat -o ro "$STOREPART" "$STOREMNT"

# --- checks ---
OPT="$MNT/opt/muos"
CONTENT="$OPT/share/info/content"
PICKLES="$STOREMNT/MUOS/pickles"
DEST="$WIN_HOME/Documents/muOS-save-backups/$(date +%Y-%m-%d_%H%M%S)-lagcheck"
mkdir -p "$DEST"
REPORT="$DEST/report.txt"

value() { if [ -f "$1" ]; then tr -d '\r' <"$1" | head -n 1; else printf '(none)'; fi; }
# The CPU setting muOS would use for a game: <rom>.gov, then the folder's core.gov, then the default
game_governor() { # <content dir> <rom name without extension>
	if [ -f "$1/$2.gov" ]; then value "$1/$2.gov"
	elif [ -f "$1/core.gov" ]; then value "$1/core.gov"
	else printf 'MISSING'; fi
}

MISSING=()
report() {
	echo "Lag check $(date '+%Y-%m-%d %H:%M'), card $DISK, colours: $(value "$OPT/config/kid_palette")"
	echo
	echo "== CPU =="
	echo "default CPU setting:   $(value "$OPT/device/config/cpu/default")"
	echo "CPU cap (cpu_max):     $(value "$OPT/config/danger/cpu_max")"
	echo "idle CPU setting:      $(value "$OPT/config/settings/power/gov_idle")"
	echo "idle display / sleep:  $(value "$OPT/config/settings/power/idle_display") / $(value "$OPT/config/settings/power/idle_sleep")"
	echo "swap / zram:           $(value "$OPT/config/settings/advanced/swapfile") / $(value "$OPT/config/settings/advanced/zramfile")"
	echo "debug log:             $(value "$OPT/config/system/debug_mode")"
	echo
	echo "== Games =="
	local rom rel dir name gov code title crc
	while IFS= read -r -d '' rom; do
		rel=${rom#"$STOREMNT/ROMS/"}
		dir="$CONTENT/$(dirname "$rel")"
		name=$(basename "$rel"); name=${name%.*}
		gov=$(game_governor "$dir" "$name")
		title=$(dd if="$rom" bs=1 skip=160 count=12 2>/dev/null | tr -cd '[:print:]')
		code=$(dd if="$rom" bs=1 skip=172 count=4 2>/dev/null | tr -cd '[:print:]')
		crc=$(python3 -I -c 'import sys,zlib
c=0
with open(sys.argv[1],"rb") as f:
    while b:=f.read(1<<20): c=zlib.crc32(b,c)
print("%08X"%c)' "$rom")
		echo "$rel"
		echo "    CPU setting: $gov"
		echo "    ROM: $title $code, $(($(stat -c %s "$rom") / 1048576)) MB, CRC $crc"
		[ "$code" != BPEE ] || if [ "$crc" = 1F1C08FB ]; then echo "    Emerald: clean original, mGBA's speed-up applies"
		else echo "    Emerald: NOT the original (changed or hacked), mGBA's speed-up is off and it needs more CPU"; fi
		[ "$gov" != MISSING ] || MISSING+=("$dir")
	done < <(find "$STOREMNT/ROMS/GBA" -type f -iname '*.gba' -print0 2>/dev/null | sort -z)
	echo
	echo "== muOS game assignments (GBA) =="
	find "$CONTENT/GBA" -type f 2>/dev/null | sort | while IFS= read -r f; do
		echo "${f#"$CONTENT/"}: $(tr '\r\n' ' |' <"$f")"
	done
	echo
	echo "== Player settings on the card =="
	find "$PICKLES" -type f \( -name '*.ini' -o -name '*.opt' -o -name '*.cfg' -o -name 'performance.csv' \) 2>/dev/null | sort | while IFS= read -r f; do
		echo "--- ${f#"$PICKLES/"}"
		head -n 200 "$f"
	done
	echo
	echo "== Player log lines about speed =="
	grep -rhaE 'Governor|Running content|Content rate|quantum|underran|overran|Vsync|SwapInterval|Core Governor' "$OPT/log" 2>/dev/null | tail -n 200 || true
	echo
	echo "== Sleep and wake history (what woke the device each time) =="
	tail -n 300 "$OPT/log/wake.trace" 2>/dev/null || echo "(none)"
	echo
	echo "== Free space =="
	df -h "$MNT" "$STOREMNT" | sed 's/^/    /'
}
report >"$REPORT"
sed -n '/^== CPU ==/,/^== muOS game/p' "$REPORT" | sed '$d'

# --- the in-game saves (Pickles keeps them in MUOS/pickles/sram) ---
if [ -d "$PICKLES/sram" ]; then
	cp -r "$PICKLES/sram" "$DEST/pickles-sram"
	want=$(cd "$PICKLES/sram" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum)
	got=$(cd "$DEST/pickles-sram" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum)
	[ "$want" = "$got" ] || { echo "The save copy does not match the card. Stopping." >&2; exit 1; }
	echo "Copied $(find "$DEST/pickles-sram" -type f -name '*.srm' | wc -l) game saves to the PC (checked)."
else
	echo "No MUOS/pickles/sram on the card: no in-game saves found."
fi
echo "Report: ${REPORT#"$WIN_HOME/"}"

if [ "${#MISSING[@]}" -eq 0 ]; then
	echo "RESULT: every GBA game has a CPU setting. The missing-setting theory is ruled out."
	exit 0
fi
mapfile -t MISSING < <(printf '%s\n' "${MISSING[@]}" | sort -u)
echo "RESULT: ${#MISSING[@]} GBA game folder(s) have no CPU setting and run on the on-demand default."
if [ "$FIX" = 0 ]; then
	echo "Nothing on the card was changed. To give them full speed: sudo bash $0 --fix"
	exit 0
fi

# --- --fix ---
umount "$MNT"
mount "$PART" "$MNT"
for d in "${MISSING[@]}"; do
	[ -f "$d/core.cfg" ] || { echo "Skipped ${d#"$CONTENT/"}: muOS has no folder assignment there."; continue; }
	[ ! -e "$d/core.gov" ] || continue
	printf 'performance' >"$d/core.gov.kidnew"
	chown --reference="$d/core.cfg" "$d/core.gov.kidnew"
	chmod --reference="$d/core.cfg" "$d/core.gov.kidnew"
	mv -f "$d/core.gov.kidnew" "$d/core.gov"
	[ "$(value "$d/core.gov")" = performance ] || { echo "MISMATCH ${d#"$CONTENT/"}/core.gov" >&2; exit 1; }
	echo "Set full speed for ${d#"$CONTENT/"}"
done
sync
echo "Done. To undo: delete the core.gov files listed above."
