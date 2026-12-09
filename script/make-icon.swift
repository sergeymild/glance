import AppKit
import CoreGraphics

struct Icon {
  static let canvas: CGFloat = 1024
  static let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
  static let radius: CGFloat = 185
  static let line: CGFloat = 50
  static let ink = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
  CGColor(red: r, green: g, blue: b, alpha: a)
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
  CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
    colors: colors as CFArray,
    locations: locations
  )!
}

func tilePath() -> CGPath {
  CGPath(
    roundedRect: Icon.tile,
    cornerWidth: Icon.radius,
    cornerHeight: Icon.radius,
    transform: nil
  )
}

func drawTile(_ ctx: CGContext) {
  let tile = tilePath()
  ctx.saveGState()
  ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0, 0, 0, 0.35))
  ctx.addPath(tile)
  ctx.setFillColor(color(0.2, 0.2, 0.6))
  ctx.fillPath()
  ctx.restoreGState()

  ctx.saveGState()
  ctx.addPath(tile)
  ctx.clip()
  ctx.drawLinearGradient(
    gradient(
      [color(0.36, 0.55, 1.0), color(0.33, 0.33, 0.93), color(0.2, 0.13, 0.55)],
      [0, 0.5, 1]
    ),
    start: CGPoint(x: 512, y: 924),
    end: CGPoint(x: 512, y: 100),
    options: []
  )
  ctx.drawRadialGradient(
    gradient([color(0.55, 0.95, 1.0, 0.55), color(0.55, 0.95, 1.0, 0)], [0, 1]),
    startCenter: CGPoint(x: 300, y: 820),
    startRadius: 0,
    endCenter: CGPoint(x: 300, y: 820),
    endRadius: 520,
    options: []
  )
  ctx.drawRadialGradient(
    gradient([color(1, 0.45, 0.8, 0.35), color(1, 0.45, 0.8, 0)], [0, 1]),
    startCenter: CGPoint(x: 820, y: 160),
    startRadius: 0,
    endCenter: CGPoint(x: 820, y: 160),
    endRadius: 480,
    options: []
  )
  ctx.restoreGState()

  ctx.saveGState()
  ctx.addPath(tile)
  ctx.setLineWidth(6)
  ctx.replacePathWithStrokedPath()
  ctx.clip()
  ctx.drawLinearGradient(
    gradient([color(1, 1, 1, 0.75), color(1, 1, 1, 0.08), color(1, 1, 1, 0.3)], [0, 0.55, 1]),
    start: CGPoint(x: 512, y: 924),
    end: CGPoint(x: 512, y: 100),
    options: []
  )
  ctx.restoreGState()
}

func eyePath(center: CGPoint, width: CGFloat, height: CGFloat) -> CGPath {
  let path = CGMutablePath()
  let left = CGPoint(x: center.x - width / 2, y: center.y)
  let right = CGPoint(x: center.x + width / 2, y: center.y)
  path.move(to: left)
  path.addQuadCurve(to: right, control: CGPoint(x: center.x, y: center.y + height))
  path.addQuadCurve(to: left, control: CGPoint(x: center.x, y: center.y - height))
  path.closeSubpath()
  return path
}

func circle(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
  CGPath(
    ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2),
    transform: nil
  )
}

let pupil = CGPoint(x: 584, y: 676)
let pupilRadius: CGFloat = 88
let trunkX: CGFloat = 284
let tail = CGPoint(x: trunkX, y: 268)
let head = CGPoint(x: trunkX, y: 756)
let nodeRadius: CGFloat = 64

func glyphPath() -> CGPath {
  let strokes = CGMutablePath()
  strokes.addPath(eyePath(center: pupil, width: 420, height: 250))
  strokes.move(to: tail)
  strokes.addLine(to: head)
  strokes.move(to: CGPoint(x: trunkX, y: 360))
  strokes.addCurve(
    to: CGPoint(x: pupil.x, y: pupil.y - 30),
    control1: CGPoint(x: trunkX, y: 480),
    control2: CGPoint(x: pupil.x, y: 420)
  )
  var result = strokes.copy(
    strokingWithWidth: Icon.line,
    lineCap: .round,
    lineJoin: .round,
    miterLimit: 10
  )
  result = result.union(circle(pupil, pupilRadius))
  result = result.union(circle(tail, nodeRadius))
  result = result.union(circle(head, nodeRadius))
  return result
}

func drawGlyph(_ ctx: CGContext) {
  let glyph = glyphPath()
  ctx.saveGState()
  ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: color(0.05, 0.02, 0.3, 0.45))
  ctx.addPath(glyph)
  ctx.setFillColor(Icon.ink)
  ctx.fillPath()
  ctx.restoreGState()

  ctx.saveGState()
  ctx.addPath(glyph)
  ctx.clip()
  ctx.drawLinearGradient(
    gradient([color(1, 1, 1), color(0.86, 0.9, 1)], [0, 1]),
    start: CGPoint(x: 512, y: 880),
    end: CGPoint(x: 512, y: 150),
    options: []
  )
  ctx.restoreGState()

  ctx.saveGState()
  ctx.addEllipse(in: CGRect(x: pupil.x - 44, y: pupil.y - 44, width: 88, height: 88))
  ctx.clip()
  ctx.drawLinearGradient(
    gradient([color(0.36, 0.5, 1.0), color(0.25, 0.2, 0.75)], [0, 1]),
    start: CGPoint(x: pupil.x, y: pupil.y + 44),
    end: CGPoint(x: pupil.x, y: pupil.y - 44),
    options: []
  )
  ctx.restoreGState()

  ctx.setFillColor(color(1, 1, 1, 0.95))
  ctx.fillEllipse(in: CGRect(x: pupil.x + 12, y: pupil.y + 12, width: 22, height: 22))
}

func render(_ pixels: Int) -> Data {
  let ctx = CGContext(
    data: nil,
    width: pixels,
    height: pixels,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
  )!
  let scale = CGFloat(pixels) / Icon.canvas
  ctx.scaleBy(x: scale, y: scale)
  ctx.interpolationQuality = .high
  drawTile(ctx)
  drawGlyph(ctx)
  let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
  return rep.representation(using: .png, properties: [:])!
}

let args = CommandLine.arguments
guard args.count > 1 else {
  print("usage: swift script/make-icon.swift <AppIcon.appiconset> [preview-dir]")
  exit(1)
}
let out = URL(fileURLWithPath: args[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
  for factor in [1, 2] {
    let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@\(factor)x.png"
    try render(points * factor).write(to: out.appending(path: name))
    images.append([
      "filename": name,
      "idiom": "mac",
      "scale": "\(factor)x",
      "size": "\(points)x\(points)",
    ])
  }
}
let contents: [String: Any] = [
  "images": images,
  "info": ["author": "xcode", "version": 1],
]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: out.appending(path: "Contents.json"))

if args.count > 2 {
  let preview = URL(fileURLWithPath: args[2])
  try FileManager.default.createDirectory(at: preview, withIntermediateDirectories: true)
  for pixels in [1024, 64, 32] {
    try render(pixels).write(to: preview.appending(path: "icon-\(pixels).png"))
  }
}
print(out.path)
