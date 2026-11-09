require "stumpy_png"
require "./canvas_util"

module MJ
  # `mj upscale`: a picture enlarged by Runware's upscale task (Real-ESRGAN, `runware:504@1`), nothing
  # redrawn, coming back exactly 2x or 4x, edge to edge (docs/tools/upscale.md).
  #
  # Runware's docs say only that the factor is 2 or 4. Two things it does besides, measured 2026-11-08:
  #
  # - It trims its input to a multiple of 32 on each side, the cut taken from the centre: 1672x941 at
  #   2x came back 3328x1856, which is 1664x928 doubled (4 px gone from each side, 6 off the top, 7 off
  #   the bottom).
  # - It returns at most 4096 a side: 2752x1536 at 2x came back 4096x2240, the input shrunk to 2048
  #   wide (1143 high) and then trimmed to 1120.
  #
  # So the picture goes up padded out to a multiple of 32 with a mirror of its own edges, which Runware
  # then has nothing to trim, and the padding is cut off what comes back. A request that would come back
  # over 4096 a side is refused, since it wouldn't come back at the size asked for.
  module Upscale
    DEFAULT_MODEL = "runware:504@1"
    FACTORS       = {2, 4}
    MULTIPLE      = 32
    MAX_SIDE      = 4096

    # The padded size, and where the picture sits in it
    record Padding, left : Int32, top : Int32, width : Int32, height : Int32

    # What came back: the enlarged picture, or why it couldn't be cut back (`raw` is kept either way,
    # since the call is paid for)
    record Result, image : StumpyPNG::Canvas?, raw : Bytes, cost : Float64?,
      got : {Int32, Int32}, expected : {Int32, Int32}

    # The picture's size padded up to a multiple of MULTIPLE each way, the picture centred (an odd
    # pixel of padding goes to the right or the bottom)
    def self.padding(width : Int32, height : Int32, multiple : Int32 = MULTIPLE) : Padding
      pw = (width + multiple - 1) // multiple * multiple
      ph = (height + multiple - 1) // multiple * multiple
      Padding.new((pw - width) // 2, (ph - height) // 2, pw, ph)
    end

    # The size Runware will return for this picture at this factor
    def self.output_size(width : Int32, height : Int32, factor : Int32) : {Int32, Int32}
      pad = padding(width, height)
      {pad.width * factor, pad.height * factor}
    end

    # Why this request can't come back exact, or nil if it can
    def self.problem(width : Int32, height : Int32, factor : Int32) : String?
      return "the factor is 2 or 4, not #{factor}: Real-ESRGAN takes no other" unless FACTORS.includes?(factor)
      ow, oh = output_size(width, height, factor)
      return nil if ow <= MAX_SIDE && oh <= MAX_SIDE
      fits = FACTORS.select { |f| output_size(width, height, f).max <= MAX_SIDE }
      "#{width}x#{height} at #{factor}x would come back #{ow}x#{oh} (padded to a multiple of #{MULTIPLE}), " \
      "and Runware returns at most #{MAX_SIDE} a side, shrinking anything larger, so it wouldn't be #{factor}x. " +
        (fits.empty? ? "Reduce the picture first." : "#{fits.join(" or ")}x fits.")
    end

    # i reflected into 0...n, the edge pixel repeated once (numpy's "symmetric")
    def self.mirror(i : Int32, n : Int32) : Int32
      return i if i >= 0 && i < n
      m = i % (2 * n) # Crystal's % takes the divisor's sign, so this is never negative
      m < n ? m : 2 * n - 1 - m
    end

    # The picture centred in a canvas of the padded size, the border a mirror of its own edges
    def self.pad(src : StumpyPNG::Canvas, pad : Padding) : StumpyPNG::Canvas
      dst = StumpyPNG::Canvas.new(pad.width, pad.height)
      (0...pad.height).each do |y|
        sy = mirror(y - pad.top, src.height)
        (0...pad.width).each do |x|
          dst[x, y] = src[mirror(x - pad.left, src.width), sy]
        end
      end
      dst
    end

    # The padding cut off the enlarged picture: exactly factor x the original. Nil if what came back
    # isn't factor x the padded size, so the padding can't be found in it.
    def self.unpad(big : StumpyPNG::Canvas, pad : Padding, factor : Int32,
                   width : Int32, height : Int32) : StumpyPNG::Canvas?
      return nil unless big.width == pad.width * factor && big.height == pad.height * factor
      CanvasUtil.crop(big, pad.left * factor, pad.top * factor, width * factor, height * factor)
    end

    # The round trip: pad, enlarge on Runware, cut back. Check `problem` first; this doesn't.
    def self.enlarge(client : RunwareClient, src : StumpyPNG::Canvas, factor : Int32,
                     model : String = DEFAULT_MODEL) : Result
      pad = padding(src.width, src.height)
      expected = {pad.width * factor, pad.height * factor}
      STDERR.puts "[upscale] #{src.width}x#{src.height}, padded to #{pad.width}x#{pad.height}, at #{factor}x"
      res = client.upscale(CanvasUtil.to_png_bytes(pad(src, pad)), factor, model, expected[0], expected[1])
      big = CanvasUtil.from_png_bytes(res.image_data)
      Result.new(unpad(big, pad, factor, src.width, src.height), res.image_data, res.cost,
        {big.width, big.height}, expected)
    end
  end
end
