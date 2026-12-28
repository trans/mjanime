require "json"
require "yaml"
require "uuid"
require "base64"
require "http/client"
require "stumpy_png"

# A deliberately narrow slice of mj — the bus daemon has no business pulling in kemal,
# sqlite or the web routes. If this list starts growing, that is a sign something in the
# services reached somewhere it should not.
require "./config"
require "./api/spend"
require "./api/generator"
require "./api/dimensions"
require "./api/controlnet"
require "./api/runware_client"
require "./engine/canvas_util"
require "./arcana/transports/openai_direct"
require "./arcana/transports/google_direct"
require "./arcana/camera_service"
require "./arcana/voice_service"
require "./arcana/systemd"
require "arcana-core"

# mj-arcana — mj's services on the Arcana bus.
#
# Arcana supplies the communication infrastructure; owners supply the services. Keeping
# every provider integration inside the bus turns it into a monolith with a bus inside it,
# and each integration then ages at the speed of whoever last cared about it. (Two dead
# identity methods sat in arcana-ai for months for exactly that reason — no error, no
# owner, no one looking.)
#
# Two services, registered separately so they can be discovered and run independently:
#
#   mj:camera — image generation behind a camera abstraction. The caller supplies intent;
#               this service owns the per-model geometry rules, parameter spellings and
#               known failure modes that callers otherwise reimplement and get wrong.
#   mj:voice  — text to speech, OpenAI and ElevenLabs. Ported out of the arcana server;
#               the provider code stays in arcana-ai, only the exposure moves.
#
# Environment:
#   ARCANA_WS_URL / ARCANA_URL   bus address (default ws://localhost:19118/bus)
#   RUNWARE_API_KEY              required for mj:camera
#   OPENAI_API_KEY               enables openai speech
#   ELEVENLABS_API_KEY           enables elevenlabs speech
#   MJ_ARCANA_CALLERS            the only callers served, verified (unset: anyone)
#   ARCANA_KEY_FILE              the service's own key, made there on first start (unset: none)
#   NOTIFY_SOCKET                set by systemd for Type=notify: told READY=1 once on the bus

DIM   = "\e[2m"
BOLD  = "\e[1m"
RESET = "\e[0m"
GREEN = "\e[32m"
AMBER = "\e[33m"
GRAY  = "\e[90m"

def log(msg : String)
  STDERR.puts "#{GRAY}#{Time.local.to_s("%H:%M:%S")}#{RESET} #{msg}"
end

bus_url = ENV["ARCANA_WS_URL"]? ||
          ENV["ARCANA_URL"]?.try(&.sub(/^http/, "ws")) ||
          "ws://localhost:19118/bus"

clients = [] of Arcana::Client
toolsets = [] of Arcana::Toolset

STDERR.puts "#{DIM}┌──────────────────────────────────────────────────#{RESET}"
STDERR.puts "#{DIM}│#{RESET} mj-arcana  #{DIM}│#{RESET} #{bus_url}"
STDERR.puts "#{DIM}└──────────────────────────────────────────────────#{RESET}"

if callers = MJ::Arcana::Callers.allowed
  log "#{GREEN}●#{RESET} callers #{DIM}— only #{callers.join(", ")}, and only verified (#{MJ::Arcana::Callers::ENV_VAR})#{RESET}"
else
  log "#{AMBER}○#{RESET} callers #{DIM}— anyone on the bus; set #{MJ::Arcana::Callers::ENV_VAR} to keep a list#{RESET}"
end

# The service's own key (Thomas, 2026-10-24), not the project's: made on first start where
# ARCANA_KEY_FILE says, kept with the service's state, holding only mj:camera and mj:voice.
# The project's .ai/arcana.key stays with @mj's sessions, so a compromised mj-arcana can sign
# as its own addresses but never as @mj. On each bus the first keyed join claims the
# addresses for this key, and another key is refused them (409 `held`).
bus_key = Arcana::Key.from_env
if bus_key
  log "#{GREEN}●#{RESET} key #{DIM}— #{ENV[Arcana::Key::FILE_ENV]} (#{Arcana::Key::FILE_ENV})#{RESET}"
else
  log "#{AMBER}○#{RESET} key #{DIM}— none; set #{Arcana::Key::FILE_ENV} so the bus holds this service's addresses for it#{RESET}"
end

# --- mj:camera ------------------------------------------------------------------------
if key = ENV["RUNWARE_API_KEY"]?
  rw = MJ::RunwareClient.new(key)
  cam_client = Arcana::Client.new(
    url: bus_url,
    address: "mj:camera",
    name: "mj Camera",
    description: "Image generation behind a camera abstraction — pick a camera, hand it a " \
                 "prompt and a reference image, get a picture. Carries a character into new " \
                 "poses. Knows each model's supported sizes, parameter shape and failure modes.",
    kind: Arcana::Directory::Kind::Service,
    guide: <<-GUIDE,
      {"tool":"cameras"} lists every camera with its MEASURED usd and seconds, its
      supported sizes, a `quality` rank (higher is better; a judgement, not a measurement)
      and a `version` that bumps whenever anything changing its output changes — key your
      caches on it.

      {"tool":"shoot","camera":"klein","prompt":"...","reference_base64":"...",
       "width":768,"height":1024,"format":"webp","seed":123,"wait_seconds":150,
       "output_path":"..."}

      Pass `wait_seconds`, how long you will wait: a shot whose turn comes with less than
      the camera's typical time left comes back "expired", unmade and unbilled, and no
      retry starts that couldn't finish in time. Without it a shot waits as long as it takes.

      Reply always carries `status`. "ok" gives camera, version, model, width, height
      (the size SNAPPED to — the service never resamples, so this may differ from what you
      asked), bytes, format, usd and usd_estimated, seed when you supplied one, and either
      image_base64 + content_type or output_path.

      "refused" means the provider's content filter declined. It is UNBILLED (usd 0),
      carries a reason, and retry:true — refusals are probabilistic, so the same prompt may
      pass on a retry. Real errors are raised as errors; a camera is NEVER silently
      substituted for another.

      Pass references as reference_base64 or reference_url; reference_path is refused, since
      bus services do not share a filesystem. output_path writes a new file inside
      ~/.local/share/mj/out and never overwrites one. A prompt over 10,000 characters, or
      more than 16 references, is refused unbilled: limits only no game would meet.
      Prefer format webp — 26x smaller on the wire than png. If you pass a reference, say
      "in the same style" rather than describing the style; an over-specified style fights
      the reference image.
      GUIDE
    tags: ["image", "generation", "camera", "runware"],
    key: bus_key,
  )
  # Generous on purpose: this is a backstop against runaway fibers, not the real limit.
  # Per-POOL caps do the actual limiting (see arcana/pool_limit.cr), because one
  # Toolset-wide number would let shots queued for Runware crowd out shots that could
  # have gone to Google — which is exactly the contention separate pools exist to avoid.
  cam_ts = Arcana::Toolset.new(client: cam_client, name: "mj:camera",
    description: "Image generation behind a camera abstraction.",
    max_concurrent: 16)
  # Transports, not just a client: a camera is served by whichever pool it names. The
  # openai one is an INDEPENDENT queue running the same models — that is the whole value,
  # so it registers whenever the key is present.
  transports = {"runware" => MJ::Arcana::RunwareTransport.new(rw).as(MJ::Arcana::Transport)}
  if openai_key = ENV["OPENAI_API_KEY"]?
    transports["openai"] = MJ::Arcana::OpenAIDirectTransport.new(openai_key).as(MJ::Arcana::Transport)
  end
  if google_key = ENV["GEMINI_API_KEY"]? || ENV["GOOGLE_API_KEY"]?
    transports["google"] = MJ::Arcana::GoogleDirectTransport.new(google_key).as(MJ::Arcana::Transport)
  end
  MJ::Arcana::CameraService.register(cam_ts, transports)
  toolsets << cam_ts
  clients << cam_client
  log "#{GREEN}●#{RESET} #{BOLD}mj:camera#{RESET} #{DIM}— #{MJ::Arcana::Cameras::ALL.size} cameras, " \
      "#{sprintf("$%.4f", MJ::Arcana::Cameras.list.first.cost)}–" \
      "#{sprintf("$%.4f", MJ::Arcana::Cameras.list.last.cost)} per image#{RESET}"
else
  log "#{AMBER}○#{RESET} mj:camera #{DIM}— skipped, RUNWARE_API_KEY not set#{RESET}"
end

# --- mj:voice -------------------------------------------------------------------------
voices = MJ::Arcana::VoiceService.available
if voices.empty?
  log "#{AMBER}○#{RESET} mj:voice #{DIM}— skipped, no OPENAI_API_KEY or ELEVENLABS_API_KEY#{RESET}"
else
  voice_client = Arcana::Client.new(
    url: bus_url,
    address: "mj:voice",
    name: "mj Voice",
    description: "Text to speech — OpenAI and ElevenLabs — and songs from Eleven Music. " \
                 "Ported out of the arcana server so the bus is not also a provider.",
    kind: Arcana::Directory::Kind::Service,
    guide: <<-GUIDE,
      {"tool":"voices"} lists the providers actually usable on this host (a provider only
      appears if its key is set) and their voices.

      {"tool":"speak","text":"...","provider":"openai"|"elevenlabs","voice":"...",
       "format":"opus","instructions":"...","speed":1.0,
       "previous_text":"...","next_text":"...","output_path":"..."}

      `instructions` is OpenAI only. `speed` is both: OpenAI 0.25-4.0, ElevenLabs 0.7-1.2,
      which eleven_v3 ignores. `previous_text`/`next_text` are ElevenLabs
      only and give prosody continuity across consecutive lines — worth using when a passage
      is synthesized as several clips, or each reads as if it were the only sentence.

      "mouth_cues":true (ElevenLabs only) also returns mouth_cues, for lip-sync: a list of
      {"start":s,"end":s,"value":"X"} in Rhubarb's shapes (X rest, A-H), as Rhubarb writes
      them, made from ElevenLabs' own timing of the line. Same price. Asked of OpenAI, it is
      refused, unmade and unbilled. If the cues can't be made, the clip still comes back,
      with mouth_cues null and mouth_cues_error saying why.

      Reply carries `status`. "ok" gives provider, model, voice, format, characters,
      duration_seconds, content_type, content_length, and either audio_base64 or
      output_path. "refused" means the provider declined the text: unbilled, with a reason
      and retry:true. A provider is NEVER silently substituted for another.

      QUEUE: requests beyond what a provider takes at once wait here, in a lane per limit
      (ElevenLabs v3/v2, ElevenLabs Flash/Turbo, songs, OpenAI), the ElevenLabs lanes sized
      to the account's plan. Say how long you will wait
      with `wait_seconds` (default 120 for speak, 600 for music): a request still queued
      when less than 3 s of that is left comes back "expired", unmade and unbilled. "busy"
      means ElevenLabs stayed at the plan's limit while mj retried (someone else on the
      account): unbilled, retry:true.

      LIMITS, only what no game would meet, refused unbilled: any one text field over
      10,000 characters, a song over 10 minutes, wait_seconds over 3600.

      COST: no TTS provider reports a price, so `usd` is computed and `usd_exact` says how.
      The providers do not share a billing unit. gpt-4o-mini-tts bills per TOKEN, and the
      tokens OpenAI reports are priced exact; a reply without them is estimated from
      measured length — do NOT estimate it from characters, which is 100% under on a slow
      delivery. tts-1/tts-1-hd bill per character and come back exact. ElevenLabs reports
      the characters it billed, which can be fewer than the text has (returned as
      `billed_characters`), and they're priced at its published per-model rate, exact.
      `usd_basis` spells out which rule ran; null usd means genuinely unknown, never zero.

      Omit `voice` to get the provider's own default — do not pass OpenAI's "alloy" to
      ElevenLabs, which expects a voice id. ElevenLabs takes any model name as given,
      eleven_v3 included.

      {"tool":"music","composition_plan":{...}} or {"tool":"music","prompt":"...",
       "music_length_ms":30000} gives a sung song from Eleven Music (ElevenLabs key).
      It takes no voice id, so a song is sung in a voice's manner, described in the
      styles, not in the voice itself. Reply as for speak, with billed_characters and usd
      null when ElevenLabs reports no cost; "refused" carries its reason, often a
      suggested rewrite.
      GUIDE
    tags: ["tts", "voice", "speech", "audio", "music"],
    key: bus_key,
  )
  # A backstop, as for the camera: the per-LANE caps do the limiting (arcana/voice_lanes.cr),
  # one per limit a provider enforces. ElevenLabs caps requests at once per model family
  # and plan, sized here from the plan it reports, and refuses an overrun with a hard 429,
  # unlike Runware's queue; queueing here beats being refused there.
  voice_ts = Arcana::Toolset.new(client: voice_client, name: "mj:voice",
    description: "Text to speech, and songs.",
    max_concurrent: 16)
  tier = MJ::Arcana::VoiceLanes.elevenlabs_tier if voices.includes?("elevenlabs")
  limits = MJ::Arcana::VoiceLanes.limits(tier)
  MJ::Arcana::VoiceService.register(voice_ts, limits)
  toolsets << voice_ts
  clients << voice_client
  plan = if !voices.includes?("elevenlabs")
           ""
         elsif tier && MJ::Arcana::VoiceLanes::ELEVENLABS_PLANS.has_key?(tier)
           "; ElevenLabs #{tier}: #{limits["elevenlabs"]} at once, #{limits["elevenlabs-flash"]} Flash"
         else
           "; ElevenLabs plan #{tier || "unread"}, so Starter's limits"
         end
  log "#{GREEN}●#{RESET} #{BOLD}mj:voice#{RESET} #{DIM}— #{voices.join(", ")}#{plan}#{RESET}"
end

if clients.empty?
  STDERR.puts "\nNo services could start — set RUNWARE_API_KEY and/or OPENAI_API_KEY."
  exit 1
end

STDERR.puts ""

Signal::INT.trap do
  STDERR.puts ""
  log "#{AMBER}●#{RESET} shutting down"
  clients.each { |c| c.close rescue nil }
  exit 0
end

# `Toolset#run` is start + connect in one call (arcana-core 0.15.0). It exists because the
# old pairing was a trap: `start` alone installs the message handler and nothing else, so a
# service would run, log cheerfully, and be invisible to every caller — no error anywhere.
# `run` blocks on the WebSocket loop, so every toolset but the last needs its own fiber.
toolsets[0...-1].each do |ts|
  spawn do
    begin
      ts.run
    rescue ex
      STDERR.puts "#{AMBER}●#{RESET} #{ts.address} disconnected: #{ex.message}"
    end
  end
end
Fiber.yield
log "listening"
# Ready once every service has joined, and then systemd is told (Type=notify; the server unit
# is one, so the game's After=mj-arcana.service waits for mj to answer). With a key, joined
# means proven: a bus that checks keys answers the proof at once, so wait up to 5 s for it.
# A bus that doesn't check keys answers nothing, nor does any bus answer a join without a
# key, so then a join the bus sent no error about counts. Not ready, systemd isn't told,
# and under it TimeoutStartSec restarts the service.
spawn do
  if bus_key
    50.times do
      break if clients.all?(&.verified?)
      sleep 100.milliseconds
    end
    clients.each do |c|
      if c.verified?
        log "#{GREEN}●#{RESET} #{c.address} #{DIM}— proven with the key#{RESET}"
      else
        log "#{AMBER}○#{RESET} #{c.address} #{DIM}— not proven#{c.last_error.try { |e| ": #{e}" }}#{RESET}"
      end
    end
  else
    sleep 1.second
  end
  failed = clients.reject { |c| c.connected? && c.last_error.nil? }
  if failed.empty?
    told = begin
      MJ::Arcana::Systemd.notify("READY=1\nSTATUS=#{clients.map(&.address).join(" and ")} on the bus")
    rescue ex
      log "#{AMBER}○#{RESET} couldn't tell systemd #{DIM}— #{ex.message}#{RESET}"
      false
    end
    log "#{GREEN}●#{RESET} ready#{told ? " #{DIM}— told systemd#{RESET}" : ""}"
  else
    log "#{AMBER}○#{RESET} not ready #{DIM}— #{failed.map(&.address).join(" and ")} not on the bus#{RESET}"
  end
end
toolsets.last.run
