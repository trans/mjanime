require "kemal"
require "json"
require "yaml"
require "uuid"
require "base64"
require "http/client"
require "db"
require "sqlite3"

require "./config"
require "./models/motion_script"
require "./models/frame"
require "./models/render_job"
require "./models/pose"
require "./models/strip_script"
require "./models/base_spec"
require "./models/prop_spec"
require "./models/pixel_spec"
require "./models/decorate_spec"
require "./models/cyclorama_spec"
require "./api/spend"
require "./api/generator"
require "./api/dimensions"
require "./api/controlnet"
require "./api/runware_client"
require "./api/openai_client"
require "./engine/pose_renderer"
require "./engine/canvas_util"
require "./store/database"
require "./store/frame_store"
require "./store/cut_store"
require "./engine/frame_chain"
require "./engine/renderer"
require "./engine/strip_builder"
require "./engine/base"
require "./engine/prop"
require "./engine/prop_library"
require "./engine/backdrop_library"
require "./engine/scene_library"
require "./engine/webp"
require "./engine/listen"
require "./engine/dungeon"
require "./onnx"
require "./engine/matte"
require "./engine/upscale"
require "./engine/pixelize"
require "./engine/decorate"
require "./engine/cyclorama"
require "./engine/sfx"
require "./engine/sam"
require "./web/routes"
require "./diorama"
require "./flipbook"
require "./bus_service"

module MJ
  VERSION = "0.13.4"

  module App
    @@renderer : Renderer? = nil

    def self.renderer : Renderer
      @@renderer ||= begin
        generator = RunwareClient.new(Config.runware_api_key)
        store = FrameStore.new
        Renderer.new(generator, store)
      end
    end
  end
end
