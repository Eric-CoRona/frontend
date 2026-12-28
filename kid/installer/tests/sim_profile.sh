#!/bin/bash
# Offline test of install-kid.sh --profile against a fake card (no SD card involved).
# Builds a throw-away second profile ("testkid") whose staging is a copy of the first card's
# staging (Downloads/kidmode-2606) with its own covers/ and two fake games in roms/.
set -u
HERE=$(dirname "$(readlink -f "$0")")
INSTALLER="$HERE/../install-kid.sh"
WIN=${KID_WIN_HOME:-$(for d in /mnt/c/Users/*/; do [ -d "${d}Downloads/kidmode-2606" ] && echo "${d%/}"; done)}
THEO="$WIN/Downloads/kidmode-2606"
ST=~/muos-image/stock-frontend/frontend
STB=~/muos-build/bookworm/root/bootres/bootlogo.bmp
FILES="lib/libmuxcom.so lib/libmuxmod.so muxfrontend muxretro muxmedia muwarn muhotkey muxcharge os/script/var/theme.sh os/script/var/audio.sh os/script/init/S75bluetooth.sh os/script/system/halt.sh os/script/init/S99muos.sh os/script/device/audio.sh os/script/device/headphone.sh os/script/device/bright.sh"
BOXD="MUOS/info/catalogue/Nintendo Game Boy Advance/box"

T=/tmp/kidprof; rm -rf $T; mkdir -p $T/win/Downloads
H=$T/h.sh
awk '/^\[ "\$\(id -u\)" = 0 \]/ {next} /^# --- find the card/ {skip=1; print "MNT=$FAKE_MNT; BOOTMNT=$FAKE_BOOT; STOREMNT=$FAKE_STORE"; next} skip && /^trap / {skip=0; next} skip {next} {print}' "$INSTALLER" |
	sed -e 's|^BACKUP=.*|BACKUP="$FAKE_BACKUP"|' -e 's|^WIN_BACKUP=.*|WIN_BACKUP="$FAKE_BACKUP-win"|' -e 's|^USER_HOME=.*|USER_HOME=$HOME|' -e 's|chown -R .*|true|' >$H
bash -n $H && echo HARNESS_OK

# second profile staging: first card's files, minus its covers, plus covers/ and roms/
P=$T/win/Downloads/kidmode-testkid
cp -a "$THEO" $P
rm -rf $P/boxart $P/stock-backup
mkdir -p "$P/covers" "$P/roms/Game One" "$P/roms/Game Two"
printf 'cover one' >"$P/covers/Game One (USA).png"
printf 'cover two' >"$P/covers/Game Two  (x).png"
printf 'rom one' >"$P/roms/Game One/Game One (USA).gba"
printf 'rom two' >"$P/roms/Game Two/Game Two  (x).gba"
(cd $P && { grep -v -e '  boxart/' -e '  covers/' -e '  roms/' "$THEO/SHA256SUMS"; find covers roms -type f | sort | while IFS= read -r f; do sha256sum "$f"; done; } >SHA256SUMS.new && mv SHA256SUMS.new SHA256SUMS)

cardp() { case "$1" in os/*) echo "$T/card/opt/muos/${1#os/}" ;; *) echo "$T/card/opt/muos/frontend/$1" ;; esac; }
stockp() { case "$1" in os/*) echo ~/muos-build/os-stock/${1#os/} ;; *) echo "$ST/$1" ;; esac; }
mkcard() {
	rm -rf $T/card $T/boot $T/store $T/backup*
	mkdir -p $T/card/opt/muos/frontend/lib $T/card/opt/muos/config/settings/advanced $T/card/opt/muos/config/settings/network \
		$T/card/opt/muos/config/settings/general $T/card/opt/muos/share $T/boot $T/store/MUOS/info "$T/store/MUOS/save/file"
	printf 0 >$T/card/opt/muos/config/settings/advanced/led
	printf 1 >$T/card/opt/muos/config/settings/network/boot
	printf launcher >$T/card/opt/muos/config/settings/general/startup
	printf 0 >$T/card/opt/muos/config/settings/advanced/random_theme
	printf save >"$T/store/MUOS/save/file/x.srm"
	for f in $FILES; do mkdir -p "$(dirname "$(cardp $f)")"; cp -p "$(stockp $f)" "$(cardp $f)"; done
	cp $STB $T/boot/bootlogo.bmp
}
run() {
	KID_WIN_HOME=${WINHOME:-$T/win} KID_SAVE_BACKUP_ROOT=${SAVEROOT:-$T/savebk} FAKE_MNT=$T/card FAKE_BOOT=$T/boot FAKE_STORE=$T/store FAKE_BACKUP=$T/backup \
		unshare --map-root-user bash $H "$@" 2>&1 | sed 's/^/    /'
	echo "    rc=${PIPESTATUS[0]}"
}
games() { (cd "$T/store/ROMS/GBA" 2>/dev/null && find . -type f | sort | tr '\n' ';'); }
covers() { ls "$T/store/$BOXD" 2>/dev/null | tr '\n' ';'; }

echo "== P1: --profile testkid installs its own covers and games (not the first card's)"
mkcard; run --profile testkid | grep -E 'Profile:|Installed (box art|game)|VERIFIED (box|game)|rc='
echo "    games on card: $(games)"; echo "    covers on card: $(covers)"
echo "== P2: re-run: games already there"
run --profile testkid | grep -E 'game .*already|rc='
echo "== P3: a different file with the same game name on the card -> refuse, nothing changed"
mkcard; mkdir -p "$T/store/ROMS/GBA/Game One"; printf 'someone else' >"$T/store/ROMS/GBA/Game One/Game One (USA).gba"
B=$(cd $T && find card store boot -type f | sort | xargs -d '\n' sha256sum | sha256sum)
run --profile testkid | tail -2
[ "$B" = "$(cd $T && find card store boot -type f | sort | xargs -d '\n' sha256sum | sha256sum)" ] && echo "    UNCHANGED_OK"
echo "== P4: --profile testkid --restore: stock again, covers removed, games kept"
mkcard; run --profile testkid >/dev/null; run --profile testkid --restore | grep -E 'Removed box art|Back to stock|rc='
echo "    games on card: $(games)"; echo "    covers on card: $(covers)"
echo "== P5: default (no profile) still uses the first card's staging and boxart/"
mkcard; WINHOME=$(dirname "$(dirname "$THEO")") run | grep -E 'Profile:|Installed game|rc='
echo "    covers on card: $(covers | tr ';' '\n' | wc -l) (first card's), games on card: '$(games)'"
echo "== P6: bad profile name / missing staging"
run --profile "Bad Name" | tail -2
run --profile nosuch | tail -2
echo "== P8: colour palette: profile writes it, default leaves it absent, --restore removes it"
PAL=$T/card/opt/muos/config/kid_palette
mkcard; run --profile testkid | grep -E 'Colour palette|VERIFIED colour'; echo "    kid_palette: $(cat $PAL 2>/dev/null || echo absent)"
run --profile testkid --restore >/dev/null; echo "    after --restore: $([ -e $PAL ] && echo present || echo absent)"
mkcard; WINHOME=$(dirname "$(dirname "$THEO")") run >/dev/null; echo "    default install: $([ -e $PAL ] && echo present || echo absent)"
echo "== P7: save backups go under the profile folder by default"
mkcard; SAVEROOT="" bash -c "grep -n 'SAVE_BACKUP_ROOT=' $H | head -1"
rm -rf $T
