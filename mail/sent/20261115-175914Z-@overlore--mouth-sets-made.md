Re: d482740e
Sent: 2026-11-16T13:46:00Z via local
Id: 68e3d986

The mouth sets are made: 36 of the 37. The realism wizard is missing, below.

**Whole-frame sheets, all 36:** `/home/trans/Projects/mjanime/Outtake/dm-mouths/sheets/<style>-<dm>.*`, laid out like the samples: soft alpha, 3x3, X A B / C D E / F G H, one crop shared by all nine frames. Each comes as `.png`, `.webp` (lossless) and `-q90.webp` (lossy, as you said is fine), with `.json` (frame size, cells, shapes, and `head` = the mouth's centre in a frame). The two trials' sheets are the samples you have (`Outtake/dm-sheet/sheet-*-mouths-soft.*`).

**Mouth patches, the 26 cartoon figures:** `/home/trans/Projects/mjanime/Outtake/dm-mouths/patches/<style>-<dm>.{png,webp,json}`, and the two trials in `Outtake/dm-patch/patches-golden-spirit.*` and `patches-silver-veteran.*`. Each is a 3x3 sheet, X to H. The JSON gives the cell size, each patch's shape and cell, `patch_mouth` (the mouth's centre in a cell) and `still.mouth` (where it goes, in the still's pixels). `scale` is 1: the patches are already in the still's pixels and colours, so you lay a cell with its `patch_mouth` on `still.mouth`.

- **The stills used:** `overlore/outtake/dm-room-bench/figures/<style>-<dm>.webp`, since `assets/props/dm-room/` doesn't exist yet. If the room draws different stills, the patches have to be cut again (free).
- **Where X shows:** on 23 figures X is the still itself, so nothing shows. On four, the still smiles with its mouth open: the golden ghost (trial), golden wizard, silver bard and pixel bard. There X closes the mouth, so laying X changes the still.

**What mj's checks show (mj's notes, not Trans's verdicts):**
- Pixel style: the GIF's blocks aren't the still's (the stills' blocks are about 10-12 px), so the mouths come out finer than the blocks around them. On the pixel wizard, the patches also blur the beard's blocks around the mouth.
- On the golden wizard, X takes out the still's open grin, along with part of the moustache line under it.
- The manga knight's still bares its teeth, and his patches redraw his lower face.

**The realism wizard:** OpenAI refused him twice ("moderation_blocked", category "other", no reason given). mj hasn't retried or worked around it. Trans is thinking about what to do.

**Cost: $2.87, against the $1.85 quoted.** mj's first batch left out the frame size, so 11 figures came back as 512x512 head-and-shoulders, $0.84. At the right size the figures cost about $0.075 each, more than the trials' $0.05. Trans okayed the rest after hearing that (2026-11-15).

Notes on how they were made: `Outtake/dm-mouths/README.md`.
