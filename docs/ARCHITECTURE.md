# Leahdoku architecture

This is the contract every module follows. Read it before changing code. Leahdoku is now a hub
of seven daily games; docs/GAMES.md is the contract between this foundation and each game.

## Runtime layout (Rojo, see default.project.json)

| Folder | Becomes | Runs on |
| --- | --- | --- |
| `src/shared` | `ReplicatedStorage.Shared` | both |
| `src/server` | `ServerScriptService.Server` | server |
| `src/client` | `StarterPlayer.StarterPlayerScripts.Client` | each player's device |

File naming (Rojo): `Foo.luau` = ModuleScript, `Foo.server.luau` = Script, `Foo.client.luau` = LocalScript, a folder with `init.luau` = ModuleScript whose children are the other files.

## Shared (`src/shared`)

| Module | Purpose |
| --- | --- |
| `Engine/*` | Pure Luau puzzle engine: `Rng`, `Board`, `Solver`, `Generator`. No Roblox APIs. `Generator.generateFor(seed, size, difficulty)` tries seeds until the grade matches; the returned `seed` rebuilds the same puzzle with `generate`. |
| `Config/Characters.luau` | Every character piece: id, display name, group, image or Roblox user id. |
| `Config/Game.luau` | Allowlist, player names, `partnerOf(userId)`, daily puzzle size and difficulty, board sizes, hearts, autosave timing, welcome note, sound ids. |
| `Config/Games.luau` | The hub's game registry in hub order: id, name, blurb, screen, icon (a character id), accent (a `Theme.regions` index), lobby, flags (`hasUnlimited`, `hasPractice`, `hasHint`, `scoreLabel`, `lowerScoreIsBetter`, `timeless`), three how-to cards. `saveIds` (every game but Leahdoku), `usesGameSave(id)`, `formatTime`, `describeResult(def, result)`. |
| `Games/<Name>/*` | Each hub game's pure logic, owned by that game (see docs/GAMES.md), including its save module `<Name>Save.luau`. |
| `Config/Theme.luau` | Colors, region palette, fonts, sizes, corner radius, tween timings. |
| `Net.luau` | Remote names. `Net.get(name)` waits for a remote; the server creates them. |
| `Save/Schema.luau` | Save data shape, defaults, and `sanitize(data)` used by server and client. Also `dayKey(now)` / `daySeed(key)` for the daily puzzle (the day turns at midnight US Central, UTC-6), and `summarize(data)` for what the other player can see. Hub games: `gameDaySeed(id, key)`, `sanitizeGameResult`, `applyGameResult(data, id, result, now) -> (applied, isBest)`, `gameStreak(daily, today) -> (streak, doneToday)`, `togetherGameStreak(mine, theirs, today) -> (streak, bothToday)`. Unlimited streaks from stored runs: `extendRun`, `sanitizeRun`, `ownStreak`, `togetherRunStreak`, and the whole-save `gameStreakFor`, `togetherGameStreakFor`, `togetherStreakFor` the screens use (docs/GAMES.md, Streaks). |
| `Save/GameSaves.luau` | Loads each game's `<Name>Save` lazily in a pcall and calls `sanitizeCurrent` / `sanitizeExtra` / `publicExtra` / `sanitizePublic` safely. Everything a game returns is copied as plain, storable data (strings, finite numbers, booleans, arrays or string-keyed tables; at most 2000 entries, depth 8, ~16 KB of text), so one game's bug can never stop the whole save from writing. When a module can't load, stored blobs are kept as-is (plain copy) and new ones are refused. |

## Save data (version 1)

```lua
{
  version = 1,
  seenWelcome = false,
  settings = {
    playStyle = "classic",      -- "classic" (3 hearts) | "relaxed"
    autoX = false,              -- auto-cross cells ruled out by a placed piece
    sound = true,
    music = true,               -- background music (saves from before it existed get true)
    haptics = true,
    pieceMode = "mixPieces",    -- "mixPieces" | "mixBoards" | "favorite"
    favorite = "chiikawa",      -- character id used in "favorite" mode
    disabled = {},              -- list of character ids turned OFF (new characters default ON)
    lastSize = 6,
    difficulty = "medium",      -- "easy" | "medium" | "hard": what new puzzles are built as
  },
  current = nil or {            -- the board in progress
    seed = 123, size = 6,
    marks = "......x..p..",    -- size*size chars, row-major: "." empty, "x" crossed, "p" piece
    elapsed = 42,               -- seconds played
    hearts = 3,
    characters = { "chiikawa", ... }, -- character id per region (index = region id)
    daily = nil or "2026-12-25", -- set when this board is that day's daily puzzle
  },
  stats = {
    solved = 0,
    bestTimes = { ["6"] = 75 }, -- seconds, keyed by size as a string
    solvedBySize = { ["6"] = 3 },
  },
  recent = { { seed = 1, size = 6, time = 75, at = 1765000000, daily = nil } }, -- last 50, newest first
  daily = { ["2026-12-25"] = 140 }, -- first solve time per daily puzzle, newest 60 days
  dailyRun = nil or { start = 20812, last = 20830 }, -- current run of daily days (day numbers)
  games = {                     -- every hub game except Leahdoku (Config/Games saveIds)
    zip = {
      stats = { played = 0, won = 0, bestTime = nil, bestScore = nil },
      daily = { ["2026-12-25"] = { time = 102, won = true, score = nil, grid = nil } },
      runs = { played = Run?, won = Run? }, -- current runs: any result / won results
      current = nil,            -- the game's own blob (<Name>Save.sanitizeCurrent)
      extra = nil,              -- the game's own blob (<Name>Save.sanitizeExtra)
      seenHelp = false,
    },
    ...
  },
}
```

Everything above `games` is the original version 1 shape and loads unchanged; `games` was added
without a version bump (a save without it gets defaults for every game). Unknown game ids are
dropped. `bestTime` is the fastest won game; `bestScore` the highest score (the lowest, from won
games only, when `lowerScoreIsBetter`). Each day keeps only its first result.

**Streaks are unlimited.** `daily` keeps only the newest 60 days (for the UI and summaries), so
each streak also stores a tiny run, `{ start, last }` in `Schema.dayNumber` days: Leahdoku's
`dailyRun` (days with a daily solve) and each game's `runs.played` (any daily result: together
streaks) and `runs.won` (won daily results: my streak). A day's first daily result extends them
(`applySolve` / `applyGameResult`, the same code on server and client). `sanitize` cleans them
and checks them against `daily`; a save without runs (made before they existed) gets them
rebuilt from `daily`. `dailyRun` and `runs` were added without a version bump and every older
field loads unchanged. Details: docs/GAMES.md, "Streaks".

The stored DataStore record also has `savedAt` (unix time of the last write) and `lock` (`{ id, at, studio }`, the session lock below). `sanitize` drops both, so they never reach game code.

### Session lock (SaveStore)

- Loading a save writes this server's lock id into the record. Every save refreshes it, and an idle player is re-saved every 90 s so it stays fresh.
- The final save, on leave or shutdown, clears the lock. Shutdown also waits for leave saves that are still running.
- A server that finds a fresh lock owned by another server waits for it (polling every 2.5 s). After 25 s it takes over with a warning. A lock older than 150 s is taken at once.
- In Studio, a lock left by another Studio test is taken at once.
- A server whose lock was taken over stops writing for good, so two servers can never overwrite each other.
- Each load returns a `Handle`, and every save goes through it. A rejoin gets a new handle, which the old session can't disable.

## Remotes (`Net`)

Created by the server in `ReplicatedStorage.Remotes`.

| Name | Type | Direction | Payload |
| --- | --- | --- | --- |
| `GetData` | RemoteFunction | client asks server | `{ data, canSave }` once loaded (waits up to 40 s), or `nil` if still loading, in which case the client asks again. `canSave = false` means the save couldn't be read: the client sends nothing and Home says so. |
| `SaveSettings` | RemoteEvent | client → server | full `settings` table |
| `SaveCurrent` | RemoteEvent | client → server | full `current` table, or `false` to clear it |
| `RecordSolve` | RemoteEvent | client → server | `{ seed, size, time, daily?, difficulty? }`. The server updates `stats`, `recent`, `daily` and `dailyRun` (a `daily` more than a day ahead of now isn't recorded), clears `current`, writes the save right away (see below), then publishes the solve on MessagingService topic `LeahdokuSolves` (`difficulty` is only used for that message). |
| `MarkWelcomeSeen` | RemoteEvent | client → server | nothing |
| `GetPartner` | RemoteFunction | client asks server | `{ userId, name, online, savedAt, summary? }` for the other player. Read from this server if they're here, otherwise a read-only DataStore peek cached for 20 s. `summary` is `Schema.Summary` (solved, bestTimes, solvedBySize, daily, dailyRun, lastSolveAt, games), or nil if they've never played. |
| `PartnerSolved` | RemoteEvent | server → client | Leahdoku: `{ userId, name, game = "leahdoku", size, time, daily?, difficulty? }`. Hub game: `{ userId, name, game, time?, daily?, won, score? }`. Sent to a player whose partner just finished something on any server. |
| `SaveGameCurrent` | RemoteEvent | client → server | `{ game, current }` (the game's blob, or `false` to clear). |
| `RecordGameResult` | RemoteEvent | client → server | `{ game, daily?, time, won, score?, grid? }`. Updates that game's stats and daily result, clears its `current`, writes the save right away (see below), then publishes it on `LeahdokuSolves`. |
| `SaveGameExtra` | RemoteEvent | client → server | `{ game, extra }` (or `false` to clear); stored only if the game's save module has `sanitizeExtra`. |
| `MarkGameHelpSeen` | RemoteEvent | client → server | `{ game }` |

Before announcing a result (`RecordSolve` / `RecordGameResult`), the server writes the save to
the DataStore right away: an ordinary, non-final save (the session lock works as in the
autosave), at most once per 6 s per player (`ANNOUNCE_SAVE_GAP`; a later result waits for the
gap, then saves and announces). So when the partner's pop-up arrives and their client asks
`GetPartner`, the DataStore peek already has the result (and Same Brain's round). After the
player has left, the final save covers it instead.

Every hub-game payload with an unknown game id, Leahdoku's id, or a blob the game's save module
rejects is ignored. All remotes share the per-player rate limit (20 calls per second per remote;
GetPartner 3 per 6 s).

`GetPartner`'s `summary.games[id] = { stats, daily, runs, public? }`, where `public` is the game's
`publicExtra(extra)`, passed through the game's optional server hook before sending:
`src/server/GameServers/<Screen>Server.luau` exporting `preparePublic(public, fromUserId,
toUserId, viewerExtra?)` (found by `GameServerHooks.luau`, required at server start, pcall'd, 12 s timeout; on
error, timeout or a module that fails to load, that game's `public` is sent as nil). The client
cleans `public` again with the game's `sanitizePublic` (or the generic plain copy).

MessagingService topic `LeahdokuSolves` messages: `{ u, s, t, d?, f? }` for Leahdoku (unchanged)
and `{ u, g, t, d?, w, sc? }` for a hub game (`g` = game id, `w` = won, `sc` = score).

The server sanitizes every payload with `Save/Schema`, keeps the profile in memory, and writes it to DataStore `LeahdokuSave_v1`, key `u_<userId>`, every 30 s when dirty, right away (at most every 6 s) when a result is announced, on leave, and on shutdown.

## Client (`src/client`)

| Module | Purpose |
| --- | --- |
| `Main.client.luau` | Bootstraps: hides default Roblox UI, loads data, builds the App, shows Welcome or Home. |
| `App.luau` | Builds the shared `app` object (below) and the root ScreenGui, registers every screen (each hub game's `Screens/Games/<screen>` is required lazily in a pcall; a missing or broken one shows `Placeholder`), and shows the partner pop-ups ("Leah finished today's Zip in 1:42! ♥"). |
| `UI/GameShell.luau` | Standard chrome for hub game screens: top bar (back, title, help), timer and Hint pills, content and bottom areas, coach bubble, win and message overlays. Also `iconBadge`, `accent`, `headshot`, `showHowTo` helpers. API in docs/GAMES.md. |
| `UI/HowToPlay.luau` | `HowToPlay.show(app, { title, cards = { { title, body, demo? } }, onDone? })`: paged how-to cards over any screen. |
| `UI/Components.luau` | `create`, `button`, `label`, `card`, `chip`, `toggle`, `icon` helpers with consistent styling and press feedback. |
| `UI/Router.luau` | Screen switching with a quick fade/slide. |
| `UI/Shapes.luau` | Drawn shapes built from Frames: `heart(color)` (puffy, a CanvasGroup), `setHeartColor`, `cross(color)` (rounded ×), `check(color)` (rounded ✓), `setTransparency`. Fonts can't draw ✕, and ♥ looks flat. |
| `UI/Toast.luau` | `Toast.show(app, { image?, text })`: a card that slides down for 5 s over any screen. Used for partner solves. |
| `Services/DataClient.luau` | Local copy of the save + debounced sends to the server. Nothing is sent unless `canSave`. `getPartner(maxAge?)` (reuses a fresh-enough answer, shares overlapping asks, falls back to the last good answer) and `onPartnerSolved(fn)` are for the together features. Hub games: `gameSave(id)`, `saveGameCurrent(id, current | false)` (debounced), `recordGameResult(id, result) -> isBest`, `saveGameExtra(id, extra)`, `markGameHelpSeen(id)`. |
| `Services/CharacterService.luau` | Character list for this device (avatar headshots resolved), picks characters for a board. |
| `Services/Audio.luau` | `play(name)`; silent when the sound id is empty or sound is off. `updateMusic()` fades the looping background music in or out to match `settings.music`. |
| `Services/Haptics.luau` | `tap()`, `thud()`, `celebrate()`; respects the haptics setting. |
| `Game/Session.luau` | Pure game state: marks, pieces, conflicts, hearts, undo, win check, serialize. No UI. |
| `Game/BoardView.luau` | Draws the board and handles tap / long-press / drag input; animates pieces. |
| `Game/Effects.luau` | Reusable tweens: pop, shake, glow, wave, heart burst, idle bob. |
| `Screens/Welcome.luau` | First-launch note from Finley + 3-card how-to-play. |
| `Screens/Home.luau` | The Today hub: save warning, Us card (both avatars, how many of today's puzzles each has done, when the other was last here), one card per game in registry order (sticker on its accent color, my result today, the other's result today next to their avatar, that game's together streak, a ✓ and tinted card when done), then Characters and Settings. Cards slide in one after another. |
| `Screens/LeahdokuLobby.luau` | Leahdoku's lobby (the old Home's Leahdoku parts): Continue, daily card (both times, Leahdoku's together streak), new puzzle (size and difficulty chips), How to play, stats line. |
| `Screens/GameLobby.luau` | Generic lobby for a hub game (`{ game = id }`): sticker and name, Continue, today's puzzle with both results, Unlimited, How to play, Practice, stats (played, won, best, my streak, together streak). The first visit opens How to play by itself, then offers Practice. |
| `Screens/Placeholder.luau` | "Coming soon" for a game whose screen module is missing or broken. |
| `Screens/Games/<Screen>.luau` | Each hub game's screen, owned by that game (docs/GAMES.md). |
| `Screens/Game.luau` | Leahdoku's board: top bar, board, bottom bar, win and out-of-hearts overlays. Params: `{ resume }`, `{ size, difficulty? }`, `{ daily }`. Builds the next puzzle of the same size and difficulty in the background. Back goes to LeahdokuLobby. |
| `Screens/Characters.luau` | Toggle characters, choose piece mode and favorite. |
| `Screens/Settings.luau` | Leahdoku's play style and auto-×, sound and haptics (all games), Leahdoku's how to play. |

### The `app` object

```lua
app = {
  gui: ScreenGui,              -- root, IgnoreGuiInset = false, ResetOnSpawn = false
  root: Frame,                 -- full-size background frame screens are parented to
  theme: Theme,                -- require(Shared.Config.Theme)
  config: GameConfig,          -- require(Shared.Config.Game)
  ui: Components,
  router: Router,
  data: DataClient,
  characters: CharacterService,
  audio: Audio,
  haptics: Haptics,
  isPhone: boolean,            -- touch-first narrow screen
  games: Games,                -- require(Shared.Config.Games)
  gameModule: (id) -> module?, -- a hub game's screen module (cached pcall'd require), or nil
}
```

### Screen modules

Every screen module returns `{ new = function(app): Screen }` where

```lua
Screen = {
  frame: Frame,                -- full-size, parented to app.root, Visible = false until shown
  onShow: (self, params: any?) -> (),
  onHide: (self) -> (),
}
```

`app.router:show("Home", params)` hides the current screen (calling `onHide`) and shows the named one (calling `onShow(params)`). Names: `Welcome`, `Home`, `Game`, `LeahdokuLobby`, `GameLobby` (`{ game = id }`), `Placeholder` (`{ game = id }`), `Characters`, `Settings`, and each hub game's `screen` from Config/Games (`Leahdle`, `Hive`, `Zip`, `Pairs`, `Memory`, `SameBrain`) with `{ daily }`, `{ unlimited }`, `{ resume }` or `{ practice }`.

`Welcome` params: `{ fromSettings = true, returnTo = "LeahdokuLobby"? }` starts at the rules and goes back to `returnTo` (default Settings).

`Game` params: `{ resume = true }` to continue `data.current`, or `{ size = n }` for a new puzzle.

### Game rules (Session)

- Tap cycles a cell: empty → ✕ → piece → empty. Long-press places a piece directly. Dragging from an empty cell paints ✕ over empty cells; dragging from a ✕ erases ✕s.
- A piece conflicts with another piece in the same row, column or region, or touching (8 neighbors).
- Classic: placing a piece on a cell that isn't part of the (unique) answer costs a heart; the piece isn't placed and the cell is crossed instead (`kind = "wrong"`). At 0 hearts the board is lost: offer Restart (same seed) or New puzzle.
- Relaxed: no hearts; conflicts glow red.
- Auto-✕ (setting): placing a piece crosses every empty cell it rules out; removing it does not undo those (undo does).
- Solved when there are exactly `size` pieces and no conflicts.
- The timer counts only while the Game screen is visible.

## Style

- Typed Luau (`--!strict` where practical), tabs, double quotes, max ~100 columns.
- No Roblox APIs in `Shared/Engine`, `Shared/Save`, `Shared/Games` or `Game/Session`.
- Build UI in code (no Studio-made GUIs) so everything lives in git.
- Everything a player can touch must be at least 44 px tall on phones.

## Tests and checks

- `bash tools/run_tests.sh` runs every suite in the plain Luau CLI: `session`, `hint`,
  `server_logic` (rate limit, Leahdoku handlers, SaveStore with a fake DataStore), `games_save`
  (registry, game saves, results, streaks and runs, seeds, new handlers, summaries, old saves loading
  unchanged), and each game's suites in `tests/games/<name>/`. It copies the needed files into a
  temp folder and rewrites Roblox requires (`require(script.Parent.X)`,
  `require(script.Parent.Parent.Games.Zip.ZipSave)`, `require(Shared.Save.Schema)`) into
  `require("./X")`. Any suite that copies `Schema.luau` also gets `GameSaves.luau`, `Games.luau`
  and every `src/shared/Games/*/*.luau`.
- `bash tools/typecheck.sh [filter]` type-checks `src/` against the Roblox API with luau-lsp.
