// swift finish_screenshots.swift <width> <height> <png>...
// Checks the exact App Store size and rewrites each PNG without an alpha
// channel (App Store Connect rejects images with one). Pixels are not edited.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(1)
}

let args = CommandLine.arguments
guard args.count > 3, let width = Int(args[1]), let height = Int(args[2]) else { fail("usage: width height png...") }
for path in args.dropFirst(3) {
  let url = URL(fileURLWithPath: path) as CFURL
  guard let source = CGImageSourceCreateWithURL(url, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
  else { fail("\(path): not an image") }
  guard image.width == width, image.height == height
  else { fail("\(path): \(image.width)x\(image.height), expected \(width)x\(height)") }
  guard
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
  else { fail("\(path): no bitmap context") }
  context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
  guard let opaque = context.makeImage(),
    let output = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)
  else { fail("\(path): cannot write") }
  CGImageDestinationAddImage(output, opaque, nil)
  guard CGImageDestinationFinalize(output) else { fail("\(path): cannot write") }
  print("OK \(path) \(width)x\(height)")
}
