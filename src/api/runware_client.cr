require "http/client"
require "uri"
require "./retry"
require "./image_sniff"
require "base64"
require "uuid"

module MJ
  class RunwareClient
    include Generator

    def initialize(@api_key : String)
    end

    def name : String
      "runware"
    end

    # Upload an image file and get back a UUID
    def upload_image(file_path : String) : String
      task_uuid = UUID.random.to_s

      image_bytes = File.read(file_path).to_slice
      base64 = Base64.strict_encode(image_bytes)
      data_uri = "data:image/png;base64,#{base64}"

      body = [{
        taskType: "imageUpload",
        taskUUID: task_uuid,
        image:    data_uri,
      }].to_json

      response = http_post(body)

      unless response.status_code == 200
        raise "Runware upload error (#{response.status_code}): #{response.body}"
      end

      result = JSON.parse(response.body)
      data = result["data"].as_a
      task_result = data.find { |r| r["taskUUID"].as_s == task_uuid }
      raise "No upload result for task #{task_uuid}" unless task_result

      task_result["imageUUID"].as_s
    end

    # Upload raw PNG bytes and get back a UUID
    def upload_image_bytes(image_data : Bytes) : String
      task_uuid = UUID.random.to_s

      # Label it for what it actually is. This used to say image/png for everything, which
      # worked only because Runware sniffs the body and ignores the label — callers hand us
      # webp (DataDungeon's store) and jpeg as often as png.
      base64 = Base64.strict_encode(image_data)
      data_uri = "data:#{ImageSniff.mime(image_data)};base64,#{base64}"

      body = [{
        taskType: "imageUpload",
        taskUUID: task_uuid,
        image:    data_uri,
      }].to_json

      response = http_post(body)

      unless response.status_code == 200
        raise "Runware upload error (#{response.status_code}): #{response.body}"
      end

      result = JSON.parse(response.body)
      data = result["data"].as_a
      task_result = data.find { |r| r["taskUUID"].as_s == task_uuid }
      raise "No upload result for task #{task_uuid}" unless task_result

      task_result["imageUUID"].as_s
    end

    # Extract OpenPose skeleton from an image via ControlNet preprocessing
    def preprocess_pose(image_uuid : String, width : Int32, height : Int32) : {String, String}
      task_uuid = UUID.random.to_s

      body = [{
        taskType:         "imageControlNetPreProcess",
        taskUUID:         task_uuid,
        inputImage:       image_uuid,
        preProcessorType: "openpose",
        width:            width,
        height:           height,
        outputType:       "URL",
        outputFormat:     "PNG",
      }].to_json

      STDERR.puts "[runware] Preprocessing pose: image=#{image_uuid} #{width}x#{height}"

      response = http_post(body)

      unless response.status_code == 200
        raise "Runware preprocess error (#{response.status_code}): #{response.body}"
      end

      result = JSON.parse(response.body)
      data = result["data"].as_a
      task_result = data.find { |r| r["taskUUID"].as_s == task_uuid }
      raise "No preprocess result for task #{task_uuid}" unless task_result

      guide_uuid = task_result["guideImageUUID"].as_s
      guide_url = task_result["guideImageURL"].as_s

      STDERR.puts "[runware] Pose extracted: guideUUID=#{guide_uuid}"
      {guide_uuid, guide_url}
    end

    def generate(request : GenerationRequest) : GenerationResult
      task_uuid = UUID.random.to_s

      # If it's a file path, upload first to get a UUID
      image_uuid = if request.seed_is_uuid
                     request.seed_image
                   else
                     STDERR.puts "[runware] Uploading seed image: #{request.seed_image} (#{File.size(request.seed_image)} bytes)"
                     uuid = upload_image(request.seed_image)
                     STDERR.puts "[runware] Upload returned UUID: #{uuid}"
                     uuid
                   end

      width, height = MJ.snap_dimensions(request.width, request.height, request.model)

      STDERR.puts "[runware] Generate: model=#{request.model} seed=#{image_uuid} strength=#{request.strength} #{width}x#{height} steps=#{request.steps}"
      STDERR.puts "[runware] Prompt: #{request.prompt}"

      # Build the base task
      task = JSON.build do |json|
        json.array do
          json.object do
            json.field "taskType", "imageInference"
            json.field "taskUUID", task_uuid
            json.field "model", request.model
            json.field "positivePrompt", request.prompt
            json.field "negativePrompt", request.negative_prompt unless request.negative_prompt.empty?
            json.field "seedImage", image_uuid
            json.field "strength", request.strength
            json.field "CFGScale", request.cfg_scale
            json.field "width", width
            json.field "height", height
            json.field "steps", request.steps
            json.field "outputType", "URL"
            json.field "outputFormat", "PNG"
            json.field "includeCost", true

            # Add ControlNet if present
            if cn = request.controlnet
              STDERR.puts "[runware] ControlNet: #{cn.size} config(s)"
              json.field "controlNet" do
                json.array do
                  cn.each do |param|
                    json.object do
                      json.field "model", param.model
                      json.field "guideImage", param.guide_image
                      json.field "weight", param.weight
                      json.field "startStep", param.start_step
                      json.field "endStep", param.end_step
                      json.field "controlMode", param.control_mode
                    end
                  end
                end
              end
            end
          end
        end
      end

      post_inference(task, task_uuid, "imageInference", request.model, width, height)
    end

    # Inpaint a region of a seed image. seed_bytes is the composite canvas,
    # mask_bytes is the black/white mask (white = regenerate). Both are uploaded
    # before the inference call. Used to invent transition terrain in strip gaps.
    def inpaint(seed_bytes : Bytes, mask_bytes : Bytes, prompt : String,
                width : Int32, height : Int32, model : String,
                steps : Int32 = 30, strength : Float64 = 1.0,
                cfg_scale : Float64 = 3.5, mask_margin : Int32? = nil,
                negative_prompt : String = "") : GenerationResult
      task_uuid = UUID.random.to_s

      STDERR.puts "[runware] Inpaint: model=#{model} #{width}x#{height} steps=#{steps}"
      seed_uuid = upload_image_bytes(seed_bytes)
      mask_uuid = upload_image_bytes(mask_bytes)

      body = JSON.build do |json|
        json.array do
          json.object do
            json.field "taskType", "imageInference"
            json.field "taskUUID", task_uuid
            json.field "model", model
            json.field "positivePrompt", prompt
            json.field "negativePrompt", negative_prompt unless negative_prompt.empty?
            json.field "seedImage", seed_uuid
            json.field "maskImage", mask_uuid
            json.field "width", width
            json.field "height", height
            json.field "steps", steps
            json.field "CFGScale", cfg_scale
            json.field "outputType", "URL"
            json.field "outputFormat", "PNG"
            json.field "includeCost", true
            # FLUX Fill (runware:102@1) ignores strength; omit it there.
            json.field "strength", strength unless model.starts_with?("runware:102@")
            if mm = mask_margin
              json.field "maskMargin", mm
            end
          end
        end
      end

      post_inference(body, task_uuid, "inpaint", model, width, height)
    end

    # Reference-image editing (Nano Banana / Gemini Flash Image, google:4@x).
    # positivePrompt is a natural-language instruction; the model regenerates
    # the whole output guided by the reference images and instruction (no mask).
    # `extra` carries per-model parameters (steps, CFGScale, seed, …). Runware SILENTLY
    # ACCEPTS unknown fields — a misspelled parameter returns 200 and does nothing — so
    # anything passed here must be verified with a same-seed A/B before it is trusted.
    # See notes/verify_param.py.
    #
    # `format` is PNG by default because that is what every existing caller expects back.
    # WEBP is several times smaller for the same picture, which matters when the result has
    # to cross a process boundary as base64 rather than being written to a local file.
    def edit_references(reference_bytes : Array(Bytes), prompt : String,
                        width : Int32, height : Int32, model : String,
                        extra : Hash(String, JSON::Any)? = nil,
                        format : String = "PNG") : GenerationResult
      task_uuid = UUID.random.to_s
      STDERR.puts "[runware] Edit(refs=#{reference_bytes.size}): model=#{model} #{width}x#{height} #{format}"
      ref_uuids = reference_bytes.map { |b| upload_image_bytes(b) }
      body = image_task(task_uuid, ref_uuids, prompt, width, height, model, extra, format)
      post_inference(body, task_uuid, "edit", model, width, height)
    end

    # Text-to-image: the same imageInference task with no references at all. Before this
    # existed, mj:camera's Runware transport gave an unreferenced shot a flat grey canvas to
    # edit, and the grey survived into the picture (a flat grey sky on `klein`, 2026-10-14).
    def text_to_image(prompt : String, width : Int32, height : Int32, model : String,
                      extra : Hash(String, JSON::Any)? = nil,
                      format : String = "PNG") : GenerationResult
      task_uuid = UUID.random.to_s
      STDERR.puts "[runware] Generate: model=#{model} #{width}x#{height} #{format}"
      body = image_task(task_uuid, [] of String, prompt, width, height, model, extra, format)
      post_inference(body, task_uuid, "generate", model, width, height)
    end

    # The imageInference body that editing and text-to-image share; `inputs` only when
    # there are references to give.
    private def image_task(task_uuid : String, ref_uuids : Array(String), prompt : String,
                           width : Int32, height : Int32, model : String,
                           extra : Hash(String, JSON::Any)?, format : String) : String
      JSON.build do |json|
        json.array do
          json.object do
            json.field "taskType", "imageInference"
            json.field "taskUUID", task_uuid
            json.field "model", model
            json.field "positivePrompt", prompt
            json.field "width", width
            json.field "height", height
            json.field "outputType", "URL"
            json.field "outputFormat", format
            json.field "includeCost", true
            extra.try &.each { |k, v| json.field k, v }
            unless ref_uuids.empty?
              json.field "inputs" do
                json.object do
                  json.field "referenceImages" do
                    json.array { ref_uuids.each { |u| json.string u } }
                  end
                end
              end
            end
          end
        end
      end
    end

    # Enlarge a picture with Runware's upscale task: a model that adds detail as it enlarges, rather
    # than redrawing. Real-ESRGAN (`runware:504@1`) takes a factor of 2 or 4. `width`/`height` are
    # only for the spend ledger (the size that comes back). Runware trims what it's given to a
    # multiple of 32 and caps what it returns at 4096 a side: MJ::Upscale works round both.
    def upscale(image_bytes : Bytes, factor : Int32, model : String = "runware:504@1",
                width : Int32? = nil, height : Int32? = nil) : GenerationResult
      task_uuid = UUID.random.to_s
      STDERR.puts "[runware] Upscale x#{factor}: model=#{model}"
      input_uuid = upload_image_bytes(image_bytes)
      body = JSON.build do |json|
        json.array do
          json.object do
            json.field "taskType", "upscale"
            json.field "taskUUID", task_uuid
            json.field "model", model
            json.field "upscaleFactor", factor
            json.field "inputs" do
              json.object { json.field "image", input_uuid }
            end
            json.field "outputType", "URL"
            json.field "outputFormat", "PNG"
            json.field "includeCost", true
          end
        end
      end
      post_inference(body, task_uuid, "upscale", model, width, height)
    end

    # Background removal via Runware's imageBackgroundRemoval task (Tier 3 matting — GPU-backed,
    # heavier models than the local CPU tier). Uploads the image, runs the remover, downloads the
    # transparent PNG. `model` is an optional AIR id for a specific remover (nil = Runware default);
    # `alpha_matting` turns on edge refinement for crisper fine detail.
    def remove_background(image_bytes : Bytes, model : String? = nil,
                          alpha_matting : Bool = false) : GenerationResult
      task_uuid = UUID.random.to_s
      STDERR.puts "[runware] Background removal#{model ? " model=#{model}" : " (default model)"}#{alpha_matting ? " +alpha-matting" : ""}"
      input_uuid = upload_image_bytes(image_bytes)

      body = JSON.build do |json|
        json.array do
          json.object do
            json.field "taskType", "imageBackgroundRemoval"
            json.field "taskUUID", task_uuid
            json.field "inputImage", input_uuid
            json.field "model", model if model
            json.field "outputType", "URL"
            json.field "outputFormat", "PNG" # PNG to preserve the alpha channel
            json.field "includeCost", true
            if alpha_matting
              json.field "settings" do
                json.object do
                  json.field "alphaMatting", true
                  json.field "alphaMattingForegroundThreshold", 240
                  json.field "alphaMattingBackgroundThreshold", 10
                  json.field "alphaMattingErodeSize", 10
                end
              end
            end
          end
        end
      end

      post_inference(body, task_uuid, "backgroundRemoval", model || "default")
    end

    # POST an imageInference task body, resolve its result, and download the image.
    private def post_inference(body : String, task_uuid : String, task : String,
                               model : String, width : Int32? = nil,
                               height : Int32? = nil) : GenerationResult
      response = http_post(body)

      unless response.status_code == 200
        raise "Runware API error (#{response.status_code}): #{response.body}"
      end

      result = JSON.parse(response.body)
      data = result["data"].as_a
      task_result = data.find { |r| r["taskUUID"].as_s == task_uuid }
      raise "No result for task #{task_uuid}" unless task_result

      result_uuid = task_result["imageUUID"]?.try(&.as_s)

      # Runware bills per task and reports it back when asked (includeCost). Log it
      # per-call and tally it for the run + the persistent ledger — nil means the API
      # returned no price, which is recorded as unpriced, never as free.
      cost = task_result["cost"]?.try(&.as_f?)
      Spend.record(task, model, cost, width, height)
      STDERR.puts "[runware] Result: imageUUID=#{result_uuid}" \
                  "#{cost ? " cost=#{Spend.money(cost)} (run #{Spend.money(Spend.session_cost)})" : " cost=unreported"}"

      image_url = task_result["imageURL"].as_s
      image_response = http_get(image_url)

      unless image_response.status_code == 200
        raise "Failed to download image from #{image_url}: #{image_response.status_code}"
      end

      GenerationResult.new(
        image_data: image_response.body.to_slice,
        response_id: task_uuid,
        image_uuid: result_uuid,
        cost: cost
      )
    end

    # ---- transport ------------------------------------------------------------
    #
    # Runware does not enforce hard rate limits. It runs a shared queue, so heavy traffic
    # shows up as LATENCY rather than rejection, with 429 only once queue capacity is
    # exceeded. Their guidance is 2-4 concurrent requests and app-side concurrency limits.
    #
    # Measured here, on klein at 512x512, which is messier than that description:
    #
    #   n=1   wall   4.9s                       0 failures
    #   n=2   wall 126.6s  (122-127s)           1 failure (504)
    #   n=4   wall  17.9s  (4.6-17.9s)          0 failures
    #   n=4   wall 136.8s  (5.1-137s)           1 failure (504)
    #
    # Note n=2 was worse than n=4. The stalls and failures are NOT a function of our
    # concurrency — they are congestion episodes that come and go, so there is no safe
    # concurrency number to pick. Plan for a p50 of a few seconds with a tail two orders of
    # magnitude worse, and note the failures arrived as **504**, not 429.
    #
    # Two things follow, and the client had neither:
    #
    # 1. TIMEOUTS. Crystal's HTTP::Client has none by default, so a stalled connection
    #    waits forever. A caller with a latency budget needs the request to give up.
    # 2. RETRIES on transient status. A 504 is exactly what should be retried; raising on
    #    it turns a blip into a failed panel.
    #
    # CAVEAT worth knowing before trusting retries: Runware bills per task, so a 504 that
    # arrives AFTER the work was done means a retry pays twice. Without a retry you pay
    # once and get nothing. Retries are therefore few and the ceiling is low; raise
    # MJ_RUNWARE_RETRIES only if you accept that trade.

    def self.retries : Int32
      ENV["MJ_RUNWARE_RETRIES"]?.try(&.to_i?) || 2
    end

    # Generous, because normal latency here is seconds and the tail is long — this is a
    # backstop against an indefinite hang, not a latency budget. Callers that need a tight
    # budget should impose it themselves.
    def self.read_timeout : Float64
      ENV["MJ_RUNWARE_READ_TIMEOUT"]?.try(&.to_f?) || 180.0
    end

    private def http_post(body : String) : HTTP::Client::Response
      with_retries("POST /v1") do
        client = HTTP::Client.new(URI.parse("https://api.runware.ai/v1"))
        client.connect_timeout = 15.seconds
        client.read_timeout = self.class.read_timeout.seconds
        client.write_timeout = 60.seconds
        begin
          client.post("/v1", headers: auth_headers, body: body)
        ensure
          client.close
        end
      end
    end

    private def http_get(url : String) : HTTP::Client::Response
      with_retries("GET #{url}") do
        uri = URI.parse(url)
        client = HTTP::Client.new(uri)
        client.connect_timeout = 15.seconds
        client.read_timeout = self.class.read_timeout.seconds
        begin
          client.get(uri.request_target)
        ensure
          client.close
        end
      end
    end

    # Retries transient status codes and transport errors with exponential backoff plus
    # jitter. A 400 is never retried: a content refusal or a bad parameter will fail again
    # just as fast and costs the caller latency for nothing.
    private def with_retries(what : String, & : -> HTTP::Client::Response) : HTTP::Client::Response
      attempt = 0
      max = self.class.retries
      loop do
        begin
          response = yield
          # Retry.retryable? answers both questions: is the status transient, AND does the
          # body say it is permanent anyway — an exhausted quota is a 429 that never clears.
          # The status alone is not the signal.
          return response unless Retry.retryable?(response.status_code, response.body)
          return response if attempt >= max
          # nil means the provider named a wait longer than we will serve — fail now with
          # its reason rather than burn attempts at an interval it called useless.
          delay = Retry.delay?(attempt + 1, response)
          unless delay
            asked = Retry.requested_delay(response)
            STDERR.puts "[runware] #{what} got #{response.status_code}, provider asked for #{asked.try(&.round) || "?"}s — not retrying"
            return response
          end
          unless Retry.in_time?(delay)
            STDERR.puts "[runware] #{what} got #{response.status_code}, not retrying: the caller stops waiting first"
            return response
          end
          STDERR.puts "[runware] #{what} got #{response.status_code}, retrying in #{delay.total_seconds.round(1)}s (#{attempt + 1}/#{max})"
          attempt += 1
          sleep delay
        rescue ex : IO::TimeoutError | IO::Error | Socket::Error
          raise ex if attempt >= max
          delay = Retry.backoff(attempt + 1)
          raise ex unless Retry.in_time?(delay)
          STDERR.puts "[runware] #{what} #{ex.class}: #{ex.message}, retrying in #{delay.total_seconds.round(1)}s (#{attempt + 1}/#{max})"
          attempt += 1
          sleep delay
        end
      end
    end

    private def auth_headers : HTTP::Headers
      HTTP::Headers{
        "Authorization" => "Bearer #{@api_key}",
        "Content-Type"  => "application/json",
      }
    end
  end
end
