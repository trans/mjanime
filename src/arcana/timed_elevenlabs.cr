require "arcana-ai"
require "base64"
require "http/client"
require "json"

module MJ
  module Arcana
    # arcana-ai's ElevenLabs provider, asking for the clip with its timing: the same request
    # to `/v1/text-to-speech/{voice}/with-timestamps`, which answers in JSON, the audio in
    # base64 beside each character's start and end. Same price (ElevenLabs reports the
    # characters billed in the same header), same settings; the timing is kept in `alignment`
    # for MouthCues.
    class TimedElevenLabs < ::Arcana::AI::TTS::ElevenLabs
      record Alignment, characters : Array(String), starts : Array(Float64), ends : Array(Float64)

      getter alignment : Alignment? = nil

      def synthesize(request : ::Arcana::AI::TTS::Request) : ::Arcana::AI::TTS::Result
        model = request.model.empty? ? @model : request.model
        voice_id = request.voice.empty? ? @voice_id : request.voice
        payload = build_payload(request, model)
        output_format = format_param(request.response_format)
        uri = URI.parse("#{@endpoint}/#{voice_id}/with-timestamps?output_format=#{output_format}")
        client = HTTP::Client.new(uri)
        client.connect_timeout = 30.seconds
        client.read_timeout = @read_timeout
        response = client.post(uri.request_target, headers: HTTP::Headers{
          "xi-api-key"   => @api_key,
          "Content-Type" => "application/json",
        }, body: payload)
        unless response.success?
          raise ::Arcana::AI::APIError.new(response.status_code, response.body, "elevenlabs:tts:timestamps")
        end

        body = JSON.parse(response.body)
        audio = Base64.decode(body["audio_base64"].as_s)
        @alignment = body["alignment"]?.try { |al| alignment_from(al) }
        ::Arcana::AI::TTS::Result.new("", model, "elevenlabs",
          raw_request: payload,
          status_code: response.status_code,
          content_type: output_format.starts_with?("pcm") ? "audio/pcm" : "audio/mpeg",
          content_length: audio.size.to_i64,
          audio: audio,
          usage: ::Arcana::AI::Usage.from_elevenlabs(response.headers["character-cost"]?))
      end

      private def alignment_from(al : JSON::Any) : Alignment?
        chars = al["characters"]?.try(&.as_a?).try(&.map(&.as_s)) || return nil
        starts = al["character_start_times_seconds"]?.try(&.as_a?).try(&.map { |v| v.as_f? || v.as_i.to_f }) || return nil
        ends = al["character_end_times_seconds"]?.try(&.as_a?).try(&.map { |v| v.as_f? || v.as_i.to_f }) || return nil
        Alignment.new(chars, starts, ends)
      end
    end
  end
end
