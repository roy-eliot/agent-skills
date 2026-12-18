// Extract one frame every N seconds from a GIF (Meego screen recordings often download as .png but are GIFs).
// No ffmpeg / PIL on this machine, so this uses macOS ImageIO.
// usage: swift gif_frames.swift <in.gif> <out_dir> [every_seconds=2]
// Output: <out_dir>/f<idx>_<t>s.png, plus total duration on stdout. Downscale before reading: sips -Z 1400 f*.png
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil) else {
  fputs("usage: swift gif_frames.swift <in.gif> <out_dir> [every_seconds]\n", stderr); exit(1)
}
let every = args.count > 3 ? Double(args[3]) ?? 2 : 2
try FileManager.default.createDirectory(atPath: args[2], withIntermediateDirectories: true)
let n = CGImageSourceGetCount(src)
var t = 0.0, next = 0.0, saved = 0
for i in 0..<n {
  let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [String: Any]
  let gif = props?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
  let raw = (gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime as String] as? Double) ?? 0
  let delay = raw >= 0.02 ? raw : 0.1  // browsers treat <20ms delays as 100ms
  if t >= next || i == n - 1, let img = CGImageSourceCreateImageAtIndex(src, i, nil) {
    let out = URL(fileURLWithPath: String(format: "%@/f%04d_%06.1fs.png", args[2], i, t))
    let dst = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dst, img, nil)
    CGImageDestinationFinalize(dst)
    saved += 1
    next = t + every
  }
  t += delay
}
print(String(format: "frames=%d duration=%.1fs saved=%d", n, t, saved))
