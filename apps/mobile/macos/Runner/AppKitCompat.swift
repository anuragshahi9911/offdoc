import Cocoa
import ImageIO
import UniformTypeIdentifiers

// The few UIKit names OffDocNative.swift (shared with iOS) uses, built on Core Graphics so the
// same engine code runs on the Mac. Every context here is "UIKit-shaped": origin at the top left,
// y going down, with an NSGraphicsContext set as current so AppKit text and colours draw into it.
// All of it is safe off the main thread (NSGraphicsContext.current is per thread).

typealias UIColor = NSColor
typealias UIFont = NSFont

/// A decoded picture: a CGImage plus the point scale it was made at.
final class UIImage {
  let cgImage: CGImage?
  let scale: CGFloat

  init(cgImage: CGImage, scale: CGFloat = 1) {
    self.cgImage = cgImage
    self.scale = scale
  }

  /// Decodes with the EXIF orientation applied, like UIImage(contentsOfFile:).
  convenience init?(contentsOfFile path: String) {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    guard let cg = UIImage.upright(src) else { return nil }
    self.init(cgImage: cg)
  }

  convenience init?(data: Data) {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil), let cg = UIImage.upright(src) else { return nil }
    self.init(cgImage: cg)
  }

  private static func upright(_ src: CGImageSource) -> CGImage? {
    let props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]) ?? [:]
    let orient = props[kCGImagePropertyOrientation] as? Int ?? 1
    if orient == 1 { return CGImageSourceCreateImageAtIndex(src, 0, nil) }
    let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
    return CGImageSourceCreateThumbnailAtIndex(src, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: max(w, h, 1),
    ] as CFDictionary)
  }

  /// Size in points.
  var size: CGSize {
    guard let cg = cgImage else { return .zero }
    return CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale)
  }

  /// For NSTextAttachment, which wants an AppKit image.
  var nsImage: NSImage? { cgImage.map { NSImage(cgImage: $0, size: size) } }

  func jpegData(compressionQuality: CGFloat) -> Data? { encode(UTType.jpeg, quality: compressionQuality) }
  func pngData() -> Data? { encode(UTType.png, quality: 1) }

  private func encode(_ type: UTType, quality: CGFloat) -> Data? {
    guard var cg = cgImage else { return nil }
    if type == .jpeg, cg.alphaInfo != .none, cg.alphaInfo != .noneSkipLast, cg.alphaInfo != .noneSkipFirst {
      // JPEG has no transparency: put the picture on white, as UIKit does.
      if let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        cg = ctx.makeImage() ?? cg
      }
    }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    return CGImageDestinationFinalize(dest) ? data as Data : nil
  }

  /// Draws into the current (top-left origin) context.
  func draw(in rect: CGRect) {
    guard let cg = cgImage, let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.saveGState()
    ctx.translateBy(x: rect.minX, y: rect.maxY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.interpolationQuality = .high
    ctx.draw(cg, in: CGRect(origin: .zero, size: rect.size))
    ctx.restoreGState()
  }

  func draw(at point: CGPoint) { draw(in: CGRect(origin: point, size: size)) }
}

/// Makes `ctx` (already flipped to top-left) the current AppKit context while `body` runs.
private func withAppKitContext<T>(_ ctx: CGContext, _ body: () throws -> T) rethrows -> T {
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
  defer { NSGraphicsContext.restoreGraphicsState() }
  return try body()
}

final class UIGraphicsImageRendererFormat {
  var scale: CGFloat = 1
  var opaque = false
}

final class UIGraphicsImageRendererContext {
  let cgContext: CGContext
  init(_ c: CGContext) { cgContext = c }
  func fill(_ rect: CGRect) { cgContext.fill(rect) }
}

final class UIGraphicsImageRenderer {
  private let size: CGSize
  private let format: UIGraphicsImageRendererFormat

  init(size: CGSize, format: UIGraphicsImageRendererFormat = UIGraphicsImageRendererFormat()) {
    self.size = size
    self.format = format
  }

  func image(actions: (UIGraphicsImageRendererContext) -> Void) -> UIImage {
    let s = max(format.scale, 0.01)
    let w = max(1, Int((size.width * s).rounded())), h = max(1, Int((size.height * s).rounded()))
    let info = format.opaque ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else {
      return UIImage(cgImage: CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info),
                                      provider: CGDataProvider(data: Data(count: 4) as CFData)!, decode: nil,
                                      shouldInterpolate: false, intent: .defaultIntent)!)
    }
    ctx.interpolationQuality = .high
    ctx.translateBy(x: 0, y: CGFloat(h))
    ctx.scaleBy(x: s, y: -s)
    withAppKitContext(ctx) { actions(UIGraphicsImageRendererContext(ctx)) }
    return UIImage(cgImage: ctx.makeImage()!, scale: s)
  }
}

final class UIGraphicsPDFRendererContext {
  let cgContext: CGContext
  private let defaultBounds: CGRect
  private var open = false

  init(_ c: CGContext, bounds: CGRect) {
    cgContext = c
    defaultBounds = bounds
  }

  func beginPage() { beginPage(withBounds: defaultBounds, pageInfo: [:]) }

  func beginPage(withBounds bounds: CGRect, pageInfo: [String: Any]) {
    endPage()
    var box = CGRect(origin: .zero, size: bounds.size)
    let info = [kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
    cgContext.beginPDFPage(info)
    cgContext.saveGState()
    cgContext.translateBy(x: 0, y: bounds.height)
    cgContext.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cgContext, flipped: true)
    open = true
  }

  func endPage() {
    guard open else { return }
    NSGraphicsContext.restoreGraphicsState()
    cgContext.restoreGState()
    cgContext.endPDFPage()
    open = false
  }
}

final class UIGraphicsPDFRenderer {
  private let bounds: CGRect
  init(bounds: CGRect) { self.bounds = bounds }

  func writePDF(to url: URL, withActions actions: (UIGraphicsPDFRendererContext) throws -> Void) throws {
    var box = bounds
    guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
      throw NSError(domain: "offdoc", code: 1, userInfo: [NSLocalizedDescriptionKey: "Couldn't save the new PDF."])
    }
    let r = UIGraphicsPDFRendererContext(ctx, bounds: bounds)
    defer {
      r.endPage()
      ctx.closePDF()
    }
    try actions(r)
  }
}
