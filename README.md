# Leahdoku

A Meowdoku-style logic puzzle on Roblox, made for Leah. Every row, column and colored region gets exactly one piece, and pieces can't touch, not even diagonally. The pieces are her favorite characters, and an infinite mode means she never runs out of puzzles.

Full plan: https://claude.ai/artifact/N2LyvxNchyKx2giagjKa2i

## Folder layout

```
Leahdoku/
  default.project.json   Rojo project: maps src/ into Roblox Studio
  rokit.toml             Tool versions (rojo, selene, stylua)
  src/
    shared/Engine/       Puzzle engine, pure Luau, no Roblox APIs
      Rng.luau           Seeded random numbers (same seed = same puzzle)
      Board.luau         Board types and rule checks
      Solver.luau        Uniqueness solver and human-logic solver (TODO)
      Generator.luau     Puzzle generator (TODO)
    client/              Runs on the player's device: UI, input, haptics
    server/              Runs on Roblox's servers: saving player data
  assets/characters/     Character art (kept out of git, see .gitignore)
    ready/               The 31 finished sticker pieces to upload
  tools/stickers/        Scripts that made the stickers
```

## One-time setup (Windows)

1. Install **Roblox Studio** and sign in.
2. Install **VS Code** and open this folder. Accept the recommended extensions (Rojo, Luau LSP, StyLua, Selene).
3. Install **Rokit** from https://github.com/rojo-rbx/rokit (follow its install instructions), then in this folder run:
   ```
   rokit install
   rojo plugin install
   ```
4. In Studio, create a new Baseplate place and save it.
5. In this folder run `rojo serve`, then in Studio open the Rojo plugin and click **Connect**. Code you edit in VS Code now syncs into Studio live.

## GitHub (you run these)

1. On GitHub, create a new **private** repository named `Leahdoku`. Don't add a README, .gitignore or license, since this folder already has them.
2. In this folder:
   ```
   git init -b main
   git add .
   git commit -m "Initial Rojo scaffold"
   git remote add origin https://github.com/FinKrug/Leahdoku.git
   git push -u origin main
   ```

`assets/` is ignored on purpose. It holds other people's art and photos of real people, so it stays on your computer. Back it up somewhere private, like OneDrive.

## Characters

**Upload from `assets/characters/ready/`.** It holds all 31 pieces as sticker-style 512x512 PNGs: the background cut away, a white outline with a thin gray rim, and a soft shadow. `ready-preview.png` shows them on colored tiles. In Roblox, show each one in an ImageLabel with `ScaleType = Fit` so the whole character fits its tile. To add more characters later, see `tools/stickers/README.md`.

Upload images in Studio with **Asset Manager > Bulk Import**. Roblox moderates every image, and a rejection can put a warning on your account, so:

- Upload a couple first and wait for them to be approved before uploading the rest.
- Do it early (this week), not right before Christmas.
- Keep every original file in `assets/`.

`assets/characters/leah-stickers/`: Leah's 14 favorite iPhone stickers, converted to transparent 320x320 PNGs.

| File | What it is | Roblox risk |
| --- | --- | --- |
| sticker_01 | Buck-tooth emoji face | Low |
| sticker_02 | Photo of a real woman | High, real person's photo: upload last |
| sticker_03 | Animated purple alien character | Medium, movie character |
| sticker_04 | Chihuahua photo | Low |
| sticker_05 | Animated donkey | Medium, movie character |
| sticker_06 | Smiling dog photo | Low |
| sticker_07 | Animated donkey | Medium, movie character |
| sticker_08 | Monkey in a princess dress | Low |
| sticker_09 | Roblox avatar | Low |
| sticker_10 | Realistic girl with red hair | High if it's a real person: upload last |
| sticker_11 | Red echidna (movie character) | Medium, movie character |
| sticker_12 | Animated donkey (scene crop) | Medium, movie character |
| sticker_13 | Photo of a real person | High, real person's photo: upload last |
| sticker_14 | Photo of a real person | High, real person's photo: upload last |

`assets/characters/hamsters/`: the meme hamsters. They're simple drawings, so they're the safest uploads. `from-screenshots/` holds the four Pinterest screenshots with the buttons cropped off. Swap them for the original images if you find them.

## Porting note

Everything in `src/shared/Engine` stays free of Roblox APIs so it can move to the web later. The TypeScript twin of `Rng.nextUint` is:

```ts
x ^= x << 13; x ^= x >>> 17; x ^= x << 5; x >>>= 0;
```
