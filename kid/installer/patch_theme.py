import sys

src, dst = sys.argv[1], sys.argv[2]
s = open(src, encoding="utf-8").read()

assert s.count("SHOW_SPLASH() {") == 1
start = s.index("SHOW_SPLASH() {")
anchor = '\tCURR_LANG="$(GET_VAR "config" "settings/general/language")"\n'
pos = s.index(anchor, start)
# the image search loop must follow the anchor inside SHOW_SPLASH
assert s.index("\tfor SRC in ", pos) - pos < 200

block = """\t# Kid mode (kid-mode install): the shut-down and restart screens match the kid frontend.
\t# Skipped in parent mode (/tmp/kid_parent) and when the kid image is missing.
\tcase "$ROLE" in
\t\tshutdown | reboot)
\t\t\tKID_SPLASH="/opt/muos/share/kid/$ROLE.png"
\t\t\tif [ -e /opt/muos/config/kidmode ] && [ ! -e /tmp/kid_parent ] && [ -f "$KID_SPLASH" ]; then
\t\t\t\t[ "$EXEC_MODE" -eq 1 ] 2>/dev/null && exec "$SPLASH_BIN" -i "$KID_SPLASH" -w "$@"
\t\t\t\t"$SPLASH_BIN" -i "$KID_SPLASH" "$@"
\t\t\t\treturn $?
\t\t\tfi
\t\t\t;;
\tesac

"""
s = s[:pos] + block + s[pos:]
open(dst, "w", encoding="utf-8", newline="\n").write(s)
print("patched", dst)
