require "./lib"

case ARGV[0]?
when "init"
  MJ::Config.init!
when "serve", nil
  unless MJ::Config.initialized?
    STDERR.puts "Not a mj project. Run `mj init` first."
    exit 1
  end

  MJ::Config.load!
  MJ::Database.setup!
  MJ::Routes.register
  MJ::Diorama.register
  MJ::Flipbook.register

  # Join the Arcana bus alongside the web server only when asked (MJ_BUS=1): the `mj`
  # service reads and writes whatever paths a request names, unsandboxed, and anything
  # on the bus can send it one (the security review, 2026-10-21).
  MJ::BusService.start_background if ENV["MJ_BUS"]? == "1"

  # This machine only: Kemal would otherwise listen on every interface.
  Kemal.config.host_binding = "127.0.0.1"
  Kemal.config.port = MJ::Config.port
  Kemal.config.serve_static = {"dir_listing" => false}
  Kemal.run
when "strip"
  # mj strip <dir> [out.png]
  # <dir> holds ordered source PNGs plus a strip.yml config.
  dir = ARGV[1]?
  unless dir
    STDERR.puts "Usage: mj strip <dir> [out.png]"
    exit 1
  end

  MJ::Config.load!
  if MJ::Config.runware_api_key.empty?
    STDERR.puts "RUNWARE_API_KEY not set."
    exit 1
  end

  script_path = File.join(dir, "strip.yml")
  unless File.exists?(script_path)
    STDERR.puts "No strip.yml in #{dir}. See examples/strip.yml for the format."
    exit 1
  end

  script = MJ::StripScript.from_yaml(File.read(script_path))
  out_path = ARGV[2]? || File.join(dir, "strip.png")

  client = MJ::RunwareClient.new(MJ::Config.runware_api_key)
  builder = MJ::StripBuilder.new(client)
  builder.build(dir, script, out_path) { |msg| STDERR.puts "[strip] #{msg}" }
when "base"
  # mj base <dir> [strength] — <dir> holds template.png + base.yml, writes base.png.
  # Stage 1 of template-guided generation: rudimentary sketch -> plain structural master.
  dir = ARGV[1]?
  unless dir
    STDERR.puts "Usage: mj base <dir> [strength]"
    exit 1
  end
  MJ::Config.load!
  if MJ::Config.runware_api_key.empty?
    STDERR.puts "RUNWARE_API_KEY not set."
    exit 1
  end
  template = File.join(dir, "template.png")
  spec_path = File.join(dir, "base.yml")
  unless File.exists?(template) && File.exists?(spec_path)
    STDERR.puts "Need #{template} and #{spec_path}. See examples/base/ for the format."
    exit 1
  end
  spec = MJ::BaseSpec.from_yaml(File.read(spec_path))
  spec.strength = ARGV[2].to_f if ARGV[2]? # optional strength override for quick sweeps
  client = MJ::RunwareClient.new(MJ::Config.runware_api_key)
  STDERR.puts "[base] #{template} -> base.png (model=#{spec.model} strength=#{spec.strength})"
  result = MJ::Base.generate(client, template, spec)
  base_path = File.join(dir, "base.png")
  File.write(base_path, result.image_data)
  STDERR.puts "[base] wrote #{base_path}"
when "prop"
  # mj prop <dir> — <dir> holds template.png + prop.yml, writes render.png + prop.png.
  # The prop machine: rough template -> Nano render on a solid bg -> keyed transparent prop.
  # <name> resolves inside the prop library root (Config.props_dir); a path with a
  # separator is treated as an explicit one-off directory.
  name_or_path = ARGV[1]?
  unless name_or_path
    STDERR.puts "Usage: mj prop <name|dir> [--rekey]   (props live in #{MJ::Config.default_props_dir})"
    exit 1
  end
  MJ::Config.load! # resolves props_dir (and api keys)
  # --rekey: re-run only the keying step on the existing render.png (no API call).
  # Use it to tune key_low/key_high/blur/despill/defringe/bleed against a render you like.
  rekey = ARGV.includes?("--rekey")
  dir = MJ::PropLibrary.resolve(name_or_path)
  spec_path = File.join(dir, "prop.yml")
  render_path = File.join(dir, "render.png")
  prop_path = File.join(dir, "prop.png")
  unless File.exists?(spec_path)
    STDERR.puts "Need #{spec_path}. See examples/prop/ for the format."
    exit 1
  end
  spec = MJ::PropSpec.from_yaml(File.read(spec_path))

  if rekey
    unless File.exists?(render_path)
      STDERR.puts "--rekey needs an existing #{render_path} (run without --rekey first)."
      exit 1
    end
    STDERR.puts "[prop] rekey #{render_path} -> prop.png (bg=#{spec.background} " \
                "key=#{spec.key_low}..#{spec.key_high} blur=#{spec.edge_blur})"
    render = MJ::CanvasUtil.from_png_file(render_path)
    prop = MJ::Prop.key_out(render, spec)
    MJ::CanvasUtil.write_png_file(prop, prop_path)
    MJ::PropLibrary.record(dir, spec)
    STDERR.puts "[prop] wrote #{prop_path}"
    exit 0
  end

  if MJ::Config.runware_api_key.empty?
    STDERR.puts "RUNWARE_API_KEY not set."
    exit 1
  end
  template = File.join(dir, "template.png")
  unless File.exists?(template) && File.exists?(spec_path)
    STDERR.puts "Need #{template} and #{spec_path}. See examples/prop/ for the format."
    exit 1
  end
  client = MJ::RunwareClient.new(MJ::Config.runware_api_key)
  STDERR.puts "[prop] #{template} -> prop.png (model=#{spec.model} bg=#{spec.background} " \
              "key=#{spec.key_low}..#{spec.key_high} blur=#{spec.edge_blur})"
  result = MJ::Prop.generate(client, template, spec)
  MJ::CanvasUtil.write_png_file(result.render, render_path)
  MJ::CanvasUtil.write_png_file(result.prop, prop_path)
  MJ::PropLibrary.record(dir, spec)
  STDERR.puts "[prop] wrote #{render_path} and #{prop_path}"
when "pixelize"
  # mj pixelize <dir> [--rekey] — <dir> holds image.png + pixel.yml, writes redraw.png + pixel.png.
  # AI pixel-art restyle (8-bit/16-bit) via Nano Banana 2, optional transparency + snap.
  # --rekey: re-run only the finish/keying step on the existing redraw.png (no API call).
  dir = ARGV[1]?
  if dir.nil? || dir.starts_with?("--")
    STDERR.puts "Usage: mj pixelize <dir> [--rekey]"
    exit 1
  end
  rekey = ARGV.includes?("--rekey")
  spec_path = File.join(dir, "pixel.yml")
  unless File.exists?(spec_path)
    STDERR.puts "Need #{spec_path}. See examples/pixel/ for the format."
    exit 1
  end
  spec = MJ::PixelSpec.from_yaml(File.read(spec_path))
  redraw_path = File.join(dir, "redraw.png")
  pixel_path = File.join(dir, "pixel.png")

  if rekey
    unless File.exists?(redraw_path)
      STDERR.puts "--rekey needs an existing #{redraw_path} (run without --rekey first)."
      exit 1
    end
    STDERR.puts "[pixelize] rekey #{redraw_path} -> pixel.png (snap=#{spec.snap} bg=#{spec.background})"
    final = MJ::Pixelize.finish(File.read(redraw_path).to_slice, spec)
    MJ::CanvasUtil.write_png_file(final, pixel_path)
    STDERR.puts "[pixelize] wrote #{pixel_path}"
    exit 0
  end

  MJ::Config.load!
  if MJ::Config.runware_api_key.empty?
    STDERR.puts "RUNWARE_API_KEY not set."
    exit 1
  end
  image = File.join(dir, "image.png")
  unless File.exists?(image)
    STDERR.puts "Need #{image} and #{spec_path}. See examples/pixel/ for the format."
    exit 1
  end
  client = MJ::RunwareClient.new(MJ::Config.runware_api_key)
  STDERR.puts "[pixelize] #{image} -> pixel.png (style=#{spec.style} model=#{spec.model} " \
              "snap=#{spec.snap} bg=#{spec.background})"
  redraw = MJ::Pixelize.redraw(client, File.read(image).to_slice, spec)
  File.write(redraw_path, redraw)
  final = MJ::Pixelize.finish(redraw, spec)
  MJ::CanvasUtil.write_png_file(final, pixel_path)
  STDERR.puts "[pixelize] wrote #{redraw_path} and #{pixel_path}"
when "decorate"
  # mj decorate <dir> — <dir> holds image.png (the master) + decorate.yml, optional style.png.
  # Stage 2: redraw the master decorated in a style/theme. Writes decorated.png.
  dir = ARGV[1]?
  unless dir
    STDERR.puts "Usage: mj decorate <dir>"
    exit 1
  end
  MJ::Config.load!
  if MJ::Config.runware_api_key.empty?
    STDERR.puts "RUNWARE_API_KEY not set."
    exit 1
  end
  image = File.join(dir, "image.png")
  spec_path = File.join(dir, "decorate.yml")
  unless File.exists?(image) && File.exists?(spec_path)
    STDERR.puts "Need #{image} and #{spec_path}. See examples/decorate/ for the format."
    exit 1
  end
  spec = MJ::DecorateSpec.from_yaml(File.read(spec_path))
  style_path = File.join(dir, "style.png")
  style = File.exists?(style_path) ? File.read(style_path).to_slice : nil
  client = MJ::RunwareClient.new(MJ::Config.runware_api_key)
  STDERR.puts "[decorate] #{image}#{style ? " + style.png" : ""} -> decorated.png (model=#{spec.model})"
  bytes = MJ::Decorate.generate(client, File.read(image).to_slice, spec, style)
  out_path = File.join(dir, "decorated.png")
  File.write(out_path, bytes)
  STDERR.puts "[decorate] wrote #{out_path}"
when "cyclorama"
  # mj cyclorama <dir> [--steps N] — extend the world image one (or N) step(s) on the
  # spec's side, married to the current edge. First run seeds world.png from the spec's
  # seed image (the seed is never modified). Each new tile is also saved to tiles/NNN.png.
  dir = ARGV[1]?
  if dir.nil? || dir.starts_with?("--")
    STDERR.puts "Usage: mj cyclorama <dir> [--steps N]   (dir holds cyclorama.yml + a seed image)"
    exit 1
  end
  steps = 1
  ARGV.each_with_index { |a, i| steps = (ARGV[i + 1]?.try(&.to_i) || steps) if a == "--steps" }
  spec_path = File.join(dir, "cyclorama.yml")
  unless File.exists?(spec_path)
    STDERR.puts "Need #{spec_path}. See examples/cyclorama/ for the format."
    exit 1
  end
  MJ::Config.load!
  if MJ::Config.runware_api_key.empty?
    STDERR.puts "RUNWARE_API_KEY not set."
    exit 1
  end
  spec = MJ::CycloramaSpec.from_yaml(File.read(spec_path))
  world_path = File.join(dir, "world.png")
  unless File.exists?(world_path)
    seed_path = File.join(dir, spec.seed)
    unless File.exists?(seed_path)
      STDERR.puts "No world.png yet — put your starting image at #{seed_path} (or set `seed:` in cyclorama.yml)."
      exit 1
    end
    MJ::CanvasUtil.write_png_file(MJ::CanvasUtil.from_png_file(seed_path), world_path)
    STDERR.puts "[cyclorama] seeded world.png from #{spec.seed}"
  end
  client = MJ::RunwareClient.new(MJ::Config.runware_api_key)
  tiles_dir = File.join(dir, "tiles")
  Dir.mkdir_p(tiles_dir)
  world = MJ::CanvasUtil.from_png_file(world_path)
  steps.times do |i|
    STDERR.puts "[cyclorama] step #{i + 1}/#{steps} (#{spec.direction}) world=#{world.width}x#{world.height}"
    tile = MJ::Cyclorama.extend(client, world, spec)
    n = Dir.glob(File.join(tiles_dir, "*.png")).size
    MJ::CanvasUtil.write_png_file(tile, File.join(tiles_dir, sprintf("%03d.png", n)))
    world = MJ::Cyclorama.join(world, tile, spec)
  end
  # Keep one rollback of the previous world, then write the grown one.
  File.rename(world_path, File.join(dir, "world.prev.png"))
  MJ::CanvasUtil.write_png_file(world, world_path)
  STDERR.puts "[cyclorama] wrote #{world_path} (#{world.width}x#{world.height}); tiles in #{tiles_dir}/"
when "sfx"
  # mj sfx <input.wav|mp3> [out.sfx.json] [preview.wav]
  # Fit a procedural Web Audio SFX recipe from a reference sound (no API needed).
  input = ARGV[1]?
  unless input
    STDERR.puts "Usage: mj sfx <input.wav|mp3> [out.sfx.json] [preview.wav]"
    exit 1
  end
  preview = ARGV[3]?
  recipe = MJ::Sfx.fit(input, preview)
  out_path = ARGV[2]? || input.sub(/\.[^.]+$/, "") + ".sfx.json"
  File.write(out_path, recipe.to_pretty_json)
  STDERR.puts "[sfx] #{input} -> #{out_path}#{preview ? " (+ #{preview})" : ""}"
when "listen"
  # mj listen <take>... [--script TEXT] [--ref REF] [--free|--glitches] [--json] — check voice takes: glitches (measured, free),
  # the words against the script (Whisper and Gemini; the script defaults to the .txt beside each take), the accent,
  # and processing against a reference take. See docs/tools/listen.md.
  usage = "Usage: mj listen <take>... [--script TEXT] [--ref REF] [--free|--glitches] [--json]"
  takes = [] of String
  script = nil
  ref = nil
  free = false
  glitches_only = false
  as_json = false
  i = 1
  while i < ARGV.size
    case arg = ARGV[i]
    when "--script"
      i += 1
      script = ARGV[i]?
    when "--ref"
      i += 1
      ref = ARGV[i]?
    when "--free"     then free = true
    when "--glitches" then glitches_only = true
    when "--json" then as_json = true
    else
      if arg.starts_with?("--")
        STDERR.puts usage
        exit 1
      end
      takes << arg
    end
    i += 1
  end
  if takes.empty?
    STDERR.puts usage
    exit 1
  end
  missing = (takes + [ref].compact).reject { |f| File.file?(f) }
  unless missing.empty?
    STDERR.puts "mj listen: no such file: #{missing.join(", ")}"
    exit 1
  end
  results = MJ::Listen.check(takes, script, ref, free, glitches_only)
  if as_json
    puts results.to_pretty_json
  else
    MJ::Listen.print(results)
  end
when "dungeon"
  # mj dungeon add <manifest.json>... [--free|--no-listen] | list [--answered|--all] [--json] | heard <id> yes|no [note...] |
  # remove <id>... — mj's own DataDungeon store: what waits for Thomas to see or hear, with what mj measured of
  # each, and their answers. `mj serve` shows it at /dungeon. See docs/tools/dungeon.md.
  usage = "Usage: mj dungeon add <manifest.json>... [--free|--no-listen] | list [--answered|--all] [--json] | " \
          "heard <id> yes|no [note...] | remove <id>..."
  args = ARGV[2..]? || [] of String
  ids = ->(list : Array(String)) do
    list.map { |s| s.to_i64? || (STDERR.puts "mj dungeon: #{s.inspect} isn't an asset id"; exit 1) }
  end
  begin
    case ARGV[1]?
    when "add"
      free = !args.delete("--free").nil?
      listen = args.delete("--no-listen").nil?
      if args.empty? || args.any?(&.starts_with?("--"))
        STDERR.puts usage
        exit 1
      end
      entries = args.flat_map { |m| Array(MJ::Dungeon::Entry).from_json(File.read(m)) }
      MJ::Dungeon.open do |db|
        got = MJ::Dungeon.add(db, entries, free, listen)
        MJ::Dungeon.print(got.compact_map { |id| MJ::Dungeon.get(db, id) })
        puts "#{got.size} filed in #{MJ::Dungeon.dir}"
      end
    when "list", nil
      as_json = !args.delete("--json").nil?
      which = args.delete("--all") ? :all : args.delete("--answered") ? :answered : :waiting
      unless args.empty?
        STDERR.puts usage
        exit 1
      end
      MJ::Dungeon.open do |db|
        items = case which
                when :all      then MJ::Dungeon.everything(db)
                when :answered then MJ::Dungeon.answered(db)
                else                MJ::Dungeon.waiting(db)
                end
        if as_json
          puts items.to_pretty_json
        elsif items.empty?
          puts which == :waiting ? "Nothing waits for Thomas." : "Nothing here."
        else
          MJ::Dungeon.print(items)
        end
      end
    when "heard"
      id = ids.call(args[0, 1]).first?
      answer = args[1]?
      unless id && (answer == "yes" || answer == "no")
        STDERR.puts usage
        exit 1
      end
      MJ::Dungeon.open { |db| MJ::Dungeon.heard(db, id, answer == "yes", args[2..].join(" ").presence) }
    when "remove"
      if args.empty?
        STDERR.puts usage
        exit 1
      end
      list = ids.call(args)
      MJ::Dungeon.open { |db| list.each { |id| MJ::Dungeon.remove(db, id) } }
      puts "removed #{list.size}"
    else
      STDERR.puts usage
      exit 1
    end
  rescue ex : ArgumentError | JSON::ParseException | File::NotFoundError
    STDERR.puts "mj dungeon: #{ex.message}"
    exit 1
  end
when "bus"
  # mj bus — join the Arcana bus and serve the tools (pixelize/prop/base/decorate/sfx).
  MJ::BusService.run
when "webp"
  # mj webp [<prop-name>] [--quality N] — transcode library deliverables to .webp (kept next to the
  # PNG). Diorama serves the .webp when present. No name = every prop + every backdrop.
  MJ::Config.load!
  unless MJ::Webp.available?
    STDERR.puts "mj webp needs ImageMagick (magick/convert) on PATH."
    exit 1
  end
  quality = 82
  ARGV.each_with_index { |a, i| quality = (ARGV[i + 1]?.try(&.to_i) || quality) if a == "--quality" }
  only = ARGV[1]?.try { |x| x.starts_with?("--") ? nil : x }

  jobs = [] of {String, String, String} # {label, src.png, dst.webp}
  if only
    p = File.join(MJ::Config.props_dir, only, "prop.png")
    jobs << {"prop #{only}", p, File.join(MJ::Config.props_dir, only, "prop.webp")} if File.file?(p)
    STDERR.puts "No prop.png for '#{only}'." if jobs.empty?
  else
    if Dir.exists?(MJ::Config.props_dir)
      Dir.each_child(MJ::Config.props_dir) do |n|
        p = File.join(MJ::Config.props_dir, n, "prop.png")
        jobs << {"prop #{n}", p, File.join(MJ::Config.props_dir, n, "prop.webp")} if File.file?(p)
      end
    end
    if Dir.exists?(MJ::Config.backdrops_dir)
      Dir.each_child(MJ::Config.backdrops_dir) do |f|
        next unless f.downcase.ends_with?(".png")
        src = File.join(MJ::Config.backdrops_dir, f)
        jobs << {"backdrop #{f}", src, src.sub(/\.png\z/i, ".webp")}
      end
    end
  end

  before = 0_i64
  after = 0_i64
  ok = 0
  jobs.sort_by! { |j| j[0] }.each do |label, src, dst|
    if MJ::Webp.encode(src, dst, quality)
      psz = File.size(src); wsz = File.size(dst)
      before += psz; after += wsz; ok += 1
      STDERR.puts "[webp] #{label}: #{psz // 1024}K -> #{wsz // 1024}K (#{(100 - wsz * 100 // psz)}% smaller)"
    else
      STDERR.puts "[webp] #{label}: FAILED"
    end
  end
  if ok > 0
    STDERR.puts "[webp] #{ok} file(s) q=#{quality}: #{before // 1024}K -> #{after // 1024}K " \
                "(saved #{(before - after) // 1024}K, #{(100 - after * 100 // before)}%)"
  else
    STDERR.puts "[webp] nothing converted."
  end
when "backdrop"
  # mj backdrop <image.png> [name] — import a full-frame image (e.g. a base/strip output) into the
  # backdrop library so it appears in the diorama palette as a cut:false entry.
  MJ::Config.load!
  src = ARGV[1]?
  unless src && File.file?(src)
    STDERR.puts "Usage: mj backdrop <image.png> [name]   (imports into #{MJ::Config.backdrops_dir})"
    exit 1
  end
  name = (ARGV[2]? || File.basename(src, File.extname(src))).gsub(/[^A-Za-z0-9._-]/, "-")
  Dir.mkdir_p(MJ::Config.backdrops_dir)
  dst = File.join(MJ::Config.backdrops_dir, name + ".png")
  if File.extname(src).downcase == ".png"
    File.copy(src, dst)
  elsif MJ::Webp.available?   # convert non-PNG to PNG (the library reads dims from the PNG header)
    MJ::Webp.encode(src, dst) # magick handles any->png by the .png extension
  else
    File.copy(src, dst)
  end
  STDERR.puts "[backdrop] imported -> #{dst}"
when "matte"
  # mj matte <image> [out.png] [--local N] [--global N] [--feather N] — Tier 1 procedural background
  # removal: flood-fill the connected border background, soft edge, despill, alpha-bleed. Best on
  # simple/near-uniform backgrounds. Writes a transparent PNG.
  input = ARGV[1]?
  unless input && File.file?(input)
    STDERR.puts "Usage: mj matte <image> [out.png] [--local N] [--global N] [--feather N]"
    exit 1
  end
  local_tol = 20.0
  global_tol = 70.0
  feather = 2
  runware = ARGV.includes?("--runware") # Tier 3: GPU-backed cloud removal via Runware
  isnet = ARGV.includes?("--isnet")     # Tier 2: local neural matting (IS-Net via ONNX Runtime)
  rw_model : String? = nil
  alpha_matting = ARGV.includes?("--alpha-matting")
  model_path = File.expand_path("~/.u2net/isnet-general-use.onnx", home: true)
  ARGV.each_with_index do |a, i|
    case a
    when "--local"    then local_tol = ARGV[i + 1]?.try(&.to_f) || local_tol
    when "--global"   then global_tol = ARGV[i + 1]?.try(&.to_f) || global_tol
    when "--feather"  then feather = ARGV[i + 1]?.try(&.to_i) || feather
    when "--rw-model" then rw_model = ARGV[i + 1]?
    when "--model"    then model_path = ARGV[i + 1]? || model_path
    end
  end
  out_path = ARGV[2]?.try { |x| x.starts_with?("--") ? nil : x } ||
             (input.sub(/\.[^.\/]+\z/, "") + "-matte.png")

  # Load any format: PNG directly, else transcode to a temp PNG via ImageMagick.
  canvas =
    if File.extname(input).downcase == ".png"
      MJ::CanvasUtil.from_png_file(input)
    elsif MJ::Webp.available?
      tmp = File.tempfile("mj-matte", ".png")
      MJ::Webp.encode(input, tmp.path) # magick: any -> png by extension
      c = MJ::CanvasUtil.from_png_file(tmp.path)
      tmp.delete
      c
    else
      STDERR.puts "Non-PNG input needs ImageMagick (magick/convert) on PATH."
      exit 1
    end

  if runware
    # Tier 3: send the image to Runware's GPU-backed background removal.
    MJ::Config.load!
    if MJ::Config.runware_api_key.empty?
      STDERR.puts "--runware needs RUNWARE_API_KEY."
      exit 1
    end
    client = MJ::RunwareClient.new(MJ::Config.runware_api_key)
    result = client.remove_background(MJ::CanvasUtil.to_png_bytes(canvas), rw_model, alpha_matting)
    File.write(out_path, result.image_data)
    STDERR.puts "[matte] runware background removal -> #{out_path}"
  elsif isnet
    # Tier 2: local neural matting via IS-Net (ONNX Runtime).
    unless File.exists?(model_path)
      STDERR.puts "Model not found: #{model_path}. Pass --model <path> to an IS-Net .onnx."
      exit 1
    end
    STDERR.puts "[matte] isnet (#{model_path}) #{canvas.width}x#{canvas.height}"
    prop = MJ::Matte.isnet(canvas, model_path)
    MJ::CanvasUtil.write_png_file(prop, out_path)
    STDERR.puts "[matte] isnet -> #{out_path}"
  else
    res = MJ::Matte.remove_bg(canvas, local_tol, global_tol, feather)
    MJ::CanvasUtil.write_png_file(res.matte, out_path)
    STDERR.puts "[matte] seed bg=#{res.bg} removed #{(res.removed * 100).round(1)}% " \
                "(local=#{local_tol} global=#{global_tol} feather=#{feather}) -> #{out_path}"
  end
when "upscale"
  # mj upscale <image> [2|4] [out.png] [--model AIR] — enlarge with Runware's Real-ESRGAN, nothing
  # redrawn, exactly 2x (the default) or 4x, edge to edge. Writes <image>-x<N>.png unless told where;
  # never overwrites. docs/tools/upscale.md.
  usage = "Usage: mj upscale <image> [2|4] [out.png] [--model AIR]"
  input = ARGV[1]?
  unless input && File.file?(input)
    STDERR.puts usage
    exit 1
  end
  factor = 2
  model = MJ::Upscale::DEFAULT_MODEL
  out_arg : String? = nil
  i = 2
  while i < ARGV.size
    a = ARGV[i]
    if a == "--model" && (m = ARGV[i + 1]?)
      model = m
      i += 1
    elsif a.starts_with?("-")
      STDERR.puts usage
      exit 1
    elsif n = a.to_i?
      factor = n
    else
      out_arg = a
    end
    i += 1
  end
  out_path = out_arg || "#{input.sub(/\.[^.\/]+\z/, "")}-x#{factor}.png"
  unless out_path.downcase.ends_with?(".png")
    STDERR.puts "#{out_path}: mj upscale writes a PNG, so name it .png."
    exit 1
  end
  if File.exists?(out_path)
    STDERR.puts "#{out_path} exists; give another out.png (mj upscale never overwrites)."
    exit 1
  end

  canvas =
    if File.extname(input).downcase == ".png"
      MJ::CanvasUtil.from_png_file(input)
    elsif MJ::Webp.available? # any other format: to a temp PNG by ImageMagick
      tmp = File.tempfile("mj-upscale", ".png")
      MJ::Webp.encode(input, tmp.path)
      c = MJ::CanvasUtil.from_png_file(tmp.path)
      tmp.delete
      c
    else
      STDERR.puts "A non-PNG picture needs ImageMagick (magick/convert) on PATH."
      exit 1
    end
  if why = MJ::Upscale.problem(canvas.width, canvas.height, factor)
    STDERR.puts "[upscale] #{why}"
    exit 1
  end

  MJ::Config.load!
  if MJ::Config.runware_api_key.empty?
    STDERR.puts "mj upscale needs RUNWARE_API_KEY."
    exit 1
  end
  result = MJ::Upscale.enlarge(MJ::RunwareClient.new(MJ::Config.runware_api_key), canvas, factor, model)
  if image = result.image
    MJ::CanvasUtil.write_png_file(image, out_path)
    STDERR.puts "[upscale] #{canvas.width}x#{canvas.height} -> #{image.width}x#{image.height} -> #{out_path}"
  else
    raw = out_path.sub(/\.png\z/i, "") + "-raw.png"
    raw = out_path.sub(/\.png\z/i, "") + "-raw-#{Time.utc.to_unix}.png" if File.exists?(raw)
    File.write(raw, result.raw)
    STDERR.puts "[upscale] came back #{result.got[0]}x#{result.got[1]}, not the #{result.expected[0]}x" \
                "#{result.expected[1]} expected, so the padding can't be cut off. Kept as it came: #{raw}"
    exit 1
  end
when "spend"
  # mj spend [--today|--days N|--all] [--json] — report the API cost ledger.
  # Read-only: no Config.load! (nothing here needs a key or a project).
  since = Time.local.at_beginning_of_day - 29.days
  as_json = false
  i = 1
  while i < ARGV.size
    case ARGV[i]
    when "--today" then since = Time.local.at_beginning_of_day
    when "--all"   then since = nil
    when "--days"
      i += 1
      n = ARGV[i]?.try(&.to_i?) || 30
      since = Time.local.at_beginning_of_day - (n - 1).days
    when "--json" then as_json = true
    else
      STDERR.puts "Usage: mj spend [--today|--days N|--all] [--json]"
      exit 1
    end
    i += 1
  end

  if as_json
    MJ::Spend.report_json(STDOUT, since)
  else
    MJ::Spend.report(STDOUT, since)
  end
when "version", "--version", "-v"
  puts "mj #{MJ::VERSION}"
else
  STDERR.puts "Usage: mj [init|serve|strip|base|prop|pixelize|decorate|cyclorama|sfx|listen|dungeon|matte|upscale|webp|backdrop|spend|bus|version]"
  exit 1
end
