require "json"

module MJ
  module Arcana
    # Mouth cues for a spoken line, from ElevenLabs' own timing: the shapes Rhubarb Lip Sync
    # uses (X, A to H), each with a start and an end, in the form Rhubarb writes them.
    #
    # The method Thomas chose by eye on 2026-11-10 ("The first eleven labs is better"), over
    # Rhubarb with the script, Rhubarb two frames early, and Rhubarb's own rules laid on
    # ElevenLabs' times (`Outtake/dm-lipsync/README.md`): each word of the alignment is turned
    # into its sounds by espeak-ng, each sound into one shape by a short table, and the shapes
    # are spread over the word's time, vowels weighted 1.6; a gap of 0.15 s or more between
    # words is rest (X). A port of `Outtake/dm-lipsync/tools/letters2cues.py`, line for line,
    # with three changes that only matter on text the test line didn't have: digits count as
    # letters ("3" is said "three"), so do other alphabets' letters and the typographic
    # apostrophe, and an audio tag ("[laughs]") is a gap, not words to mouth.
    module MouthCues
      record Cue, start : Float64, end : Float64, value : String do
        def to_json(json : JSON::Builder)
          json.object do
            json.field "start", start
            json.field "end", self.end
            json.field "value", value
          end
        end
      end

      # espeak-ng's sound symbols to shapes, the longest symbols first, as the script has them
      SHAPE = [
        {"tS", "B"}, {"dZ", "B"}, {"aI", "D"}, {"aU", "D"}, {"eI", "C"}, {"oU", "E"}, {"OI", "E"},
        {"A@", "D"}, {"o@", "E"}, {"e@", "C"}, {"i@", "C"}, {"U@", "F"},
        {"A:", "D"}, {"O:", "E"}, {"3:", "E"}, {"i:", "B"}, {"u:", "F"}, {"I2", "B"}, {"@L", "H"}, {"@2", "C"},
        {"p", "A"}, {"b", "A"}, {"m", "A"}, {"f", "G"}, {"v", "G"}, {"l", "H"}, {"w", "F"}, {"W", "F"},
        {"V", "D"}, {"a", "D"}, {"A", "D"}, {"E", "C"}, {"e", "C"}, {"@", "C"}, {"3", "E"}, {"I", "B"},
        {"i", "B"}, {"0", "E"}, {"O", "E"}, {"o", "E"}, {"U", "F"}, {"u", "F"},
      ]
      VOWEL_WEIGHT = 1.6
      REST_GAP     = 0.15

      class Error < Exception
      end

      # A word's letters: the script's [A-Za-z'], widened as above
      def self.letter?(c : Char) : Bool
        c.letter? || c.number? || c == '\'' || c == '’'
      end

      # The cues for one line, from ElevenLabs' alignment (each character with its start and
      # end, in seconds). The last rest runs to `clip_end` when the audio goes on past the last
      # character. Raises Error if espeak-ng can't be run.
      def self.from_alignment(chars : Array(String), starts : Array(Float64), ends : Array(Float64),
                              clip_end : Float64? = nil, espeak : String = "espeak-ng") : Array(Cue)
        raise Error.new("alignment arrays differ in length") unless chars.size == starts.size && chars.size == ends.size
        return [] of Cue if chars.empty?

        words = [] of {String, Float64, Float64}
        cur : {String, Float64, Float64}? = nil
        in_tag = false
        chars.each_with_index do |s, i|
          c = s[0]? || ' '
          in_tag = true if c == '['
          if !in_tag && s.size == 1 && letter?(c)
            cur = cur ? {cur[0] + s, cur[1], ends[i]} : {s, starts[i], ends[i]}
          elsif w = cur
            words << w
            cur = nil
          end
          in_tag = false if c == ']'
        end
        cur.try { |w| words << w }

        cues = [] of {Float64, String}
        put = ->(t : Float64, s : String) {
          cues << {t.round(3), s} unless cues.last?.try(&.[1]) == s
          nil
        }
        put.call(0.0, "X")
        prev_end = 0.0
        sounds_of = Hash(String, Array({String, Bool})).new
        words.each do |(w, a, b)|
          put.call(prev_end, "X") if a - prev_end >= REST_GAP
          sh = sounds_of[w] ||= sounds(w, espeak)
          weights = sh.map { |(_, vowel)| vowel ? VOWEL_WEIGHT : 1.0 }
          tot = weights.sum
          t = a
          sh.each_with_index do |(s, _), k|
            put.call(t, s)
            t += (b - a) * weights[k] / tot
          end
          prev_end = b
        end
        put.call(prev_end, "X")
        last = (clip_end && clip_end > ends.last ? clip_end : ends.last).round(3)
        out = cues.map_with_index do |(start, value), i|
          Cue.new(start, cues[i + 1]?.try(&.[0]) || last, value)
        end
        # a shape at a word's very start replaces the rest put there: drop what lasts no time,
        # but never the last rest, which closes the mouth even when the line ends on a letter
        out.each_with_index.reject { |(c, i)| c.end <= c.start && i < out.size - 1 }.map(&.[0]).to_a
      end

      # One word's shapes, each marked if it's a vowel's (C, D or E), from espeak-ng's sounds
      def self.sounds(word : String, espeak : String = "espeak-ng") : Array({String, Bool})
        io = IO::Memory.new
        status = Process.run(espeak, ["-q", "-x", word], output: io, error: Process::Redirect::Close)
        raise Error.new("#{espeak} failed on #{word.inspect}") unless status.success?
        x = io.to_s.strip.gsub(/[',%=_]/, "")
        shapes = [] of {String, Bool}
        i = 0
        while i < x.size
          if hit = SHAPE.find { |(sym, _)| x[i..].starts_with?(sym) }
            shapes << {hit[1], "CDE".includes?(hit[1])}
            i += hit[0].size
          else
            shapes << {"B", false} if x[i].ascii_letter?
            i += 1
          end
        end
        shapes
      rescue ex : File::NotFoundError | IO::Error
        raise Error.new("#{espeak} could not be run: #{ex.message}")
      end
    end
  end
end
