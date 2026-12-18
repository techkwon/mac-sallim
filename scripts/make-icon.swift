// 맥살림 앱 아이콘을 그려 Resources/AppIcon.icns 로 만든다.
// 쓰는 법: swift scripts/make-icon.swift  (저장소 맨 위 폴더에서)
// 그림은 전부 여기서 직접 그린다: 파스텔 바탕 위에 초승달과 별.
import AppKit

func drawIcon(size s: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s), pixelsHigh: Int(s),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: s, height: s)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // 바탕: 맥 아이콘 비율의 둥근 사각형(가장자리 여백 약 10%)
    let inset = s * 0.1
    let body = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    let top = NSColor(calibratedRed: 0.80, green: 0.76, blue: 0.96, alpha: 1)     // 연보라
    let bottom = NSColor(calibratedRed: 1.00, green: 0.84, blue: 0.74, alpha: 1)  // 살구
    NSGradient(starting: bottom, ending: top)!.draw(in: shape, angle: 90)

    // 초승달: 큰 원에서 오른쪽 위로 비켜 난 원을 뺀다
    let c = NSPoint(x: s * 0.46, y: s * 0.47)
    let r = s * 0.25
    let cutR = r * 0.86
    let cutC = NSPoint(x: c.x + r * 0.46, y: c.y + r * 0.34)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03,
                  color: CGColor(red: 0.45, green: 0.38, blue: 0.62, alpha: 0.28))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    ctx.setBlendMode(.destinationOut)
    ctx.fillEllipse(in: CGRect(x: cutC.x - cutR, y: cutC.y - cutR, width: cutR * 2, height: cutR * 2))
    ctx.endTransparencyLayer()
    ctx.restoreGState()

    // 별: 네 갈래 반짝임 둘
    func sparkle(_ p: NSPoint, _ size: CGFloat) {
        let path = NSBezierPath()
        let k = size * 0.22
        path.move(to: NSPoint(x: p.x, y: p.y + size))
        path.curve(to: NSPoint(x: p.x + size, y: p.y), controlPoint1: NSPoint(x: p.x + k, y: p.y + k), controlPoint2: NSPoint(x: p.x + k, y: p.y + k))
        path.curve(to: NSPoint(x: p.x, y: p.y - size), controlPoint1: NSPoint(x: p.x + k, y: p.y - k), controlPoint2: NSPoint(x: p.x + k, y: p.y - k))
        path.curve(to: NSPoint(x: p.x - size, y: p.y), controlPoint1: NSPoint(x: p.x - k, y: p.y - k), controlPoint2: NSPoint(x: p.x - k, y: p.y - k))
        path.curve(to: NSPoint(x: p.x, y: p.y + size), controlPoint1: NSPoint(x: p.x - k, y: p.y + k), controlPoint2: NSPoint(x: p.x - k, y: p.y + k))
        path.fill()
    }
    NSColor(calibratedRed: 1.0, green: 0.97, blue: 0.80, alpha: 1).setFill()
    sparkle(NSPoint(x: s * 0.685, y: s * 0.665), s * 0.085)
    sparkle(NSPoint(x: s * 0.755, y: s * 0.47), s * 0.042)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let fm = FileManager.default
let iconset = fm.temporaryDirectory.appendingPathComponent("MacSallim-\(ProcessInfo.processInfo.processIdentifier).iconset")
try? fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let png = drawIcon(size: CGFloat(px)).representation(using: .png, properties: [:])!
    try! png.write(to: iconset.appendingPathComponent("icon_\(name).png"))
}
try? fm.createDirectory(atPath: "Resources", withIntermediateDirectories: true)
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
try? fm.removeItem(at: iconset)
print(p.terminationStatus == 0 ? "Resources/AppIcon.icns" : "iconutil 실패")
