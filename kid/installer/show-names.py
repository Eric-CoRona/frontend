#!/usr/bin/env python3
"""Tidy names for kid-mode Shows.

  python3 show-names.py <folder> [<folder> ...]

Each <folder> holds show folders (episodes inside) and movie files. Prints one line per video:
  kind<TAB>source path<TAB>show name<TAB>output name (no extension)
kind is "episode" or "movie"; show name is "-" for movies (bash read collapses empty tab fields).

Episodes:  "<Show> - S04E01 - <Title>"   (zero-padded so file order = play order; the launcher
           hides the "<Show> - " and "S04E01 - " parts; the show name keeps cover names unique
           in the card's single Shows catalogue folder)
Movies:    "<Title> (<Year>)" when a year is in the name, else "<Title>"
Names are plain ASCII (the kid font has no accents) and safe on exFAT.
"""
import os, re, sys, unicodedata

VIDEO = {".mp4", ".mkv", ".m4v", ".mov", ".avi", ".webm", ".mpg", ".mpeg", ".wmv"}
SMALL = {"a", "an", "the", "and", "but", "or", "nor", "for", "of", "on", "in", "to", "at", "by", "as", "vs"}
TYPOS = {"hauned": "Haunted"}
JUNK = re.compile(r"""(?ix)
    \b(480p|576p|720p|1080p|2160p|4k|x264|x265|h\.?264|h\.?265|hevc|avc|aac|ac3|mp3|web-?dl|webrip|
       hdtv|dvdrip|bluray|brrip|xvid|divx|10bit|8bit|remux|proper|repack|eng|english|subs?)\b""")

def ascii_safe(s):
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode()
    s = s.replace(":", " - ")
    s = re.sub(r'[*?"<>|\/]', "", s)
    return s

def tidy(s):
    """Separators to spaces, drop site/codec/id tags, collapse spaces."""
    s = ascii_safe(s)
    s = re.sub(r"\.ia$", "", s, flags=re.I)
    s = re.sub(r"[_.]+", " ", s)
    s = re.sub(r"\[[^\]]*\]", " ", s)                                   # [ids], [Final Season 4 Episode]
    s = re.sub(r"\((?:[^)]*\b(?:com|net|org|www)\b[^)]*)\)", " ", s, flags=re.I)  # (axekin com)
    s = JUNK.sub(" ", s)
    s = re.sub(r"\(\s*\)", " ", s)
    s = re.sub(r"\s+", " ", s).strip(" -_,")
    return s

def title_case(s):
    words = s.split(" ")
    shout = s.upper() == s and any(c.isalpha() for c in s)
    out = []
    for i, w in enumerate(words):
        core = w.strip("()\"'-,!?")
        low = core.lower()
        if low in TYPOS:
            w = w.replace(core, TYPOS[low]); out.append(w); continue
        first_or_last = i == 0 or i == len(words) - 1 or (out and out[-1].endswith(("-", ":")))
        if low in SMALL and not first_or_last:
            w = w.replace(core, low)
        elif core and (core.islower() or shout or core.istitle() or core[:1].isupper() and core[1:].islower()):
            w = w.replace(core, core[:1].upper() + core[1:].lower() if (shout or core.islower() or core.istitle()) else core)
        out.append(w)
    return " ".join(out)

EP_PATTERNS = [
    re.compile(r"(?i)\bS(?:eason)?\s*0*(\d{1,2})\s*[-_. ]*\s*E(?:p(?:isode)?)?\s*0*(\d{1,3})\b"),
    re.compile(r"(?i)\bSeason\s*0*(\d{1,2})\s*[-,]?\s*Episode\s*0*(\d{1,3})\b"),
    re.compile(r"(?i)\b0*(\d{1,2})x0*(\d{1,3})\b"),
]
EP_ONLY = re.compile(r"(?i)\b(?:Episode|Ep)\s*0*(\d{1,3})\b")

def episode_parts(stem, show_words):
    s = tidy(stem)
    season = ep = None
    for p in EP_PATTERNS:
        m = p.search(s)
        if m:
            season, ep = int(m.group(1)), int(m.group(2)); title = s[m.end():]; before = s[:m.start()]; break
    else:
        m = EP_ONLY.search(s)
        if m:
            season, ep = 1, int(m.group(1)); title = s[m.end():]; before = s[:m.start()]
        else:
            m = re.match(r"\s*0*(\d{1,3})\b", s)
            if m:
                season, ep = 1, int(m.group(1)); title = s[m.end():]; before = ""
            else:
                title, before = s, ""
    title = title.strip(" -_:,.")
    if title.startswith("(") and title.endswith(")") and title.count("(") == 1:
        title = title[1:-1]
    if not title.strip() and before.strip():
        # nothing after the number: whatever came before it, minus the show name
        title = before
        for w in show_words:
            title = re.sub(r"(?i)^\s*" + re.escape(w) + r"\b", "", title)
    title = re.sub(r"\s+", " ", title).strip(" -_:,.()")
    return season, ep, title_case(title) if title else ""

def show_name(folder, stems):
    name = title_case(tidy(folder))
    # episodes often start with the full show name ("The Magic School Bus S1E01 ..."): use it when it
    # contains the folder name
    prefixes = []
    for st in stems:
        s = tidy(st)
        for p in EP_PATTERNS + [EP_ONLY]:
            m = p.search(s)
            if m:
                prefixes.append(s[:m.start()].strip(" -_:,")); break
    if prefixes and all(p == prefixes[0] for p in prefixes) and prefixes[0]:
        cand = title_case(prefixes[0])
        if name.lower() in cand.lower() and len(cand) <= len(name) + 6:
            name = cand
    return name

def is_video(f):
    return os.path.splitext(f)[1].lower() in VIDEO

def ia_copy(f, siblings):
    """Internet Archive's "<name>.ia.mp4" copy, when the original "<name>.<ext>" is also there."""
    stem = os.path.splitext(f)[0]
    if not stem.lower().endswith(".ia"):
        return False
    orig = stem[:-3].lower()
    return any(is_video(o) and os.path.splitext(o)[0].lower() == orig for o in siblings)

def plan(folder):
    rows = []
    for entry in sorted(os.listdir(folder), key=str.lower):
        path = os.path.join(folder, entry)
        if os.path.isdir(path):
            files = sorted([f for f in os.listdir(path) if is_video(f) and os.path.isfile(os.path.join(path, f))], key=str.lower)
            files = [f for f in files if not ia_copy(f, files)]
            if not files:
                continue
            stems = [os.path.splitext(f)[0] for f in files]
            show = show_name(entry, stems)
            show_words = [show, re.sub(r"(?i)^the\s+", "", show), entry]
            auto = 0
            for f, st in zip(files, stems):
                season, ep, title = episode_parts(st, show_words)
                if ep is None:
                    auto += 1; season, ep = 1, auto
                code = "S%02dE%02d" % (season, ep)
                out = "%s - %s" % (show, code) + (" - " + title if title else "")
                rows.append(("episode", path + "/" + f, show, out))
        elif is_video(entry) and not ia_copy(entry, os.listdir(folder)):
            stem = os.path.splitext(entry)[0]
            s = tidy(stem)
            year = None
            m = re.search(r"[\(\[ ]((?:19|20)\d\d)[\)\] ]?\s*$", s)
            if m:
                year = m.group(1); s = s[:m.start()].strip(" -(")
            t = title_case(s)
            rows.append(("movie", path, "-", t + (" (%s)" % year if year else "")))
    return rows

if __name__ == "__main__":
    for folder in sys.argv[1:]:
        for r in plan(folder):
            print("\t".join(r))
