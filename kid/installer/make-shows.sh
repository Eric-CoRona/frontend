#!/bin/bash
# Prepare TV shows and movies for a kid-mode card, on the PC (nothing touches the SD card).
#
#   bash ~/muos-build/make-shows.sh theo|lucy
#   bash ~/muos-build/make-shows.sh --plan theo|lucy    only list source -> tidy name; changes nothing
#
# Source (Windows):  Desktop\Claude Work Space\Shows\<profile>\  and  ...\Shows\both\
#   <Show folder>\<episode files>   a show
#   <Movie file>                    a movie (top level)
#   An optional poster next to a video or show folder (<same name>.png or .jpg) is used as its cover.
# Names are tidied by show-names.py (next to this script): episodes become
#   "<Show> - S04E01 - <Title>" (zero-padded, so file order = play order; the launcher shows only the
#   title), movies "<Title> (<Year>)" or "<Title>"; Title Case, no site/codec tags, plain ASCII.
#   Internet Archive "<name>.ia.mp4" copies are skipped when the original is there.
# Output (staging for install-kid.sh):
#   Downloads\<staging>\shows\<Show>\<episode>.mp4 and shows\<Movie>.mp4
#       480p H.264 + AAC stereo, fits inside 720x480, aspect kept, fast start
#   Downloads\<staging>\shows-covers\<episode or movie>.png and <Show>.png (from its first episode)
#       a frame 10% in, fits inside 400x400 like the game covers
#   Downloads\<staging>\shows-previews\<episode>.png   85x48 thumbnail for the episode list
#   SHA256SUMS refreshed.
# Re-running only converts what is new or changed; files still downloading are skipped for now.
set -eu
NAMER="$(dirname "$(readlink -f "$0")")/show-names.py"
[ -f "$NAMER" ] || { echo "show-names.py must sit next to $0" >&2; exit 1; }
PLAN_ONLY=0
[ "${1:-}" = "--plan" ] && { PLAN_ONLY=1; shift; }

PROFILE=${1:-}
case "$PROFILE" in
	theo) STAGE_NAME=kidmode-2606 ;;
	lucy) STAGE_NAME=kidmode-lucy ;;
	*) echo "usage: bash $0 [--plan] theo|lucy" >&2; exit 2 ;;
esac

WIN_HOME=${KID_WIN_HOME:-}
if [ -z "$WIN_HOME" ]; then
	for d in /mnt/c/Users/*/; do [ -d "${d}Downloads/$STAGE_NAME" ] && WIN_HOME=${d%/}; done
fi
[ -n "$WIN_HOME" ] || { echo "Can't find Downloads/$STAGE_NAME" >&2; exit 1; }
STAGE="$WIN_HOME/Downloads/$STAGE_NAME"
SRCROOT=${KID_SHOWS_SRC:-$WIN_HOME/Desktop/Claude Work Space/Shows}
[ -d "$SRCROOT" ] || { echo "No source folder: $SRCROOT" >&2; exit 1; }

if [ "$PLAN_ONLY" = 1 ]; then
	for set in "$PROFILE" both; do
		[ -d "$SRCROOT/$set" ] || continue
		python3 "$NAMER" "$SRCROOT/$set" | while IFS=$'\t' read -r kind src show out; do
			[ "$show" = - ] && show=""
			printf '%s\t%s\t%s\n' "${src#"$SRCROOT"/}" "$kind" "${show:+$show/}$out.mp4"
		done
	done
	exit 0
fi
command -v ffmpeg >/dev/null && command -v ffprobe >/dev/null || {
	echo "ffmpeg is not installed. Run: sudo apt-get update && sudo apt-get install -y ffmpeg" >&2; exit 1; }

OUT="$STAGE/shows"; COV="$STAGE/shows-covers"; PRE="$STAGE/shows-previews"
mkdir -p "$OUT" "$COV" "$PRE"
shopt -s nullglob nocaseglob

# still downloading (browser placeholder: empty file, or a "<name>.*.part" next to it)?
downloading() { local f=$1 p; [ -s "$f" ] || return 0; for p in "${f%.*}".*.part "$f".part; do [ -e "$p" ] && return 0; done; return 1; }
poster_for() { # <path without extension> -> poster file if one exists
	for e in png jpg jpeg; do [ -f "$1.$e" ] && { echo "$1.$e"; return; }; done; }

# ffmpeg filter: fit inside WxH, even sizes, Lanczos
fit() { echo "scale=w=$1:h=$2:force_original_aspect_ratio=decrease:flags=lanczos,scale=trunc(iw/2)*2:trunc(ih/2)*2"; }

convert() { # <src> <dst.mp4>
	local src=$1 dst=$2
	if [ -f "$dst" ] && [ "$dst" -nt "$src" ]; then echo "  up to date: ${dst#"$OUT"/}"; return; fi
	mkdir -p "$(dirname "$dst")"
	echo "  converting: ${dst#"$OUT"/}"
	ffmpeg -nostdin -hide_banner -loglevel error -stats -y -i "$src" \
		-map 0:v:0 -map '0:a:0?' -sn -dn -map_metadata -1 \
		-vf "$(fit 720 480)" -c:v libx264 -preset slow -crf 23 -profile:v high -level 4.0 -pix_fmt yuv420p \
		-c:a aac -b:a 128k -ac 2 -ar 48000 -movflags +faststart -f mp4 "$dst.part"
	mv -f "$dst.part" "$dst"
}

cover() { # <video (converted)> <poster or ""> <dst.png>
	local vid=$1 poster=$2 dst=$3
	if [ -n "$poster" ]; then
		[ -f "$dst" ] && [ "$dst" -nt "$poster" ] && return
		ffmpeg -nostdin -hide_banner -loglevel error -y -i "$poster" -vf "scale=w=400:h=400:force_original_aspect_ratio=decrease:flags=lanczos" -frames:v 1 "$dst"
		echo "  cover (poster): $(basename "$dst")"; return
	fi
	[ -f "$dst" ] && [ "$dst" -nt "$vid" ] && return
	local dur at
	dur=$(ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 "$vid" | cut -d. -f1)
	at=$(( ${dur:-0} / 10 )); [ "$at" -ge 1 ] || at=1
	ffmpeg -nostdin -hide_banner -loglevel error -y -ss "$at" -i "$vid" -frames:v 1 \
		-vf "scale=w=400:h=400:force_original_aspect_ratio=decrease:flags=lanczos" "$dst"
	echo "  cover (frame at ${at}s): $(basename "$dst")"
}

preview() { # <cover png> <dst.png>: 85x48 on black for the episode list
	local src=$1 dst=$2
	[ -f "$dst" ] && [ "$dst" -nt "$src" ] && return
	ffmpeg -nostdin -hide_banner -loglevel error -y -i "$src" -frames:v 1 \
		-vf "scale=w=85:h=48:force_original_aspect_ratio=decrease:flags=lanczos,pad=85:48:(ow-iw)/2:(oh-ih)/2:color=black" "$dst"
}

declare -A COVER_OWNER=()
claim() { # cover names share one folder on the card: they must be unique
	local n=$1 who=$2
	if [ -n "${COVER_OWNER[$n]:-}" ] && [ "${COVER_OWNER[$n]}" != "$who" ]; then
		echo "Two items would share the name '$n' (${COVER_OWNER[$n]} and $who). Rename one. Stopping." >&2; exit 1
	fi
	COVER_OWNER[$n]=$who
}

found=0
for set in "$PROFILE" both; do
	S="$SRCROOT/$set"; [ -d "$S" ] || continue
	echo "== Shows\\$set"
	mapfile -t PLAN < <(python3 "$NAMER" "$S")
	declare -A FIRST=()
	for line in "${PLAN[@]}"; do
		IFS=$'\t' read -r kind src show out <<<"$line"
		rel=${src#"$S"/}
		if downloading "$src"; then echo "  still downloading, skipped for now: $rel"; continue; fi
		claim "$out" "$set/$rel"
		if [ "$kind" = episode ]; then
			dst="$OUT/$show/$out.mp4"
			convert "$src" "$dst"
			cover "$dst" "$(poster_for "${src%.*}")" "$COV/$out.png"
			preview "$COV/$out.png" "$PRE/$out.png"
			if [ -z "${FIRST[$show]:-}" ]; then
				FIRST[$show]=1
				claim "$show" "$set/$(dirname "$rel")"
				cover "$dst" "$(poster_for "$(dirname "$src")")" "$COV/$show.png"
			fi
		else
			dst="$OUT/$out.mp4"
			convert "$src" "$dst"
			cover "$dst" "$(poster_for "${src%.*}")" "$COV/$out.png"
		fi
		found=$((found + 1))
	done
	unset FIRST
done
[ "$found" -gt 0 ] || { echo "No videos found under $SRCROOT/$PROFILE or $SRCROOT/both."; exit 1; }

# anything staged that is no longer in the source folders
while IFS= read -r f; do
	base=$(basename "${f%.mp4}")
	[ -n "${COVER_OWNER[$base]:-}" ] || echo "NOTE: staged but no longer in the source: ${f#"$STAGE"/} (delete it from the staging if unwanted)"
done < <(find "$OUT" -type f -name '*.mp4')

cd "$STAGE"
{ grep -v -e '  shows/' -e '  shows-covers/' -e '  shows-previews/' SHA256SUMS 2>/dev/null || true
  find shows shows-covers shows-previews -type f ! -name '*.part' | sort | while IFS= read -r f; do sha256sum "$f"; done; } >SHA256SUMS.new
mv SHA256SUMS.new SHA256SUMS
sha256sum -c --quiet SHA256SUMS && echo "Staged $found videos for $PROFILE; $STAGE_NAME SHA256SUMS refreshed ($(wc -l <SHA256SUMS) files)"
du -sh shows | sed 's/^/Size on card: /'
