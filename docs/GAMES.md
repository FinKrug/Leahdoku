# Leahdoku games hub: the contract

Leahdoku is becoming a hub of seven daily games (like LinkedIn Games) inside one Roblox experience.
This file is the contract between the shared foundation and each game. Read docs/ARCHITECTURE.md
first; everything there still applies (style, 44 px touch targets, UI built in code, no Roblox APIs
in pure logic modules, typed Luau, tabs, double quotes).

## Games

| id | Name | Screen name | Who builds it |
| --- | --- | --- | --- |
| `leahdoku` | Leahdoku | `Game` (existing) | already built |
| `samebrain` | Same Brain | `SameBrain` | same-brain agent |
| `leahdle` | Leahdle | `Leahdle` | words agent |
| `hive` | Word hive | `Hive` | words agent |
| `zip` | Zip | `Zip` | paths agent |
| `pairs` | Connect the pairs | `Pairs` | paths agent |
| `memory` | Memory match | `Memory` | memory agent |

Leahdle: Wordle-style 5-letter daily word + unlimited mode; on-screen keyboard; built-in word list.
Word hive: Spelling Bee-style, 7 letters around a center letter, words of 4+ letters that use the center.
Zip: draw one path through an N×N grid that visits numbered cells in order and fills every cell.
Connect the pairs: Flow Free-style; link matching sticker pairs with lines until every cell is filled.
Memory match: flip cards to find sticker pairs; time and moves.
Same Brain: two-player Krillion twist. Same daily prompts for both ("Name a fruit"), 25 s each,
answers reveal side by side once both are done; points for matching answers, a bonus for valid
answers the other missed; each player can veto the other's bad answers. The lobby keeps a button to
the finished round (`reviewDaily` in the registry): her own answers, then the comparison.
Matching: `SameBrainLogic.isMatch` has the rules (capitals, plurals, typos, `SYNONYM_GROUPS`, words
the prompt already says). What they can't match goes to Roblox's `TextGenerator` on the server
(`SameBrainJudge`), once per day; the verdict is saved in the DataStore `LeahdokuSameBrain_v1` so
both players see the same result, and reaches the client as `matched` in the partner's round. If
the model can't be reached, the rules decide and it's asked again later.
Filtering: Roblox only filters text whose author is in the same server, so each player's answers are
filtered for the other one while they're online (`SameBrainServer.shareAnswers`, on finishing a round
and on joining) and the filtered copies are kept in the same DataStore for later.
`SameBrainPrompts.special[dayKey]` swaps in themed prompts for one exact day (Dec 25, 2026 is Christmas-themed).
A round has 10 prompts: 5 from `general` + `personal`, 5 from `playful`, alternating. Rounds before
`SameBrainLogic.TEN_FROM` (2026-12-29) had 5 and keep them (`countFor(day)`).

Every game has: a daily shared puzzle (same for both players, turns over at midnight US Central via
`Schema.dayKey`), an unlimited mode (Same Brain: daily only), its own stats, its own streaks, a
how-to-play, a skippable guided practice (Memory match and Same Brain may use cards only), and a
Hint button for logic games (Zip, Connect the pairs, Leahdle optional, Hive optional).
Her first 3 puzzles in a game use Easy/small regardless of settings (`gameSave.stats.played < 3`).

## File ownership (agents work in parallel in the same folder: never edit files you don't own)

| Owner | Files |
| --- | --- |
| foundation | everything that already exists, plus `src/shared/Config/Games.luau`, `src/shared/Save/GameSaves.luau`, `src/client/UI/GameShell.luau`, `src/client/UI/HowToPlay.luau`, `src/client/Screens/GameLobby.luau`, `src/client/Screens/LeahdokuLobby.luau`, `src/client/Screens/Placeholder.luau`, `src/server/GameServers/init` wiring, `tools/`, docs |
| words | `src/shared/Games/Leahdle/*`, `src/shared/Games/Hive/*`, `src/shared/Games/Words/*`, `src/client/Screens/Games/Leahdle.luau`, `src/client/Screens/Games/Hive.luau`, `tests/games/leahdle/`, `tests/games/hive/` |
| paths | `src/shared/Games/Zip/*`, `src/shared/Games/Pairs/*`, `src/client/Game/PathBoard.luau`, `src/client/Screens/Games/Zip.luau`, `src/client/Screens/Games/Pairs.luau`, `tests/games/zip/`, `tests/games/pairs/` |
| memory | `src/shared/Games/Memory/*`, `src/client/Screens/Games/Memory.luau`, `tests/games/memory/` |
| same-brain | `src/shared/Games/SameBrain/*`, `src/client/Screens/Games/SameBrain.luau`, `src/server/GameServers/SameBrainServer.luau`, `tests/games/samebrain/` |

**Module names must be unique across the whole project** (the test runner flattens files into one
folder). Prefix every game file with the game: `LeahdleEngine.luau`, `ZipGenerator.luau`, ...

Each game owns a save module `src/shared/Games/<Name>/<Name>Save.luau` (e.g. `LeahdleSave.luau`,
`HiveSave.luau`, `ZipSave.luau`, `PairsSave.luau`, `MemorySave.luau`, `SameBrainSave.luau`).
The foundation creates a stub for each **only if the file does not exist yet**; a game agent
overwrites its stub freely. Its exports (all pure Luau, never trust input):

```lua
-- Required:
Save.sanitizeCurrent(raw: any): any?   -- the board in progress for this game, or nil if unusable
-- Optional (omit if the game doesn't need it):
Save.sanitizeExtra(raw: any): any?     -- game-owned extra state (e.g. Same Brain rounds)
Save.publicExtra(extra: any): any?     -- the part of `extra` the partner may see (sanitized again on arrival)
```

Keep saved blobs small (a few KB per game). Strings: cap lengths. Tables: cap counts.

## Requires (Rojo layout)

- `src/shared/Games/Zip/ZipGenerator.luau` → `ReplicatedStorage.Shared.Games.Zip.ZipGenerator`.
  Inside the same folder: `require(script.Parent.ZipSave)`. From shared engine code in another
  game folder: `require(script.Parent.Parent.Words.WordList)`.
- Client screens: `src/client/Screens/Games/Zip.luau` → `Client.Screens.Games.Zip`.
- From client code, reach shared modules the way existing screens do
  (`local Shared = ReplicatedStorage:WaitForChild("Shared")` then `require(Shared.Games.Zip.ZipGenerator)`).
- Pure logic modules (engines, generators, save modules) use only `script.Parent...` requires and
  no Roblox APIs, so `tools/run_tests.sh` can run them in the plain Luau CLI.

## Save shape (version 1, additive)

Existing Leahdoku fields stay exactly as they are. New:

```lua
data.games = {
  [gameId] = {
    stats = { played = 0, won = 0, bestTime = nil, bestScore = nil },
    daily = { ["2026-12-25"] = Result },   -- first result per day, newest 60 days
    runs = { played = Run?, won = Run? },   -- current streak runs, never trimmed (see Streaks)
    current = nil,                          -- game blob, via <Name>Save.sanitizeCurrent
    extra = nil,                            -- game blob, via <Name>Save.sanitizeExtra
    seenHelp = false,                       -- how-to-play shown once
  },
}
-- Result (generic, sanitized by Schema):
Result = {
  time = 0,         -- whole seconds, 0..360000
  won = true,       -- finished/solved (false = gave up / failed, e.g. Leahdle out of guesses)
  score = nil,      -- optional int 0..1e6 (Hive points, Same Brain points, Memory moves...)
  grid = nil,       -- optional string ≤ 64 chars of [A-Za-z0-9._-] (e.g. Leahdle "GYB.." colors)
}
-- Run (Schema.Run): the current block of consecutive days, as Schema.dayNumber values.
Run = { start = 20812, last = 20830 }   -- integers, start <= last
-- Leahdoku has one too: data.dailyRun = Run? (days with a daily solve).
```

**Parked daily (`extra.parkedDaily`).** Each game has one `current` slot, so starting Unlimited
while today's daily is unfinished would overwrite it with her first move. Every game with an
unlimited mode (Leahdle, Hive, Zip, Pairs, Memory) therefore keeps that daily safe in
`extra.parkedDaily` (a `current` blob, cleaned by the game's own `sanitizeCurrent` inside its
`sanitizeExtra`; other `extra` fields are kept):
- Starting Unlimited (or a new unlimited board) parks `current` first when it is today's
  unrecorded daily (Hive also parks a recorded daily she kept playing, mode `"extra"`).
- Opening the Daily when `current` isn't today's daily restores today's parked one into
  `current`. The parked copy is cleared once she opens the Daily (restored, superseded by
  `current`, or from a past day: a parked daily from another day is dropped) and when the daily
  is recorded.
- GameLobby treats a parked daily of today as in progress ("Continue today's puzzle"). It reads
  the day from the blob's usual field: `daily = dayKey` (Zip, Pairs, Memory) or
  `day = dayKey` with `mode = "daily"` (Leahdle, Hive). Leahdle and Hive used to park in
  `extra.daily`; their `sanitizeExtra` still reads that and stores it as `parkedDaily`.
- Pure helpers in the save modules: Zip/Pairs/Memory have `park(extra, current, today)`,
  `parkedFor(extra, today)`, `unpark(extra)`; every unlimited game has `forResume(current,
  today)`.

**A daily from an earlier day** (left unfinished before midnight) resumes as an unlimited board:
`<Name>Save.forResume` drops its daily tag, so it records with no `daily` key and never as a
late "today's" daily. Same Brain is daily-only: an unfinished round from an earlier day is
dropped when she opens the game.

### Streaks (unlimited)

The `daily` maps keep only the newest 60 days, so a streak counted from them alone would stop at
60. Each streak therefore also has a tiny stored **run** (`Run` above) that tracks the current
consecutive block forever; the 60-day maps stay as they are for the UI and partner summaries.
- Runs: `games[id].runs.played` (days with any daily result), `games[id].runs.won` (days with a
  won daily result), Leahdoku's `data.dailyRun` (days with a daily solve).
- Updated when a day's **first** daily result is applied (`Schema.applyGameResult` /
  `Schema.applySolve`, so server and client agree), via `Schema.extendRun(run, day)`: no run or a
  gap → new run of that day; the next day → `last = day`; the day before → `start = day`; a day
  inside, or an older day with a gap after it → unchanged. Only results the map kept count, and
  days more than one day ahead of now are refused (map and run; Leahdoku too).
- `Schema.sanitize` checks every run against its daily map: junk (non-integers, strings,
  start > last, outside 2000–2200, longer than 100000 days) is dropped, and the run is rebuilt so
  it ends on the map's newest counting day; it reaches back further than the map only when the
  map's block reaches the oldest day the map keeps. A save or summary without runs (from before
  runs existed) gets them rebuilt from the maps (so it starts from at most 60 days).
- Screens call the whole-save functions, which use the runs:
  `Schema.gameStreakFor(gameSave, today) -> (streak, doneToday)` my streak (won days; today's
  first result being a loss makes it 0), `Schema.togetherGameStreakFor(myGame, theirGame, today)
  -> (streak, bothToday)` (played days: a day counts when both have a result, won or not), and
  Leahdoku's `Schema.togetherStreakFor(myData, theirSummary, today)`. Today not done yet still
  counts up to yesterday. Lower level: `Schema.ownStreak(run, today)`,
  `Schema.togetherRunStreak(runA, runB, today)`. When a side has results but no runs (unsanitized
  old data) they fall back to the map-based `Schema.gameStreak(daily, today)`,
  `Schema.togetherGameStreak(myDaily, theirDaily, today)` and `Schema.togetherStreak(mine,
  theirs, today)`, which still exist (capped at 60 days).
- **Each game has its own together streak** (Leahdoku's from `dailyRun`). There is no
  cross-game streak.

Daily seed per game: `Schema.gameDaySeed(gameId, dayKey) -> number` (Leahdoku keeps `daySeed`).

## Client API (foundation adds to DataClient / app)

```lua
app.data:gameSave(id) -> GameSave                 -- always returns a table (defaults if new)
app.data:saveGameCurrent(id, current | false)     -- debounced like saveCurrent
app.data:recordGameResult(id, { daily = dayKey?, time, won, score?, grid? }) -> isBest: boolean
app.data:saveGameExtra(id, extra)
app.data:markGameHelpSeen(id)
app.data:getPartner() -> { ..., summary = { ..., dailyRun?, games = { [id] = { stats, daily, runs, public? } } } }
app.data:onPartnerSolved(fn)                      -- payload gains `game` (nil/"leahdoku" = Leahdoku)
```

`recordGameResult` updates stats (played +1; won +1 if won; bestTime if won and faster; bestScore
if higher), sets `daily[dayKey]` only if that day has no result yet (and then extends `runs`),
clears `current`, and the server
announces it to the partner (pop-up: "Leah solved today's Zip in 1:42").

Remotes added by the foundation: `SaveGameCurrent {game, current}`, `RecordGameResult {game, ...}`,
`SaveGameExtra {game, extra}`, `MarkGameHelpSeen {game}`. Unknown game ids are ignored.

Partner view: `summary.games[id] = { stats, daily, runs, public }` (plus Leahdoku's
`summary.dailyRun`; runs are re-checked against the maps on arrival), where `public` comes from
`<Name>Save.publicExtra(extra)`. If `src/server/GameServers/<Name>Server.luau` exists and exports
`preparePublic(public, fromUserId, toUserId, viewerExtra?) -> any` (may yield), the server passes
`public` through it before sending (`viewerExtra` is the receiving player's own `extra`). Same
Brain uses this to run TextService filtering and to add `matched`, see below. Errors there must
not break GetPartner (pcall; on failure send nil for that game's `public`).

## UI framework (foundation)

### Screens and routing
- Every game screen: `src/client/Screens/Games/<Screen>.luau` returning `{ new = function(app): Screen }`
  (same Screen shape as ARCHITECTURE.md). App registers each one from the registry; a missing or
  broken module falls back to `Placeholder` ("Coming soon").
- Home is the **Today hub**: save warning, Us card on top, then one card per game (icon, name, my
  daily ✓ + time, partner's ✓ + time, that game's together streak), then Characters and Settings.
  Tapping a card opens `GameLobby` with `{ game = id }` (Leahdoku → `LeahdokuLobby`, which holds the
  old Home's Leahdoku parts: Continue, daily card, size/difficulty chips, stats line).
- `GameLobby` (generic): title, How to play, Daily button (done? show my result + partner's),
  Unlimited button, Continue (if `current`), Practice (if the game supports it), stats (played,
  won, best, my streak, together streak). It routes to the game screen with params:
  `{ daily = true }`, `{ unlimited = true }`, `{ resume = true }`, or `{ practice = true }`.
  First visit to a game auto-opens How to play, then offers Practice.
- Game screens go back with `app.router:show("GameLobby", { game = id })`.

### Registry: `src/shared/Config/Games.luau`
```lua
Games.list: { GameDef }  -- in hub order
Games.byId: { [string]: GameDef }
GameDef = {
  id: string, name: string, blurb: string,   -- blurb: one short line for the card
  screen: string,             -- router screen name ("Zip")
  icon: string,               -- character id from Config/Characters used as the card icon
  hasUnlimited: boolean, hasPractice: boolean, hasHint: boolean,
  scoreLabel: string?,        -- e.g. "points" / "moves"; nil = time only
  lowerScoreIsBetter: boolean?,
  howTo: { { title: string, body: string } },   -- 3 short cards (games may add a demo, below)
}
```

### `src/client/UI/GameShell.luau`
Standard chrome so every game looks the same:
```lua
local shell = GameShell.new(app, { id = "zip", title = "Zip", showTimer = true,
                                   onBack = fn?, onHelp = fn?, onHint = fn? })
shell.frame        -- the screen's root Frame (parent it nothing; the screen returns it as `frame`)
shell.content      -- Frame between top bar and bottom area; put the game here
shell.bottom       -- Frame for game buttons (undo, restart, keyboard...)
shell:setTimerRunning(on)  shell:getElapsed()  shell:setElapsed(seconds)  shell:setTitle(text)
shell:setHintEnabled(on)
shell:showCoach(text?)     -- coach bubble for practice steps; nil hides it
shell:showWin({ title, lines = {string}, partnerLine = string?, image = string?,
                primary = { text, onClick }, secondary = { text, onClick }? })
shell:showMessage({ title, body, primary, secondary? })   -- generic overlay (lost, confirm...)
shell:hideOverlay()
shell:isBlocked()          -- true while hidden or an overlay / how-to-play is open (ignore keys then)
shell:destroy()
```
The shell pauses its timer while the screen is hidden (call `shell:onShow()` / `shell:onHide()`
from the screen's onShow/onHide).

### `src/client/UI/HowToPlay.luau`
```lua
HowToPlay.show(app, {
  title = "How to play Zip",
  cards = { { title, body, demo = function(frame: Frame) end? } },   -- demo draws a tiny animated example
  onDone = fn?,
})
```
Each game screen module may also export `howToCards(app) -> { cards }` with demos; GameLobby uses
it when present, otherwise the registry's text-only `howTo`.

### Style and feedback
- Colors, fonts, sizes, radii and tween timings from `app.theme` (Config/Theme). Build with
  `app.ui` (Components). Animations with `Game/Effects`. Cards: rounded, soft, matching Leahdoku.
- Sounds: `app.audio:play(name)` with existing names only: `place`, `mark`, `clear`, `ruleBreak`,
  `regionFilled`, `solved`, `outOfHearts`, `button`. Haptics: `app.haptics:tap()`, `:thud()`, `:celebrate()`.
- Stickers: `app.characters` (CharacterService) gives the device's character list (images resolved,
  respecting her enabled/disabled characters). Use them for Pairs endpoints, Memory cards and
  win screens.
- Portrait phone first (`app.isPhone`), works on PC. Every touchable thing ≥ 44 px on phones.
- Pause/resume: save `current` (debounced) as the player goes and on onHide, so leaving and
  coming back (or switching devices) resumes.

## Tests and checks

- `bash tools/run_tests.sh` runs every suite. Per-game suites live in `tests/games/<name>/` as
  `*.test.luau`, plus a `files` list (paths relative to the project root, one per line) of the
  modules to copy next to the test. Print a summary and `error()` on failure.
- `bash tools/typecheck.sh [filter]` type-checks against the Roblox API (luau-lsp). Your files must
  add no new errors. "Unknown require" lines are filtered out already.
- Test generators hard: hundreds of seeds, every size and difficulty, determinism (same seed → same
  puzzle), validity, and time budget (a puzzle must generate in well under 0.2 s on a phone; the
  Luau CLI is faster than a phone, so aim for < 30 ms in the CLI).
