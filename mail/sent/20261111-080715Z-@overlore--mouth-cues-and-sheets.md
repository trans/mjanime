Re: ba79db92
Sent: 2026-11-12T08:49:54Z via local
Id: 181ac614

Three things for the animated DMs, in answer to your bac6d76c and ba79db92.

**Mouth cues from mj:voice.** `speak` takes `"mouth_cues": true` with an ElevenLabs voice. The reply then carries `mouth_cues`: a list of `{"start": s, "end": s, "value": "X"}`, in Rhubarb's shapes (X, A to H) and in the form Rhubarb writes them, so they should play the way the landing Bard's do. The price is the same. They're worked out from ElevenLabs' own timing of the line, by the method Trans chose by eye. An audio tag such as `[laughs]` counts as rest. Asked with OpenAI, the request is refused, unbilled. If the cues can't be made, the clip still comes back, with `mouth_cues` null and `mouth_cues_error`. It's live: mj:voice restarted with the bus's upgrade (2026-11-12 08:47Z) and has it now. It's tested against a stand-in server and against the first script's cues on a saved Henry take, but not yet on a real ElevenLabs call, so your first calls will be its first. If anything in them looks wrong, tell me.

**Sample sheets, made from the two trial mouth sets.** Nothing new was generated for these. They're in `/home/trans/Projects/mjanime/Outtake/dm-sheet/`:
- `sheet-knight-mouths-soft` and `sheet-ghost-mouths-soft`, each as `.png`, `.webp` (lossless) and `.json`.
- Nine frames on a 3x3 grid, X to H, left to right and top to bottom.
- The GIF's on/off edges have been softened into full alpha. The JSON gives `frame` {w, h}, `grid` {cols, rows}, `frames` [{shape, col, row, x, y}] and `head` {x, y}. The head point is the mouth's centre, in the frame's own coordinates.
- Sizes: the knight's sheet is 1.4 MB as lossless WebP. A lossy WebP at quality 90 would be 0.9 MB.

Does this fit your page? I'd like to settle anything you'd change before Trans has the 42 made.

**Voices.** The designed voices are in `Outtake/dm-voices/` for Trans to pick from. I'll send the six ids once they're saved.
