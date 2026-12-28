# The voice service on its own, as bin/mj-arcana loads it (see voice_lanes_spec.cr).
require "spec"
require "http/server"
require "../../src/arcana/voice_service"

private FIXTURES = "#{__DIR__}/fixtures"

# A line's alignment as ElevenLabs gives it: one entry per character
private def alignment(text : String, times : Array({Float64, Float64}))
  {text.chars.map(&.to_s), times.map(&.[0]), times.map(&.[1])}
end

# Even times, `step` seconds a character, from `from`
private def even(text : String, from = 0.0, step = 0.05)
  alignment(text, (0...text.size).map { |i| {from + i * step, from + (i + 1) * step} })
end

describe MJ::Arcana::MouthCues do
  # The method Thomas chose was the Python script on this take (henry-v3.letters.json):
  # the port gives its cues, less the one that lasts no time.
  it "gives the script's cues on the Henry take" do
    pending!("espeak-ng is not installed") unless Process.find_executable("espeak-ng")
    al = JSON.parse(File.read("#{FIXTURES}/henry-v3.alignment.json"))
    cues = MJ::Arcana::MouthCues.from_alignment(
      al["characters"].as_a.map(&.as_s), al["start"].as_a.map(&.as_f), al["end"].as_a.map(&.as_f))
    want = JSON.parse(File.read("#{FIXTURES}/henry-v3.cues.json"))["mouthCues"].as_a
      .reject { |c| c["end"].as_f <= c["start"].as_f }
    cues.size.should eq(want.size)
    cues.zip(want).each do |got, w|
      got.value.should eq(w["value"].as_s)
      got.start.should be_close(w["start"].as_f, 0.0011)
      got.end.should be_close(w["end"].as_f, 0.0011)
    end
  end

  it "starts and ends at rest, and leaves no gaps" do
    pending!("espeak-ng is not installed") unless Process.find_executable("espeak-ng")
    chars, starts, ends = even("Hello there.", from: 0.1)
    cues = MJ::Arcana::MouthCues.from_alignment(chars, starts, ends, clip_end: 1.5)
    cues.first.value.should eq("X")
    cues.last.value.should eq("X")
    cues.last.end.should eq(1.5)
    cues.each_cons(2) { |(a, b)| a.end.should eq(b.start) }
    cues.each_cons(2) { |(a, b)| a.value.should_not eq(b.value) }
  end

  it "rests through an audio tag instead of mouthing its word" do
    pending!("espeak-ng is not installed") unless Process.find_executable("espeak-ng")
    # "Bob" is b'0b to espeak-ng (A E A); mouthed, the tag's "laughs" (l'aafs) would bring
    # H and G between them. As a gap of 0.15 s or more it's rest.
    chars, starts, ends = even("Bob [laughs] Bob", step: 0.05)
    values = MJ::Arcana::MouthCues.from_alignment(chars, starts, ends).map(&.value)
    values.should_not contain("H")
    values.should_not contain("G")
    values.should eq(["A", "E", "A", "X", "A", "E", "A", "X"])
  end

  it "counts digits and the typographic apostrophe as letters" do
    pending!("espeak-ng is not installed") unless Process.find_executable("espeak-ng")
    chars, starts, ends = even("I’m 3")
    cues = MJ::Arcana::MouthCues.from_alignment(chars, starts, ends)
    # one rest, at the end, after both words; the digit is said ("three"), not skipped
    cues.count(&.value.==("X")).should eq(1)
    cues.last.value.should eq("X")
    cues.last.start.should be_close(0.25, 0.0011)
  end

  it "gives nothing for no characters, and refuses arrays that don't match" do
    MJ::Arcana::MouthCues.from_alignment([] of String, [] of Float64, [] of Float64).should be_empty
    expect_raises(MJ::Arcana::MouthCues::Error) do
      MJ::Arcana::MouthCues.from_alignment(["a"], [0.0], [] of Float64)
    end
  end

  it "says so when espeak-ng can't be run" do
    expect_raises(MJ::Arcana::MouthCues::Error, /could not be run/) do
      MJ::Arcana::MouthCues.from_alignment(["a"], [0.0], [0.1], espeak: "/nonexistent/espeak-ng")
    end
  end
end

describe MJ::Arcana::TimedElevenLabs do
  it "asks for the timing, and keeps the audio, the billed characters and the alignment" do
    seen = [] of String
    server = HTTP::Server.new do |ctx|
      seen << ctx.request.resource
      seen << (ctx.request.headers["xi-api-key"]? || "")
      seen << (ctx.request.body.try(&.gets_to_end) || "")
      ctx.response.headers["character-cost"] = "12"
      ctx.response.content_type = "application/json"
      ctx.response.print({
        audio_base64: Base64.strict_encode("ID3fake"),
        alignment:    {characters: ["H", "i"], character_start_times_seconds: [0.0, 0.1], character_end_times_seconds: [0.1, 0.25]},
      }.to_json)
    end
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen }
    begin
      tts = MJ::Arcana::TimedElevenLabs.new(api_key: "k", model: "eleven_v3", voice_id: "v1",
        endpoint: "http://127.0.0.1:#{address.port}/v1/text-to-speech")
      result = tts.synthesize(Arcana::AI::TTS::Request.new(text: "Hi", response_format: "mp3"))
      seen[0].should eq("/v1/text-to-speech/v1/with-timestamps?output_format=mp3_44100_128")
      seen[1].should eq("k")
      JSON.parse(seen[2])["model_id"].should eq("eleven_v3")
      String.new(result.audio).should eq("ID3fake")
      result.content_type.should eq("audio/mpeg")
      result.usage.try(&.characters).should eq(12)
      al = tts.alignment.not_nil!
      al.characters.should eq(["H", "i"])
      al.ends.should eq([0.1, 0.25])
    ensure
      server.close
    end
  end
end

describe "mj:voice speak with mouth_cues" do
  it "refuses them for OpenAI before anything is made" do
    expect_raises(Exception, /mouth_cues needs provider elevenlabs/) do
      MJ::Arcana::VoiceService.handle_speak(JSON.parse(%({"text":"hi","provider":"openai","mouth_cues":true})))
    end
  end

  it "answers with null cues and why, never losing the clip, when there's no timing" do
    h = {} of String => JSON::Any
    MJ::Arcana::VoiceService.add_mouth_cues(h, nil, 1.0)
    h["mouth_cues"].raw.should be_nil
    h["mouth_cues_error"].as_s.should contain("no timing")
  end
end
