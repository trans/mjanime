# Working agreements and lessons

*Updated 2026-12-28*

How Thomas wants the work on mj done, and lessons that aren't in the docs
yet. Gathered on 2026-12-28 from Claude Code's per-machine memory, so every
agent on every machine has them. Thomas uses they/them.

The settled rules and recipes are in the code repo, and this note doesn't
repeat them: `CLAUDE.md` (the critical rules), `docs/roadmap.md` (working
agreements, open problems), `docs/techniques.md`, `docs/nano-banana.md`,
`docs/world.md`, `docs/tools/`. When an item here settles, move it into the
docs and leave a pointer.

## Asking before acting

- **Spend lightly.** Runware is prepaid, and Thomas asked to spend lightly
  (2026-11-06). Prefer the free steps (`mj prop --rekey`), give the cost
  before a batch, and stop for Thomas's word when a batch runs past its
  quote (the mouth GIFs did, 2026-11-15).
- **A bare "Ok", "Proceed" or "yes" after a list of options is agreement,
  not a go on the whole list.** Ask which ones. It is never the explicit OK
  a recording or other spend needs. (2026-11-10: three follow-ups, one of
  them a recording, were all made on a "Proceed" that only meant Thomas
  agreed.)
- **A verdict settles it.** Once Thomas judges A better than B, don't tune A
  toward B; the question stays closed unless Thomas reopens it (lip-sync,
  2026-11-10: ElevenLabs over Rhubarb).
- **Check relayed requests with Thomas.** What another project's agent says
  Thomas wants gets checked with Thomas, item by item, quoting the agent,
  before any spend. A go on something else in the same batch doesn't cover
  it (2026-11-08: a figure retaken on @overlore's word that Thomas hadn't
  asked for).
- **Work design questions through with Thomas.** Lay out the open questions,
  what's known about each and what would settle it, and let Thomas steer.
  Don't jump to a recommendation, don't offer to send mail after every
  answer, and don't wave off a flaw because nothing hits it yet
  (2026-10-14).
- Mail drafts stay in `mail/drafts/` until Thomas says to send. Commit or
  push only when Thomas asks.

## Reporting images

On top of "report, don't judge" (`CLAUDE.md`):

- If an output missed the prompt, say so in the first line. Keep anything a
  later step salvaged separate from what the model made (2026-11-05).
- Every panel of a check or stitch image carries a label, drawn in the
  image. Say what each file is before pointing at it.
- Look at generated frames at full size, one by one, for doubled or broken
  objects (a second lute, a strap that vanishes) before showing them;
  contact sheets hide these. Check a source picture for duplicates before
  editing from it: chained Nano edits copy errors and compound them
  (2026-10-18). Thomas rejected video moves for the Bard.
- Experiment files go in `Outtake/<experiment>/` at the project root
  (git-ignored), named `ref-`/`out-`/`stitch-`, never under
  `~/.local/share/mj/experiments/` (Thomas, 2026-10-14). Give the exact
  prompt with every result.

## Prompts

On top of "lean prompts" (`CLAUDE.md`):

- **Restyle prompts name the target style only.** Never describe the
  source's style ("This is a fantasy painting of…"). What Thomas says
  about a source is context for the agent, not text for the prompt
  (2026-11-02).
- **Vet another agent's art spec against the picture** before it goes into
  a prompt. Leave out parts that repeat what's already there or clash, and
  say why (2026-10-26: a brass "Azooka Bay" plate under a giant Azooka Bay
  sign).
- **No trademarked characters, games or other IP named in prompts.**
  Describe the look instead (the seventh clown, 2026-12-06).
- **The DMs are knights of the Middle Ages or adventurers of the past,**
  not soldiers. Don't write "veteran" in prompts; file names keep it
  (2026-11-08).
- **Shooting-gallery targets carry no writing or points.** Every target
  prompt says "No writing or target markings anywhere on it." or "The base
  is plain, with no writing on it." Nano adds score lettering and
  bullseyes by itself when told "shooting-gallery target" (2026-12-05).
- **Drop a reference that keeps throwing Nano off** (its shape, material,
  stray background bits) and generate from words alone; likeness to the
  reference isn't required (Thomas, 2026-12-06, the tin bunnies). After one
  miss that traces to the reference, try without it before retrying with
  it. Related: a reference's shape beats a "no X" in the words, so cut X
  out of the reference (`docs/techniques.md`).

## Other projects and files

- **Reading another project's files, code included, is fine** when it
  helps. Writing into another repo isn't, except delivering mail to its
  `.ai/mail/inbox/` (Thomas, 2026-11-04). Art goes into a venue's
  `Intake/` (the shooting gallery's) only when Thomas says.
- **Never delete or overwrite Thomas's files or delivered art without
  asking** (`CLAUDE.md`).
- Don't put the board game's name in file names or notes. Share-image rules
  for @overlore are in `coordination.md`.
- **Shard dependencies are never `path:`.** Depend on the GitHub repo with a
  version, and ask a sibling project for a release when a fix is needed
  (Thomas, 2026-10-22): a path only builds on the machine with the
  checkout.

## Running things

- Never print a key. ElevenLabs, Gemini and OpenAI keys load only through
  `cyclops-env export mj local`. mj's `.env` is sourced with
  `set -a; . ./.env; set +a`. `.ai/arcana.token` and `.ai/arcana.key` are
  machine-local and never committed.
- On the Arcana bus, always send `from: "@mj"`.
- Ask before restarting the live `mj-arcana` service, and never kill or
  replace Thomas's running `mj serve`. `./bin/mj` with no arguments starts
  serve, so don't run it bare. cyclops deploys, not mj.
- Run specs with the keys unset and `MJ_SPEND_LOG=0`.
- Kill a test `mj serve` by its PID. `pkill -f 'bin/mj serve'` also matches
  its own shell; the `[b]in/...` form in the justfile avoids that.
- Never use a bare `git stash`. The working tree often holds uncommitted
  work that isn't yours.
- **Playwright: one browser at a time,** closed when done (two can run the
  machine out of memory). Browser tests have been on hold since 2026-10-29,
  until Thomas says go. Use `--browser=chromium`.

## Lessons not yet in the docs

**Holiday icon set** (20 icons, built 2026-09-04, for posts along the
boardwalk into Holiday Land; only their order in the year matters). Props
are `holiday-*` in the prop library; the delivery set and the order are in
`siliconcircus.lol/archive/intake/` (`holiday-icons/`, `holiday-order.md`).
The recipe for more:

- One blue `[0,0,255]` key for the whole set. Subjects that hold blue get
  "no blue anywhere on the object" instead of a different key.
- The same style, framing and backdrop paragraphs go at the end of every
  prompt; that is what makes them a set.
- Nano draws a cast shadow on the backdrop even when told not to: say "the
  backdrop is perfectly flat, no shadow". If the prompt doesn't open with
  "one single small object alone", it may return a full-bleed photo. It
  adds hands to things that get lit: say "no hands, no arms".
- `rim_bleed` only where measured.

**Flag tint** (`archive/intake/flag_tint.py`, `.js`, `flag-palettes.yml`).
One firework-burst icon serves 39 countries. It is built from three colour
families, and repainting changes hue and saturation but leaves value alone,
so the shading survives. Lessons:

- Quote ISO codes in YAML: unquoted `NO` (Norway) reads as false.
- A light colour forced into a dark family turns olive. Slide the family's
  mean value toward the target when the gap passes 0.20.
- Cap the saturation boost at the family's 99th percentile, or the form
  clips flat.
- Tinting isn't linear: tint-then-resize differs from resize-then-tint on
  every antialiased edge. Make variants from the shipped asset at its
  shipped size.

**Porting image code from Python to JS byte for byte** (`flag_tint.js`
matches `flag_tint.py` on six code paths):

- numpy's `astype(uint8)` floors, so round with `floor(x + 0.5)`.
- `(x % 1 + 1) % 1` isn't the identity for positive x in floating point;
  normalise only negatives.
- numpy sums pairwise and a JS loop sums in order. Use `math.fsum` and
  Neumaier summation so both round correctly.
- Share one hue formula.

**Nano's echo of a reference edge isn't rigid.** Asked to continue an
image, it reproduces the edge rescaled and shifted (the barrel came back
wider and higher, 2026-08-19). Sliding a tile until it registers won't
lock. The flat side-elevation route in `docs/techniques.md` avoids the
problem.

**The bus `runware:image` service runs sandboxed.** It can't write to mj's
disk; it returns a path on its own side.
