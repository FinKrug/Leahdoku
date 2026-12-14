#!/usr/bin/env python3
"""Builds the word lists for Leahdle and Word hive.

Usage (from the project folder):

    pip install wordfreq            # word frequencies (once)
    python3 tools/words/build_words.py [--cache DIR]

Downloads the public sources listed in SOURCES into a cache folder (default
/tmp/leahdoku-words-cache, outside the repo), filters them, and writes:

    src/shared/Games/Words/WordsLeahdleData.luau   Leahdle answers + extra valid guesses
    src/shared/Games/Words/WordsHiveData.luau      Word hive counted words + bonus words
    tests/games/leahdle/LeahdleBannedHashes.luau   FNV-1a hashes of every banned word, so
                                                   tests can prove no list has one without the
                                                   repo carrying a profanity list in plain text

See README.md next to this file for what each list is and why.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import urllib.request

try:
    from wordfreq import zipf_frequency
except ImportError:  # pragma: no cover
    sys.exit("Needs wordfreq:  pip install wordfreq")

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
WORDS_DIR = os.path.join(ROOT, "src", "shared", "Games", "Words")
TEST_DIR = os.path.join(ROOT, "tests", "games", "leahdle")

GH = "https://raw.githubusercontent.com"
SCOWL = f"{GH}/rdeits/SCOWL-mirror/master/final"
SOURCES = {
    # Wordle's original answer list (2,309 after NYT's early removals) and allowed guesses.
    "wordle_answers": f"{GH}/3b1b/videos/master/_2022/wordle/data/possible_words.txt",
    "wordle_allowed": f"{GH}/3b1b/videos/master/_2022/wordle/data/allowed_words.txt",
    # Profanity lists.
    "ldnoobw": f"{GH}/LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words/master/en",
    "profane": f"{GH}/zacanger/profane-words/master/words.json",
    # Scrabble-style dictionary (no proper nouns), for Hive bonus words.
    "enable": f"{GH}/dolph/dictionary/master/enable1.txt",
}
SCOWL_SIZES = [10, 20, 35, 40, 50]
for _n in SCOWL_SIZES:
    SOURCES[f"scowl_english_{_n}"] = f"{SCOWL}/english-words.{_n}"
    SOURCES[f"scowl_american_{_n}"] = f"{SCOWL}/american-words.{_n}"
for _name in ["english-upper.35", "english-upper.40", "english-upper.50",
              "english-proper-names.50", "american-upper.50"]:
    SOURCES["scowl_" + _name] = f"{SCOWL}/{_name}"

# Tuning (see README).
EASY_ANSWERS = 400          # the most common Leahdle answers, used for her first 3 games
HIVE_CORE_ZIPF = 3.0        # counted Hive words: SCOWL size <= 35 and at least this common...
HIVE_CORE_ZIPF_WIDE = 3.6   # ...or SCOWL size <= 50 (newer words: email, online) and this common
HIVE_BONUS_ZIPF = 2.0       # bonus words: any SCOWL <= 50 or ENABLE word at least this common
HIVE_MIN_LEN = 4
HIVE_MAX_LEN = 15


def fetch(cache: str, key: str) -> str:
    path = os.path.join(cache, key)
    if not os.path.exists(path):
        url = SOURCES[key]
        print(f"  downloading {url}")
        with urllib.request.urlopen(url, timeout=60) as r:
            data = r.read()
        with open(path, "wb") as f:
            f.write(data)
    with open(path, "rb") as f:
        raw = f.read()
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        return raw.decode("latin-1")


def words_of(text: str) -> list[str]:
    return [w.strip() for w in text.splitlines() if w.strip()]


def read_list(name: str) -> list[str]:
    out = []
    path = os.path.join(HERE, name)
    if not os.path.exists(path):
        # banned_extra.txt is git-ignored (it lists crude words), so a fresh clone won't have it.
        # Refuse to build without it rather than silently letting those words back in.
        raise SystemExit(f"Missing tools/words/{name}. It is kept out of git on purpose; copy it "
                         "from Finley's computer before rebuilding the word lists.")
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.split("#", 1)[0].strip().lower()
            if line:
                out.append(line)
    return out


def inflections(w: str) -> set[str]:
    """Simple English inflections, so banning "kill" also bans "kills", "killed", "killing"."""
    forms = {w, w + "s", w + "es", w + "ed", w + "d", w + "ing", w + "er", w + "ers", w + "y",
             w + "ly", w + "r", w + "rs"}
    if w.endswith("e"):
        forms |= {w[:-1] + "ing", w[:-1] + "ed"}
    if re.search(r"[^aeiou][aeiou][bdgklmnprt]$", w):
        d = w + w[-1]
        forms |= {d + "ed", d + "ing", d + "er", d + "ers", d + "y"}
    if w.endswith("y"):
        forms |= {w[:-1] + "ies", w[:-1] + "ied"}
    return forms


def fnv1a(word: str) -> int:
    h = 2166136261
    for ch in word.encode("ascii"):
        h ^= ch
        h = (h * 16777619) % 4294967296
    return h


def zipf(w: str) -> float:
    return zipf_frequency(w, "en")


def luau_block(words: list[str], per_line: int = 98) -> str:
    """Words as lines of at most ~per_line chars inside a [[...]] string."""
    lines, cur = [], ""
    for w in words:
        if cur and len(cur) + 1 + len(w) > per_line:
            lines.append(cur)
            cur = w
        else:
            cur = w if not cur else cur + " " + w
    if cur:
        lines.append(cur)
    return "[[\n" + "\n".join(lines) + "\n]]"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", default="/tmp/leahdoku-words-cache")
    args = ap.parse_args()
    os.makedirs(args.cache, exist_ok=True)
    print("Sources:")
    texts = {k: fetch(args.cache, k) for k in SOURCES}

    # ---- banned words
    banned: set[str] = set()
    for w in words_of(texts["ldnoobw"]):
        if re.fullmatch(r"[a-z]+", w.lower()):
            banned.add(w.lower())
    for w in json.loads(texts["profane"]):
        if re.fullmatch(r"[a-z]+", w.lower()):
            banned.add(w.lower())
    for w in read_list("banned_extra.txt"):
        banned |= inflections(w)
    # Profanity lists hold some stems; ban their plain verb/noun endings too (not -y/-r/-d,
    # which turn harmless stems like "armo" into real words like "armor").
    for w in list(banned):
        if len(w) >= 4:
            banned |= {w + "s", w + "es", w + "ed", w + "ing", w + "er", w + "ers"}
    print(f"Banned words (with inflections): {len(banned)}")

    # ---- Leahdle
    answers = [w for w in words_of(texts["wordle_answers"]) if re.fullmatch(r"[a-z]{5}", w)]
    allowed = [w for w in words_of(texts["wordle_allowed"]) if re.fullmatch(r"[a-z]{5}", w)]
    answer_exclude = set(read_list("answer_exclude.txt"))
    dropped = sorted(w for w in answers if w in banned or w in answer_exclude)
    answers = [w for w in answers if w not in banned and w not in answer_exclude]
    # Most common first, so her first games can use the friendliest words.
    answers.sort(key=lambda w: (-zipf(w), w))
    answer_set = set(answers)
    guesses = sorted(set(w for w in allowed + list(answer_exclude)
                         if w not in banned and w not in answer_set))
    print(f"Leahdle: {len(answers)} answers ({len(dropped)} dropped), {len(guesses)} more guesses")

    # ---- Hive
    level: dict[str, int] = {}
    for n in SCOWL_SIZES:
        for k in ("english", "american"):
            for w in words_of(texts[f"scowl_{k}_{n}"]):
                if re.fullmatch(r"[a-z]+", w):
                    level[w] = min(level.get(w, 99), n)
    proper: set[str] = set()
    for k in SOURCES:
        if "upper" in k or "proper" in k:
            for w in words_of(texts[k]):
                if w[:1].isupper():
                    proper.add(w.lower())
    enable = set(words_of(texts["enable"]))
    exclude = set(read_list("hive_exclude.txt"))

    def hive_shape(w: str) -> bool:
        return (HIVE_MIN_LEN <= len(w) <= HIVE_MAX_LEN and re.fullmatch(r"[a-z]+", w) is not None
                and "s" not in w and len(set(w)) <= 7 and w not in banned)

    core = []
    for w, lv in level.items():
        if not hive_shape(w) or w in exclude:
            continue
        z = zipf(w)
        if lv <= 35 and z >= HIVE_CORE_ZIPF:
            core.append(w)
        elif lv <= 50 and z >= HIVE_CORE_ZIPF_WIDE and w not in proper:
            core.append(w)
    core.sort(key=lambda w: (-zipf(w), w))
    core_set = set(core)
    bonus = sorted(
        w for w in (set(level) | enable)
        if w not in core_set and hive_shape(w) and (level.get(w, 99) <= 50 or w in enable)
        and zipf(w) >= HIVE_BONUS_ZIPF and not (w in proper and w not in enable)
    )
    print(f"Hive: {len(core)} counted words, {len(bonus)} bonus words")

    # ---- write
    os.makedirs(WORDS_DIR, exist_ok=True)
    os.makedirs(TEST_DIR, exist_ok=True)
    header = ("--!strict\n-- GENERATED by tools/words/build_words.py. Do not edit by hand; "
              "change the script\n-- (or banned_extra.txt / hive_exclude.txt) and rebuild.\n")
    leahdle = (header +
               "-- answers: Leahdle answers, most common first (the first "
               f"{EASY_ANSWERS} are her easy words).\n"
               "-- guesses: every other accepted guess, alphabetical.\n\n"
               "return {\n"
               f"\teasyCount = {EASY_ANSWERS},\n"
               f"\tanswers = {luau_block(answers)},\n"
               f"\tguesses = {luau_block(guesses)},\n"
               "}\n")
    hive = (header +
            "-- core: Word hive's counted words (4+ letters, no S, at most 7 different letters),\n"
            "-- most common first. bonus: rarer real words that are accepted but don't count.\n\n"
            "return {\n"
            f"\tcore = {luau_block(core)},\n"
            f"\tbonus = {luau_block(bonus)},\n"
            "}\n")
    # Only hash banned words that some source could put in a list (keeps the file small).
    universe = set(allowed) | set(words_of(texts["wordle_answers"])) | set(level) | enable
    hashes = sorted({fnv1a(w) for w in banned if w in universe})
    lines, cur = [], "\t"
    for h in hashes:
        piece = f"{h},"
        if len(cur) + len(piece) + 1 > 98:
            lines.append(cur.rstrip())
            cur = "\t"
        cur += piece + " "
    lines.append(cur.rstrip())
    banned_mod = ("--!strict\n-- GENERATED by tools/words/build_words.py: FNV-1a (32-bit) hashes "
                  "of every banned word.\n-- Tests hash each listed word and fail on a match, "
                  "so the repo never stores the words.\n\nreturn {\n" + "\n".join(lines) + "\n}\n")
    out = {
        os.path.join(WORDS_DIR, "WordsLeahdleData.luau"): leahdle,
        os.path.join(WORDS_DIR, "WordsHiveData.luau"): hive,
        os.path.join(TEST_DIR, "LeahdleBannedHashes.luau"): banned_mod,
    }
    for path, text in out.items():
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        print(f"wrote {os.path.relpath(path, ROOT)} ({len(text.encode()) / 1024:.1f} KB)")
    if dropped:
        print("Dropped Wordle answers:", " ".join(dropped))


if __name__ == "__main__":
    main()
