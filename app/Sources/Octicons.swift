import AppKit

enum Octicon: String {
  case fold
  case foldUp
  case foldDown
  case gear
  case triangleDown
  case filter
  case diffAdded
  case diffModified
  case diffRemoved
  case diffRenamed
  case noNewline
  case alert
  case x
  case gitBranch

  var svg: String {
    switch self {
    case .noNewline:
      "m 16,1 0,3 c 0,0.55 -0.45,1 -1,1 l -3,0 0,2 -3,-3 3,-3 0,2 2,0 0,-2 2,0 z M 8,4 C 8,6.2 6.2,8 4,8 1.8,8 0,6.2 0,4 0,1.8 1.8,0 4,0 6.2,0 8,1.8 8,4 Z M 1.5,5.66 5.66,1.5 C 5.18,1.19 4.61,1 4,1 2.34,1 1,2.34 1,4 1,4.61 1.19,5.17 1.5,5.66 Z M 7,4 C 7,3.39 6.81,2.83 6.5,2.34 L 2.34,6.5 C 2.82,6.81 3.39,7 4,7 5.66,7 7,5.66 7,4 Z"
    case .fold:
      "M10.896 2H8.75V.75a.75.75 0 0 0-1.5 0V2H5.104a.25.25 0 0 0-.177.427l2.896 2.896a.25.25 0 0 0 .354 0l2.896-2.896A.25.25 0 0 0 10.896 2ZM8.75 15.25a.75.75 0 0 1-1.5 0V14H5.104a.25.25 0 0 1-.177-.427l2.896-2.896a.25.25 0 0 1 .354 0l2.896 2.896a.25.25 0 0 1-.177.427H8.75v1.25Zm-6.5-6.5a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM6 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 6 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM12 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 12 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5Z"
    case .foldUp:
      "M7.823 1.677 4.927 4.573A.25.25 0 0 0 5.104 5H7.25v3.236a.75.75 0 1 0 1.5 0V5h2.146a.25.25 0 0 0 .177-.427L8.177 1.677a.25.25 0 0 0-.354 0ZM13.75 11a.75.75 0 0 0 0 1.5h.5a.75.75 0 0 0 0-1.5h-.5Zm-3.75.75a.75.75 0 0 1 .75-.75h.5a.75.75 0 0 1 0 1.5h-.5a.75.75 0 0 1-.75-.75ZM7.75 11a.75.75 0 0 0 0 1.5h.5a.75.75 0 0 0 0-1.5h-.5ZM4 11.75a.75.75 0 0 1 .75-.75h.5a.75.75 0 0 1 0 1.5h-.5a.75.75 0 0 1-.75-.75ZM1.75 11a.75.75 0 0 0 0 1.5h.5a.75.75 0 0 0 0-1.5h-.5Z"
    case .foldDown:
      "m8.177 14.323 2.896-2.896a.25.25 0 0 0-.177-.427H8.75V7.764a.75.75 0 1 0-1.5 0V11H5.104a.25.25 0 0 0-.177.427l2.896 2.896a.25.25 0 0 0 .354 0ZM2.25 5a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM6 4.25a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5a.75.75 0 0 1 .75.75ZM8.25 5a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM12 4.25a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5a.75.75 0 0 1 .75.75Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5Z"
    case .gear:
      "M8 0a8.2 8.2 0 0 1 .701.031C9.444.095 9.99.645 10.16 1.29l.288 1.107c.018.066.079.158.212.224.231.114.454.243.668.386.123.082.233.09.299.071l1.103-.303c.644-.176 1.392.021 1.82.63.27.385.506.792.704 1.218.315.675.111 1.422-.364 1.891l-.814.806c-.049.048-.098.147-.088.294.016.257.016.515 0 .772-.01.147.038.246.088.294l.814.806c.475.469.679 1.216.364 1.891a7.977 7.977 0 0 1-.704 1.217c-.428.61-1.176.807-1.82.63l-1.102-.302c-.067-.019-.177-.011-.3.071a5.909 5.909 0 0 1-.668.386c-.133.066-.194.158-.211.224l-.29 1.106c-.168.646-.715 1.196-1.458 1.26a8.006 8.006 0 0 1-1.402 0c-.743-.064-1.289-.614-1.458-1.26l-.289-1.106c-.018-.066-.079-.158-.212-.224a5.738 5.738 0 0 1-.668-.386c-.123-.082-.233-.09-.299-.071l-1.103.303c-.644.176-1.392-.021-1.82-.63a8.12 8.12 0 0 1-.704-1.218c-.315-.675-.111-1.422.363-1.891l.815-.806c.05-.048.098-.147.088-.294a6.214 6.214 0 0 1 0-.772c.01-.147-.038-.246-.088-.294l-.815-.806C.635 6.045.431 5.298.746 4.623a7.92 7.92 0 0 1 .704-1.217c.428-.61 1.176-.807 1.82-.63l1.102.302c.067.019.177.011.3-.071.214-.143.437-.272.668-.386.133-.066.194-.158.211-.224l.29-1.106C6.009.645 6.556.095 7.299.03 7.53.01 7.764 0 8 0Zm-.571 1.525c-.036.003-.108.036-.137.146l-.289 1.105c-.147.561-.549.967-.998 1.189-.173.086-.34.183-.5.29-.417.278-.97.423-1.529.27l-1.103-.303c-.109-.03-.175.016-.195.045-.22.312-.412.644-.573.99-.014.031-.021.11.059.19l.815.806c.411.406.562.957.53 1.456a4.709 4.709 0 0 0 0 .582c.032.499-.119 1.05-.53 1.456l-.815.806c-.081.08-.073.159-.059.19.162.346.353.677.573.989.02.03.085.076.195.046l1.102-.303c.56-.153 1.113-.008 1.53.27.161.107.328.204.501.29.447.222.85.629.997 1.189l.289 1.105c.029.109.101.143.137.146a6.6 6.6 0 0 0 1.142 0c.036-.003.108-.036.137-.146l.289-1.105c.147-.561.549-.967.998-1.189.173-.086.34-.183.5-.29.417-.278.97-.423 1.529-.27l1.103.303c.109.029.175-.016.195-.045.22-.313.411-.644.573-.99.014-.031.021-.11-.059-.19l-.815-.806c-.411-.406-.562-.957-.53-1.456a4.709 4.709 0 0 0 0-.582c-.032-.499.119-1.05.53-1.456l.815-.806c.081-.08.073-.159.059-.19a6.464 6.464 0 0 0-.573-.989c-.02-.03-.085-.076-.195-.046l-1.102.303c-.56.153-1.113.008-1.53-.27a4.44 4.44 0 0 0-.501-.29c-.447-.222-.85-.629-.997-1.189l-.289-1.105c-.029-.11-.101-.143-.137-.146a6.6 6.6 0 0 0-1.142 0ZM11 8a3 3 0 1 1-6 0 3 3 0 0 1 6 0ZM9.5 8a1.5 1.5 0 1 0-3.001.001A1.5 1.5 0 0 0 9.5 8Z"
    case .triangleDown:
      "m4.427 7.427 3.396 3.396a.25.25 0 0 0 .354 0l3.396-3.396A.25.25 0 0 0 11.396 7H4.604a.25.25 0 0 0-.177.427Z"
    case .filter:
      "M.75 3h14.5a.75.75 0 0 1 0 1.5H.75a.75.75 0 0 1 0-1.5ZM3 7.75A.75.75 0 0 1 3.75 7h8.5a.75.75 0 0 1 0 1.5h-8.5A.75.75 0 0 1 3 7.75Zm3 4a.75.75 0 0 1 .75-.75h2.5a.75.75 0 0 1 0 1.5h-2.5a.75.75 0 0 1-.75-.75Z"
    case .diffAdded:
      "M2.75 1h10.5c.966 0 1.75.784 1.75 1.75v10.5A1.75 1.75 0 0 1 13.25 15H2.75A1.75 1.75 0 0 1 1 13.25V2.75C1 1.784 1.784 1 2.75 1Zm10.5 1.5H2.75a.25.25 0 0 0-.25.25v10.5c0 .138.112.25.25.25h10.5a.25.25 0 0 0 .25-.25V2.75a.25.25 0 0 0-.25-.25ZM8 4a.75.75 0 0 1 .75.75v2.5h2.5a.75.75 0 0 1 0 1.5h-2.5v2.5a.75.75 0 0 1-1.5 0v-2.5h-2.5a.75.75 0 0 1 0-1.5h2.5v-2.5A.75.75 0 0 1 8 4Z"
    case .diffModified:
      "M13.25 1c.966 0 1.75.784 1.75 1.75v10.5A1.75 1.75 0 0 1 13.25 15H2.75A1.75 1.75 0 0 1 1 13.25V2.75C1 1.784 1.784 1 2.75 1ZM2.75 2.5a.25.25 0 0 0-.25.25v10.5c0 .138.112.25.25.25h10.5a.25.25 0 0 0 .25-.25V2.75a.25.25 0 0 0-.25-.25ZM8 10a2 2 0 1 1-.001-3.999A2 2 0 0 1 8 10Z"
    case .diffRemoved:
      "M13.25 1c.966 0 1.75.784 1.75 1.75v10.5A1.75 1.75 0 0 1 13.25 15H2.75A1.75 1.75 0 0 1 1 13.25V2.75C1 1.784 1.784 1 2.75 1ZM2.75 2.5a.25.25 0 0 0-.25.25v10.5c0 .138.112.25.25.25h10.5a.25.25 0 0 0 .25-.25V2.75a.25.25 0 0 0-.25-.25Zm8.5 6.25h-6.5a.75.75 0 0 1 0-1.5h6.5a.75.75 0 0 1 0 1.5Z"
    case .alert:
      "M6.457 1.047c.659-1.234 2.427-1.234 3.086 0l6.082 11.378A1.75 1.75 0 0 1 14.082 15H1.918a1.75 1.75 0 0 1-1.543-2.575Zm1.763.707a.25.25 0 0 0-.44 0L1.698 13.132a.25.25 0 0 0 .22.368h12.164a.25.25 0 0 0 .22-.368Zm.53 3.996v2.5a.75.75 0 0 1-1.5 0v-2.5a.75.75 0 0 1 1.5 0ZM9 11a1 1 0 1 1-2 0 1 1 0 0 1 2 0Z"
    case .x:
      "M3.72 3.72a.75.75 0 0 1 1.06 0L8 6.94l3.22-3.22a.749.749 0 0 1 1.275.326.749.749 0 0 1-.215.734L9.06 8l3.22 3.22a.749.749 0 0 1-.326 1.275.749.749 0 0 1-.734-.215L8 9.06l-3.22 3.22a.751.751 0 0 1-1.042-.018.751.751 0 0 1-.018-1.042L6.94 8 3.72 4.78a.75.75 0 0 1 0-1.06Z"
    case .gitBranch:
      "M9.5 3.25a2.25 2.25 0 1 1 3 2.122V6A2.5 2.5 0 0 1 10 8.5H6a1 1 0 0 0-1 1v1.128a2.251 2.251 0 1 1-1.5 0V5.372a2.25 2.25 0 1 1 1.5 0v1.836A2.493 2.493 0 0 1 6 7h4a1 1 0 0 0 1-1v-.628A2.25 2.25 0 0 1 9.5 3.25Zm-6 0a.75.75 0 1 0 1.5 0 .75.75 0 0 0-1.5 0Zm8.25-.75a.75.75 0 1 0 0 1.5.75.75 0 0 0 0-1.5ZM4.25 12a.75.75 0 1 0 0 1.5.75.75 0 0 0 0-1.5Z"
    case .diffRenamed:
      "M13.25 1c.966 0 1.75.784 1.75 1.75v10.5A1.75 1.75 0 0 1 13.25 15H2.75A1.75 1.75 0 0 1 1 13.25V2.75C1 1.784 1.784 1 2.75 1ZM2.75 2.5a.25.25 0 0 0-.25.25v10.5c0 .138.112.25.25.25h10.5a.25.25 0 0 0 .25-.25V2.75a.25.25 0 0 0-.25-.25Zm9.03 6.03-3.25 3.25a.749.749 0 0 1-1.275-.326.749.749 0 0 1 .215-.734l1.97-1.97H4.75a.75.75 0 0 1 0-1.5h4.69L7.47 5.28a.751.751 0 0 1 .018-1.042.751.751 0 0 1 1.042-.018l3.25 3.25a.75.75 0 0 1 0 1.06Z"
    }
  }

  static func status(_ status: FileStatus) -> Octicon {
    switch status {
    case .added, .copied: .diffAdded
    case .modified, .typeChanged: .diffModified
    case .deleted: .diffRemoved
    case .renamed: .diffRenamed
    }
  }

  static func status(_ status: WorkingStatus) -> Octicon {
    switch status {
    case .new, .untracked, .copied: .diffAdded
    case .modified, .typeChanged: .diffModified
    case .deleted: .diffRemoved
    case .renamed: .diffRenamed
    case .conflicted: .alert
    }
  }
}

@MainActor
enum OcticonRenderer {
  private static var paths: [Octicon: CGPath] = [:]
  private static var images: [Octicon: NSImage] = [:]

  static func path(_ icon: Octicon) -> CGPath {
    if let path = paths[icon] {
      return path
    }
    let path = SVGPath.parse(icon.svg)
    paths[icon] = path
    return path
  }

  static func draw(_ icon: Octicon, in rect: NSRect, color: NSColor) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.saveGState()
    ctx.translateBy(x: rect.minX, y: rect.minY)
    if !(NSGraphicsContext.current?.isFlipped ?? true) {
      ctx.translateBy(x: 0, y: rect.height)
      ctx.scaleBy(x: 1, y: -1)
    }
    ctx.scaleBy(x: rect.width / 16, y: rect.height / 16)
    ctx.addPath(path(icon))
    ctx.setFillColor(color.cgColor)
    ctx.fillPath(using: .winding)
    ctx.restoreGState()
  }

  static func image(_ icon: Octicon, size: CGFloat) -> NSImage {
    let image = image(icon).copy() as? NSImage ?? image(icon)
    image.size = NSSize(width: size, height: size)
    return image
  }

  static func image(_ icon: Octicon) -> NSImage {
    if let image = images[icon] {
      return image
    }
    let path = path(icon)
    let image = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { rect in
      guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
      ctx.scaleBy(x: rect.width / 16, y: rect.height / 16)
      ctx.addPath(path)
      ctx.setFillColor(NSColor.black.cgColor)
      ctx.fillPath(using: .winding)
      return true
    }
    image.isTemplate = true
    images[icon] = image
    return image
  }
}

private struct SVGPath {
  private let chars: [UInt8]
  private var i = 0

  private init(_ s: String) {
    chars = Array(s.utf8)
  }

  static func parse(_ s: String) -> CGPath {
    var parser = SVGPath(s)
    return parser.build()
  }

  private mutating func skipSeparators() {
    while i < chars.count, chars[i] == 32 || chars[i] == 44 || chars[i] == 10 || chars[i] == 9 {
      i += 1
    }
  }

  private mutating func number() -> CGFloat {
    skipSeparators()
    let start = i
    if i < chars.count, chars[i] == 45 || chars[i] == 43 {
      i += 1
    }
    var dot = false
    while i < chars.count {
      let c = chars[i]
      if c >= 48 && c <= 57 {
        i += 1
      } else if c == 46 && !dot {
        dot = true
        i += 1
      } else if c == 101 || c == 69 {
        i += 1
        if i < chars.count, chars[i] == 45 || chars[i] == 43 {
          i += 1
        }
      } else {
        break
      }
    }
    let s = String(decoding: chars[start..<i], as: UTF8.self)
    return CGFloat(Double(s) ?? 0)
  }

  private mutating func flag() -> Bool {
    skipSeparators()
    guard i < chars.count else { return false }
    let c = chars[i]
    i += 1
    return c == 49
  }

  private mutating func build() -> CGPath {
    let path = CGMutablePath()
    var current = CGPoint.zero
    var start = CGPoint.zero
    var lastControl: CGPoint?
    var command: UInt8 = 0
    while true {
      skipSeparators()
      guard i < chars.count else { break }
      let c = chars[i]
      if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) {
        command = c
        i += 1
      } else if command == 0 {
        break
      }
      let relative = command >= 97
      let base = relative ? current : .zero
      switch command | 0x20 {
      case 109:
        let p = CGPoint(x: base.x + number(), y: base.y + number())
        path.move(to: p)
        current = p
        start = p
        lastControl = nil
        command = relative ? 108 : 76
      case 108:
        let p = CGPoint(x: base.x + number(), y: base.y + number())
        path.addLine(to: p)
        current = p
        lastControl = nil
      case 104:
        let x = number()
        current = CGPoint(x: relative ? current.x + x : x, y: current.y)
        path.addLine(to: current)
        lastControl = nil
      case 118:
        let y = number()
        current = CGPoint(x: current.x, y: relative ? current.y + y : y)
        path.addLine(to: current)
        lastControl = nil
      case 99:
        let c1 = CGPoint(x: base.x + number(), y: base.y + number())
        let c2 = CGPoint(x: base.x + number(), y: base.y + number())
        let p = CGPoint(x: base.x + number(), y: base.y + number())
        path.addCurve(to: p, control1: c1, control2: c2)
        current = p
        lastControl = c2
      case 115:
        let c1 = lastControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
        let c2 = CGPoint(x: base.x + number(), y: base.y + number())
        let p = CGPoint(x: base.x + number(), y: base.y + number())
        path.addCurve(to: p, control1: c1, control2: c2)
        current = p
        lastControl = c2
      case 113:
        let c1 = CGPoint(x: base.x + number(), y: base.y + number())
        let p = CGPoint(x: base.x + number(), y: base.y + number())
        path.addQuadCurve(to: p, control: c1)
        current = p
        lastControl = nil
      case 97:
        let rx = number()
        let ry = number()
        let angle = number()
        let large = flag()
        let sweep = flag()
        let p = CGPoint(x: base.x + number(), y: base.y + number())
        Self.arc(path, from: current, to: p, rx: rx, ry: ry, angle: angle, large: large, sweep: sweep)
        current = p
        lastControl = nil
      case 122:
        path.closeSubpath()
        current = start
        lastControl = nil
        continue
      default:
        return path
      }
    }
    return path
  }

  private static func arc(
    _ path: CGMutablePath,
    from p0: CGPoint,
    to p1: CGPoint,
    rx: CGFloat,
    ry: CGFloat,
    angle: CGFloat,
    large: Bool,
    sweep: Bool
  ) {
    var rx = abs(rx)
    var ry = abs(ry)
    guard rx > 0, ry > 0, p0 != p1 else {
      path.addLine(to: p1)
      return
    }
    let phi = angle * .pi / 180
    let cosPhi = cos(phi)
    let sinPhi = sin(phi)
    let dx = (p0.x - p1.x) / 2
    let dy = (p0.y - p1.y) / 2
    let x1 = cosPhi * dx + sinPhi * dy
    let y1 = -sinPhi * dx + cosPhi * dy
    let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
    if lambda > 1 {
      rx *= sqrt(lambda)
      ry *= sqrt(lambda)
    }
    let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
    let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
    var factor = sqrt(max(0, num / den))
    if large == sweep {
      factor = -factor
    }
    let cx1 = factor * rx * y1 / ry
    let cy1 = -factor * ry * x1 / rx
    let cx = cosPhi * cx1 - sinPhi * cy1 + (p0.x + p1.x) / 2
    let cy = sinPhi * cx1 + cosPhi * cy1 + (p0.y + p1.y) / 2
    let theta1 = atan2((y1 - cy1) / ry, (x1 - cx1) / rx)
    var delta = atan2((-y1 - cy1) / ry, (-x1 - cx1) / rx) - theta1
    if sweep, delta < 0 {
      delta += 2 * .pi
    } else if !sweep, delta > 0 {
      delta -= 2 * .pi
    }
    let segments = max(1, Int(ceil(abs(delta) / (.pi / 2))))
    let step = delta / CGFloat(segments)
    let k = 4 / 3 * tan(step / 4)
    var theta = theta1
    func point(_ t: CGFloat) -> CGPoint {
      CGPoint(
        x: cx + rx * cos(t) * cosPhi - ry * sin(t) * sinPhi,
        y: cy + rx * cos(t) * sinPhi + ry * sin(t) * cosPhi
      )
    }
    func derivative(_ t: CGFloat) -> CGPoint {
      CGPoint(
        x: -rx * sin(t) * cosPhi - ry * cos(t) * sinPhi,
        y: -rx * sin(t) * sinPhi + ry * cos(t) * cosPhi
      )
    }
    for _ in 0..<segments {
      let next = theta + step
      let a = point(theta)
      let b = point(next)
      let da = derivative(theta)
      let db = derivative(next)
      path.addCurve(
        to: b,
        control1: CGPoint(x: a.x + k * da.x, y: a.y + k * da.y),
        control2: CGPoint(x: b.x - k * db.x, y: b.y - k * db.y)
      )
      theta = next
    }
  }
}
