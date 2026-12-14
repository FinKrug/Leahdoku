# Word lists (Leahdle and Word hive)

`build_words.py` makes the word lists the word games use. It downloads public lists from
GitHub (into `/tmp/leahdoku-words-cache`, never into the repo), filters them, and writes:

| File | What | Size |
| --- | --- | --- |
| `src/shared/Games/Words/WordsLeahdleData.luau` | Leahdle answers (2,210, most common first) and extra valid guesses (10,465) | ~75 KB |
| `src/shared/Games/Words/WordsHiveData.luau` | Word hive counted words (7,736, most common first) and bonus words (10,626) | ~140 KB |
| `tests/games/leahdle/LeahdleBannedHashes.luau` | FNV-1a hashes of every banned word the sources contain (tests only, not shipped) | ~21 KB |

Rebuild after changing the script or a list:

```
pip install wordfreq
python3 tools/words/build_words.py
bash tools/run_tests.sh
```

The output is deterministic for the same sources and wordfreq version, so the daily puzzles
only change when the lists do. (Changing the lists changes which word or hive a given day gets;
that's fine before launch, but avoid it mid-day.)

## Sources

- **Wordle's original lists** (via `3b1b/videos`, `_2022/wordle/data`): `possible_words.txt`
  (2,309 answers) and `allowed_words.txt` (12,953 guesses).
- **SCOWL** (via `rdeits/SCOWL-mirror`, `final/`): `english-words.*` and `american-words.*`
  sizes 10-50 (common words, no proper nouns), plus the `*-upper.*` and `*proper-names*` lists
  to spot names.
- **ENABLE** (`dolph/dictionary/enable1.txt`): a Scrabble-style list with no proper nouns, for
  Hive bonus words.
- **wordfreq** (pip): how common each word is (Zipf scale, 0-8), used to rank and trim.
- **Profanity**: `LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words` (`en`) and
  `zacanger/profane-words` (`words.json`).

## Rules

**Banned everywhere** (answers, guesses, Hive words, bonus words): both profanity lists (plus
their -s/-es/-ed/-ing/-er forms) and `banned_extra.txt`, my own list of sad, morbid, violent,
crude, medical-gross, drug and slur-adjacent words the profanity lists miss (with simple
inflections). Tests prove no list contains a banned word by checking hashes, so the repo never
stores the profanity lists themselves. `banned_extra.txt` is git-ignored for the same reason: it
lives only on Finley's computer, and the build script stops if it's missing.

**Leahdle answers**: Wordle's answer list minus banned words and `answer_exclude.txt` (names,
places and politics that still work as guesses), sorted most common first. Her first 3 unlimited
games draw from the first 400 (the friendliest words). Wordle's list already has no plain
plurals. **Valid guesses**: Wordle's allowed list minus banned words.

**Word hive counted words**: SCOWL size <= 35 with wordfreq Zipf >= 3.0, or SCOWL size <= 50
with Zipf >= 3.6 and not a name (catches newer words like "email" and "online"); 4-15 letters;
no letter S (S is never a hive letter, so no plural floods); at most 7 different letters; minus
banned words and `hive_exclude.txt` (names, brands, slang). **Bonus words**: any SCOWL <= 50 or
ENABLE word with Zipf >= 2.0 that isn't counted: accepted when typed, but they score nothing and
never show up in hints or the missed-words list.

To drop or allow a word, edit the matching `.txt` file and rebuild.
