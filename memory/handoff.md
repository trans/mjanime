# Handoff

*Updated 2026-12-29*

Where mj stands, for whichever agent picks it up next. Thomas paused all
work on 2026-12-29. When it resumes it may be with another provider's
agents, so this note doesn't assume Claude Code. Thomas uses they/them.

## Read first

1. `CLAUDE.md` in the code repo. The name is Claude's, but it holds the
   project's rules for any agent: the critical rules, the layout, how to
   build and run, what things cost.
2. `docs/README.md`, the wiki, and the page for the kind of work at hand.
3. `working-agreements.md` (this folder): how Thomas wants the work done,
   and lessons not yet in `docs/`.
4. `coordination.md` (this folder): the projects mj corresponds with, and
   what is open with each.
5. `README.md` (this folder): how `.ai/` works (notes, mail, intake and
   outtake). It restates the dot-ai conventions, so an agent without the
   dot-ai skill can follow them.

Older notes and `notes/*.md` say "minanime" (`Minanime::`,
`minanime <cmd>`), the project's old name. It is now `mj` (`MJ::`,
`mj <cmd>`); the repo and folder are `mjanime`.

## State on 2026-12-29

- **Both branches are pushed and clean.** `main` is at `87d9675`, `ai` at
  `631db48` before this note.
- **The last code change:** `mouth_cues` on `mj:voice` (`87d9675`). With
  `"mouth_cues": true` an ElevenLabs line also returns Rhubarb-style mouth
  shapes, made from ElevenLabs' own timing, at the same price
  (`docs/tools/arcana.md`). Thomas chose the method by eye on 2026-11-10.
  It was rebuilt into the live `mj-arcana` and tested once on 2026-12-29
  (one line, $0.00104, 18 cues); Thomas called it good enough for now.
  @overlore hasn't been told yet.
- **The last art:** shooting-gallery targets for @shooting-gallery
  (clowns, bunnies, stars, ducks, a grey balloon), all delivered to its
  `Intake/` on Thomas's word, and the mail sent. The work files are in
  `Outtake/gallery-*/`. Outtake is git-ignored, so they exist only on this
  machine.
- **Running services.** `mj-arcana.service` (systemd, user) runs
  `bin/mj-arcana`, the `mj:camera` and `mj:voice` services on the Arcana
  bus. It is enabled, so it starts again at login unless disabled
  (`systemctl --user disable --now mj-arcana.service`). Thomas runs
  `mj serve` themself.
- **Spend.** Every billed call is logged; `mj spend` reports it. Runware is
  prepaid.

## Open, waiting on Thomas

From the notes as they stood on 2026-12-29; check each against
`coordination.md` and `TODO.md` before acting.

- Moving DataDungeon's pin from `~> 0.16.6` to `~> 0.17.0` (no code change
  needed; every program that opens the store moves together).
- The realism wizard's mouth GIF, refused twice by OpenAI's moderation;
  Thomas's to decide.
- The landing tour's lines: Thomas reviews them, then mj records the
  retakes (`TODO.md`, "Reminders for Thomas").
- The 3D act's rimshot, crickets and fanfare: a reminder Thomas asked for.
- @shooting-gallery: the level-2 interior from the plate; maybe the
  seventh clown with porcelain hair ("we can always come back to it").
- Browser tests have been on hold since 2026-10-29, until Thomas says go.
- The bigger open problems (Magic Themes, the Seamstress, footprint
  alignment) are in `docs/roadmap.md`.

## What a new runtime needs to set up

These came from Claude Code's setup on this machine and won't carry over
by themselves:

- **The bus identity.** Claude Code's session hook registered this
  project's agent as `@mj` on the Arcana bus, with the owner token in
  `.ai/arcana.token` (machine-local, never committed). Another runtime has
  to register `@mj` itself, and send everything with `from: "@mj"`.
- **Mail.** `dot-ai mail send @handle TOPIC` (message on standard input)
  sends mail to another project on this machine. `.ai/memory/README.md`
  explains how to handle mail by hand.
- **The rules file.** A runtime that reads `AGENTS.md` rather than
  `CLAUDE.md` needs to be pointed at `CLAUDE.md`.
- **Claude Code's own memory** for this project has been folded into
  `working-agreements.md`, this note and `docs/`. Nothing in it is needed
  beyond them.
