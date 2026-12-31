# Preserve all resource slots and ancillary chunks. Swap only the DEFLATE
# payload of PNG resources with their losslessly recompressed counterpart.
require 'zlib'
def chunks(src)
  n = 8
  parts = []
  while n < src.bytesize
    count, kind = src[n, 8].unpack("Na4")
    parts << [kind, src[n, count + 12]]
    n += count + 12
  end
  raise "Invalid PNG" unless n == src.bytesize
  parts
end
def payload(parts)
  parts.select { |k, v| k == "IDAT" }.map { |k, v| v[8...-4] }.join.b
end
def swap(src, target)
  original = chunks(src)
  compact = chunks(target)
  raise "Dimension or depth mismatch" unless original.first == compact.first
  bits = payload(compact)
  raise "Invalid scanline size" unless Zlib.inflate(bits).bytesize == Zlib.inflate(payload(original)).bytesize
  data = "IDAT".b + bits
  idat = [bits.bytesize].pack("N") + data + [Zlib.crc32(data)].pack("N")
  out = src[0, 8]
  original.each do |kind, part|
    if kind == "IDAT"
      out << idat
      idat = "".b
    else
      out << part
    end
  end
  out.bytesize < src.bytesize ? out : src
end
files = {"ic12" => "32x32@2x", "ic07" => "128x128", "ic13" => "128x128@2x", "ic08" => "256x256", "ic14" => "256x256@2x", "ic09" => "512x512", "ic10" => "512x512@2x", "ic11" => "16x16@2x"}
base = File.binread(ARGV.fetch(0))
body = "".b
n = 8
while n < base.bytesize
  kind, count = base[n, 8].unpack("a4N")
  src = base[n+8, count-8]
  if files.key?(kind)
    name = "icon_#{files[kind]}.png"
    raise "Unexpected source resource" unless src == File.binread("raw.iconset/#{name}")
    src = swap(src, File.binread("compact.iconset/#{name}"))
  end
  body << [kind, src.bytesize+8].pack("a4N") + src
  n += count
end
File.binwrite("SnapShade.icns", ["icns", body.bytesize+8].pack("a4N")+body)
