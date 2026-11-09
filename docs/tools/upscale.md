# `mj upscale`: enlarge a picture, nothing redrawn

Enlarges a picture 2x or 4x with Runware's **Real-ESRGAN** (`runware:504@1`), an upscaler that
sharpens as it enlarges but doesn't redraw: what's in the picture stays where it is. About
**$0.0006** a call at 2x (Runware lists $0.0013 to $0.0026 at 4x).

```
mj upscale <image> [2|4] [out.png] [--model AIR]
```

- The factor is 2 (the default) or 4: Real-ESRGAN takes no other.
- Writes `<image>-x<N>.png` unless given an out name, which must end in `.png`. It **never
  overwrites**: if the out file exists, it stops.
- Any input format (PNG read directly, anything else through ImageMagick).
- **Transparency is kept.** A keyed figure (the golden ghost girl, 466x1056) came back with the same
  transparent area, doubled, to within 0.1%, and clean edges.
- Code: `src/engine/upscale.cr` (`MJ::Upscale`), the call `RunwareClient#upscale`, spec
  `spec/upscale_spec.cr`.

## What Runware does that its docs don't say

Measured 2026-11-08 on the DM room (`Outtake/dm-room/`):

1. **It trims its input to a multiple of 32 on each side, from the centre.** 1672x941 at 2x came back
   3328x1856, which is 1664x928 doubled: 4 px gone from each side, 6 off the top and 7 off the bottom.
   So `mj upscale` pads the picture out to a multiple of 32 with a mirror of its own edges (1672x941
   becomes 1696x960), leaving Runware nothing to trim, and cuts the padding back off what comes back.
   The result is exactly 2x or 4x the picture, edge to edge, lined up to the pixel.
2. **It returns at most 4096 a side.** 2752x1536 (Nano's 2K) at 2x came back 4096x2240, not 5504x3072:
   the input shrunk to 2048 wide (1143 high) and then trimmed to 1120. So `mj upscale` refuses anything
   that would come back over 4096 a side, and says which factor fits. At 4x that means pictures up to
   1024 a side; at 2x, up to 2048. Only the width cap has been seen; mj applies it to the height too.

If what comes back is ever not the size expected (Runware changes how it trims, say), mj keeps it as
it came, as `<out>-raw.png`, and stops, rather than cut it in the wrong place.

## When to use it

- **Twice the size of a picture you already have**: the fantasy DM room is the game's 1672x941 room,
  enlarged to 3344x1882 with nothing redrawn, for $0.0006.
- **Not for Nano's 2K or 4K**: they're over the cap. For a big Nano picture, draw it at 4K and reduce
  it instead (`Outtake/dm-room/stitch-2k-vs-4k-*.png`: Nano's 4K reduced is finer than its 2K enlarged).
- On flat cartoon art it smooths: the ghost girl's black lines came back cleaner, with a faint lighter
  rim along their inside edge on the white.
