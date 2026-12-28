#!/bin/bash
cp "$(dirname "$(readlink -f "$0")")/../install-kid.sh" ~/muos-build/install-kid.sh && chmod +x ~/muos-build/install-kid.sh && bash -n ~/muos-build/install-kid.sh && echo SYNTAX_OK
P=~/muos-build/kid-previous.sha256; grep -q '^b687a8fc' $P || echo "b687a8fc9d3a6f3d0b1b3b6d0ce50c822dbbe334d0b987ff945e618414938498  lib/libmuxmod.so  (kid-mode build 2688865)" >> $P
T=/tmp/kidsim; rm -rf $T; mkdir -p $T; H=$T/h.sh
awk '/^\[ "\$\(id -u\)" = 0 \]/ {next} /^# --- find the card/ {skip=1; print "MNT=$FAKE_MNT; BOOTMNT=$FAKE_BOOT; STOREMNT=$FAKE_STORE"; next} skip && /^trap / {skip=0; next} skip {next} {print}' ~/muos-build/install-kid.sh \
 | sed -e 's|^BACKUP=.*|BACKUP="$FAKE_BACKUP"|' -e 's|^WIN_BACKUP=.*|WIN_BACKUP="$FAKE_BACKUP-win"|' -e 's|^USER_HOME=.*|USER_HOME=$HOME|' -e 's|chown -R .*|true|' > $H
bash -n $H && echo HARNESS_OK
ST=~/muos-image/stock-frontend/frontend; STB=~/muos-build/bookworm/root/bootres/bootlogo.bmp; NEW=${KID_WIN_HOME:-$(for d in /mnt/c/Users/*/; do [ -d "${d}Downloads/kidmode-2606" ] && echo "${d%/}"; done)}/Downloads/kidmode-2606
FILES="lib/libmuxcom.so lib/libmuxmod.so muxfrontend muxretro muxmedia muwarn muhotkey muxcharge os/script/var/theme.sh os/script/var/audio.sh os/script/init/S75bluetooth.sh os/script/system/halt.sh os/script/init/S99muos.sh os/script/device/audio.sh os/script/device/headphone.sh os/script/device/bright.sh"; BOXD="MUOS/info/catalogue/Nintendo Game Boy Advance/box"
cardp() { case "$1" in os/*) echo "$T/card/opt/muos/${1#os/}" ;; *) echo "$T/card/opt/muos/frontend/$1" ;; esac; }
stockp() { case "$1" in os/*) echo ~/muos-build/os-stock/${1#os/} ;; *) echo "$ST/$1" ;; esac; }
mkcard() { rm -rf $T/card $T/boot $T/store; mkdir -p $T/card/opt/muos/frontend/lib $T/card/opt/muos/config/settings/advanced $T/card/opt/muos/share $T/boot $T/store/MUOS/info; mkdir -p $T/card/opt/muos/config/settings/network $T/card/opt/muos/config/settings/general; mkdir -p "$T/store/MUOS/save/file/mGBA"; printf "pokemon-sram" > "$T/store/MUOS/save/file/mGBA/Pokemon - Emerald Version (USA, Europe).srm"; printf "kirby" > "$T/store/MUOS/save/file/mGBA/Kirby.srm"; printf 0 > $T/card/opt/muos/config/settings/advanced/led; printf 1 > $T/card/opt/muos/config/settings/network/boot; printf last > $T/card/opt/muos/config/settings/general/startup; printf 1 > $T/card/opt/muos/config/settings/advanced/random_theme; for f in $FILES; do mkdir -p "$(dirname "$(cardp $f)")"; cp -p "$(stockp $f)" "$(cardp $f)"; done; cp $STB $T/boot/bootlogo.bmp; }
run() { KID_SAVE_BACKUP_ROOT=${SAVEBK:-$T/savebk} FAKE_MNT=$T/card FAKE_BOOT=$T/boot FAKE_STORE=$T/store FAKE_BACKUP=$T/backup unshare --map-root-user bash $H "$@" 2>&1 | sed 's/^/    /'; echo "    rc=${PIPESTATUS[0]}"; }
state() { for f in $FILES; do sha256sum "$(cardp $f)" | cut -c1-8 | tr '\n' ' '; done; printf "boot=%s kid=[%s] box=%s" "$(sha256sum $T/boot/bootlogo.bmp | cut -c1-8)" "$(ls $T/card/opt/muos/share/kid 2>/dev/null | tr '\n' ' ')" "$(ls "$T/store/$BOXD" 2>/dev/null | wc -l)"; C=$T/card/opt/muos/config/settings; printf " led=%s netboot=%s startup=%s randtheme=%s sounds=%s" "$(cat $C/advanced/led)" "$(cat $C/network/boot)" "$(cat $C/general/startup)" "$(cat $C/advanced/random_theme)" "$(ls $T/card/opt/muos/share/kid/sound 2>/dev/null | wc -l)"; echo; }
echo "== A: fresh card, one existing different Emerald box art"; mkcard; rm -rf $T/backup*; mkdir -p "$T/store/$BOXD"; echo "old art" > "$T/store/$BOXD/Pokemon - Emerald Version (USA, Europe).png"
run | grep -vE 'VERIFIED (lib|mux)'; echo "    $(state)"; ls -la $T/card/opt/muos/share/kid | tail -2 | sed 's/^/    /'; ls $T/backup/boxart | sed 's/^/    backup: /'
echo "== B: re-run"; run | grep -cE 'already|VERIFIED' | sed 's/^/    already+verified lines: /'; run | tail -2
echo "== C: --restore"; run --restore | grep -vE '^    Restored (lib|mux)'; echo "    $(state)"; cat "$T/store/$BOXD/Pokemon - Emerald Version (USA, Europe).png" | sed 's/^/    emerald now: /'
echo "== E: unknown share/kid file -> refuse"; mkcard; rm -rf $T/backup*; mkdir -p $T/card/opt/muos/share/kid; echo x > $T/card/opt/muos/share/kid/reboot.png; B=$(state); run | tail -2; [ "$B" = "$(state)" ] && echo "    UNCHANGED_OK"
echo "== D: card in the 1f4878b state (SEE YOU SOON PNGs) (old libmuxmod + old share/kid PNGs), backups exist"; mkcard; rm -rf $T/backup*; run >/dev/null
for f in lib/libmuxcom.so muxfrontend muxretro muwarn; do cp ~/frontend/bin/$f $T/card/opt/muos/frontend/$f; done
mkdir -p $T/oldkid; (cd ~/frontend && git show 1f4878b7:kid/shutdown.png) > $T/oldkid/s.png
python3 - <<'P' >/dev/null
P
cp ~/muos-build/kid-bootlogo.bmp $T/boot/bootlogo.bmp; cp $T/oldkid/s.png $T/card/opt/muos/share/kid/shutdown.png; cp $T/oldkid/s.png $T/card/opt/muos/share/kid/reboot.png
# simulate the old 2688865 libmuxmod by a file whose hash we list as previous
echo old > $T/card/opt/muos/frontend/lib/libmuxmod.so; echo "$(sha256sum $T/card/opt/muos/frontend/lib/libmuxmod.so | cut -d' ' -f1)  sim" >> $T/prev; sed -i "s|^PREVIOUS=.*|PREVIOUS=$T/prev|" $H; cat ~/muos-build/kid-previous.sha256 >> $T/prev
run | grep -E 'earlier|already|Installed|share|rc='; echo "    $(state)"
echo "== F: card's theme.sh is not stock (edited) -> refuse, nothing changed"; mkcard; rm -rf $T/backup*; echo "# local edit" >> "$(cardp os/script/var/theme.sh)"; B=$(state); run | tail -2; [ "$B" = "$(state)" ] && echo "    UNCHANGED_OK"
echo "== G: installed theme.sh: kid block present, sh -n, owner/mode kept"; mkcard; rm -rf $T/backup*; chmod 755 "$(cardp os/script/var/theme.sh)"; run >/dev/null; TH="$(cardp os/script/var/theme.sh)"; grep -c '/opt/muos/share/kid/\$ROLE.png' "$TH" | sed 's/^/    kid lines: /'; sh -n "$TH" && echo "    sh -n OK"; stat -c '    mode %a' "$TH"; [ "$(sha256sum < "$TH")" = "$(sha256sum < $NEW/os/script/var/theme.sh)" ] && echo "    matches staged"; run --restore >/dev/null; [ "$(sha256sum < "$TH")" = "$(sha256sum < ~/muos-build/os-stock/script/var/theme.sh)" ] && echo "    restore -> stock theme.sh OK"
echo "== H: new items installed, then --restore undoes them"; mkcard; rm -rf $T/backup*; run >/dev/null; echo "    after install: $(state | sed 's/.*led=/led=/')"
for f in os/script/var/audio.sh os/script/init/S75bluetooth.sh; do [ "$(sha256sum < "$(cardp $f)")" = "$(sha256sum < $NEW/$f)" ] && sh -n "$(cardp $f)" && echo "    $f: patched, sh -n OK, mode $(stat -c %a "$(cardp $f)")"; done
[ "$(cd $T/card/opt/muos/share/kid/sound && sha256sum *.wav)" = "$(cd $NEW/share-kid/sound && sha256sum *.wav)" ] && echo "    12 sounds match staged"
run --restore | grep -E 'Restored settings|Removed share/kid/sound$|S75|audio' | sed 's/^ *//; s/^/    /'
echo "    after restore: $(state | sed 's/.*led=/led=/')"; for f in os/script/var/audio.sh os/script/init/S75bluetooth.sh; do [ "$(sha256sum < "$(cardp $f)")" = "$(sha256sum < $(stockp $f))" ] && echo "    $f back to stock"; done; [ -d $T/card/opt/muos/share/kid ] || echo "    share/kid removed"
echo "== I: save backup runs first on install, --kidmode-off and --restore"; mkcard; rm -rf $T/backup* $T/savebk; run | grep -E 'save files' ; run --kidmode-off | grep -E 'save files'; run --restore | grep -E 'save files'
ls $T/savebk | sed 's/^/    dir: /'; for d in $T/savebk/*/; do [ "$(cd $T/store/MUOS/save && find . -type f | sort | xargs sha256sum)" = "$(cd $d/save && find . -type f | sort | xargs sha256sum)" ] && echo "    $(basename $d): identical to card"; done
echo "== J: keeps the newest 30"; rm -rf $T/savebk; mkdir -p $T/savebk; for i in $(seq -w 1 31); do mkdir "$T/savebk/2020-01-$i""_1200"; done; mkdir $T/savebk/keepme; run --kidmode-off >/dev/null; echo "    dated dirs: $(ls $T/savebk | grep -cE '^[0-9]{4}-')  oldest: $(ls $T/savebk | grep -E '^[0-9]{4}-' | sort | head -1)  other dir kept: $(ls $T/savebk | grep -c keepme)"
echo "== K: backup cannot be written -> stop, card unchanged"; mkcard; rm -rf $T/backup* $T/savebk; touch $T/savebk; B=$(state); SAVEBK=$T/savebk/sub run | tail -2; [ "$B" = "$(state)" ] && echo "    UNCHANGED_OK"; rm -f $T/savebk
echo "== L: clock patches installed, kid_clock removed and scripts stock after --restore"; mkcard; rm -rf $T/backup* $T/savebk; run >/dev/null
for f in os/script/system/halt.sh os/script/init/S99muos.sh; do [ "$(sha256sum < "$(cardp $f)")" = "$(sha256sum < $NEW/$f)" ] && sh -n "$(cardp $f)" && echo "    $f: patched, sh -n OK, mode $(stat -c %a "$(cardp $f)")"; done
echo 1764000000 > $T/card/opt/muos/config/kid_clock; run --restore >/dev/null
for f in os/script/system/halt.sh os/script/init/S99muos.sh; do [ "$(sha256sum < "$(cardp $f)")" = "$(sha256sum < $(stockp $f))" ] && echo "    $f back to stock"; done; [ -e $T/card/opt/muos/config/kid_clock ] || echo "    kid_clock removed"
echo "== M: slide timing file: shown + copied on every run, removed by install and --restore"; mkcard; rm -rf $T/backup* $T/savebk; PF=$T/card/opt/muos/config/kid_slide_perf
printf 'slides=30 avg_ms=11.2 max_ms=19.8
' > $PF; run --kidmode-off | grep -E 'slide timing|avg_ms|Copied'; [ -f $PF ] && echo "    --kidmode-off left it on the card"
run | grep -E 'avg_ms|Copied|Removed kid_slide'; [ -f $PF ] || echo "    install removed it"; echo "    copies on PC: $(find $T/savebk -name kid_slide_perf.txt | wc -l), content: $(cat $(find $T/savebk -name kid_slide_perf.txt | head -1))"
printf 'slides=30
' > $PF; run --restore >/dev/null; [ -f $PF ] || echo "    --restore removed it"
rm -rf $T/savebk; mkdir -p $T/store2; printf 'x
' > $PF; rm -rf "$T/store/MUOS/save"; run --kidmode-off | grep -E 'Copied'

rm -rf $T
