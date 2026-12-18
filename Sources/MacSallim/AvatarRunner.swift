import AppKit
import QuartzCore

/// 메뉴 막대에서 달리는 캐릭터. CPU 를 많이 쓸수록 빨리 달린다.
/// 그림은 `~/Library/Application Support/MacSallim/Avatars/<이름>/` 안의 PNG 들(이름순)이 한 캐릭터가 된다.
final class AvatarRunner: NSObject {
    static let autosaveName = "MacSallimAvatar"
    static let builtInName = "기본 (살림이)"

    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacSallim/Avatars", isDirectory: true)
    }

    /// (버튼, 오른쪽 클릭인가)
    var onClick: ((NSView, Bool) -> Void)?
    private let badgeLayer = CALayer()
    private var badgeSymbol = ""
    private var item: NSStatusItem?
    private var frames: [NSImage] = []
    /// 그림을 넘기는 레이어. 넘기는 일은 화면 서버가 하므로 앱은 CPU 를 거의 쓰지 않는다.
    private let spriteLayer = CALayer()
    private var layerSpeed: Float = 1
    private var cpuTimer: Timer?
    private(set) var cpuPercent = 0.0
    private(set) var currentName = ""

    var isEnabled: Bool { item != nil }

    /// 폴더에 있는 캐릭터 이름들
    static func available() -> [String] {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dirs = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return dirs.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && !loadFrames($0).isEmpty }
            .map(\.lastPathComponent).sorted()
    }

    private static func loadFrames(_ dir: URL) -> [NSImage] {
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["png", "gif", "jpg", "jpeg", "tiff", "pdf"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return files.compactMap { url -> NSImage? in
            guard let image = NSImage(contentsOf: url), let rep = image.representations.first,
                  rep.pixelsHigh > 0 || image.size.height > 0 else { return nil }
            // 메뉴 막대 높이에 맞춘다(세로 18pt, 가로는 비율대로)
            let w = CGFloat(rep.pixelsWide > 0 ? rep.pixelsWide : Int(image.size.width))
            let h = CGFloat(rep.pixelsHigh > 0 ? rep.pixelsHigh : Int(image.size.height))
            image.size = NSSize(width: min(60, (18 * w / h).rounded()), height: 18)
            return image
        }
    }

    /// 앱에 들어 있는 기본 캐릭터: 통통 튀는 둥근 물방울(직접 그린다)
    private static func builtInFrames() -> [NSImage] {
        (0..<8).map { i in
            let t = Double(i) / 8 * 2 * .pi
            let hop = max(0, sin(t))               // 0~1: 뛰어오른 높이
            let squash = max(0, -sin(t)) * 0.22    // 땅에 닿을 때 납작해진다
            let image = NSImage(size: NSSize(width: 24, height: 18), flipped: false) { _ in
                let w = 13.0 * (1 + squash), h = 12.0 * (1 - squash)
                let x = 12 - w / 2 + cos(t) * 1.2, y = 1.0 + hop * 4.5
                NSColor.black.withAlphaComponent(0.18 * (1 - hop * 0.6)).setFill()
                NSBezierPath(ovalIn: NSRect(x: 12 - 5 * (1 - hop * 0.4), y: 0.2, width: 10 * (1 - hop * 0.4), height: 2)).fill()
                let body = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: w / 2, yRadius: h / 2)
                Pastel.blue.blended(withFraction: 0.5 + 0.5 * sin(t), of: Pastel.lavender)?.setFill()
                body.fill()
                NSColor.white.withAlphaComponent(0.55).setFill()
                NSBezierPath(ovalIn: NSRect(x: x + w * 0.2, y: y + h * 0.62, width: w * 0.28, height: h * 0.2)).fill()
                Pastel.ink.setFill()
                let eyeY = y + h * 0.42
                NSBezierPath(ovalIn: NSRect(x: x + w * 0.52, y: eyeY, width: 1.9, height: 2.2)).fill()
                NSBezierPath(ovalIn: NSRect(x: x + w * 0.78, y: eyeY, width: 1.9, height: 2.2)).fill()
                Pastel.pink.setFill()
                NSBezierPath(ovalIn: NSRect(x: x + w * 0.36, y: eyeY - 2, width: 2.4, height: 1.4)).fill()
                return true
            }
            image.isTemplate = false
            return image
        }
    }

    private static func rasterize(_ image: NSImage) -> NSImage {
        let scale: CGFloat = 2
        let size = image.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return image }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size)
        out.addRepresentation(rep)
        out.isTemplate = image.isTemplate
        return out
    }

    /// name 이 빈 문자열이면 끈다
    func show(_ name: String, seedPosition: Double) {
        guard !name.isEmpty else { hide(); return }
        var loaded = name == Self.builtInName ? Self.builtInFrames() : Self.loadFrames(Self.folder.appendingPathComponent(name))
        if loaded.isEmpty { loaded = Self.builtInFrames() }
        // 그릴 때마다 PNG 를 다시 풀지 않게, 화면 배율에 맞춘 비트맵으로 미리 그려 둔다
        frames = loaded.map(Self.rasterize)
        currentName = name
        if item == nil {
            let key = "NSStatusItem Preferred Position \(Self.autosaveName)"
            if UserDefaults.standard.object(forKey: key) == nil {
                UserDefaults.standard.set(seedPosition, forKey: key)
            }
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            it.autosaveName = Self.autosaveName
            if let button = it.button {
                button.target = self
                button.action = #selector(clicked)
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                button.imagePosition = .imageOnly
                button.setAccessibilityLabel("달리는 캐릭터")
            }
            item = it
            sampleCPU()
            let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.sampleCPU() }
            RunLoop.main.add(t, forMode: .common)
            cpuTimer = t
        }
        startAnimation()
    }

    func hide() {
        spriteLayer.removeAllAnimations()
        spriteLayer.removeFromSuperlayer()
        badgeLayer.removeFromSuperlayer()
        cpuTimer?.invalidate(); cpuTimer = nil
        if let it = item { NSStatusBar.system.removeStatusItem(it) }
        item = nil
        currentName = ""
    }

    @objc private func clicked() {
        guard let button = item?.button else { return }
        let event = NSApp.currentEvent
        let right = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        onClick?(button, right)
    }

    /// 기준 속도(1배)는 초당 4장. 레이어의 speed 를 바꿔 빠르기를 조절한다.
    private func startAnimation() {
        guard let button = item?.button, let first = frames.first else { return }
        let size = first.size
        // 자리만 잡는 투명 그림
        button.image = NSImage(size: size)
        button.wantsLayer = true
        let cgFrames = frames.compactMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        spriteLayer.removeAllAnimations()
        spriteLayer.contentsGravity = .resizeAspect
        spriteLayer.contentsScale = 2
        spriteLayer.contents = cgFrames.first
        if spriteLayer.superlayer !== button.layer { button.layer?.addSublayer(spriteLayer) }
        layoutSprite()
        DispatchQueue.main.async { [weak self] in self?.layoutSprite() }
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = cgFrames
        animation.calculationMode = .discrete
        animation.duration = Double(cgFrames.count) / 4
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        spriteLayer.add(animation, forKey: "run")
        applySpeed(force: true)
    }

    private func layoutSprite() {
        guard let button = item?.button, let size = frames.first?.size else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spriteLayer.frame = NSRect(x: (button.bounds.width - size.width) / 2, y: (button.bounds.height - size.height) / 2,
                                   width: size.width, height: size.height)
        spriteLayer.transform = Settings.avatarFlipped ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
        CATransaction.commit()
    }

    /// CPU 0% 에서 1배(초당 4장), 100% 에서 7.5배(초당 30장). "바쁠수록 느리게"면 반대.
    private func applySpeed(force: Bool = false) {
        var load = max(0, min(1, cpuPercent / 100))
        if Settings.avatarSlowUnderLoad { load = 1 - load }
        let target = Float(1 + 6.5 * pow(load, 0.7))
        guard force || abs(target - layerSpeed) / layerSpeed > 0.12 else { return }
        // 빠르기를 바꿔도 그림이 튀지 않게 지금 시각을 기준으로 다시 잡는다
        let now = CACurrentMediaTime()
        spriteLayer.timeOffset = spriteLayer.convertTime(now, from: nil)
        spriteLayer.beginTime = now
        spriteLayer.speed = target
        layerSpeed = target
        layoutSprite()
    }

    private let system = SystemMonitor()

    private func sampleCPU() {
        cpuPercent = system.cpu()
        item?.button?.toolTip = String(format: "CPU %.0f%%", cpuPercent)
        applySpeed()
    }

    var buttonView: NSView? { item?.button }

    /// 캐릭터 오른쪽 위에 작은 표식을 붙인다(화면 켜 두기 = 해, 덮개 모드 = 노트북). 빈 문자열이면 뗀다.
    func setBadge(_ symbol: String) {
        guard symbol != badgeSymbol || (!symbol.isEmpty && badgeLayer.superlayer == nil) else { return }
        badgeSymbol = symbol
        guard let button = item?.button, !symbol.isEmpty else { badgeLayer.removeFromSuperlayer(); return }
        let config = NSImage.SymbolConfiguration(pointSize: 8, weight: .heavy)
            .applying(NSImage.SymbolConfiguration(paletteColors: [Pastel.yellow]))
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let size = NSSize(width: 11, height: 11)
        let canvas = NSImage(size: size, flipped: false) { rect in
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(ovalIn: rect).fill()
            image.draw(in: rect.insetBy(dx: 1.6, dy: 1.6))
            return true
        }
        button.wantsLayer = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        badgeLayer.contents = canvas.cgImage(forProposedRect: nil, context: nil, hints: nil)
        badgeLayer.contentsScale = 2
        badgeLayer.frame = NSRect(x: button.bounds.width - size.width - 1, y: button.isFlipped ? 1 : button.bounds.height - size.height - 1,
                                  width: size.width, height: size.height)
        if badgeLayer.superlayer !== button.layer { button.layer?.addSublayer(badgeLayer) }
        badgeLayer.zPosition = 10
        CATransaction.commit()
    }

    /// 좌우 뒤집기·빠르기 방식 설정이 바뀌었을 때
    func applyOptions() {
        layoutSprite()
        applySpeed(force: true)
    }
}
