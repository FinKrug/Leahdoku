# Leahdoku architecture

This is the contract every module follows. Read it before changing code.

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
| `Config/Theme.luau` | Colors, region palette, fonts, sizes, corner radius, tween timings. |
| `Net.luau` | Remote names. `Net.get(name)` waits for a remote; the server creates them. |
| `Save/Schema.luau` | Save data shape, defaults, and `sanitize(data)` used by server and client. Also `dayKey(now)` / `daySeed(key)` for the daily puzzle (the day turns at midnight US Central, UTC-6), and `summarize(data)` for what the other player can see. |

## Save data (version 1)

```lua
{
  version = 1,
  seenWelcome = false,
  settings = {
    playStyle = "classic",      -- "classic" (3 hearts) | "relaxed"
    autoX = false,              -- auto-cross cells ruled out by a placed piece
    sound = true,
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
}
```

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
| `RecordSolve` | RemoteEvent | client → server | `{ seed, size, time, daily?, difficulty? }`. The server updates `stats`, `recent` and `daily`, clears `current`, and publishes the solve on MessagingService topic `LeahdokuSolves` (`difficulty` is only used for that message). |
| `MarkWelcomeSeen` | RemoteEvent | client → server | nothing |
| `GetPartner` | RemoteFunction | client asks server | `{ userId, name, online, savedAt, summary? }` for the other player. Read from this server if they're here, otherwise a read-only DataStore peek cached for 20 s. `summary` is `Schema.Summary` (solved, bestTimes, solvedBySize, daily, lastSolveAt), or nil if they've never played. |
| `PartnerSolved` | RemoteEvent | server → client | `{ userId, name, size, time, daily?, difficulty? }`. Sent to a player whose partner just solved something on any server. |

The server sanitizes every payload with `Save/Schema`, keeps the profile in memory, and writes it to DataStore `LeahdokuSave_v1`, key `u_<userId>`, every 30 s when dirty, on leave, and on shutdown.

## Client (`src/client`)

| Module | Purpose |
| --- | --- |
| `Main.client.luau` | Bootstraps: hides default Roblox UI, loads data, builds the App, shows Welcome or Home. |
| `App.luau` | Builds the shared `app` object (below) and the root ScreenGui. |
| `UI/Components.luau` | `create`, `button`, `label`, `card`, `chip`, `toggle`, `icon` helpers with consistent styling and press feedback. |
| `UI/Router.luau` | Screen switching with a quick fade/slide. |
| `UI/Shapes.luau` | Drawn shapes built from Frames: `heart(color)` (puffy, a CanvasGroup), `setHeartColor`, `cross(color)` (rounded ×), `setTransparency`. Fonts can't draw ✕, and ♥ looks flat. |
| `UI/Toast.luau` | `Toast.show(app, { image?, text })`: a card that slides down for 5 s over any screen. Used for partner solves. |
| `Services/DataClient.luau` | Local copy of the save + debounced sends to the server. Nothing is sent unless `canSave`. `getPartner()` and `onPartnerSolved(fn)` are for the together features. |
| `Services/CharacterService.luau` | Character list for this device (avatar headshots resolved), picks characters for a board. |
| `Services/Audio.luau` | `play(name)`; silent when the sound id is empty or sound is off. |
| `Services/Haptics.luau` | `tap()`, `thud()`, `celebrate()`; respects the haptics setting. |
| `Game/Session.luau` | Pure game state: marks, pieces, conflicts, hearts, undo, win check, serialize. No UI. |
| `Game/BoardView.luau` | Draws the board and handles tap / long-press / drag input; animates pieces. |
| `Game/Effects.luau` | Reusable tweens: pop, shake, glow, wave, heart burst, idle bob. |
| `Screens/Welcome.luau` | First-launch note from Finley + 3-card how-to-play. |
| `Screens/Home.luau` | Save warning, Continue, daily puzzle card (both times), new puzzle (size and difficulty chips), Characters, Settings, Us card (both avatars and stats), stats line. |
| `Screens/Game.luau` | Top bar, board, bottom bar, win and out-of-hearts overlays. Params: `{ resume }`, `{ size, difficulty? }`, `{ daily }`. Builds the next puzzle of the same size and difficulty in the background. |
| `Screens/Characters.luau` | Toggle characters, choose piece mode and favorite. |
| `Screens/Settings.luau` | Play style, auto-×, sound, haptics, how to play. |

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

`app.router:show("Home", params)` hides the current screen (calling `onHide`) and shows the named one (calling `onShow(params)`). Names: `Welcome`, `Home`, `Game`, `Characters`, `Settings`.

`Game` params: `{ resume = true }` to continue `data.current`, or `{ size = n }` for a new puzzle.

### Game rules (Session)

- Tap cycles a cell: empty → ✕ → piece → empty. Long-press places a piece directly. Dragging from an empty cell paints ✕ over empty cells; dragging from a ✕ erases ✕s.
- A piece conflicts with another piece in the same row, column or region, or touching (8 neighbors).
- Classic: placing a piece that conflicts with an existing piece costs a heart (and the piece stays, glowing red). At 0 hearts the board is lost: offer Restart (same seed) or New puzzle.
- Relaxed: no hearts; conflicts glow red.
- Auto-✕ (setting): placing a piece crosses every empty cell it rules out; removing it does not undo those (undo does).
- Solved when there are exactly `size` pieces and no conflicts.
- The timer counts only while the Game screen is visible.

## Style

- Typed Luau (`--!strict` where practical), tabs, double quotes, max ~100 columns.
- No Roblox APIs in `Shared/Engine` or `Game/Session`.
- Build UI in code (no Studio-made GUIs) so everything lives in git.
- Everything a player can touch must be at least 44 px tall on phones.
