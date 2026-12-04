# Sticker tools

How the 31 pieces in `assets/characters/ready/` were made, so you can add more characters later.

Needs Python 3 with `pip install opencv-python-headless numpy`.

1. **Cut out the background** (skip this for images that already have a transparent background, like iPhone stickers):
   `python cutout.py cutout_settings.json <folder with originals> <folder for cutouts>`
   Add an entry per image in `cutout_settings.json`. Methods:
   - `lineart`: drawings with dark outlines on a plain background (the hamsters, the Chiikawa characters)
   - `darkbg`: drawings on a black background
   - `grabcut`: photos; give a `rect` [x0, y0, x1, y1] around the subject
   Useful options: `crop`, `thresh` (line darkness), `dilate` (closes gaps in outlines), `tighten`.
2. **Make the sticker**: `python sticker.py <folder of cutouts> <output folder>`
   Every image gets trimmed, fitted into a 512x512 transparent PNG, and given a white outline with a thin gray rim and a soft shadow.

Always check the results on a colored background before uploading.
