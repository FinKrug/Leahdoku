# Leahdoku

A Meowdoku-style logic puzzle on Roblox, made for Leah. Every row, column and colored region gets exactly one piece, and pieces can't touch, not even diagonally. The pieces are her favorite characters, and an infinite mode means she never runs out of puzzles.

Only two Roblox accounts can play: Finley (detonator_707) and Leah (505Leah). Anyone else who joins is removed straight away. Progress saves to Roblox, so it carries over between her phone and a computer.

## What's in the game

- **Welcome:** a four-page intro with Finley's note and the rules. It shows once and can be reopened from Settings > How to play.
- **Home:**
  - Continue, when a puzzle is in progress.
  - The daily puzzle.
  - New puzzle: board size 5 to 10 and Easy / Medium / Hard.
  - Characters and Settings.
  - The Us card: both of your avatars side by side, with puzzles solved, best time for the chosen size, and when the other one last played.
- **Daily puzzle:** one 7×7 a day, the same for both of you; it changes at midnight Central time. After solving it, you see both times.
- **Live pop-ups:** if you're both playing at the same moment, a little card with the other's avatar pops up when they solve a puzzle.
- **Puzzle:**
  - Tap a cell to cycle empty → × → piece. Hold a cell to place a piece. Drag to paint ×s.
  - Difficulty is the logic needed, not the size. "Hard" means at least one "if a piece went here, that row would have nowhere to go" step. No puzzle ever needs guessing. A big Easy board can take a few seconds to build, so the next one is built quietly in the background while she plays.
  - Undo and Restart. A timer, and 3 hearts in Classic mode: a piece that breaks a rule costs a heart and glows red.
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
  src/
    shared/              Used by both sides
      Config/            Game.luau, Characters.luau, Theme.luau: the files to edit
      Engine/            Puzzle generator and solver, pure Luau, no Roblox APIs
      Save/Schema.luau   Save format, defaults and validation
      Net.luau           The remote events the client and server talk through
    server/              Runs on Roblox's servers: allowlist, saving
    client/              Runs on the player's device
      Screens/           Welcome, Home, Game, Characters, Settings
      Game/              Board drawing, input, animations, game rules state
      Services/          Saving, characters, sound, haptics
      UI/                Shared buttons, cards, toggles and screen switching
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

`src/server/EngineTest.server.luau` stress-tests the puzzle generator inside Studio. Set `RUN_TESTS = true` at its top to run it, and back to `false` before publishing.

## Things only Finley can do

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
