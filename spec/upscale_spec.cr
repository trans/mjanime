require "./spec_helper"

# mj upscale's padding and cutting back; no API call. What Runware does that these work around is in
# src/engine/upscale.cr.
describe MJ::Upscale do
  it "pads the DM room's source to a multiple of 32, centred" do
    pad = MJ::Upscale.padding(1672, 941)
    {pad.left, pad.top, pad.width, pad.height}.should eq({12, 9, 1696, 960})
  end

  it "leaves a picture that is already a multiple of 32 alone" do
    pad = MJ::Upscale.padding(1024, 768)
    {pad.left, pad.top, pad.width, pad.height}.should eq({0, 0, 1024, 768})
  end

  it "mirrors indices outside the picture, the edge pixel repeated once" do
    [-3, -2, -1, 0, 4, 5, 6, 7].map { |i| MJ::Upscale.mirror(i, 5) }.should eq([2, 1, 0, 0, 4, 4, 3, 2])
  end

  it "refuses a factor Real-ESRGAN doesn't take" do
    MJ::Upscale.problem(100, 100, 3).not_nil!.should contain("2 or 4")
  end

  it "refuses what would come back over 4096 a side, and says which factor fits" do
    MJ::Upscale.problem(1672, 941, 2).should be_nil
    MJ::Upscale.problem(2752, 1536, 2).not_nil!.should contain("5504x3072")
    MJ::Upscale.problem(1672, 941, 4).not_nil!.should contain("2x fits")
    MJ::Upscale.problem(3000, 3000, 2).not_nil!.should contain("Reduce the picture first")
  end

  it "cuts the padding back off, leaving exactly factor x the picture" do
    w, h, f = 37, 21, 2
    src = StumpyPNG::Canvas.new(w, h)
    (0...h).each { |y| (0...w).each { |x| src[x, y] = StumpyPNG::RGBA.from_rgb8(x * 6, y * 11, 200) } }
    pad = MJ::Upscale.padding(w, h)
    padded = MJ::Upscale.pad(src, pad)
    {padded.width, padded.height}.should eq({64, 32})
    padded[pad.left, pad.top].should eq(src[0, 0])
    padded[pad.left - 1, pad.top].should eq(src[0, 0]) # the mirror's first column
    padded[pad.left + w, pad.top + h].should eq(src[w - 1, h - 1])
    # stand-in for Runware: each pixel doubled
    big = StumpyPNG::Canvas.new(padded.width * f, padded.height * f)
    (0...big.height).each { |y| (0...big.width).each { |x| big[x, y] = padded[x // f, y // f] } }
    out = MJ::Upscale.unpad(big, pad, f, w, h).not_nil!
    {out.width, out.height}.should eq({w * f, h * f})
    out[0, 0].should eq(src[0, 0])
    out[w * f - 1, h * f - 1].should eq(src[w - 1, h - 1])
    out[13 * f + 1, 7 * f].should eq(src[13, 7])
  end

  it "won't cut back what came back at another size" do
    pad = MJ::Upscale.padding(37, 21)
    MJ::Upscale.unpad(StumpyPNG::Canvas.new(100, 50), pad, 2, 37, 21).should be_nil
  end
end
