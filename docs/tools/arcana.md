# `mj-arcana` — mj's services on the bus

A separate binary (`src/mj-arcana.cr`) that registers **two** services on the Arcana daemon. Not to
be confused with [`mj bus`](bus.md), which exposes mj's *engines* (prop, pixelize, base, decorate,
sfx) under the single address `mj`.

```
mj-arcana                      # registers both services, blocks on the WebSocket loop
```

`just build` makes it as `bin/mj-arcana`, beside `bin/mj` (since 2026-10-20; before, only by hand).
The service keeps running the old one until it's restarted (`systemctl --user restart mj-arcana`).

Each service registers only if its key is present: `RUNWARE_API_KEY` for `mj:camera`,
`OPENAI_API_KEY` and/or `ELEVENLABS_API_KEY` for `mj:voice`. Bus URL comes from `ARCANA_WS_URL` /
`ARCANA_URL`, default `ws://localhost:19118/bus`.
`MJ_ARCANA_CALLERS` limits who is served (see [Callers](#callers-anyone-here-a-list-on-a-deployment)).

## Running it as a service

```
just install-service      # systemd user unit; builds, installs, enables, starts
just logs
```

Unit and rationale in [`deploy/`](../../deploy/README.md). One trap worth repeating here:
**the unit cannot read `.env`** — that file is bash, and systemd silently ignores
`export KEY=value`, leaving the key unset. Since both services are key-gated, the result is
a unit that reports `active (running)` and registers *nothing*. `just systemd-env`
translates it into `~/.config/mj/env` at mode 600.

## Why this is separate from arcana

Arcana supplies the communication infrastructure; owners supply the services. A bus that also ships
every provider integration becomes a monolith with a bus inside it, and each integration then ages
at the speed of whoever last cared about it. Two identity methods in `arcana-ai` (ACE++ and PuLID)
were silently broken against the live Runware API for months for exactly that reason — nobody who
lives in bus code wakes up thinking about Runware's parameter drift.

`mj:voice` is the TTS service moved off the arcana server. The provider code stays in `arcana-ai`
(a library); only the exposure moved.

## Use `Toolset#run`, not `start`

`ts.start` installs a message handler **and nothing else** — `Client#connect` is what opens the
socket and sends the join frame that creates the directory listing. Call only `start` and the service
runs, logs cheerfully, and is invisible to every caller, with no error anywhere.

**arcana-core 0.15.0 added `Toolset#run`**, which is start + connect in one call, in response to this
exact trap. Use it. It still blocks on the WebSocket loop, so every toolset but the last needs its
own fiber:

```crystal
toolsets[0...-1].each { |ts| spawn { ts.run } }
toolsets.last.run
```

0.15.0 also warns on STDERR if a Client-transport Toolset is still unconnected 5 s after `start`
(tunable via `connect_grace`), so the silent version of this mistake is no longer possible.

## `mj:camera`

```
{"tool":"cameras"}                                    # the list, with measured cost and latency
{"tool":"shoot","camera":"klein","prompt":"…",
 "reference_base64":"…","width":768,"height":1024}
```

The caller supplies intent and nothing else. The service owns the per-model knowledge every caller
otherwise reimplements and gets wrong.

| camera | model | USD | sec | sizes |
| --- | --- | --- | --- | --- |
| `klein` | `runware:400@2` | 0.0059 | 9.6 | 128–2048, step 16 |
| `sunburst` | `openai:gpt-image@2.5-sunburst` | 0.0139 | 20 | 16–3840, step 16 |
| `flare` | `openai:gpt-image@2.5-flare` | 0.0148 | 17 | 16–3840, step 16 |
| `lite` | `google:nano-banana@2-lite` | 0.0340 | **6.1** | Nano fixed set |
| `kontext` | `bfl:3@1` | 0.0400 | 8.7 | its own fixed set |
| `nano` | `google:4@3` | 0.0692 | 12.5 | Nano fixed set |
| `hero` | `openai:4@1` | 0.1362 | 20 | 1024², 1536×1024, 1024×1536 |

Costs and timings are **measured** via Runware's `includeCost`, not quoted from docs. Note latency
does **not** follow price — `lite` is the fastest thing here and mid-priced.

**Size snapping.** Models reject unsupported sizes outright rather than snapping, so this happens
before the request goes out. Two regimes:

- **Range** (`klein`, `flare`, `sunburst`, and their direct twins): scale uniformly to fit the
  bounds — which preserves the caller's aspect exactly — then round each side to the step. Rounding
  is the only drift, and it is small: 1920×1080 → 1920×1088, −0.7%.

  GPT-Image 2.5 additionally constrains **total pixels**, and the two limits are not redundant:
  sides may be 16–3840 but the product must sit between **655,360 and 8,294,400**. So 512×512 is
  refused for too few pixels though both sides are legal, and 3840×3840 for too many. Runware's
  validator states the numbers; OpenAI direct agrees (589,824 refused, 745,472 accepted), so it
  belongs to the model, not the aggregator. The budget is applied by uniform scaling after the side
  bounds, so aspect still survives: 512×512 → 816×816, 1024×576 → 1088×608 (0.66% drift).

  Beyond roughly **22:1** the side cap and the pixel floor cannot both hold — a 3840-long side
  leaves the short side needing to be below the step. Nothing preserves the aspect there and the API
  refuses either way, so the short side is widened until the budget is met and the aspect drifts:
  100×3000 → 176×3840. A squarer picture beats a rejected one.

  Found the hard way: a 512×512 `dflare` shot came back "below the current minimum pixel budget"
  after every earlier test happened to use 1024×1024 — and `flare` on the Runware pool had the same
  latent bug, never hit only because nothing had asked it for a small image.
- **List** (`nano`, `lite`, `kontext`, `hero`): no geometry to adjust, so select the nearest,
  weighting aspect ten times area. A wrong aspect ruins the composition; a wrong area only
  resamples. Aspect distance is compared in **log space** so portrait and landscape errors are
  symmetric — plain `|w/h − want|` is not.

Snapping only decides what size to **ask for**. The service never resamples or crops, so asking
`nano` for 1024×768 returns a real 1200×896 image; the response reports the size actually produced.

**Reference-blind models are refused, not billed.** `FLUX.1 schnell` discards a reference image
silently and returns a byte-identical picture with or without one.

## What a result carries

A caller keeping a ledger and a cache needs more than pixels back.

```
{ "status":"ok", "camera":"klein", "version":1, "model":"runware:400@2",
  "width":768, "height":1024, "bytes":86902, "format":"webp",
  "usd":0.00416, "usd_estimated":false, "seed":4242,
  "image_base64":"…", "content_type":"image/webp" }
```

- **`usd`** is what the provider billed, from Runware's `includeCost` — not a rate card.
  `usd_estimated` says which: `false` is the real figure, `true` means the provider reported
  nothing and this is the registry's average. The average is never silently substituted for a
  reported price, so the flag is trustworthy.
- **`version`** is **provenance, not a quality signal.** It records that a camera's configuration
  differed — model id, default parameters, prompt scaffolding — and implies nothing about better or
  worse, so **do not prefer on it**. A bump can be a forced model substitution that is merely
  different, and a consumer preferring "newer" would then sometimes prefer worse. `quality` is the
  only ordering signal.

  Know its limit: **it only moves when we change something.** If a provider silently improves a
  model behind an unchanged id, this stays where it is while the pictures change. It cannot answer
  "did Google upgrade?" and nothing on this side reliably can.
- **`generated_at`** (UTC, RFC 3339) is when the picture was actually drawn. This is the field that
  survives provider-side drift, because it is a fact about the picture rather than a claim about the
  config — and it needs no bump discipline from us to stay true. If you want "newer", this is the
  field, not `version`.
- **`pool`** is which capacity pool served the request, on every outcome. On `refused` and
  `overloaded` it is the useful one: a caller deciding where to retry wants to know which queue just
  turned it away.
- **`width`/`height`** are the size actually produced, after snapping — not what was asked for.
- **`quality`** (from `cameras`) ranks the cameras ascending. It is a judgement over the model
  survey, not a measurement, and it is labelled as one.

## Model diversity is not capacity diversity

The camera list looks like four backends — Runware's own FLUX, Google, OpenAI, BFL. It is not. Every
camera posts to **one endpoint, `api.runware.ai/v1`, on one account**; the model ids
(`google:4@3`, `openai:4@1`, `bfl:3@1`) are strings in the request body. The models run on different
infrastructure; **admission control does not.** Under a spike all seven queue behind the same door,
so picking a different camera does not route around congestion.

I had told a caller the opposite — that a congestion episode on one need not touch another — which
would have had them building a cross-camera failover that fails into the same queue. `cameras` now
reports this directly, so it cannot be inferred wrongly from the model ids:

```json
"pools": { "runware": ["klein","flare","sunburst","lite","nano","hero","kontext"] }
```

Cameras in the **same** pool share a queue. Only cameras in **different** pools are independent.

**There are two pools now.** The `openai` pool runs the *same models* directly against our own
OpenAI quota, so load moved onto it is admitted at a different door:

```json
"pools": {
  "runware": ["klein","flare","sunburst","lite","nano","hero","kontext"],
  "openai":  ["dflare","dsunburst","dhero"]
}
```

| direct | same model as | cost | measured | vs twin |
| --- | --- | --- | --- | --- |
| `dflare` | `flare` | 0.0148 | 10.6 s (n=4) | faster than 17.0 s |
| `dsunburst` | `sunburst` | 0.0139 | 11.5 s (n=1) | faster than 20.0 s |
| `dhero` | `hero` | 0.1362 | 33.3 s (n=2) | **slower** than 20.0 s |

Same model, same picture — the only reason to choose one over its twin is which queue you want to be
in. The 2.5 pair being faster direct is unsurprising (one less hop, no shared queue); `dhero` being
slower is the one to remember on a premium shot. Small samples, and Runware's numbers move with its
queue, so treat these as order-of-magnitude.

**Two things had to be equalised** so that moving load between pools changes nothing but the queue:

- **webp encoding.** Left alone, OpenAI direct returns *lossless* webp (`VP8L`, ~0.9 bytes/pixel)
  where Runware returns lossy `VP8 ` at ~0.11 — the same request for 8× the bytes, which would
  ambush a failover. The transport now sends `output_compression: 80`, giving lossy `VP8 ` at
  0.04 B/px. Pass `output_compression: 100` in `extra` for lossless.
- **the no-reference path.** Runware has no text-to-image route, so an unreferenced shot is edited
  onto a flat grey canvas; OpenAI has a real `/images/generations`. That is now each transport's own
  business rather than something the service encodes, so an empty reference list means "no
  reference" and each provider does the right thing with it.

`Transport` (`src/arcana/transport.cr`) is the seam; it documents what a new transport owes the
service. A third pool needs only a key — Google's direct API would add one, and `GEMINI_API_KEY` is
not set on this host.

**Probing OpenAI differs from probing Runware.** Runware validates size before prompt, so an empty
prompt makes size questions free. OpenAI validates the **prompt first**, so that trick returns a
prompt error instead. Use a real prompt with a size you expect to be refused — but note a size that
turns out to be *valid* will generate and bill you. What the probe found, in agreement with the
Runware-side rules: `gpt-image-2.5-*` wants both sides divisible by 16 with the longest edge ≤ 3840
and a minimum total *pixel budget* rather than a per-side floor; `gpt-image-1.5` takes only
1024×1024, 1024×1536, 1536×1024.

**What a second transport buys is a published ceiling, not a better average.** Runware runs a shared
best-effort queue and publishes no limit, so there is no headroom to buy when it stalls. Direct
provider APIs state one and raise it with spend:

| | ceiling | predictable? |
| --- | --- | --- |
| Runware | nothing published; shared queue | no — episodic stalls, measured below |
| Google direct | spend per rolling 10 min: T1 $10 / T2 $50 / T3 $200 (≈4.8 nano images/s) | yes, and purchasable |
| OpenAI direct | tier-based images-per-minute, per account | yes, in the console |

Runware's trade is price and a single integration. A number you can plan against and raise is worth
more under spike than a cheaper average you cannot.

## Heavy traffic: latency, not rejection

Runware enforces **no hard rate limit.** It runs a shared queue, so load shows up as latency, with
429 only once queue capacity is exceeded. Their guidance is 2–4 concurrent requests and app-side
concurrency limits.

What we actually measured, `klein` at 512×512 through the bus:

| concurrency | wall | per-request | failures |
| --- | --- | --- | --- |
| 1 | 4.9 s | 4.9 s | 0 |
| 2 | 126.6 s | 122–127 s | **1 (504)** |
| 4 | 17.9 s | 4.6–17.9 s | 0 |
| 4 | 136.8 s | 5.1–137 s | **1 (504)** |

**Read that table carefully: n=2 was worse than n=4.** The stalls and failures are *not* a function
of our concurrency — they are congestion episodes that come and go, so there is no safe concurrency
number to pick and no amount of client-side throttling that avoids them. Plan for a p50 of a few
seconds and a tail roughly 25× worse. Note also that capacity exhaustion reached us as **504**, not
the documented 429.

⚠️ **Requests do NOT run concurrently, and this is the real capacity ceiling.** I claimed the
opposite here and told Overlore the same; both were wrong. `Toolset#start` wires
`c.on_message { dispatch(envelope) }`, so the handler runs **inline on the WebSocket read loop** —
the socket cannot read the next envelope until the provider call returns.

Measured, 4 concurrent `dlite` shots whose single-shot latency is ~2.8 s:

```
completions: 3.5s, 6.5s, 9.9s, 13.0s     gaps: 3.0, 3.4, 3.1
```

Each gap is one whole shot. It is **per Toolset**, not global: a camera pair spaced 3.2 s apart ran
alongside a voice pair, so `mj:camera` and `mj:voice` are independent of each other but each is
strictly serial within itself.

The consequence is severe and dwarfs provider choice: **throughput is 1 / latency**, so ~20
images/minute on `dlite` and 5–12 on `klein`, no matter how many pools exist. Three independent
capacity pools buy nothing while every request funnels through one serial dispatcher. The earlier
concurrency sweep in this file shows the pattern plainly in hindsight — waves like
`[3.8, 8.6, 13.2]` are evenly spaced by one shot's latency, which is serialization, not congestion.
I read it as parallelism at the time.

The fix is one line in arcana-core (`spawn` the dispatch), and it is not ours to make. It needs care
over `set_busy`, which a concurrent dispatch would race: the first shot to finish would clear the
flag while others are still running.

The client had no defences against any of this and now has two:

- **Timeouts.** Crystal's `HTTP::Client` has *none* by default, so a stalled request waits forever.
  Now 15 s connect, 180 s read (`MJ_RUNWARE_READ_TIMEOUT`), 60 s write. The read timeout is a
  backstop against an indefinite hang, not a latency budget — a caller with a deadline should impose
  its own.
- **Retries** on 408/429/500/502/503/504 and transport errors, with exponential backoff plus jitter,
  twice by default (`MJ_RUNWARE_RETRIES`). A 400 is never retried: a refusal or a bad parameter will
  fail again just as fast. Verified against a local always-503 server — 1 attempt + 2 retries over
  7.3 s, then the provider's own error is handed back rather than a wrapper of ours.

⚠️ **Retries can double-bill.** Runware bills per task, so a 504 arriving *after* the work completed
means the retry pays for a second generation. Without the retry you pay once and get nothing. That is
why the ceiling is 2 and not 10; raise `MJ_RUNWARE_RETRIES` only if you accept the trade.

When the retries are exhausted the caller gets a third outcome, `status: "overloaded"` — unbilled,
`retry: true`, and explicitly *not* a refusal, because the prompt is fine and rewording it is the
wrong response.

## A deadline: `wait_seconds`

What nobody waits for isn't made (Thomas, 2026-10-22). A shot that finishes after its caller gave
up is billed all the same, so `shoot` takes `wait_seconds`, as `speak` does, counted from the
envelope's timestamp. No attempt starts once less than the camera's typical time (its `seconds` in
`cameras`) is left: a shot whose turn comes that late is answered `expired`, unmade and unbilled,
and a retry of an overloaded pool that couldn't finish in time isn't started (the last answer,
usually `overloaded`, comes back instead). The deadline reaches the transports' retry loops on the
request's fiber (`MJ::Retry.within`). Without `wait_seconds` a shot waits as long as it takes, as
before. Overlore waits 150 s for a picture.

## Refusals are an outcome, not an error

A content filter saying no is unbilled, probabilistic — Nano refuses prompts it accepted minutes
earlier — and the caller's right move is a retry or a tamer prompt. So it gets its own status, and
**never a quiet fallback to another camera**: a silent substitution would put a lie in the caller's
ledger.

```
{ "status":"refused", "camera":"flare", "version":1, "usd":0.0,
  "categories":["self-harm"], "retry":true, "reason":"<provider text>" }
```

**Match the safety language, never the error code.** Each provider words it differently and the
code is actively misleading:

| provider | how a refusal reads |
| --- | --- |
| Google | `invalidProviderContent`, "content moderation", "Responsible AI" |
| OpenAI | "rejected by the safety system … `safety_violations=[self-harm]`" — under code `providerBadRequest`, **the same code it returns for a bad parameter** |

Classifying on `providerBadRequest` would file genuine errors as refusals and tell callers to retry
something that will never work. Verified both directions: a safety refusal classifies, and an
`invalidImage` 400 still raises. `categories` is parsed out of OpenAI's prose so an automatic retry
can branch on the violation without parsing English.

The markers were collected from live refusals. Don't add one speculatively — an over-broad marker
converts real failures into infinite retry loops.

**Formats** — `webp` (default), `png`, `jpg`, `xcf`. Measured on one 768×1024 panel:

| format | on the wire | note |
| --- | --- | --- |
| webp | 119 KB | **26× smaller than png**; lossy, **no alpha** — see below |
| jpg | 238 KB | no alpha, and rings along the black outlines comic art is made of |
| png | 3.1 MB | lossless |
| xcf | ~919 KB | GIMP's tiled format — see below |

**Runware's webp is lossy and has no alpha**, which is not obvious from asking for "webp". Reading
the bytes of a returned 768×1024 panel: a `VP8 ` chunk rather than `VP8L`, no `VP8X` extended chunk,
0.11 bytes/pixel. The format is alpha-capable; what this API emits is not.

That is the right trade for this service, whose job is serve-and-display. It does mean webp is wrong
as a **pipeline intermediate**: the prop machine generates on a solid background and then
distance-keys it, and lossy chroma smears background colour across exactly the boundary the key
decides on — it would corrupt the rim-bleed-by-hue judgement too. Ask for `png` wherever an alpha
channel or a later key is involved. `runware_client.cr` hardcodes PNG on the background-removal
path for this reason.

We never set `outputQuality`, so the encoder runs at Runware's default.

**Returns base64 by default**, not a path: bus services are filesystem-isolated. The `runware`
service reports success writing to a `/tmp` nobody else can see. `output_path` writes **a new
file inside `~/.local/share/mj/out`** (a bare name goes there) and never overwrites one
(`src/arcana/output_path.cr`). `shoot`, `speak` and `music` check it before calling the provider
and refuse one outside, through a symlink or already there, unbilled. Before the first check
(2026-10-21), two ElevenLabs takes asked to write elsewhere were billed and then failed
"Read-only file system". Before the confinement (the security review, 2026-10-21), a caller
could overwrite the spend ledger or the libraries.

## References: by base64 or by URL

**`reference_path` is refused** (the security review, 2026-10-21). It read any file the
service could, keys included, and sent the bytes to a provider. Pass `reference_base64` or
`reference_url`.

**`reference_url` fetches only from public addresses, or from loopback over http under
`/media/`**, the shape of DataDungeon's local store (`src/arcana/fetch_reference.cr`). Any bus
participant can name the URL, so an unchecked fetch reached the droplet's metadata service at
169.254.169.254 and anything on loopback. How it's checked:

- **Each address is checked, then pinned.** The host is resolved, and the connection goes to
  an address that passed, never to a second lookup that could answer differently (DNS
  rebinding). HTTPS is verified against the hostname.
- **Each redirect is checked the same way,** up to two.
- **The 32 MB cap applies while reading,** and the whole fetch has 60 s.
- **A failure says why without echoing what came back,** and shows the URL without its query
  string, which holds a presigned link's signature.

## Callers: anyone here, a list on a deployment

On the workstation both services serve anyone on the bus: keeping a list there would only get in
the way. A deployment locks them to its own callers, such as Overlore's game server on the
Overlore box (Thomas, 2026-10-24), with `MJ_ARCANA_CALLERS` in the service's environment:

```
MJ_ARCANA_CALLERS=overlore            # addresses, split on commas or spaces
```

With a list, a call is served only when its `from` is on it **and** the bus stamped it
`verified` (arcana 0.37: the sender proved the address is its own, with its project's key or the
owner token it joined with). `from` alone is whatever the sender wrote, so a list without the
stamp would stop no one. So a caller without a key is turned away once a list is set: Overlore's
REST calls must sign before its box sets one. A refused call is an error, before anything is
queued or billed, and is logged as `[callers] refused …`. `help` stays open to all. At start the
log says which policy runs (`src/arcana/callers.cr`).

Checking callers needs no key of mj-arcana's own: the stamp comes from the bus.

## The service's own key

mj-arcana has a bus key of its own (Thomas, 2026-10-24), so nothing else can join as mj:camera
or mj:voice. It is made on first start in the file `ARCANA_KEY_FILE` names, mode 600, and kept
with the service's state: `~/.local/share/mj/arcana.key` in the user unit,
`/var/lib/mj/arcana.key` on a server. It holds only those two addresses. The project's key,
`.ai/arcana.key`, stays with @mj's sessions: a compromised mj-arcana can sign as its own
addresses but never as @mj, nothing is bound in from the checkout, and no key is pushed to a
server. Without `ARCANA_KEY_FILE` the service joins with no key, as before 0.37.

On each bus the first keyed join claims the addresses for that key, and another key is then
refused them (409 `held`). So start mj-arcana with its key before anything else could take the
names. The log says which key is in use, and once the bus answers (five seconds at most), whether
each address was proven with it.

### Ready: systemd's Type=notify

The server unit is `Type=notify` (@overlore for Thomas, 2026-10-25): the game asks mj:camera
for its cameras at start and stops if nothing answers in 20 s, and its unit starts
`After=mj-arcana.service`, which only means "mj can answer" if systemd waits for mj-arcana to
say so. It says `READY=1` (with a `STATUS=` line for `systemctl status`) on `$NOTIFY_SOCKET`
once every service has joined: with a key, once each address is proven, which a 0.37 bus
answers at once. A bus that doesn't check keys answers nothing, nor does any bus answer a join
without a key, so then it waits up to 5 s (1 s without a key) and counts a join the bus sent no
error about. A refused join (`held`) is never ready: systemd stops the service after
`TimeoutStartSec` (90 s) and `Restart=always` tries again. Outside systemd it only logs "ready".
`src/arcana/systemd.cr` builds the socket address itself, since `Socket::UNIXAddress` can't
name an abstract socket (a leading `@`). Tested 2026-10-25 under transient `systemd-run --user
-p Type=notify` units against a private bus: proven (ready in 0.14 s), held (timed out), no key
(ready in 1 s). The user unit stays `Type=simple`: its `InaccessiblePaths=%t` hides the user
manager's notify socket, and nothing on the workstation waits for it.

If a server loses `/var/lib/mj` while its bus keeps its saved state, the bus refuses the new
key, since the old one still holds the addresses. No command releases them yet: until arcana
has one, the bus has to be stopped and the listings removed from its snapshot.

## Limits: only the outrageous

Overlore caps request sizes itself, and a limit tight enough to meet a real request would stop
the game (Thomas, 2026-10-22). So mj refuses only what no game would send, before anything is
queued or billed (`src/arcana/limits.cr`):

| What | Refused over |
| --- | --- |
| Any one text field: `text`, `instructions`, `previous_text`, `next_text`, a `prompt` | 10,000 characters |
| A song: its plan's sections added up, or `music_length_ms` | 10 minutes |
| References in one shot | 16, and 32 MB each as base64 |
| `wait_seconds` | 3,600 |

## XCF and deduplication

`format: "xcf"` converts locally through headless GIMP 3 (~1.4 s; GIMP 3 needs
`--batch-interpreter python-fu-eval` — its Script-Fu PDB signatures changed from GIMP 2).

XCF stores image data in **tiles**, so two revisions differing in a small region share almost all of
them. Measured on a 768×1024 panel with a 64×64 edit (0.52 % of pixels):

| format | chunks shared | new bytes per revision |
| --- | --- | --- |
| xcf | **97.7 %** | 32,906 |
| png | 0 % | 680,927 |
| webp | 0 % | 88,694 |

Two conditions decide whether it pays:

1. **It needs content-defined chunking** (FastCDC). Under *fixed-size* blocks XCF manages only
   4.6 %, because GIMP RLE-compresses each tile, so one changed tile shifts every byte after it.
2. **Break-even is ~19 revisions** — XCF's first copy is ~9× a webp. This is a format for assets
   that get reworked, and a bad trade for generate-and-serve.

A writer we controlled could emit *uncompressed* tiles, which would restore stable offsets and make
dedup work under any chunking scheme. No library does this: `gimpformats`' `save` raises
`NotImplementedError` on purpose, and the ecosystem has readers but essentially no writers.

## `mj:voice`

```
{"tool":"voices"}                                     # providers and voices available on this host
{"tool":"speak","text":"…","provider":"openai"|"elevenlabs","voice":"…"}
{"tool":"music","composition_plan":{…}}               # or "prompt" (+ "music_length_ms"); Eleven Music
```

`voices` lists ElevenLabs' models from arcana-ai plus `eleven_v3`, which arcana-ai's list lacks;
any model name passes through as given. `music` calls Eleven Music directly (arcana-ai has no music
provider). It sings but takes no voice id, so a song is in a voice's manner, written into the plan's
styles. Its response has carried no cost header, so `billed_characters` and `usd` are null rather
than a guess; the account's own usage count lags the call, so it can't stand in either. A plan ElevenLabs won't take
(`bad_prompt`, `bad_composition_plan`) comes back `refused`, its reason often holding a suggested
rewrite.

Same OpenAI provider as arcana's old `openai:tts`, so migration is close to a rename. Two
differences: **ElevenLabs is offered** (it was fully implemented in `arcana-ai` and simply never
wired to the bus), and it accepts **`previous_text` / `next_text`** for prosody continuity across
consecutive lines — the thing that stops synthesized narration sounding like a list of sentences.
`eleven_v3` refuses `previous_text` with a 400 (Overlore, 2026-10-18).

**`speed`** goes to OpenAI (0.25-4.0) and, from arcana-ai 0.6.1, to ElevenLabs as
`voice_settings.speed` (0.7-1.2; ElevenLabs refuses values outside that). `eleven_v3` ignores it.
Tried directly on 2026-10-21 (Henry, a 91-character line, speech timed with silence trimmed):
`eleven_multilingual_v2` went from 4.83 s at 1.0 to 3.82 s at 1.2, and `eleven_v3` didn't change
(5.47 and 5.74 s at 1.0, 5.49 and 5.72 s at 1.2, 5.00 s at 0.7). Re-checked 2026-10-25 (Gerald,
a 108-character line): 7.04 and 6.50 s at 1.0, 6.54 and 6.64 s at 1.2. For `eleven_v3`, speed up on
playback instead, as the landing plays Henry at 1.1x. A request with `speed` is the only one that
sends ElevenLabs `voice_settings`, and then only `speed`; before 0.6.1, arcana-ai sent fixed
`stability` and `similarity_boost` whenever `instructions` were given.

**mj:voice waits 110 s** for the provider to send something (`VoiceService::READ_TIMEOUT`, from
arcana-ai 0.6.1; it was a fixed 60 s). On 2026-10-21 `gpt-4o-mini-tts` took 65-81 s for a 4-5 s clip
(direct, 15:43-15:48Z), and with `stream_format: sse`, which arcana-ai asks for to get the tokens,
OpenAI sent nothing until the clip was done, so every call failed "Read timed out". 110 s answers
inside the 120 s Overlore waits.

Returns `audio_base64` unless `output_path` is given. **Omit `voice` to get the provider's own
default** — arcana-ai 0.3.0 changed `TTS::Request`'s defaults to `""` for this reason: the old
OpenAI-shaped defaults leaked across providers, so ElevenLabs was sent model `gpt-4o-mini-tts` and
voice `alloy` on every call, silently overriding its constructor. That also broke costing here,
since ElevenLabs' rates are keyed on the model: Flash and Turbo would have been priced at twice
their rate, a 2x overstatement on exactly the cheap models.
Never substitute one provider's default for another's.

Audio comes back in memory — arcana-ai's `synthesize(req)` overload (since 0.3.0) returns
`result.audio`, so there is no temp-file round-trip for delivery.

**`mouth_cues: true`** (ElevenLabs only) adds `mouth_cues` to the reply: a list of
`{"start","end","value"}` in Rhubarb's shapes (X rest, A-H), as Rhubarb writes them, for lip-sync.
The request goes to `/with-timestamps` instead (`TimedElevenLabs`, a subclass of arcana-ai's
provider), which returns the same audio with each character's start and end, at the same price
(ElevenLabs reports the characters billed in the same `character-cost` header). `MouthCues` turns
that timing into shapes: each word through espeak-ng to its sounds, one shape per sound by a short
table, spread over the word with vowels held 1.6 times as long, rest in gaps of 0.15 s or more; an
audio tag (`[laughs]`) is a gap. It is the method Thomas chose by eye on 2026-11-10, over Rhubarb
with the script, Rhubarb two frames early, and Rhubarb's own rules on ElevenLabs' times (outtake
`dm-lipsync/README.md`); the spec checks the port against the original script on that take. Needs
`espeak-ng` on the host. Asked of OpenAI, `mouth_cues` is refused before anything is made. If the
cues can't be made (no timing came back, espeak-ng missing), the clip still comes back, with
`mouth_cues` null and `mouth_cues_error`.

### Queueing: a lane per limit

ElevenLabs refuses a request over the plan's limit at once (429 `concurrent_limit_exceeded`)
rather than queueing it as Runware does, so mj:voice queues instead. A lane is one limit a
provider enforces, not one provider (`src/arcana/voice_lanes.cr`):

| lane | what | Starter | Creator | Pro | Scale |
| --- | --- | --- | --- | --- | --- |
| `elevenlabs` | v3, multilingual v2 | 3 | 5 | 10 | 15 |
| `elevenlabs-flash` | Flash, Turbo | 6 | 10 | 20 | 30 |
| `elevenlabs-music` | songs (the plan allows 2, Scale 5) | 1 | 1 | 1 | 1 |
| `openai` | OpenAI speech (limited per minute, not at once) | 6 | 6 | 6 | 6 |

The ElevenLabs numbers are a table in the code (`ELEVENLABS_PLANS`), from ElevenLabs' models page
and TTS FAQ. mj:voice asks ElevenLabs for the account's plan when it starts (the `tier` of
`/v1/user/subscription`) and sizes the lanes from it; the startup line says which
(`ElevenLabs starter: 3 at once, 6 Flash`). A plan not in the table, or one that can't be read,
gets Starter's. **After changing plan, restart `mj-arcana.service`.** The ElevenLabs families
are separate limits, measured 2026-10-21: with three v3 lines running a fourth was refused, while a
Flash line went through, its `current-concurrent-requests` header counting only itself against a
maximum of 6. A lane is waited for before the request takes one of the toolset's 16 slots, so a v3
backlog never holds up Flash.

Two rules keep the queue honest:

- **What nobody waits for isn't made.** A caller says how long it waits (`wait_seconds`, default
  120 for `speak`, 600 for `music`), counted from the envelope's timestamp. A request still queued
  when less than 3 s of that is left is answered `expired`, unmade and unbilled; once made, the
  provider would have billed it with nobody waiting.
- **ElevenLabs at its limit anyway is waited out.** The lanes keep mj under the limit, so a 429 means
  someone else on the account (the website, another program). mj tries again after 0.5, 1, 2, 4 and
  8 s while the caller still has time, then answers `busy` (unbilled, `retry: true`).

Measured through the bus on 2026-10-21 (Starter): 8 v3 lines and 2 Flash lines sent at once all came
back made, the v3 lines in waves of three finishing at about 2, 4 and 6 s, the Flash lines in 0.7 s.
With ElevenLabs' three places filled from outside mj, a line sent through it waited until one
finished and was made.

Lanes are per toolset. No provider serves mj:camera and mj:voice under one limit today (OpenAI is in
both, but limits each model on its own); one that did, Runware for speech as well as pictures, would
need a lane the two toolsets share.

### Costing a spoken line

No TTS provider reports a price in the response — there is no `includeCost` equivalent — so this is
computed, and the trap is assuming one billing unit. **The two providers do not share one.**

| model | billed on | what we report |
| --- | --- | --- |
| `gpt-4o-mini-tts` (OpenAI default), and its dated snapshots | tokens — $0.60/1M input **+ $12/1M audio output tokens** | **exact** — the tokens OpenAI reports, priced by arcana-ai; a snapshot (`gpt-4o-mini-tts-2025-12-15`) at its model's rates |
| `tts-1` / `tts-1-hd` | characters, $15 / $30 per 1M | **exact** — the characters as sent, counted and priced by arcana-ai (0.6.1 on) |
| ElevenLabs | the characters it bills, at a rate per model | **exact** — `billed_characters` from ElevenLabs' `character-cost` header, priced by arcana-ai |

OpenAI reports a call's tokens only when it answers in events (`stream_format: "sse"`), which
arcana-ai (0.5.5 on) asks for on every model but tts-1 and tts-1-hd. A reply that comes back without
them falls back to an estimate from measured duration at $0.015/min, OpenAI's published composite,
with `usd_exact` false. Until 2026-10-19 that estimate was all mj reported for gpt-4o-mini-tts, and
a dated snapshot got no price at all.

`usd_exact` says which rule applied, and `usd_basis` spells it out in words. A `usd` of `null` means
genuinely unknown — never a guess dressed as a figure, because it would land in the caller's ledger
as fact.

**Why duration and not characters for the fallback.** For ordinary English prose the two
agree closely, which makes characters look like a safe proxy. It isn't — the model decides how long
to take. Same 133-character line, measured:

| variant | characters | seconds | usd |
| --- | --- | --- | --- |
| normal | 133 | 8.52 | 0.00213 |
| `speed: 0.5` | 133 | 17.18 | 0.00430 |

Identical text, **2.02× the duration and 2.02× the cost**. A character-based estimate reports the
same price for both and is 100 % under on the slow one. `instructions` that ask for a slow delivery,
and non-English text, drift the same way.

ElevenLabs is the opposite case: it says how many characters it billed, in a `character-cost`
response header, and that can be fewer than the text has. A 30-character `eleven_v3` line was billed
12 (2026-10-17). arcana-ai (0.5.5 on) reads the header into `usage.characters` and prices it at
ElevenLabs' published API rate for the model: $0.08 per 1,000 characters for `eleven_v3`, so that
line came to $0.00096. mj:voice returns the count as `billed_characters`, and `usd` from arcana-ai.
A reply without the header has no usage, so both are null. The account counts the header's figure,
not the text's length: three 30-character `eleven_v3` lines on 2026-10-17 each moved its character
counter by 12 (checked 2026-10-19 in the speech history, `character_count_change_from`/`_to` per
item; the key needs `speech_history_read`).

Published rates drift. The rates for reported usage are arcana-ai's table, and `usd_basis` names
its version; the fallback's is mj's own (`TtsRates`, per minute, overridable with
`MJ_OPENAI_TTS_USD_PER_MINUTE`). mj's tts-1 rates went with arcana-ai 0.6.1, which prices tts-1. Unlike the camera costs — which are
*measured* from Runware's `includeCost` — these are quoted from published price lists and should be
re-checked.

**`duration_seconds`** is returned regardless, and earns its place apart from billing: a comic
pairing a panel with a spoken line needs to know how long to hold the panel, and a lip-sync pass
needs the length before it can retime anything.

Measured with `ffprobe`, which needs a **seekable** source — so the in-memory bytes get a
short-lived temp file rather than a pipe. That is a ~50 KB probe-only write, not a round-trip of the
synthesis. A pipe was tried and is wrong twice over:

- ffprobe cannot get a duration out of a piped **Ogg** stream at all, reporting `N/A`, because the
  length lives in the last page's granule position and it cannot seek there. mp3 pipes fine; opus,
  the default here, never does.
- Piping bytes to a subprocess worked standalone and returned nil from inside the service's fiber
  for the same audio, where probing a path worked in both.

One trap if you ever re-test this: `ffprobe - < file` **succeeds** where a true pipe fails, because
shell redirection hands over a seekable file descriptor. Testing that way proves nothing about
piping — use `cat file | ffprobe -`.

## Qualifying a new camera

See **[techniques § Probing a model before you trust it](../techniques.md)**. Three checks, all
free, all catching things that are invisible once a service is running.
