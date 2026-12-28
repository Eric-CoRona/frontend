#!/bin/bash
# Offline test of install-kid.sh Shows support against a fake card (no SD card involved).
set -u
HERE=$(dirname "$(readlink -f "$0")")
INSTALLER="$HERE/../install-kid.sh"
WIN=${KID_WIN_HOME:-$(for d in /mnt/c/Users/*/; do [ -d "${d}Downloads/kidmode-2606" ] && echo "${d%/}"; done)}
THEO="$WIN/Downloads/kidmode-2606"
ST=~/muos-image/stock-frontend/frontend
STB=~/muos-build/bookworm/root/bootres/bootlogo.bmp
FILES="lib/libmuxcom.so lib/libmuxmod.so muxfrontend muxretro muxmedia muwarn muhotkey muxcharge os/script/var/theme.sh os/script/var/audio.sh os/script/init/S75bluetooth.sh os/script/system/halt.sh os/script/init/S99muos.sh os/script/device/audio.sh os/script/device/headphone.sh os/script/device/bright.sh"

T=/tmp/kidshows; rm -rf $T; mkdir -p $T/win/Downloads
H=$T/h.sh
awk '/^\[ "\$\(id -u\)" = 0 \]/ {next} /^# --- find the card/ {skip=1; print "MNT=$FAKE_MNT; BOOTMNT=$FAKE_BOOT; STOREMNT=$FAKE_STORE"; next} skip && /^trap / {skip=0; next} skip {next} {print}' "$INSTALLER" |
	sed -e 's|^BACKUP=.*|BACKUP="$FAKE_BACKUP"|' -e 's|^WIN_BACKUP=.*|WIN_BACKUP="$FAKE_BACKUP-win"|' -e 's|^USER_HOME=.*|USER_HOME=$HOME|' -e 's|chown -R .*|true|' >$H
bash -n $H && echo HARNESS_OK

P=$T/win/Downloads/kidmode-testkid
cp -a "$THEO" $P; rm -rf $P/boxart $P/stock-backup $P/shows $P/shows-covers
mkdir -p "$P/covers" "$P/roms/Game One" "$P/shows/Show A" "$P/shows-covers" "$P/shows-previews"
printf 'cover one' >"$P/covers/Game One (USA).png"
printf 'rom one' >"$P/roms/Game One/Game One (USA).gba"
printf 'ep1' >"$P/shows/Show A/Show A - S01E01.mp4"
printf 'ep2' >"$P/shows/Show A/Show A - S01E02.mp4"
printf 'movie' >"$P/shows/Big Movie.mp4"
for n in "Show A" "Show A - S01E01" "Show A - S01E02" "Big Movie"; do printf "cov $n" >"$P/shows-covers/$n.png"; done
for n in "Show A - S01E01" "Show A - S01E02"; do printf "pre $n" >"$P/shows-previews/$n.png"; done
printf 'ext-video\nMedia Player\nMedia Player\n0\next-wasabi' >"$P/shows-core.cfg"
printf 'gba-core\nNintendo Game Boy Advance\nNintendo Game Boy Advance\n0\ngba-launch' >"$P/roms-core.cfg"
sums() { (cd $P && { grep -v -e '  boxart/' -e '  covers/' -e '  roms/' -e '  shows' "$THEO/SHA256SUMS"; find covers roms shows shows-covers shows-previews -type f 2>/dev/null | sort | while IFS= read -r f; do sha256sum "$f"; done; } >SHA256SUMS.new && mv SHA256SUMS.new SHA256SUMS); }
sums

cardp() { case "$1" in os/*) echo "$T/card/opt/muos/${1#os/}" ;; *) echo "$T/card/opt/muos/frontend/$1" ;; esac; }
stockp() { case "$1" in os/*) echo ~/muos-build/os-stock/${1#os/} ;; *) echo "$ST/$1" ;; esac; }
mkcard() {
	rm -rf $T/card $T/boot $T/store $T/backup*
	mkdir -p $T/card/opt/muos/frontend/lib $T/card/opt/muos/config/settings/advanced $T/card/opt/muos/config/settings/network \
		$T/card/opt/muos/config/settings/general $T/card/opt/muos/share/info $T/boot $T/store/MUOS/info "$T/store/MUOS/save/file"
	printf 0 >$T/card/opt/muos/config/settings/advanced/led
	printf 1 >$T/card/opt/muos/config/settings/network/boot
	printf launcher >$T/card/opt/muos/config/settings/general/startup
	printf 0 >$T/card/opt/muos/config/settings/advanced/random_theme
	printf save >"$T/store/MUOS/save/file/x.srm"
	for f in $FILES; do mkdir -p "$(dirname "$(cardp $f)")"; cp -p "$(stockp $f)" "$(cardp $f)"; done
	cp $STB $T/boot/bootlogo.bmp
}
run() {
	KID_WIN_HOME=${WINHOME:-$T/win} KID_SAVE_BACKUP_ROOT=$T/savebk FAKE_MNT=$T/card FAKE_BOOT=$T/boot FAKE_STORE=$T/store FAKE_BACKUP=$T/backup \
		unshare --map-root-user bash $H "$@" 2>&1 | sed 's/^/    /'
	echo "    rc=${PIPESTATUS[0]}"
}
tree_of() { (cd "$1" 2>/dev/null && find . -type f | sort | tr '\n' ';'); }
CON=$T/card/opt/muos/share/info/content

echo "== S1: shows, covers and core assignments installed and verified"
mkcard; run --profile testkid | grep -E 'Installed (show|core|episode)|VERIFIED (show|core|episode)|rc='
echo "    ROMS/Shows: $(tree_of $T/store/ROMS/Shows)"
echo "    Shows box: $(tree_of $T/store/MUOS/info/catalogue/Shows/box)"
echo "    Shows preview: $(tree_of $T/store/MUOS/info/catalogue/Shows/preview)"
echo "    content: $(tree_of $CON)"
echo "    Shows/core.cfg line 5: $(sed -n 5p "$CON/Shows/core.cfg")"
echo "== S2: re-run changes nothing"
run --profile testkid | grep -E 'Installed|show .*already|rc='
echo "== S3: muOS already has a different assignment for one show folder: left alone"
mkcard; mkdir -p "$CON/Shows/Show A"; printf 'parent choice' >"$CON/Shows/Show A/core.cfg"
run --profile testkid | grep -E 'different one|core assignment Show|rc='
echo "    Show A core.cfg: $(cat "$CON/Shows/Show A/core.cfg")"
echo "== S4: a different video with the same name on the card: refuse, nothing changed"
mkcard; mkdir -p "$T/store/ROMS/Shows"; printf 'other' >"$T/store/ROMS/Shows/Big Movie.mp4"
B=$(cd $T && find card store boot -type f | sort | xargs -d '\n' sha256sum | sha256sum)
run --profile testkid | tail -2
[ "$B" = "$(cd $T && find card store boot -type f | sort | xargs -d '\n' sha256sum | sha256sum)" ] && echo "    UNCHANGED_OK"
echo "== S5: --restore removes covers and our assignments, keeps the videos"
mkcard; run --profile testkid >/dev/null; run --profile testkid --restore | grep -E 'show cover|episode preview|core assignment|Back to stock|rc='
echo "    ROMS/Shows: $(tree_of $T/store/ROMS/Shows)"; echo "    content: '$(tree_of $CON)'"; echo "    previews: '$(tree_of $T/store/MUOS/info/catalogue/Shows/preview)'"
echo "== S6: no shows staged and no core templates: no Shows output at all"
rm -rf "$P/shows" "$P/shows-covers" "$P/shows-previews" "$P/shows-core.cfg" "$P/roms-core.cfg"; sums
mkcard; run --profile testkid | grep -iE 'show|core assignment|rc='
rm -rf $T
