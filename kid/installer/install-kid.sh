#!/bin/bash
# Install kid mode onto a muOS 2606.0 SD card attached to WSL.
#
# What goes where (all staged in Downloads\kidmode-2606, checked against its SHA256SUMS):
#   ROOTFS (ext4)  /opt/muos/frontend/  lib/libmuxcom.so lib/libmuxmod.so muxfrontend muxretro muwarn
#                                       muhotkey (kid idle sleep) muxcharge (kid charging screen)
#                                       muxmedia (Wasabi video player: kid controls and pause screen for Shows)
#                  /opt/muos/script/var/audio.sh   (kid boot volume: third stop, or 0 if it was muted; limits)
#                  /opt/muos/script/device/audio.sh, headphone.sh, bright.sh (kid volume stops and limit,
#                                                   speaker off while headphones are in, kid brightness levels)
#                  /opt/muos/share/kid/limits.sh   (the limits those scripts use)
#                  /opt/muos/share/kid/speaker_max, speaker_max_shows (speaker limit in percent, one number
#                                                   each: games and home screen, shows and movies)
#                  /opt/muos/script/init/S75bluetooth.sh (Bluetooth stays off in kid mode)
#                  /opt/muos/share/kid/sound/*.wav (kid UI sounds)
#                  /opt/muos/script/system/halt.sh (kid mode: save the time to config/kid_clock at shutdown)
#                  /opt/muos/script/init/S99muos.sh (kid mode: move a drained clock forward to kid_clock at boot;
#                                                   start background maintenance 5 s after the first frame)
#                  muOS settings: led=1, network/boot=0, startup=launcher, random_theme=0,
#                                 audio_ready=0 (menu doesn't wait for sound), chime=0,
#                                 power/saver_type=1 if it is 0 (screensaver on)
#                  /opt/muos/share/kid/screensaver.png (kid badge for the DVD-bounce screensaver)
#                  /opt/muos/script/var/theme.sh   (kid shut-down/restart splash in SHOW_SPLASH;
#                                                   staged as os/script/var/theme.sh, stock copy in
#                                                   ~/muos-build/os-stock)
#                                       (libraries first, so a program never runs against an old library)
#                  /opt/muos/share/kid/ shutdown.png reboot.png      (new files, no stock version)
#                  /opt/muos/config/kidmode                          (the kid mode switch)
#                  /opt/muos/config/settings/advanced/led = 1        (power LED on all the time; old value backed up)
#   BOOT (FAT)     /bootlogo.bmp                                     (kid boot splash)
#   storage (exFAT) MUOS/info/catalogue/Nintendo Game Boy Advance/box/<ROM name>.png   (box art)
#
# Safety rules:
#   * Every card file is checked before anything changes. A frontend file must be stock 2606.0,
#     an earlier kid build (~/muos-build/kid-previous.sha256) with its stock backup on the PC, or
#     this build. The boot logo must be a muOS logo (~/muos-build/bootlogo-stock.sha256), an
#     earlier kid logo, or ours. Anything else stops the run with nothing changed.
#   * Stock files are backed up to ~/muos-build/stock-backup and Downloads\kidmode-2606\stock-backup
#     and hash-checked before anything is replaced.
#   * Existing box art with different content is backed up (stock-backup/boxart) before overwrite.
#   * Files are written to a temp name and renamed; owner and mode match the original on ext4.
#
# Note: installing or changing a muOS theme rewrites bootlogo.bmp (theme.sh UPDATE_BOOTLOGO);
# re-run this script afterwards to put the kid logo back.
#
# Before running: pass the USB card reader into WSL with usbipd-win (admin PowerShell):
#   usbipd list                       (find the reader's BUSID)
#   usbipd bind --busid <BUSID>       (once)
#   usbipd attach --wsl --busid <BUSID>
# (wsl --mount does not work for USB card readers.)
# Then, in Ubuntu:
#   sudo bash ~/muos-build/install-kid.sh
# Afterwards: usbipd detach --busid <BUSID>
#
#   sudo bash ~/muos-build/install-kid.sh --restore      back to stock: stock files and logo back,
#                                                        share/kid and our box art removed (backed-up
#                                                        box art put back), switch removed
#   sudo bash ~/muos-build/install-kid.sh --kidmode-off  only removes the switch
#
# Screen fix (its own option; a normal install never applies it, only says whether it is on):
#   sudo bash ~/muos-build/install-kid.sh --screen60        RG34XX-H panel at 60 Hz instead of 106.6
#   sudo bash ~/muos-build/install-kid.sh --restore-screen  undo it (--restore does this too)
#   muOS 2606.0 asks for a pixel clock the display PLL can't make. --screen60 changes the same two
#   device tree values as muOS 2612 (lcd_dclk_freq 27 -> 54, lcd_ht 840 -> 1679) and the checksum:
#   5 bytes in the boot package, which sits in raw space before the first partition (sectors 32800
#   to 35359). Only the exact 2606.0 boot package is ever changed. It is backed up to
#   stock-backup/screen first, and read back from the card afterwards; if that doesn't match, the
#   original is put back. It also sets device/config/screen/refresh from 59.968 to 60.004.
#   (Don't use muOS 2612's own boot package file: it also changes the button poll-interval.)
#
# Profiles (one per child / SD card). Without --profile everything is as above (the first card).
#   sudo bash ~/muos-build/install-kid.sh --profile lucy [--restore|--kidmode-off]
#     staging   Downloads\kidmode-<profile>           (instead of Downloads\kidmode-2606)
#     backups   ~/muos-build/profiles/<profile>/      (stock-backup/, kid-previous.sha256)
#     saves     Documents\muOS-save-backups\<profile>\
#   A profile also writes its name to /opt/muos/config/kid_palette (the kid UI colours);
#   --restore removes it. A profile's staging may also hold covers/ (used instead of boxart/) and roms/<Game>/<file>
#   (copied to ROMS/GBA/<Game>/ on the card; never overwrites a different file; --restore
#   leaves the games on the card).
#
# Shows (any staging, made by make-shows.sh): shows/<Show>/<episode>.mp4 and shows/<Movie>.mp4 go to
#   ROMS/Shows/ on the card (never overwrites a different file; --restore leaves them), shows-covers/*.png
#   to MUOS/info/catalogue/Shows/box/, shows-previews/*.png (85x48 episode list thumbnails) to
#   MUOS/info/catalogue/Shows/preview/. If the staging has shows-core.cfg, it is written as the muOS
#   folder core assignment for ROMS/Shows and every show folder (/opt/muos/share/info/content/Shows[/<Show>]/core.cfg),
#   so A plays a video straight away. Likewise roms-core.cfg for each ROMS/GBA/<Game> folder this
#   script installs games into. An existing different assignment is left alone (muOS wrote it).
#
# Every run (install, --restore, --kidmode-off) first copies MUOS/save and MUOS/pickles/sram (where
# the in-game saves really are) to Documents\muOS-save-backups\<date> and stops if that backup
# cannot be verified.
#
# CPU: muOS runs mGBA at "performance" only if the game's own content folder has a core.gov, so an
# install adds it to every GBA folder that has a core.cfg and no CPU setting. Existing ones stay.

set -eu

[ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo bash $0" >&2; exit 1; }

MODE=install
PROFILE=""
while [ $# -gt 0 ]; do
	case "$1" in
		--profile) [ $# -ge 2 ] || { echo "--profile needs a name" >&2; exit 2; }; PROFILE=$2; shift 2 ;;
		--profile=*) PROFILE=${1#--profile=}; shift ;;
		install | --restore | --kidmode-off | --screen60 | --restore-screen) MODE=$1; shift ;;
		*) echo "usage: sudo bash $0 [--profile NAME] [--restore|--kidmode-off|--screen60|--restore-screen]" >&2; exit 2 ;;
	esac
done
case "$PROFILE" in
	'') ;;
	*[!a-z0-9_-]*) echo "Profile names use a-z, 0-9, - and _ only." >&2; exit 2 ;;
esac
shopt -s nullglob

USER_HOME=$(getent passwd "${SUDO_USER:-root}" | cut -d: -f6)
if [ -n "$PROFILE" ]; then
	STAGE_NAME="kidmode-$PROFILE"
	PROFILE_DIR="$USER_HOME/muos-build/profiles/$PROFILE"
else
	STAGE_NAME="kidmode-2606"
	PROFILE_DIR="$USER_HOME/muos-build"
fi
# Windows home folder (Downloads, Documents): KID_WIN_HOME, or the one user folder under
# /mnt/c/Users that has Downloads/<staging folder>.
WIN_HOME=${KID_WIN_HOME:-}
if [ -z "$WIN_HOME" ]; then
	for d in /mnt/c/Users/*/; do [ -d "${d}Downloads/$STAGE_NAME" ] && WIN_HOME=${d%/}; done
fi
[ -n "$WIN_HOME" ] || { echo "Can't find Downloads/$STAGE_NAME under /mnt/c/Users; set KID_WIN_HOME=/mnt/c/Users/<you>." >&2; exit 1; }
NEW="$WIN_HOME/Downloads/$STAGE_NAME"
[ -d "$NEW" ] || { echo "No staging folder $NEW" >&2; exit 1; }
STOCK_REF="$USER_HOME/muos-image/stock-frontend/frontend"
OS_STOCK_REF="$USER_HOME/muos-build/os-stock"
BACKUP="$PROFILE_DIR/stock-backup"
WIN_BACKUP="$NEW/stock-backup"
PREVIOUS="$PROFILE_DIR/kid-previous.sha256"
BOOTLOGO_STOCK="$USER_HOME/muos-build/bootlogo-stock.sha256"
MNT=/mnt/muos-root
BOOTMNT=/mnt/muos-boot
STOREMNT=/mnt/muos-store
FILES="lib/libmuxcom.so lib/libmuxmod.so muxfrontend muxretro muxmedia muwarn muhotkey muxcharge os/script/var/theme.sh os/script/var/audio.sh os/script/init/S75bluetooth.sh os/script/system/halt.sh os/script/init/S99muos.sh os/script/device/audio.sh os/script/device/headphone.sh os/script/device/bright.sh"
# Everything staged under share-kid/ (splash images and sound/*.wav), as paths relative to share/kid
SHARE_FILES=$(cd "$NEW/share-kid" 2>/dev/null && find . -type f | sed 's|^\./||' | sort)
BOX_REL="MUOS/info/catalogue/Nintendo Game Boy Advance/box"
# Covers: covers/ if the staging has one, else boxart/ (the first card's layout)
BOXSRC="$NEW/boxart"
[ -d "$NEW/covers" ] && BOXSRC="$NEW/covers"
# Games: roms/<Game>/<file> in the staging go to ROMS/GBA/<Game>/<file> on the card
ROMSRC="$NEW/roms"
ROM_REL="ROMS/GBA"
# (an array: game file names contain spaces)
ROM_FILES=()
[ -d "$ROMSRC" ] && mapfile -t ROM_FILES < <(cd "$ROMSRC" && find . -type f | sed 's|^\./||' | sort)
# Shows: shows/<Show>/<file> and shows/<Movie> go to ROMS/Shows/; covers to the Shows catalogue
SHOWSRC="$NEW/shows"
SHOW_REL="ROMS/Shows"
SHOWCOVSRC="$NEW/shows-covers"
SHOWBOX_REL="MUOS/info/catalogue/Shows/box"
SHOW_FILES=()
[ -d "$SHOWSRC" ] && mapfile -t SHOW_FILES < <(cd "$SHOWSRC" && find . -type f ! -name '*.part' | sed 's|^\./||' | sort)
SHOWCOV_FILES=()
[ -d "$SHOWCOVSRC" ] && mapfile -t SHOWCOV_FILES < <(cd "$SHOWCOVSRC" && find . -maxdepth 1 -type f -name '*.png' | sed 's|^\./||' | sort)
SHOWPRESRC="$NEW/shows-previews"
SHOWPRE_REL="MUOS/info/catalogue/Shows/preview"
SHOWPRE_FILES=()
[ -d "$SHOWPRESRC" ] && mapfile -t SHOWPRE_FILES < <(cd "$SHOWPRESRC" && find . -maxdepth 1 -type f -name '*.png' | sed 's|^\./||' | sort)
# Folder core assignments (muOS info/content/<folder under ROMS>/core.cfg), relative folder names
CORE_DIRS=()
if [ -f "$NEW/shows-core.cfg" ] && [ "${#SHOW_FILES[@]}" -gt 0 ]; then
	CORE_DIRS+=("Shows")
	for r in "${SHOW_FILES[@]}"; do case "$r" in */*) CORE_DIRS+=("Shows/${r%/*}") ;; esac; done
fi
if [ -f "$NEW/roms-core.cfg" ]; then
	for r in "${ROM_FILES[@]}"; do case "$r" in */*) CORE_DIRS+=("GBA/${r%/*}") ;; esac; done
fi
[ "${#CORE_DIRS[@]}" -eq 0 ] || mapfile -t CORE_DIRS < <(printf '%s
' "${CORE_DIRS[@]}" | sort -u)
core_src() { case "$1" in Shows | Shows/*) printf '%s' "$NEW/shows-core.cfg" ;; *) printf '%s' "$NEW/roms-core.cfg" ;; esac; }

# Where a FILES entry lives on the card and where its stock 2606.0 copy is kept on the PC.
# Entries starting with os/ are muOS system files under /opt/muos (e.g. os/script/var/theme.sh).
card() { case "$1" in os/*) printf '%s' "$MNT/opt/muos/${1#os/}" ;; *) printf '%s' "$FE/$1" ;; esac; }
stock() { case "$1" in os/*) printf '%s' "$OS_STOCK_REF/${1#os/}" ;; *) printf '%s' "$STOCK_REF/$1" ;; esac; }

case "$MODE" in
	install|--restore|--kidmode-off|--screen60|--restore-screen) ;;
	*) echo "usage: sudo bash $0 [--profile NAME] [--restore|--kidmode-off|--screen60|--restore-screen]" >&2; exit 2 ;;
esac
[ -z "$PROFILE" ] || echo "Profile: $PROFILE (staging $STAGE_NAME, backups $PROFILE_DIR)"

# --- find the card's partitions -----------------------------------------------
# blkid reads labels straight from the disk (WSL has no udev database for lsblk to use)
find_part() { # <label or -> <fstype> <disk or ->
	local found="" dev
	for dev in $(blkid -c /dev/null -o device -t TYPE="$2" 2>/dev/null || true); do
		[ "$1" = - ] || [ "$(blkid -c /dev/null -o value -s LABEL "$dev")" = "$1" ] || continue
		[ "$3" = - ] || [ "/dev/$(lsblk -no PKNAME "$dev")" = "$3" ] || continue
		[ -z "$found" ] || { echo "More than one $2 partition labelled $1. Stopping." >&2; exit 1; }
		found=$dev
	done
	printf '%s' "$found"
}
PART=$(find_part ROOTFS ext4 -)
if [ -z "$PART" ]; then
	echo "No ext4 partition labelled ROOTFS found." >&2
	lsblk -o NAME,SIZE,LABEL,FSTYPE,MOUNTPOINTS >&2
	echo "Is the reader attached with: usbipd attach --wsl --busid <BUSID> ?" >&2
	exit 1
fi
DISK=/dev/$(lsblk -no PKNAME "$PART")
SIZE_GB=$(( $(lsblk -bdno SIZE "$DISK") / 1000000000 ))
echo "Card: $DISK (${SIZE_GB} GB), root partition $PART"
if [ "$SIZE_GB" -lt 100 ] || [ "$SIZE_GB" -gt 140 ]; then
	echo "That disk is not the ~128 GB card. Stopping." >&2
	exit 1
fi
BOOTPART=$(find_part BOOT vfat "$DISK")
[ -n "$BOOTPART" ] || { echo "No FAT partition labelled BOOT on $DISK. Stopping." >&2; exit 1; }
STOREPART=$(find_part - exfat "$DISK")
[ -n "$STOREPART" ] || { echo "No exFAT storage partition on $DISK. Stopping." >&2; exit 1; }
echo "Boot partition $BOOTPART, storage partition $STOREPART"

modprobe exfat 2>/dev/null || true
mkdir -p "$MNT" "$BOOTMNT" "$STOREMNT"
mountpoint -q "$MNT" || mount "$PART" "$MNT"
mountpoint -q "$BOOTMNT" || mount -t vfat "$BOOTPART" "$BOOTMNT"
mountpoint -q "$STOREMNT" || mount -t exfat "$STOREPART" "$STOREMNT"
trap 'sync; for m in "$STOREMNT" "$BOOTMNT" "$MNT"; do mountpoint -q "$m" && umount "$m" && echo "Unmounted $m."; done' EXIT

FE="$MNT/opt/muos/frontend"
CFG="$MNT/opt/muos/config"
SHARE="$MNT/opt/muos/share"
KIDDIR="$SHARE/kid"
BL="$BOOTMNT/bootlogo.bmp"
BOX="$STOREMNT/$BOX_REL"
SHOWBOX="$STOREMNT/$SHOWBOX_REL"
SHOWPRE="$STOREMNT/$SHOWPRE_REL"
CONTENT="$SHARE/info/content"
for f in $FILES; do
	[ -f "$(card "$f")" ] || { echo "$PART does not look like a muOS root filesystem (no /opt/muos/frontend/$f)." >&2; exit 1; }
done
[ -d "$CFG" ] && [ -d "$SHARE" ] || { echo "No /opt/muos/config or /opt/muos/share on $PART." >&2; exit 1; }
[ -f "$BL" ] || { echo "No bootlogo.bmp on the BOOT partition." >&2; exit 1; }
[ -d "$STOREMNT/MUOS" ] || { echo "No MUOS folder on the storage partition." >&2; exit 1; }

# --- back up the game saves first (every run, before anything on the card changes) ---
# Same layout as Backup-Saves.ps1: Documents\muOS-save-backups\<yyyy-MM-dd_HHmm>\save\...,
# every file hash-checked, newest 30 kept. Read-only on the card. A failed backup stops the run.
SAVE_BACKUP_ROOT=${KID_SAVE_BACKUP_ROOT:-$WIN_HOME/Documents/muOS-save-backups${PROFILE:+/$PROFILE}}
backup_saves() {
	# <folder on the card>=<folder in the backup>. Pickles (muxretro) keeps the in-game saves in
	# pickles/sram; MUOS/save only holds saves from RetroArch and other emulators.
	local pairs="save=save pickles/sram=pickles-sram" stamp dest n=2 kv src out want got count=0 found=0
	SAVE_BACKUP_DEST=""
	for kv in $pairs; do [ -d "$STOREMNT/MUOS/${kv%%=*}" ] && found=1; done
	if [ "$found" = 0 ]; then
		echo "No save folders on the card yet; no saves to back up"
		return 0
	fi
	stamp=$(date +%Y-%m-%d_%H%M)
	dest="$SAVE_BACKUP_ROOT/$stamp"
	while [ -e "$dest" ]; do dest="$SAVE_BACKUP_ROOT/$stamp-$n"; n=$((n + 1)); done
	mkdir -p "$dest" || return 1
	for kv in $pairs; do
		src="$STOREMNT/MUOS/${kv%%=*}"; out="$dest/${kv#*=}"
		[ -d "$src" ] || continue
		cp -r "$src" "$out" || return 1
		# every file copied byte-for-byte?
		want=$(cd "$src" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum)
		got=$(cd "$out" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum)
		[ "$want" = "$got" ] || return 1
		count=$((count + $(find "$src" -type f | wc -l)))
	done
	SAVE_BACKUP_DEST=$dest
	echo "Backed up $count save files to ${dest#$WIN_HOME/}"
	[ "$count" -gt 0 ] || echo "WARNING: the save folders on the card are empty, so nothing was backed up." >&2
	# keep the newest 30 dated backups
	find "$SAVE_BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -regextype posix-extended \
		-regex '.*/[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{4}(-[0-9]+)?' -printf '%f\n' |
		sort -r | tail -n +31 | while IFS= read -r old; do rm -rf "${SAVE_BACKUP_ROOT:?}/$old"; done
	return 0
}
backup_saves || { echo "Save backup failed. Stopping before anything on the card changes." >&2; exit 1; }

# --- carousel slide timing (written once per boot by the picker, first 30 slides) ---
# Shown and copied to the PC on every run (read-only here); an install removes it afterwards so
# the next boot measures fresh, and --restore removes it like kid_clock.
PERF_FILE="$MNT/opt/muos/config/kid_slide_perf"
if [ -f "$PERF_FILE" ]; then
	echo "Carousel slide timing from the card:"
	sed 's/^/    /' "$PERF_FILE"
	perf_dest=${SAVE_BACKUP_DEST:-$SAVE_BACKUP_ROOT/$(date +%Y-%m-%d_%H%M)-perf}
	mkdir -p "$perf_dest" && cp "$PERF_FILE" "$perf_dest/kid_slide_perf.txt" &&
		echo "Copied it to ${perf_dest#$WIN_HOME/}/kid_slide_perf.txt"
fi

# A missing file never matches anything (each gets its own marker instead of an empty hash)
sha() { if [ -f "$1" ]; then sha256sum "$1" | cut -d' ' -f1; else printf 'missing:%s' "$1"; fi; }
listed() { grep -q "^$(sha "$1") " "$2" 2>/dev/null; } # <file> <hash list>
is_stock() { [ "$(sha "$(card "$1")")" = "$(sha "$(stock "$1")")" ]; }
# Box art we have ever staged (this build's SHA256SUMS or an earlier one recorded in kid-previous)
is_our_box() { listed "$1" "$NEW/SHA256SUMS" || listed "$1" "$PREVIOUS"; }

# ext4: keep owner and mode of the file being replaced; temp file + rename
put() {
	local src=$1 f=$2
	install -o "$(stat -c %u "$(card "$f")")" -g "$(stat -c %g "$(card "$f")")" -m "$(stat -c %a "$(card "$f")")" \
		"$src" "$(card "$f").kidnew"
	mv -f "$(card "$f").kidnew" "$(card "$f")"
}
# FAT/exFAT: no owner or mode; temp file + rename
put_plain() { cp "$1" "$2.kidnew" && mv -f "$2.kidnew" "$2"; }

# muOS settings kid mode changes (one-line files under /opt/muos/config). The first install
# backs up each original value to stock-backup/config/<key with / as ->; --restore writes it back.
#   settings/advanced/led=1            power LED on the whole time (launch.sh writes it to work_led)
#   settings/network/boot=0            no Wi-Fi connection at boot (S02network.sh CONNECT_ON_BOOT)
#   settings/general/startup=launcher  nothing resumes before the kid picker (frontend.sh)
#   settings/advanced/random_theme=0   no random theme at shutdown (halt.sh), keeps the kid boot logo
#   settings/advanced/audio_ready=0    the menu loads while the sound is being set up (about 1.5 s faster boot)
#   settings/general/chime=0           no start-up chime
KID_SETTINGS="settings/advanced/led=1 settings/network/boot=0 settings/general/startup=launcher settings/advanced/random_theme=0 settings/advanced/audio_ready=0 settings/general/chime=0"
# Settings only switched on when they are off (0); another choice the parent made is kept.
#   settings/power/saver_type=1        screensaver on (DVD bounce with the kid badge, share/kid/screensaver.png)
KID_SETTINGS_IF_OFF="settings/power/saver_type=1"
setting_backup() { printf '%s' "$BACKUP/config/$(printf '%s' "$1" | tr '/' '-')"; }
set_setting() { # <key> <value>: rewrite the one-line setting, keeping its owner and mode
	local f="$CFG/$1"
	printf '%s' "$2" >"$f.kidnew"
	chown --reference="$f" "$f.kidnew"
	chmod --reference="$f" "$f.kidnew"
	mv -f "$f.kidnew" "$f"
}

# --- screen fix: RG34XX-H panel at 60 Hz (see the top of this file) ---------------
SCREEN_ORIG=a124aec8478e8d0e7f7fe9590a0d96b879e54d21c6c6d96989f94d8b8ac5567c # 2606.0 boot package
SCREEN_60HZ=bf4d9d800281a49f30a307880b547d2499c9d691c0996d9010b05b0b2fb41271 # the same, 5 bytes changed
SCREEN_BYTES=1310720
SCREEN_BAK="$BACKUP/screen/boot-package-2606.bin"
SCREEN_CFG="$MNT/opt/muos/device/config/screen/refresh"
SCREEN_CFG_BAK="$BACKUP/config/device-screen-refresh"
# Sectors 32800-35359 in 4 KiB blocks. Read past the PC's cache, so a check sees the card itself.
screen_read() { # <output file>
	dd if="$DISK" of="$1" bs=4096 skip=4100 count=320 iflag=direct status=none && [ "$(stat -c %s "$1")" = "$SCREEN_BYTES" ]
}
screen_patch() { # <file>: the checksum (2 bytes), lcd_dclk_freq (1) and lcd_ht (2), as offset:octal value
	local b
	for b in 22:072 23:242 1226167:066 1226278:006 1226279:217; do
		printf "\\${b#*:}" | dd of="$1" bs=1 seek="${b%%:*}" conv=notrunc status=none || return 1
	done
}
# SCREEN_STATE: original, 60hz, partial (an interrupted write: only our 5 bytes differ), unknown,
# or unreadable. Changes nothing.
screen_check() {
	local t
	SCREEN_STATE=unreadable
	[ -n "${DISK:-}" ] || return 0
	t=$(mktemp)
	if screen_read "$t"; then
		case "$(sha "$t")" in
			"$SCREEN_ORIG") SCREEN_STATE=original ;;
			"$SCREEN_60HZ") SCREEN_STATE=60hz ;;
			*)
				SCREEN_STATE=unknown
				if screen_patch "$t" && [ "$(sha "$t")" = "$SCREEN_60HZ" ]; then SCREEN_STATE=partial; fi
				;;
		esac
	fi
	rm -f "$t"
}
screen_write() { # <file> <state it must read back as>
	dd if="$1" of="$DISK" bs=4096 seek=4100 conv=notrunc,fsync status=none || true
	sync
	screen_check
	[ "$SCREEN_STATE" = "$2" ]
}
screen_put_back() { # the original from the PC backup, checked; up to 3 tries
	local n
	[ "$(sha "$SCREEN_BAK")" = "$SCREEN_ORIG" ] || { echo "The boot package backup is missing or wrong: $SCREEN_BAK" >&2; return 1; }
	for n in 1 2 3; do screen_write "$SCREEN_BAK" original && return 0; done
	echo "THE CARD'S BOOT PACKAGE IS DAMAGED and could not be put back; the console may not start from this card." >&2
	echo "Leave the card in the reader and run --restore-screen again. If that refuses, write the original by hand:" >&2
	echo "  sudo dd if='$SCREEN_BAK' of=$DISK bs=4096 seek=4100 conv=notrunc,fsync" >&2
	return 1
}
screen_cfg_put() { # <file>: replace the refresh setting, keeping its owner and mode
	cp "$1" "$SCREEN_CFG.kidnew"
	chown --reference="$SCREEN_CFG" "$SCREEN_CFG.kidnew"
	chmod --reference="$SCREEN_CFG" "$SCREEN_CFG.kidnew"
	mv -f "$SCREEN_CFG.kidnew" "$SCREEN_CFG"
}
# Can the fix be undone? Checked before --restore and --restore-screen change anything.
screen_can_restore() {
	case "$SCREEN_STATE" in 60hz | partial) ;; *) return 0 ;; esac
	[ "$(sha "$SCREEN_BAK")" = "$SCREEN_ORIG" ] || { echo "The screen fix is on but there is no good backup in $SCREEN_BAK. Nothing changed." >&2; return 1; }
}
screen_restore() {
	local cur
	case "$SCREEN_STATE" in
		original) echo "Screen fix: not on, boot package already original" ;;
		60hz | partial)
			screen_put_back || return 1
			echo "Restored the original boot package (screen fix off)"
			;;
		*) echo "Screen fix: boot package $SCREEN_STATE, left alone" ;;
	esac
	cur=$(cat "$SCREEN_CFG" 2>/dev/null || true)
	if [ "$cur" = 60.004 ] && [ -f "$SCREEN_CFG_BAK" ]; then
		screen_cfg_put "$SCREEN_CFG_BAK"
		[ "$(sha "$SCREEN_CFG")" = "$(sha "$SCREEN_CFG_BAK")" ] || { echo "MISMATCH restoring screen/refresh" >&2; return 1; }
		echo "Restored screen/refresh to $(cat "$SCREEN_CFG")"
	elif [ "$cur" = 60.004 ]; then
		echo "screen/refresh is 60.004 but there is no backup of it, left alone"
	fi
	return 0
}
screen_report() {
	case "$SCREEN_STATE" in
		60hz) echo "Screen fix (60 Hz): ON (screen/refresh $(cat "$SCREEN_CFG" 2>/dev/null || echo missing))" ;;
		original) echo "Screen fix (60 Hz): off" ;;
		partial) echo "WARNING: the screen fix is only half written. Run this script with --restore-screen before using the card." >&2 ;;
		*) echo "Screen fix (60 Hz): can't tell (boot package $SCREEN_STATE), left alone" ;;
	esac
}

if [ "$MODE" = "--screen60" ]; then
	screen_check
	case "$SCREEN_STATE" in
		original)
			for d in "$BACKUP" "$WIN_BACKUP"; do
				b="$d/screen/boot-package-2606.bin"
				if [ "$(sha "$b")" != "$SCREEN_ORIG" ]; then
					mkdir -p "$d/screen"
					screen_read "$b" || true
				fi
				[ "$(sha "$b")" = "$SCREEN_ORIG" ] || { echo "Backup of the boot package did not verify ($b). Stopping, nothing changed." >&2; exit 1; }
			done
			echo "Original boot package is backed up on the PC"
			t=$(mktemp)
			cp "$SCREEN_BAK" "$t"
			screen_patch "$t" || true
			[ "$(sha "$t")" = "$SCREEN_60HZ" ] || { rm -f "$t"; echo "The patched boot package has the wrong hash. Stopping, nothing changed." >&2; exit 1; }
			if screen_write "$t" 60hz; then
				rm -f "$t"
				echo "Installed the screen fix, read back and VERIFIED"
			else
				rm -f "$t"
				echo "The screen fix did not verify after writing (boot package $SCREEN_STATE). Putting the original back." >&2
				if [ "$SCREEN_STATE" = original ] || screen_put_back; then
					echo "The original boot package is on the card and VERIFIED. The screen fix is off." >&2
				fi
				exit 1
			fi
			;;
		60hz) echo "The screen fix is already on the card" ;;
		partial)
			echo "The screen fix is only half written on this card. Run --restore-screen first. Nothing changed." >&2
			exit 1
			;;
		*)
			echo "The card's boot package is not the muOS 2606.0 one ($SCREEN_STATE). Stopping, nothing changed." >&2
			exit 1
			;;
	esac
	cur=$(cat "$SCREEN_CFG" 2>/dev/null || true)
	case "$cur" in
		59.968)
			for b in "$SCREEN_CFG_BAK" "$WIN_BACKUP/config/device-screen-refresh"; do
				mkdir -p "$(dirname "$b")"
				cp "$SCREEN_CFG" "$b"
				[ "$(sha "$b")" = "$(sha "$SCREEN_CFG")" ] || { echo "Backup of screen/refresh did not verify; it stays at 59.968." >&2; exit 1; }
			done
			t=$(mktemp)
			echo 60.004 >"$t"
			screen_cfg_put "$t"
			rm -f "$t"
			[ "$(cat "$SCREEN_CFG")" = 60.004 ] || { echo "MISMATCH screen/refresh" >&2; exit 1; }
			echo "Set screen/refresh = 60.004 (was 59.968, backed up)"
			;;
		60.004) echo "screen/refresh is already 60.004" ;;
		*) echo "screen/refresh is '${cur:-missing}', not 59.968; left alone" ;;
	esac
	chown -R "${SUDO_USER:-root}": "$BACKUP"
	sync
	screen_report
	exit 0
fi

if [ "$MODE" = "--restore-screen" ]; then
	screen_check
	case "$SCREEN_STATE" in
		unknown | unreadable)
			echo "The card's boot package is not one this script knows ($SCREEN_STATE). Stopping, nothing changed." >&2
			exit 1
			;;
	esac
	screen_can_restore || exit 1
	screen_restore || exit 1
	sync
	screen_report
	exit 0
fi

if [ "$MODE" = "--kidmode-off" ]; then
	rm -f "$CFG/kidmode"
	echo "Kid mode switch removed."
	exit 0
fi

if [ "$MODE" = "--restore" ]; then
	# Check everything first, change nothing unless every part can be restored
	for f in $FILES; do
		is_stock "$f" && continue
		[ -f "$BACKUP/$f" ] || { echo "$f is not stock and there is no backup in $BACKUP. Nothing changed." >&2; exit 1; }
		[ "$(sha "$BACKUP/$f")" = "$(sha "$(stock "$f")")" ] || { echo "Backup of $f is not the stock 2606.0 file. Nothing changed." >&2; exit 1; }
	done
	if ! listed "$BL" "$BOOTLOGO_STOCK"; then
		[ -f "$BACKUP/bootlogo.bmp" ] || { echo "bootlogo.bmp is not a muOS logo and there is no backup. Nothing changed." >&2; exit 1; }
		listed "$BACKUP/bootlogo.bmp" "$BOOTLOGO_STOCK" || { echo "Backup of bootlogo.bmp is not a known muOS logo. Nothing changed." >&2; exit 1; }
	fi
	screen_check
	screen_can_restore || exit 1

	for f in $FILES; do
		if is_stock "$f"; then echo "$f: already stock"; continue; fi
		put "$BACKUP/$f" "$f"
		if is_stock "$f"; then echo "Restored $f"; else echo "MISMATCH restoring $f" >&2; exit 1; fi
	done
	if listed "$BL" "$BOOTLOGO_STOCK"; then
		echo "bootlogo.bmp: already a muOS logo"
	else
		put_plain "$BACKUP/bootlogo.bmp" "$BL"
		if [ "$(sha "$BL")" = "$(sha "$BACKUP/bootlogo.bmp")" ]; then echo "Restored bootlogo.bmp"; else echo "MISMATCH restoring bootlogo.bmp" >&2; exit 1; fi
	fi
	# share/kid only ever held our files: remove them and the folder
	for s in $SHARE_FILES; do [ -e "$KIDDIR/$s" ] && rm -f "$KIDDIR/$s" && echo "Removed share/kid/$s"; done
	[ -d "$KIDDIR/sound" ] && rmdir "$KIDDIR/sound" 2>/dev/null && echo "Removed share/kid/sound"
	[ -d "$KIDDIR" ] && rmdir "$KIDDIR" 2>/dev/null && echo "Removed share/kid"
	[ -d "$KIDDIR" ] && echo "share/kid kept: it holds files this script did not put there"
	# Box art: put backed-up originals back, remove the ones we added
	if [ -d "$BOX" ]; then
		for b in "$BOXSRC"/*.png; do
			n=$(basename "$b")
			[ -f "$BOX/$n" ] || continue
			if [ -f "$BACKUP/boxart/$n" ]; then
				put_plain "$BACKUP/boxart/$n" "$BOX/$n"; echo "Restored box art $n"
			elif is_our_box "$BOX/$n"; then
				rm -f "$BOX/$n"; echo "Removed box art $n"
			else
				echo "Box art $n is not ours, left alone"
			fi
		done
	fi
	# Show covers we added: removed (videos stay on the card, like games)
	for c in "${SHOWCOV_FILES[@]}"; do
		t="$SHOWBOX/$c"
		[ -f "$t" ] || continue
		if is_our_box "$t"; then rm -f "$t"; echo "Removed show cover $c"; else echo "Show cover $c is not ours, left alone"; fi
	done
	for c in "${SHOWPRE_FILES[@]}"; do
		t="$SHOWPRE/$c"
		[ -f "$t" ] || continue
		if is_our_box "$t"; then rm -f "$t"; echo "Removed episode preview $c"; else echo "Episode preview $c is not ours, left alone"; fi
	done
	# Folder core assignments we wrote (identical to the staged one): removed
	for d in "${CORE_DIRS[@]}"; do
		t="$CONTENT/$d/core.cfg"
		if [ -f "$t" ] && [ "$(sha "$t")" = "$(sha "$(core_src "$d")")" ]; then
			rm -f "$t"
			echo "Removed core assignment $d"
			# the CPU setting we added with it (muOS's own assignments keep theirs)
			g="$CONTENT/$d/core.gov"
			[ "$(cat "$g" 2>/dev/null)" != performance ] || rm -f "$g"
		fi
	done
	# Power LED setting back to what it was before the first install
	# muOS settings back to what they were before the first install
	for kv in $KID_SETTINGS $KID_SETTINGS_IF_OFF; do
		k=${kv%%=*}; b=$(setting_backup "$k")
		if [ -f "$b" ] && [ -f "$CFG/$k" ]; then
			set_setting "$k" "$(cat "$b")"
			echo "Restored $k to $(cat "$CFG/$k")"
		fi
	done
	rm -f "$CFG/kidmode" "$CFG/kid_clock" "$CFG/kid_slide_perf" "$CFG/kid_palette"
	screen_restore || exit 1
	sync
	echo "Back to stock: files and boot logo restored, kid extras removed, kid mode switch removed."
	exit 0
fi

# --- install: check the staged files -------------------------------------------
for f in $FILES bootlogo.bmp; do
	grep -qF "  $f" "$NEW/SHA256SUMS" || { echo "$f is not listed in $NEW/SHA256SUMS." >&2; exit 1; }
done
for s in $SHARE_FILES; do
	grep -qF "  share-kid/$s" "$NEW/SHA256SUMS" || { echo "share-kid/$s is not listed in $NEW/SHA256SUMS." >&2; exit 1; }
done
(cd "$NEW" && sha256sum -c --quiet SHA256SUMS) || { echo "Kid-mode files in $NEW fail their SHA-256 check." >&2; exit 1; }

# --- check every card file before changing anything ----------------------------
for f in $FILES; do
	if [ "$(sha "$(card "$f")")" = "$(sha "$NEW/$f")" ]; then
		echo "$f: this kid-mode build is already on the card"
	elif is_stock "$f"; then
		echo "$f: stock 2606.0"
	elif listed "$(card "$f")" "$PREVIOUS"; then
		[ -f "$BACKUP/$f" ] || { echo "$f is an earlier kid-mode build but there is no stock backup in $BACKUP. Stopping, nothing changed." >&2; exit 1; }
		echo "$f: earlier kid-mode build (stock backup already on the PC)"
	else
		echo "$f on the card is neither stock 2606.0 nor a known kid-mode build. Stopping, nothing changed." >&2
		exit 1
	fi
done
if [ "$(sha "$BL")" = "$(sha "$NEW/bootlogo.bmp")" ]; then
	echo "bootlogo.bmp: this kid-mode logo is already on the card"
elif listed "$BL" "$BOOTLOGO_STOCK"; then
	echo "bootlogo.bmp: muOS logo"
elif listed "$BL" "$PREVIOUS"; then
	[ -f "$BACKUP/bootlogo.bmp" ] || { echo "bootlogo.bmp is an earlier kid-mode logo but there is no backup. Stopping, nothing changed." >&2; exit 1; }
	echo "bootlogo.bmp: earlier kid-mode logo (muOS logo backup already on the PC)"
else
	echo "bootlogo.bmp on the card is not a known muOS or kid-mode logo. Stopping, nothing changed." >&2
	exit 1
fi
for s in $SHARE_FILES; do
	t="$KIDDIR/$s"
	[ -e "$t" ] || continue
	if [ "$(sha "$t")" = "$(sha "$NEW/share-kid/$s")" ]; then echo "share/kid/$s: already on the card"
	elif listed "$t" "$PREVIOUS"; then echo "share/kid/$s: earlier kid-mode version"
	elif [ "${s#speaker_max}" != "$s" ]; then echo "share/kid/$s: $(head -c 20 "$t") on the card, becomes $(cat "$NEW/share-kid/$s")"
	else echo "share/kid/$s exists and is not ours. Stopping, nothing changed." >&2; exit 1
	fi
done

# Games staged for this card: an existing different file of the same name is not ours to replace
for r in "${ROM_FILES[@]}"; do
	t="$STOREMNT/$ROM_REL/$r"
	[ -e "$t" ] || continue
	if [ "$(sha "$t")" = "$(sha "$ROMSRC/$r")" ]; then echo "game $r: already on the card"
	else echo "$ROM_REL/$r on the card is a different file. Stopping, nothing changed." >&2; exit 1
	fi
done

# Shows: same rule as games
for r in "${SHOW_FILES[@]}"; do
	t="$STOREMNT/$SHOW_REL/$r"
	[ -e "$t" ] || continue
	if [ "$(sha "$t")" = "$(sha "$SHOWSRC/$r")" ]; then echo "show $r: already on the card"
	else echo "$SHOW_REL/$r on the card is a different file. Stopping, nothing changed." >&2; exit 1
	fi
done
for c in "${SHOWCOV_FILES[@]}"; do
	t="$SHOWBOX/$c"
	[ -e "$t" ] || continue
	is_our_box "$t" || { echo "$SHOWBOX_REL/$c on the card is not ours. Stopping, nothing changed." >&2; exit 1; }
done
for c in "${SHOWPRE_FILES[@]}"; do
	t="$SHOWPRE/$c"
	[ -e "$t" ] || continue
	is_our_box "$t" || { echo "$SHOWPRE_REL/$c on the card is not ours. Stopping, nothing changed." >&2; exit 1; }
done
for d in "${CORE_DIRS[@]}"; do
	t="$CONTENT/$d/core.cfg"
	[ -f "$t" ] && [ "$(sha "$t")" != "$(sha "$(core_src "$d")")" ] && echo "core assignment $d: muOS already has a different one, left alone"
done

# --- back up stock files ------------------------------------------------------
for f in $FILES; do
	is_stock "$f" || continue
	if [ -f "$BACKUP/$f" ] && [ "$(sha "$BACKUP/$f")" = "$(sha "$(card "$f")")" ]; then
		echo "$f: stock backup already on the PC"
		continue
	fi
	mkdir -p "$(dirname "$BACKUP/$f")" "$(dirname "$WIN_BACKUP/$f")"
	cp -p "$(card "$f")" "$BACKUP/$f"
	cp "$(card "$f")" "$WIN_BACKUP/$f"
	[ "$(sha "$BACKUP/$f")" = "$(sha "$(card "$f")")" ] || { echo "Backup of $f did not verify. Stopping." >&2; exit 1; }
	echo "Backed up stock $f  ($(stat -c '%U:%G %a' "$(card "$f")"))"
done
if listed "$BL" "$BOOTLOGO_STOCK"; then
	if [ -f "$BACKUP/bootlogo.bmp" ] && [ "$(sha "$BACKUP/bootlogo.bmp")" = "$(sha "$BL")" ]; then
		echo "bootlogo.bmp: backup already on the PC"
	else
		mkdir -p "$BACKUP" "$WIN_BACKUP"
		cp "$BL" "$BACKUP/bootlogo.bmp"
		cp "$BL" "$WIN_BACKUP/bootlogo.bmp"
		[ "$(sha "$BACKUP/bootlogo.bmp")" = "$(sha "$BL")" ] || { echo "Backup of bootlogo.bmp did not verify. Stopping." >&2; exit 1; }
		echo "Backed up the card's bootlogo.bmp"
	fi
fi
# Box art already on the card with different content that is not ours: back it up once
if [ -d "$BOX" ]; then
	for b in "$BOXSRC"/*.png; do
		n=$(basename "$b"); t="$BOX/$n"
		[ -f "$t" ] || continue
		[ "$(sha "$t")" = "$(sha "$b")" ] && continue
		is_our_box "$t" && continue
		[ -f "$BACKUP/boxart/$n" ] && continue
		mkdir -p "$BACKUP/boxart" "$WIN_BACKUP/boxart"
		cp "$t" "$BACKUP/boxart/$n"; cp "$t" "$WIN_BACKUP/boxart/$n"
		[ "$(sha "$BACKUP/boxart/$n")" = "$(sha "$t")" ] || { echo "Backup of box art $n did not verify. Stopping." >&2; exit 1; }
		echo "Backed up existing box art $n"
	done
fi
chown -R "${SUDO_USER:-root}": "$BACKUP"

# --- install (libraries first) ------------------------------------------------
for f in $FILES; do
	[ "$(sha "$(card "$f")")" = "$(sha "$NEW/$f")" ] && continue
	put "$NEW/$f" "$f"
	echo "Installed $f  ($(stat -c '%U:%G %a' "$(card "$f")"))"
done
if [ "$(sha "$BL")" != "$(sha "$NEW/bootlogo.bmp")" ]; then
	put_plain "$NEW/bootlogo.bmp" "$BL"
	echo "Installed bootlogo.bmp on the BOOT partition"
fi
# share/kid: new folder and files, owned like the share folder itself, 755 / 644
if [ ! -d "$KIDDIR" ]; then
	install -d -o "$(stat -c %u "$SHARE")" -g "$(stat -c %g "$SHARE")" -m 755 "$KIDDIR"
fi
for s in $SHARE_FILES; do
	[ -f "$KIDDIR/$s" ] && [ "$(sha "$KIDDIR/$s")" = "$(sha "$NEW/share-kid/$s")" ] && continue
	[ -d "$(dirname "$KIDDIR/$s")" ] || install -d -o "$(stat -c %u "$SHARE")" -g "$(stat -c %g "$SHARE")" -m 755 "$(dirname "$KIDDIR/$s")"
	install -o "$(stat -c %u "$SHARE")" -g "$(stat -c %g "$SHARE")" -m 644 "$NEW/share-kid/$s" "$KIDDIR/$s.kidnew"
	mv -f "$KIDDIR/$s.kidnew" "$KIDDIR/$s"
	echo "Installed share/kid/$s"
done
mkdir -p "$BOX"
for b in "$BOXSRC"/*.png; do
	n=$(basename "$b")
	[ -f "$BOX/$n" ] && [ "$(sha "$BOX/$n")" = "$(sha "$b")" ] && continue
	put_plain "$b" "$BOX/$n"
	echo "Installed box art $n"
done
for r in "${ROM_FILES[@]}"; do
	t="$STOREMNT/$ROM_REL/$r"
	[ -f "$t" ] && [ "$(sha "$t")" = "$(sha "$ROMSRC/$r")" ] && continue
	mkdir -p "$(dirname "$t")"
	put_plain "$ROMSRC/$r" "$t"
	echo "Installed game $r"
done
for r in "${SHOW_FILES[@]}"; do
	t="$STOREMNT/$SHOW_REL/$r"
	[ -f "$t" ] && [ "$(sha "$t")" = "$(sha "$SHOWSRC/$r")" ] && continue
	mkdir -p "$(dirname "$t")"
	put_plain "$SHOWSRC/$r" "$t"
	echo "Installed show $r"
done
[ "${#SHOWCOV_FILES[@]}" -eq 0 ] || mkdir -p "$SHOWBOX"
for c in "${SHOWCOV_FILES[@]}"; do
	[ -f "$SHOWBOX/$c" ] && [ "$(sha "$SHOWBOX/$c")" = "$(sha "$SHOWCOVSRC/$c")" ] && continue
	put_plain "$SHOWCOVSRC/$c" "$SHOWBOX/$c"
	echo "Installed show cover $c"
done
[ "${#SHOWPRE_FILES[@]}" -eq 0 ] || mkdir -p "$SHOWPRE"
for c in "${SHOWPRE_FILES[@]}"; do
	[ -f "$SHOWPRE/$c" ] && [ "$(sha "$SHOWPRE/$c")" = "$(sha "$SHOWPRESRC/$c")" ] && continue
	put_plain "$SHOWPRESRC/$c" "$SHOWPRE/$c"
	echo "Installed episode preview $c"
done
# Folder core assignments: only where muOS has none (an existing different one is the parent's choice)
CORE_WRITTEN=()
for d in "${CORE_DIRS[@]}"; do
	t="$CONTENT/$d/core.cfg"
	src=$(core_src "$d")
	if [ -f "$t" ]; then
		[ "$(sha "$t")" = "$(sha "$src")" ] && CORE_WRITTEN+=("$d")
		continue
	fi
	dir="$CONTENT"
	install -d -o "$(stat -c %u "$SHARE")" -g "$(stat -c %g "$SHARE")" -m 755 "$CONTENT"
	IFS=/ read -ra parts <<<"$d"
	for part in "${parts[@]}"; do
		dir="$dir/$part"
		[ -d "$dir" ] || install -d -o "$(stat -c %u "$SHARE")" -g "$(stat -c %g "$SHARE")" -m 755 "$dir"
	done
	install -o "$(stat -c %u "$SHARE")" -g "$(stat -c %g "$SHARE")" -m 644 "$src" "$t.kidnew"
	mv -f "$t.kidnew" "$t"
	CORE_WRITTEN+=("$d")
	echo "Installed core assignment $d"
done

# --- full CPU speed for GBA games -----------------------------------------------
# Same file muOS writes when a core is assigned in its own menu: one word, no newline.
GOV_WRITTEN=()
while IFS= read -r -d '' t; do
	dir=$(dirname "$t")
	[ -e "$dir/core.gov" ] && continue
	install -o "$(stat -c %u "$t")" -g "$(stat -c %g "$t")" -m "$(stat -c %a "$t")" /dev/null "$dir/core.gov.kidnew"
	printf 'performance' >"$dir/core.gov.kidnew"
	mv -f "$dir/core.gov.kidnew" "$dir/core.gov"
	GOV_WRITTEN+=("$dir/core.gov")
	echo "Set full CPU speed for ${dir#"$CONTENT/"}"
done < <(find "$CONTENT/GBA" -type f -name core.cfg -print0 2>/dev/null | sort -z)

# --- muOS settings (power LED, Wi-Fi at boot, startup, random theme) -----------
for kv in $KID_SETTINGS; do
	k=${kv%%=*}; v=${kv#*=}; b=$(setting_backup "$k")
	if [ ! -f "$CFG/$k" ]; then
		echo "No $k on the card; left as is"
		continue
	fi
	if [ ! -f "$b" ]; then
		mkdir -p "$(dirname "$b")"
		cp "$CFG/$k" "$b"
		chown -R "${SUDO_USER:-root}": "$BACKUP/config"
		echo "Backed up $k ($(cat "$b"))"
	fi
	if [ "$(cat "$CFG/$k")" != "$v" ]; then
		set_setting "$k" "$v"
		echo "Set $k = $v"
	fi
done
for kv in $KID_SETTINGS_IF_OFF; do
	k=${kv%%=*}; v=${kv#*=}; b=$(setting_backup "$k")
	if [ ! -f "$CFG/$k" ]; then
		echo "No $k on the card; left as is"
		continue
	fi
	cur=$(cat "$CFG/$k")
	if [ "$cur" = 0 ] || [ -z "$cur" ]; then
		if [ ! -f "$b" ]; then
			mkdir -p "$(dirname "$b")"
			cp "$CFG/$k" "$b"
			chown -R "${SUDO_USER:-root}": "$BACKUP/config"
			echo "Backed up $k ($(cat "$b"))"
		fi
		set_setting "$k" "$v"
		echo "Set $k = $v"
	else
		echo "$k = $cur (already on, kept)"
	fi
done

# --- kid mode switch ----------------------------------------------------------
if [ ! -e "$CFG/kidmode" ]; then
	install -o "$(stat -c %u "$CFG")" -g "$(stat -c %g "$CFG")" -m 644 /dev/null "$CFG/kidmode"
fi
echo "Kid mode switch: $(ls -l "$CFG/kidmode")"

# --- colour palette (profiles only): the kid UI reads its palette name from config/kid_palette;
# without a profile the file is left alone (absent = the first card's default colours)
if [ -n "$PROFILE" ] && [ "$(cat "$CFG/kid_palette" 2>/dev/null)" != "$PROFILE" ]; then
	printf '%s
' "$PROFILE" >"$CFG/kid_palette.kidnew"
	chown --reference="$CFG" "$CFG/kid_palette.kidnew"
	chmod 644 "$CFG/kid_palette.kidnew"
	mv -f "$CFG/kid_palette.kidnew" "$CFG/kid_palette"
	echo "Colour palette: $PROFILE"
fi

# measured timing has been copied to the PC above; start fresh on the next boot
[ -f "$PERF_FILE" ] && rm -f "$PERF_FILE" && echo "Removed kid_slide_perf from the card (next boot measures fresh)"

# --- verify -------------------------------------------------------------------
sync
OK=1
check() { if [ "$(sha "$1")" = "$(sha "$2")" ]; then echo "VERIFIED $3"; else echo "MISMATCH $3" >&2; OK=0; fi; }
for f in $FILES; do check "$(card "$f")" "$NEW/$f" "$f"; done
check "$BL" "$NEW/bootlogo.bmp" bootlogo.bmp
for s in $SHARE_FILES; do check "$KIDDIR/$s" "$NEW/share-kid/$s" "share/kid/$s"; done
for b in "$BOXSRC"/*.png; do n=$(basename "$b"); check "$BOX/$n" "$b" "box art $n"; done
for r in "${ROM_FILES[@]}"; do check "$STOREMNT/$ROM_REL/$r" "$ROMSRC/$r" "game $r"; done
for r in "${SHOW_FILES[@]}"; do check "$STOREMNT/$SHOW_REL/$r" "$SHOWSRC/$r" "show $r"; done
for c in "${SHOWCOV_FILES[@]}"; do check "$SHOWBOX/$c" "$SHOWCOVSRC/$c" "show cover $c"; done
for c in "${SHOWPRE_FILES[@]}"; do check "$SHOWPRE/$c" "$SHOWPRESRC/$c" "episode preview $c"; done
for d in "${CORE_WRITTEN[@]}"; do check "$CONTENT/$d/core.cfg" "$(core_src "$d")" "core assignment $d"; done
for g in "${GOV_WRITTEN[@]}"; do
	if [ "$(cat "$g")" = performance ]; then echo "VERIFIED CPU speed ${g#"$CONTENT/"}"; else echo "MISMATCH $g" >&2; OK=0; fi
done
for kv in $KID_SETTINGS; do
	k=${kv%%=*}; v=${kv#*=}
	[ -f "$CFG/$k" ] || continue
	if [ "$(cat "$CFG/$k")" = "$v" ]; then echo "VERIFIED $k = $v"; else echo "MISMATCH $k" >&2; OK=0; fi
done
for kv in $KID_SETTINGS_IF_OFF; do
	k=${kv%%=*}
	[ -f "$CFG/$k" ] || continue
	cur=$(cat "$CFG/$k")
	if [ -n "$cur" ] && [ "$cur" != 0 ]; then echo "VERIFIED $k = $cur (on)"; else echo "MISMATCH $k" >&2; OK=0; fi
done
if [ -n "$PROFILE" ]; then
	if [ "$(cat "$CFG/kid_palette" 2>/dev/null)" = "$PROFILE" ]; then echo "VERIFIED colour palette $PROFILE"; else echo "MISMATCH colour palette" >&2; OK=0; fi
fi
screen_check
screen_report
[ "$OK" = 1 ] || exit 1
echo "All done. Now detach the reader: usbipd detach --busid <BUSID>"
