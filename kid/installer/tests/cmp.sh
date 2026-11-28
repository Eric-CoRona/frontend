#!/bin/bash
cd ~/muos-image
D() { /usr/sbin/debugfs -R "$1" rootfs.ext 2>/dev/null; }
{ for d in /lib /usr/lib; do D "ls $d" | tr -s ' \t' '\n'; done; } | grep '\.so' | sort -u > /tmp/devlibs.txt
STOCK=~/muos-image/stock-frontend/frontend
cd ~/frontend/bin
find . -type f | while read f; do file -b "$f" | grep -q 'ELF 64-bit.*aarch64' && echo "${f#./}"; done | sort > /tmp/elfs.txt
echo "ELF count: $(wc -l < /tmp/elfs.txt)"
missing=0
while read f; do
  for n in $(readelf -d "$f" | awk '/NEEDED/{gsub(/[\[\]]/,"",$5); print $5}'); do
    grep -qx "$n" /tmp/devlibs.txt || [ -e "lib/$n" ] || [ -e "$STOCK/lib/$n" ] || { echo "MISSING on device: $f needs $n"; missing=1; }
  done
done < /tmp/elfs.txt
echo "missing=$missing"
echo "max GLIBC: $(xargs -a /tmp/elfs.txt -I{} readelf -V {} 2>/dev/null | grep -oE 'GLIBC_2\.[0-9]+' | sort -t. -k2 -n -u | tail -1)"
echo "== layout: ours vs stock /opt/muos/frontend"
(cd $STOCK && find . -type f | sed 's|^\./||' | sort) > /tmp/stock.txt
find . -type f | sed 's|^\./||' | sort > /tmp/ours.txt
echo "only in ours: $(comm -13 /tmp/stock.txt /tmp/ours.txt | tr '\n' ' ')"
echo "only in stock: $(comm -23 /tmp/stock.txt /tmp/ours.txt | tr '\n' ' ')"
echo "== kid-mode symbols"
for f in module/muxretro muxretro lib/libmuxcom.so; do [ -f "$f" ] && echo "$f: $(nm -D $f 2>/dev/null | grep -c kid_mode) dyn kid_mode syms; $(nm -D --defined-only $f 2>/dev/null | grep kid_mode | tr '\n' ' ')"; done
echo "stock libmuxcom kid syms: $(nm -D $STOCK/lib/libmuxcom.so | grep -c kid_mode)"
echo "== exported symbol diff libmuxcom (stock vs ours)"
diff <(nm -D --defined-only $STOCK/lib/libmuxcom.so | awk '{print $3}' | sort) <(nm -D --defined-only lib/libmuxcom.so | awk '{print $3}' | sort) | head -20
for l in libui.so libmuxmod.so; do echo "$l export diff lines: $(diff <(nm -D --defined-only $STOCK/lib/$l | awk '{print $3}' | sort) <(nm -D --defined-only lib/$l | awk '{print $3}' | sort) | grep -c '^[<>]')"; done
echo "== muxretro undefined syms not provided by stock libs+ours libmuxcom"
ls -l */muxretro muxretro 2>/dev/null; ls -l $STOCK/muxretro
