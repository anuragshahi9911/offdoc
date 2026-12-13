// Makes the desktop app icons from brand/logo-1024.png:
//   apps/mobile/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_*.png  (macOS rounded-square grid)
//   apps/mobile/windows/runner/resources/app_icon.ico                              (16-256 px, PNG entries)
//   apps/mobile/windows/packaging/Assets/*.png                                     (MSIX tiles)
// Run from the repo root on a Mac:  swift scripts/desktop-icons.swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let logoURL = root.appendingPathComponent("brand/logo-1024.png")
guard let src = CGImageSourceCreateWithURL(logoURL as CFURL, nil), let logo = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
  fatalError("can't read brand/logo-1024.png (run from the repo root)")
}

/// The logo inside Apple's macOS icon grid: an 824 pt rounded square centred on a 1024 canvas, with a soft shadow.
func master(_ side: Int, inset: CGFloat, radius: CGFloat, shadow: Bool) -> CGImage {
  let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.interpolationQuality = .high
  let s = CGFloat(side) / 1024
  let rect = CGRect(x: inset * s, y: inset * s, width: (1024 - 2 * inset) * s, height: (1024 - 2 * inset) * s)
  let path = CGPath(roundedRect: rect, cornerWidth: radius * s, cornerHeight: radius * s, transform: nil)
  if shadow {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s, color: CGColor(gray: 0, alpha: 0.32))
    ctx.addPath(path)
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()
  }
  ctx.saveGState()
  ctx.addPath(path)
  ctx.clip()
  ctx.draw(logo, in: rect)
  ctx.restoreGState()
  return ctx.makeImage()!
}

func png(_ img: CGImage) -> Data {
  let data = NSMutableData()
  let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(dest, img, nil)
  CGImageDestinationFinalize(dest)
  return data as Data
}

// macOS
let macDir = root.appendingPathComponent("apps/mobile/macos/Runner/Assets.xcassets/AppIcon.appiconset")
for side in [16, 32, 64, 128, 256, 512, 1024] {
  try! png(master(side, inset: 100, radius: 185, shadow: side >= 64)).write(to: macDir.appendingPathComponent("app_icon_\(side).png"))
}

// Windows: a rounded square filling most of the tile (Windows doesn't add its own shape).
let winDir = root.appendingPathComponent("apps/mobile/windows/runner/resources")
if FileManager.default.fileExists(atPath: winDir.path) {
  let sides = [16, 24, 32, 48, 64, 128, 256]
  let blobs = sides.map { png(master($0, inset: $0 <= 32 ? 0 : 40, radius: $0 <= 32 ? 160 : 190, shadow: false)) }
  var ico = Data([0, 0, 1, 0, UInt8(sides.count), 0])
  var offset = 6 + 16 * sides.count
  for (i, side) in sides.enumerated() {
    let b = side >= 256 ? 0 : UInt8(side)
    ico.append(contentsOf: [b, b, 0, 0, 1, 0, 32, 0])
    withUnsafeBytes(of: UInt32(blobs[i].count).littleEndian) { ico.append(contentsOf: $0) }
    withUnsafeBytes(of: UInt32(offset).littleEndian) { ico.append(contentsOf: $0) }
    offset += blobs[i].count
  }
  for b in blobs { ico.append(b) }
  try! ico.write(to: winDir.appendingPathComponent("app_icon.ico"))
}
// MSIX tiles: the Start menu and Store draw their own plate, so the logo fills them.
let tiles = root.appendingPathComponent("apps/mobile/windows/packaging/Assets")
if FileManager.default.fileExists(atPath: tiles.path) {
  for (name, side) in [("Square44x44Logo", 44), ("Square150x150Logo", 150), ("StoreLogo", 50), ("Square44x44Logo.targetsize-256", 256)] {
    try! png(master(side, inset: 0, radius: 0, shadow: false)).write(to: tiles.appendingPathComponent("\(name).png"))
  }
}
print("Icons written.")
