#!/bin/bash
# Read the kid carousel slide timing from the card, READ-ONLY.
# Mounts the card's ROOTFS partition with -o ro, prints /opt/muos/config/kid_slide_perf,
# copies it to Documents\muOS-save-backups\<date>-perf\kid_slide_perf.txt, then unmounts.
# Nothing on the card is changed.
#   sudo bash ~/muos-build/read-perf.sh
set -eu
[ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo bash $0" >&2; exit 1; }

PART=""
for dev in $(blkid -c /dev/null -o device -t LABEL=ROOTFS 2>/dev/null || true); do
	[ "$(blkid -c /dev/null -o value -s TYPE "$dev")" = ext4 ] || continue
	[ -z "$PART" ] || { echo "More than one ROOTFS partition found. Stopping." >&2; exit 1; }
	PART=$dev
done
[ -n "$PART" ] || { echo "Card not found. Attach it first: usbipd attach --wsl --busid <BUSID>" >&2; exit 1; }
DISK=/dev/$(lsblk -no PKNAME "$PART")
SIZE_GB=$(( $(lsblk -bdno SIZE "$DISK") / 1000000000 ))
[ "$SIZE_GB" -ge 100 ] && [ "$SIZE_GB" -le 140 ] || { echo "$DISK is not the ~128 GB card. Stopping." >&2; exit 1; }

MNT=$(mktemp -d /mnt/kidperf.XXXXXX)
trap 'mountpoint -q "$MNT" && umount "$MNT"; rmdir "$MNT" 2>/dev/null || true' EXIT
mount -o ro "$PART" "$MNT"

# Windows home folder (Downloads, Documents): KID_WIN_HOME, or the one user folder under
# /mnt/c/Users that has Downloads/kidmode-2606.
WIN_HOME=${KID_WIN_HOME:-}
if [ -z "$WIN_HOME" ]; then
	for d in /mnt/c/Users/*/; do [ -d "${d}Downloads/kidmode-2606" ] && WIN_HOME=${d%/}; done
fi
[ -n "$WIN_HOME" ] || { echo "Can't find Downloads/kidmode-2606 under /mnt/c/Users; set KID_WIN_HOME=/mnt/c/Users/<you>." >&2; exit 1; }
F="$MNT/opt/muos/config/kid_slide_perf"
if [ ! -f "$F" ]; then
	echo "No kid_slide_perf on the card yet."
	echo "(The picker writes it after 30 slides, or when it exits: starting a game or shutting down.)"
	exit 0
fi

echo "Carousel slide timing:"
sed 's/^/    /' "$F"
DEST="$WIN_HOME/Documents/muOS-save-backups/$(date +%Y-%m-%d_%H%M)-perf"
mkdir -p "$DEST"
cp "$F" "$DEST/kid_slide_perf.txt"
echo "Copied to Documents\\muOS-save-backups\\$(basename "$DEST")\\kid_slide_perf.txt"
