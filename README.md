# Leahdoku

A little hub of seven daily puzzle games on Roblox, made for Leah, like LinkedIn Games. The first and original one is Leahdoku, a Meowdoku-style logic puzzle: every row, column and colored region gets exactly one piece, and pieces can't touch, not even diagonally. The pieces are her favorite characters.

| Game | What it is |
| --- | --- |
| Leahdoku | The original: one piece per row, column and color |
| Leahdle | Guess the secret five-letter word in six tries |
| Word hive | Make words from seven letters, always using the center one |
| Zip | Draw one line through the numbers in order, filling every cell |
| Connect the pairs | Link each sticker to its twin without crossing lines |
| Memory match | Flip cards to find the sticker pairs |
| Same Brain | Five prompts, one answer each: do you two think alike? |

Every game has a daily puzzle that's the same for both of you (it turns over at midnight Central time), its own stats and streaks, and a together streak for days you both played. All but Same Brain have an unlimited mode too.

Only two Roblox accounts can play: Finley (detonator_707) and Leah (505Leah). Anyone else who joins is removed straight away. Progress saves to Roblox, so it carries over between her phone and a computer.

## What's in the game

- **Welcome:** a four-page intro with Finley's note and Leahdoku's rules. It shows once and can be reopened from Settings or Leahdoku's lobby.
- **Today (Home):**
  - The Us card: both of your avatars, how many of today's puzzles each of you has done, and when the other one was last here.
  - One card per game: its sticker, your result today, the other one's result next to their avatar, and that game's together streak. A finished game gets a ✓ and a soft tint.
  - Characters and Settings.
- **Game lobbies:** tap a card. Each game's lobby has today's puzzle (with both results once played), Unlimited, Continue, How to play, Practice and stats. The first visit shows How to play by itself and offers a practice round.
- **Leahdoku's lobby:** Continue, the daily 7×7 (both times and the together streak), and a new puzzle of any size (5 to 10) and difficulty.
- **Live pop-ups:** if you're both playing at the same moment, a little card with the other's avatar pops up when they finish something ("Leah finished today's Zip in 1:42! ♥").
- **Puzzle:**
  - Tap a cell to cycle empty → × → piece. Hold a cell to place a piece. Drag to paint ×s.
  - Difficulty is the logic needed, not the size. "Hard" means at least one "if a piece went here, that row would have nowhere to go" step. No puzzle ever needs guessing. A big Easy board can take a few seconds to build, so the next one is built quietly in the background while she plays.
  - Undo and Restart. A timer, and 3 hearts in Classic mode: a piece in the wrong spot costs a heart and isn't placed (the cell gets a × instead).
  - Solving one shows the time and "New best!". Running out of hearts offers Try again or a new puzzle.
  - The board saves as she plays, so she can close the app and pick up where she left off.
- **Characters:** turn characters on or off, and choose how pieces are picked:
  - Mix: every color gets its own character.
  - One per board: one random character fills the whole board.
  - Favorite: always her chosen character.
- **Settings:** Classic mode (hearts) on or off, auto-cross, sound, haptics.

## Folder layout

```
Leahdoku/
  default.project.json   Rojo project: maps src/ into Roblox Studio
  rokit.toml             Tool versions (rojo, selene, stylua)
  docs/ARCHITECTURE.md   How the pieces fit together (save format, remotes, screens)
  docs/GAMES.md          The contract every hub game follows
  src/
    shared/              Used by both sides
      Config/            Game.luau, Characters.luau, Theme.luau, Games.luau (the game list)
      Engine/            Leahdoku's generator and solver, pure Luau, no Roblox APIs
      Games/             Each hub game's pure logic and save module
      Save/              Schema.luau (save format, validation), GameSaves.luau (game saves)
      Net.luau           The remote events the client and server talk through
    server/              Runs on Roblox's servers: allowlist, saving, game hooks
      GameServers/       Optional server code per game (Same Brain's text filtering and AI judge)
    client/              Runs on the player's device
      Screens/           Home (Today), lobbies, Leahdoku's Game, Characters, Settings
      Screens/Games/     One screen per hub game
      Game/              Board drawing, input, animations, game rules state
      Services/          Saving, characters, sound, haptics
      UI/                Buttons, cards, GameShell, HowToPlay, screen switching
  tests/                 Tests that run outside Roblox with the Luau CLI
  tools/stickers/        Scripts that made the sticker pieces, and their asset IDs
  assets/                Character art (kept out of git, see .gitignore)
```

## Working on it

1. In this folder run `rojo serve`.
2. In Studio, open the Rojo plugin and click **Connect**. Edits in VS Code now sync into Studio live.
3. Press **Play**. In Studio the allowlist is skipped, and saves go to your own account's real save, so test puzzles count in your stats. The Us card shows Leah's real progress.

To test the live pop-up in Studio: while playing, switch to the **Server** view, paste this into the command bar at the bottom, and press **Run**:

```lua
game:GetService("MessagingService"):PublishAsync("LeahdokuSolves", {u = 379541433, s = 7, t = 95, f = "medium"})
```

To see the phone layout, stop the game, turn on **Test > Device Simulator**, pick a phone and rotate it to portrait, then press Play.

For a hub game's pop-up, publish `{u = 379541433, g = "zip", t = 102, d = "2026-12-25", w = true}` instead (`g` is the game id from `Config/Games.luau`; add `sc = 42` for a score).

### Tests and type checks

Outside Studio, with the `luau`, `luau-lsp` and `rojo` command-line tools installed:

- `bash tools/run_tests.sh` runs every test suite (Leahdoku's rules and hints, saving and the server, the games hub's saves, and each game's own tests) and ends with `ALL TESTS PASSED`.
- `bash tools/typecheck.sh` type-checks everything against the Roblox API. Add a word to filter, e.g. `bash tools/typecheck.sh Home`.

`src/server/EngineTest.server.luau` stress-tests the puzzle generator inside Studio. Set `RUN_TESTS = true` at its top to run it, and back to `false` before publishing.

## Things only Finley can do

- **Game stickers and order:** each game's card sticker, color and how-to text live in `src/shared/Config/Games.luau`; `icon` can be any character id from `Characters.luau`.
- **Welcome note:** replace `Game.welcomeNote` in `src/shared/Config/Game.luau` with your own words. `\n\n` starts a new paragraph.
- **Sounds (by Dec 16):**
  1. Upload each sound in Studio with Asset Manager > Import.
  2. Right-click it, copy its asset ID, and paste it into `Game.sounds` in the same file, for example `place = "rbxassetid://123456"`.
  3. A sound left as `""` stays silent.
- **Thumbnail and icon:** set these for the experience on the Creator Dashboard (create.roblox.com).
- **Before Christmas:** publish from Studio (File > Publish to Roblox).
- **Who can get in:** two locks.
  - The experience's audience is **Limited > Playtesters**. It doesn't show up in search, and only you and early testers can launch it.
  - The in-game allowlist kicks every account except yours and Leah's. This was tested in Studio with `allowlistInStudio`.
- **Christmas Eve night:** add Leah yourself. There's a scheduled reminder at 9 PM Mountain on Dec 24.
  1. In Studio, click the add-person icon at the top right (Manage Collaborators).
  2. Open **Early testers**, search 505Leah, click her name, then **Save**.

  Roblox notifies her the moment you save, so don't add her any earlier. She'll see a small "preview" watermark in the game. If she can't get in (Roblox can require an age check or a Trusted Friend link for early testers), set the audience to **Public** on the Creator Dashboard instead; the allowlist still keeps everyone else out.
- **Getting it onto her phone:** send her the game link (Manage Collaborators > Copy game link). She taps it once in the Roblox app, then taps the ☆ **Favorite** button, and it stays in her Favorites on the Roblox home screen, so she never has to search for it again.

## Characters

To add a character:

1. Make its sticker with `tools/stickers/` (see that folder's README).
2. Upload the PNG with Asset Manager > Import and wait for it to be approved.
3. Add a line to `src/shared/Config/Characters.luau` with the new asset ID.

Never upload photos of real people. Roblox forbids them, and sticker_13 already got the account a warning. Finley and Leah appear as their live Roblox avatar headshots instead (the `userId` entries), which needs no upload.

Roblox moderates every image, so upload one or two first and wait for approval before the rest.

`assets/` is ignored by git on purpose. It holds other people's art and the original photos, so it stays on your computer. Back it up somewhere private, like OneDrive.

## Porting note

Everything in `src/shared/Engine` stays free of Roblox APIs so it can move to the web later. The TypeScript twin of `Rng.nextUint` is:

```ts
x ^= x << 13; x ^= x >>> 17; x ^= x << 5; x >>>= 0;
```
