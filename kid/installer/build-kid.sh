#!/bin/bash
# Build the MustardOS frontend (kid-mode fork) for the Anbernic RG34XX (H700, Cortex-A53).
#
# Runs inside a rootless Debian 12 (bookworm) arm64 environment at ~/muos-build/bookworm,
# entered through user namespaces + qemu-user binfmt. No sudo is needed.
#
#   bash ~/muos-build/build-kid.sh            build (release); output in ~/frontend/bin
#   bash ~/muos-build/build-kid.sh debug      build with debug symbols
#   bash ~/muos-build/build-kid.sh setup      (re)apply the environment fixes below
#   bash ~/muos-build/build-kid.sh shell      open a shell inside the build environment
#   bash ~/muos-build/build-kid.sh release clean   anything after the mode goes to make
#
# Why each environment fix exists (all are inside the chroot, none touch the frontend source):
#   * Extra -dev packages: libssl/zlib/libcrypt (muadb), Vulkan/EGL/GLES/libdrm (stage), zstd.
#   * /usr/include/drm -> libdrm: sources include <drm/drm.h>; Debian keeps it under libdrm/.
#   * IJG libjpeg 9e: muOS ships libjpeg.so.9; Debian 12 only has libjpeg.so.62.
#   * Shim header also includes <stddef.h> (2606.0 mulog.c uses offsetof without it).
#   * strlcpy/strlcat shim: muOS has glibc 2.44, Debian 12 has 2.36 (they arrived in 2.38).
#     A gcc wrapper declares them via -include and links a hidden private copy.
#   * /root/x-tools/aarch64-buildroot-linux-gnu alias: 2606.0's mugl/build.sh hardcodes that name.
#   * SKIP_CHECKS=1: skips the clang-format/shellcheck pre-checks (they would reformat
#     changed files and need pip) and the language/script-hash generation.
# Library versions in bookworm are all <= what muOS 2606.0 ships, so binaries run on device.

set -eu

ROOT="$HOME/muos-build/bookworm"
FRONTEND="$HOME/frontend"
JPEG_URL="https://www.ijg.org/files/jpegsrc.v9e.tar.gz"
JPEG_SHA256="4077d6a6a75aeb01884f708919d25934c93305e49f7e3f36db9129320e6f4f3d"

[ -d "$ROOT/usr" ] || { echo "No build environment at $ROOT" >&2; exit 1; }
[ -d "$FRONTEND/.git" ] || { echo "No frontend clone at $FRONTEND" >&2; exit 1; }

# Run a command string inside the chroot, with ~/frontend mounted at /root/frontend
in_chroot() {
	unshare --map-root-user --map-auto --mount --pid --fork --kill-child -- bash -c '
		R=$1; FE=$2; CMD=$3
		mkdir -p "$R/root/frontend"
		mount --rbind "$FE" "$R/root/frontend"
		mount -t proc proc "$R/proc"
		mount --rbind /dev "$R/dev"
		mount -t tmpfs tmpfs "$R/tmp"
		cat /etc/resolv.conf >"$R/etc/resolv.conf"
		exec chroot "$R" /usr/bin/env -i HOME=/root TERM="${TERM:-dumb}" LANG=C.UTF-8 \
			PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin bash -lc "$CMD"' \
		_ "$ROOT" "$FRONTEND" "$1"
}

SETUP_SCRIPT=$(cat <<'SETUP'
set -e
export DEBIAN_FRONTEND=noninteractive
APT="apt-get -o APT::Sandbox::User=root"

# Debian signing key (mmdebstrap used the host's copy)
[ -s /usr/share/keyrings/debian-archive-keyring.pgp ] || { echo "missing Debian keyring in chroot"; exit 1; }

$APT update -qq
$APT install -y -qq build-essential ccache git python3 curl wget perl tar pkg-config \
	ca-certificates cmake xz-utils zstd bzip2 unzip patch file \
	libsdl2-dev libsdl2-ttf-dev libsdl2-image-dev libsdl2-mixer-dev libfreetype-dev \
	libharfbuzz-dev libpng-dev libcurl4-openssl-dev libssl-dev zlib1g-dev libcrypt-dev \
	libvulkan-dev libegl-dev libgles-dev libdrm-dev libzstd-dev >/dev/null

# build.sh reads .pc files from <sysroot>/usr/lib/pkgconfig
mkdir -p /usr/lib/pkgconfig
for f in /usr/lib/aarch64-linux-gnu/pkgconfig/*.pc; do ln -sf "$f" /usr/lib/pkgconfig/; done

# <drm/drm.h>
[ -e /usr/include/drm ] || ln -s libdrm /usr/include/drm

# IJG libjpeg 9e (device ships libjpeg.so.9.5.0)
if [ "$(readlink /usr/lib/aarch64-linux-gnu/libjpeg.so)" != "libjpeg.so.9.5.0" ]; then
	mkdir -p /root/src && cd /root/src
	curl -sSfLO JPEG_URL_HERE
	echo "JPEG_SHA_HERE  jpegsrc.v9e.tar.gz" | sha256sum -c
	rm -rf jpeg-9e && tar xzf jpegsrc.v9e.tar.gz && cd jpeg-9e
	./configure -q --prefix=/usr --libdir=/usr/lib/aarch64-linux-gnu --disable-static CFLAGS="-O2 -mcpu=cortex-a53" >/dev/null
	make -s -j"$(nproc)" >/dev/null 2>&1
	mkdir -p /root/jpeg62-backup
	cp -a /usr/include/jpeglib.h /usr/include/jerror.h /usr/include/jmorecfg.h /root/jpeg62-backup/ 2>/dev/null || true
	cp -a /usr/include/aarch64-linux-gnu/jconfig.h /root/jpeg62-backup/ 2>/dev/null || true
	rm -f /usr/include/aarch64-linux-gnu/jconfig.h
	make -s install >/dev/null
fi

# strlcpy/strlcat shim for glibc 2.36
mkdir -p /root/shim
cat >/root/shim/glibc_compat.h <<'H'
/* Build-environment shim: Debian 12 glibc 2.36 lacks strlcpy/strlcat (added in 2.38, present on muOS).
   Deliberately includes nothing, so feature macros like _GNU_SOURCE set by sources still take effect. */
#if !defined(__ASSEMBLER__) && !defined(GLIBC_COMPAT_SHIM)
#define GLIBC_COMPAT_SHIM 1
/* GCC's own stddef.h (offsetof, size_t): older trees relied on Buildroot pulling it in.
   It is a compiler header and does not touch glibc feature macros. */
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
__SIZE_TYPE__ strlcpy(char *, const char *, __SIZE_TYPE__);
__SIZE_TYPE__ strlcat(char *, const char *, __SIZE_TYPE__);
#ifdef __cplusplus
}
#endif
#endif
H
cat >/root/shim/glibc_compat.c <<'C'
#include <string.h>
__attribute__((visibility("hidden"))) size_t strlcpy(char *d, const char *s, size_t n) {
	size_t l = strlen(s);
	if (n) { size_t c = l < n - 1 ? l : n - 1; memcpy(d, s, c); d[c] = 0; }
	return l;
}
__attribute__((visibility("hidden"))) size_t strlcat(char *d, const char *s, size_t n) {
	size_t dl = strnlen(d, n);
	if (dl == n) return n + strlen(s);
	return dl + strlcpy(d + dl, s, n - dl);
}
C
/usr/bin/aarch64-linux-gnu-gcc -O2 -fPIC -mcpu=cortex-a53 -c /root/shim/glibc_compat.c -o /root/shim/glibc_compat.o
ar rcs /root/shim/libglibc_compat.a /root/shim/glibc_compat.o

# Toolchain dir for build.sh: Debian's own aarch64 tools, gcc wrapped for the shim
TC=/root/x-tools/debian12/bin
mkdir -p "$TC"
for f in /usr/bin/aarch64-linux-gnu-*; do ln -sf "$f" "$TC/"; done
rm -f "$TC/aarch64-linux-gnu-gcc"
cat >"$TC/aarch64-linux-gnu-gcc" <<'W'
#!/bin/sh
# Wrapper: adds the strlcpy/strlcat shim for glibc 2.36 (see /root/shim)
REAL=/usr/bin/aarch64-linux-gnu-gcc
LINK=1
for a in "$@"; do
	case "$a" in
		-c|-S|-E|-M|-MM) LINK=0 ;;
		-print-*|-dump*|-v|--version|--help) exec "$REAL" "$@" ;;
	esac
done
if [ "$LINK" = 1 ]; then
	exec "$REAL" -include /root/shim/glibc_compat.h "$@" -x none /root/shim/libglibc_compat.a
fi
exec "$REAL" -include /root/shim/glibc_compat.h "$@"
W
chmod +x "$TC/aarch64-linux-gnu-gcc"

# Older trees (e.g. 2606.0) hardcode a Buildroot toolchain name in mugl/build.sh.
# Alias it to the same compiler, with the chroot itself as the sysroot.
BR=/root/x-tools/aarch64-buildroot-linux-gnu
mkdir -p "$BR/bin" "$BR/aarch64-buildroot-linux-gnu"
ln -sfn "$TC/aarch64-linux-gnu-gcc" "$BR/bin/aarch64-buildroot-linux-gnu-gcc"
ln -sfn / "$BR/aarch64-buildroot-linux-gnu/sysroot"

git config --global --add safe.directory /root/frontend 2>/dev/null || true
echo "Environment ready."
SETUP
)
SETUP_SCRIPT=${SETUP_SCRIPT//JPEG_URL_HERE/$JPEG_URL}
SETUP_SCRIPT=${SETUP_SCRIPT//JPEG_SHA_HERE/$JPEG_SHA256}

MODE=${1:-release}

case "$MODE" in
	setup)
		in_chroot "$SETUP_SCRIPT"
		;;
	shell)
		in_chroot "cd /root/frontend && exec bash -i"
		;;
	release|debug)
		shift || true
		EXTRA=""
		for a in "$@"; do EXTRA="$EXTRA $(printf '%q' "$a")"; done
		LOG="$HOME/muos-build/build-$(date +%Y%m%d-%H%M%S).log"
		echo "Building $MODE, log: $LOG"
		in_chroot "cd /root/frontend && \
			export DEVICE=ARM64_A53 XTOOL=/root/x-tools XDIR=debian12 SYSROOT=/ SKIP_CHECKS=1 NO_COLOR=1 && \
			START=\$(date +%s) && ./build.sh $MODE$EXTRA; RC=\$?; \
			echo \"BUILD_EXIT=\$RC elapsed=\$(( \$(date +%s) - START ))s\"; exit \$RC" 2>&1 | tee "$LOG"
		exit "${PIPESTATUS[0]}"
		;;
	*)
		echo "usage: $0 [release|debug|setup|shell] [make args...]" >&2
		exit 2
		;;
esac
