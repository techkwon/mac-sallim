import AppKit
import SwiftUI

/// 패널이 그리는 값
final class BatteryModel: ObservableObject {
    @Published var reading = BatteryReading()
    @Published var users: [EnergyUser] = []
    @Published var limit: Int?
    @Published var limitDisabled = false
    @Published var limits: [Int] = []
    var onSelectLimit: ((Int) -> Void)?
    var onSettings: (() -> Void)?
    var onToggleAwake: (() -> Void)?
    var onToggleLowPower: (() -> Void)?
    @Published var awake = false
    @Published var hiddenSections: Set<String> = []
    func shows(_ s: PanelSection) -> Bool { !hiddenSections.contains(s.rawValue) }
    @Published var system = SystemReading()
    /// 패널을 열 때마다 올라간다(여는 애니메이션을 다시 시작하는 신호)
    @Published var openTick = 0
    /// 패널이 화면에 있을 때만 움직임을 그린다
    @Published var visible = false
    /// 여는 애니메이션 진행: 게이지 0→잔량, 막대 0→길이
    @Published var shownPercent: Double = 0
    @Published var barsIn = false
    @Published var wifi = WiFiReading()
    /// 최근 받는/보내는 속도(bit/s), 오래된 것부터
    @Published var downHistory: [Double] = []
    @Published var upHistory: [Double] = []

    func replay() {
        shownPercent = 0
        barsIn = false
        withAnimation(.easeOut(duration: 1.1)) { shownPercent = Double(reading.percent) }
        withAnimation(.spring(response: 0.7, dampingFraction: 0.75).delay(0.25)) { barsIn = true }
    }

    func pushNetwork(_ w: WiFiReading) {
        wifi = w
        downHistory.append(w.downBps)
        upHistory.append(w.upBps)
        if downHistory.count > 40 { downHistory.removeFirst(downHistory.count - 40) }
        if upHistory.count > 40 { upHistory.removeFirst(upHistory.count - 40) }
    }

    /// 지금 지켜지는 한도(임시 해제 중이면 100)
    var effectiveLimit: Int { limitDisabled ? 100 : (limit ?? 100) }

    var stateText: String {
        let r = reading
        var s: String
        if r.isCharging {
            s = "충전 중"
        } else if r.onAC {
            if r.percent >= 100 { s = "전원 연결 · 가득 참" }
            else if effectiveLimit < 100, r.percent >= effectiveLimit - 1, r.percent <= effectiveLimit + 1 { s = "전원 연결 · 한도 \(effectiveLimit)%에서 멈춤" }
            else if effectiveLimit < 100, r.percent > effectiveLimit { s = "전원 연결 · 한도 \(effectiveLimit)%보다 높아 충전 안 함" }
            else { s = "전원 연결 · 충전 안 함" }
        } else {
            s = "배터리 사용 중"
        }
        if r.lowPowerMode { s += " · 저전력 모드" }
        return s
    }

    var timeText: String {
        let r = reading
        if r.isCharging {
            if effectiveLimit < 100 {
                if let m = r.minutesToLimit(effectiveLimit) { return "한도 \(effectiveLimit)%까지 약 \(Self.duration(m))" }
                return "한도 \(effectiveLimit)%까지 시간 계산 중"
            }
            if let m = r.minutesToFull { return "100%까지 약 \(Self.duration(m))" }
            return "100%까지 시간 계산 중"
        }
        if !r.onAC || r.batteryWatts < -1 {
            if let m = r.minutesToEmpty { return "지금처럼 쓰면 약 \(Self.duration(m)) 남음" }
            return "남은 시간 계산 중"
        }
        return "충전기 전력으로 동작 중"
    }

    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)분" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)시간" : "\(h)시간 \(m)분"
    }

    static func watts(_ w: Double) -> String {
        abs(w) >= 10 ? String(format: "%.0fW", abs(w)) : String(format: "%.1fW", abs(w))
    }
}

/// 파스텔 색
enum Pastel {
    static let green = NSColor(srgbRed: 0.63, green: 0.90, blue: 0.70, alpha: 1)
    static let teal = NSColor(srgbRed: 0.60, green: 0.86, blue: 0.84, alpha: 1)
    static let yellow = NSColor(srgbRed: 1.00, green: 0.89, blue: 0.58, alpha: 1)
    static let peach = NSColor(srgbRed: 1.00, green: 0.79, blue: 0.63, alpha: 1)
    static let pink = NSColor(srgbRed: 1.00, green: 0.68, blue: 0.72, alpha: 1)
    static let coral = NSColor(srgbRed: 0.98, green: 0.60, blue: 0.60, alpha: 1)
    static let blue = NSColor(srgbRed: 0.66, green: 0.82, blue: 1.00, alpha: 1)
    static let lavender = NSColor(srgbRed: 0.79, green: 0.74, blue: 1.00, alpha: 1)
    /// 파스텔 바탕 위 글자색
    static let ink = NSColor(srgbRed: 0.16, green: 0.17, blue: 0.24, alpha: 0.92)
}

enum BatteryPalette {
    /// 저전력 모드 노란색, 충전 중 녹색, 20% 이하 분홍빛 빨강, 그 밖에는 nil(글자색).
    /// 저전력 모드에서 충전 중이면 노란색에 번개가 붙는다(번개는 glyph 가 따로 그린다).
    static func accent(_ r: BatteryReading) -> NSColor? {
        if r.lowPowerMode { return Pastel.yellow }
        if r.isCharging { return Pastel.green }
        if r.percent <= 20, !r.onAC { return Pastel.coral }
        return nil
    }
}

/// 메뉴 막대의 배터리 표시기와, 누르면 뜨는 패널
final class BatteryIndicator: NSObject, NSPopoverDelegate {
    static let autosaveName = "MacSallimBattery"

    let model = BatteryModel()
    var limitProvider: (() -> (limit: Int?, disabled: Bool))?

    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var slowTimer: Timer?
    private var fastTimer: Timer?
    private var netTimer: Timer?
    private var topBusy = false
    private let network = NetworkMonitor()
    private let system = SystemMonitor()

    var isEnabled: Bool { item != nil }
    var isPanelOpen: Bool { popover.isShown }
    var frameDescription: String {
        guard let f = item?.button?.window?.frame else { return "" }
        return "x=\(Int(f.minX)) w=\(Int(f.width))"
    }

    override init() {
        super.init()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: BatteryPanel(model: model))
        NotificationCenter.default.addObserver(self, selector: #selector(powerStateChanged),
                                               name: .NSProcessInfoPowerStateDidChange, object: nil)
    }

    func setEnabled(_ on: Bool, seedPosition: Double) {
        if on {
            guard item == nil else { return }
            // 없앴다 다시 만들면 저장된 자리가 지워지므로, 만들기 전에 매번 자리를 다시 적어 둔다.
            let key = "NSStatusItem Preferred Position \(Self.autosaveName)"
            if UserDefaults.standard.object(forKey: key) == nil {
                UserDefaults.standard.set(seedPosition, forKey: key)
            }
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            it.autosaveName = Self.autosaveName
            if let button = it.button {
                button.target = self
                button.action = #selector(clicked)
                button.imagePosition = .imageOnly
                button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                button.setAccessibilityLabel("배터리")
            }
            item = it
            let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in self?.refresh() }
            t.tolerance = 5
            RunLoop.main.add(t, forMode: .common)
            slowTimer = t
            refresh()
        } else {
            if popover.isShown { popover.performClose(nil) }
            slowTimer?.invalidate(); slowTimer = nil
            if let it = item { NSStatusBar.system.removeStatusItem(it) }
            item = nil
        }
    }

    @objc private func powerStateChanged() {
        DispatchQueue.main.async { self.refresh() }
    }

    func refresh() {
        guard item != nil || popover.isShown else { return }
        let r = BatteryMonitor.read()
        model.reading = r
        if let p = limitProvider?() {
            model.limit = p.limit
            model.limitDisabled = p.disabled
        }
        guard let button = item?.button else { return }
        button.image = Self.glyph(r)
        button.title = ""
        button.toolTip = model.stateText
    }

    /// 둥근 글꼴
    static func roundedFont(_ size: CGFloat, _ weight: NSFont.Weight = .bold) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if let d = base.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: size) { return f }
        return base
    }

    /// 배터리 그림: macOS 기본 배터리와 같은 크기(몸통 22.5×11.5pt). 몸통 안에 잔량 숫자를 넣는다.
    /// 채움은 상태 색(충전 녹색, 저전력 노란색, 부족 분홍빛 빨강).
    static func glyph(_ r: BatteryReading) -> NSImage {
        let size = NSSize(width: 26, height: 13)
        let image = NSImage(size: size, flipped: false) { _ in
            let dark = NSAppearance.current.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let ink = NSColor.labelColor
            let accent = BatteryPalette.accent(r)
            let body = NSRect(x: 0.25, y: 0.75, width: 22.5, height: 11.5)
            let bodyPath = NSBezierPath(roundedRect: body, xRadius: 3.6, yRadius: 3.6)

            ink.withAlphaComponent(0.28).setFill()
            bodyPath.fill()
            ink.withAlphaComponent(0.45).setFill()
            NSBezierPath(roundedRect: NSRect(x: 23.6, y: 4.5, width: 1.6, height: 4), xRadius: 0.8, yRadius: 0.8).fill()

            let fraction = max(0.08, min(1, CGFloat(r.percent) / 100))
            let fillRect = NSRect(x: body.minX, y: body.minY, width: body.width * fraction, height: body.height)
            NSGraphicsContext.saveGraphicsState()
            bodyPath.addClip()
            (accent ?? ink).setFill()
            fillRect.fill()
            NSGraphicsContext.restoreGraphicsState()

            let text = "\(r.percent)" as NSString
            let font = roundedFont(r.percent >= 100 ? 7.6 : 9, .heavy)
            let textSize = text.size(withAttributes: [.font: font])
            let boltWidth: CGFloat = r.isCharging ? 4.6 : 0
            let startX = body.midX - (textSize.width + boltWidth) / 2
            let origin = NSPoint(x: startX, y: body.midY - textSize.height / 2 + 0.2)
            let onFill: NSColor = accent != nil ? Pastel.ink : (dark ? NSColor.black.withAlphaComponent(0.85) : .white)
            func drawContent(_ color: NSColor) {
                text.draw(at: origin, withAttributes: [.font: font, .foregroundColor: color])
                guard r.isCharging else { return }
                let x = startX + textSize.width + 0.3, c = body.midY
                let bolt = NSBezierPath()
                bolt.move(to: NSPoint(x: x + 2.8, y: c + 3.8))
                bolt.line(to: NSPoint(x: x, y: c - 0.6))
                bolt.line(to: NSPoint(x: x + 1.9, y: c - 0.6))
                bolt.line(to: NSPoint(x: x + 1.3, y: c - 3.8))
                bolt.line(to: NSPoint(x: x + 4.1, y: c + 0.6))
                bolt.line(to: NSPoint(x: x + 2.2, y: c + 0.6))
                bolt.close()
                color.setFill()
                bolt.fill()
            }
            NSGraphicsContext.saveGraphicsState()
            bodyPath.addClip()
            NSBezierPath(rect: fillRect).addClip()
            drawContent(onFill)
            NSGraphicsContext.restoreGraphicsState()
            NSGraphicsContext.saveGraphicsState()
            bodyPath.addClip()
            NSBezierPath(rect: NSRect(x: fillRect.maxX, y: body.minY, width: body.maxX - fillRect.maxX, height: body.height)).addClip()
            drawContent(ink)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = false
        return image
    }

    // MARK: 패널

    @objc private func clicked() { togglePanel() }

    /// anchor 가 없으면 배터리 표시기 아래에 연다
    func togglePanel(anchor: NSView? = nil) {
        guard let button = anchor ?? item?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        model.openTick += 1
        model.visible = true
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        refresh()
        popover.contentViewController?.view.window?.makeKey()
        model.downHistory = []
        model.upHistory = []
        network.reset()
        model.wifi = network.read()
        model.system = system.read()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            self?.refresh()
            self?.sampleEnergyUsers()
            if let self { self.model.system = self.system.read() }
        }
        let net = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.model.pushNetwork(self.network.read())
        }
        RunLoop.main.add(net, forMode: .common)
        netTimer = net
        RunLoop.main.add(t, forMode: .common)
        fastTimer = t
        sampleEnergyUsers()
    }

    func closePanel() {
        if popover.isShown { popover.performClose(nil) }
    }

    func popoverDidClose(_ notification: Notification) {
        model.visible = false
        fastTimer?.invalidate()
        fastTimer = nil
        netTimer?.invalidate()
        netTimer = nil
    }

    private func sampleEnergyUsers() {
        guard !topBusy else { return }
        topBusy = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let users = BatteryMonitor.topEnergyUsers()
            DispatchQueue.main.async {
                self?.topBusy = false
                if !users.isEmpty { self?.model.users = users }
            }
        }
    }
}

// MARK: - 패널 화면

/// 출렁이는 물결. level 0~1 이 수면 높이.
private struct Wave: Shape {
    var level: CGFloat
    var phase: CGFloat
    var amplitude: CGFloat

    var animatableData: CGFloat {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let baseline = rect.height * (1 - level)
        p.move(to: CGPoint(x: 0, y: rect.height))
        p.addLine(to: CGPoint(x: 0, y: baseline))
        var x: CGFloat = 0
        while x <= rect.width {
            let y = baseline + sin(x / rect.width * 2 * .pi + phase) * amplitude
            p.addLine(to: CGPoint(x: x, y: y))
            x += 2
        }
        p.addLine(to: CGPoint(x: rect.width, y: rect.height))
        p.closeSubpath()
        return p
    }
}

/// 숫자가 올라가며 바뀌는 글자
private struct CountingText: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View {
        Text("\(Int(value.rounded()))")
            .font(.system(size: 30, weight: .heavy, design: .rounded).monospacedDigit())
    }
}

/// 물이 찬 원형 게이지: 물결, 바깥 고리, 충전 중 올라가는 방울
private struct LiquidGauge: View {
    let time: Double
    let percent: Int
    let shown: Double          // 0~100, 여는 동안 0 에서 올라온다
    let limit: Int
    let colors: [Color]
    let charging: Bool

    var body: some View {
        let level = CGFloat(shown / 100)
        ZStack {
            Circle().fill(Color.primary.opacity(0.07))
            // 물결 두 겹
            Wave(level: level, phase: CGFloat(time * 1.6), amplitude: 3.2)
                .fill(LinearGradient(colors: [colors[0].opacity(0.55), colors[1].opacity(0.75)], startPoint: .top, endPoint: .bottom))
            Wave(level: level, phase: CGFloat(-time * 2.3 + 1.7), amplitude: 2.4)
                .fill(LinearGradient(colors: [colors[0].opacity(0.85), colors[1]], startPoint: .top, endPoint: .bottom))
            // 충전 중이면 방울이 올라간다
            if charging {
                Canvas { ctx, size in
                    for i in 0..<7 {
                        let seed = Double(i) * 1.37
                        let cycle = (time * (0.25 + 0.06 * Double(i % 3)) + seed).truncatingRemainder(dividingBy: 1)
                        let x = size.width * (0.2 + 0.6 * (sin(seed * 5.1) * 0.5 + 0.5)) + sin(time * 2 + seed) * 2.5
                        let y = size.height * (1 - cycle * Double(level))
                        let r = 1.4 + Double(i % 3)
                        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                 with: .color(.white.opacity(0.55 * (1 - cycle))))
                    }
                }
            }
            VStack(spacing: -3) {
                CountingText(value: shown)
                Text("%").font(.system(size: 11, weight: .bold, design: .rounded)).opacity(0.75)
            }
            .foregroundStyle(.primary)
            .shadow(color: Color(nsColor: .windowBackgroundColor).opacity(0.7), radius: 3)
        }
        .clipShape(Circle())
        .overlay(
            // 바깥 고리: 잔량만큼 돈다
            ZStack {
                Circle().stroke(Color.primary.opacity(0.1), lineWidth: 5)
                Circle().trim(from: 0, to: level)
                    .stroke(AngularGradient(colors: [colors[0], colors[1], colors[0]], center: .center,
                                            angle: .degrees(time * 40)),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: colors[1].opacity(charging ? 0.5 + 0.35 * sin(time * 3) : 0.35), radius: charging ? 7 : 4)
                if limit < 100 {
                    // 충전 한도 눈금
                    Capsule().fill(Color.primary)
                        .frame(width: 2.5, height: 10)
                        .offset(y: -57)
                        .rotationEffect(.degrees(Double(limit) / 100 * 360))
                }
            }
            .padding(-7)
        )
        .frame(width: 100, height: 100)
        .padding(8)
    }
}

/// 전력이 흐르는 길: 점들이 흐르는 방향으로 달린다. 전력이 클수록 빠르다.
private struct FlowLink: View {
    let time: Double
    /// 1 오른쪽으로, -1 왼쪽으로, 0 흐름 없음
    let direction: Int
    let watts: Double
    let tint: Color

    var body: some View {
        Canvas { ctx, size in
            let y = size.height / 2
            var line = Path()
            line.move(to: CGPoint(x: 1, y: y))
            line.addLine(to: CGPoint(x: size.width - 1, y: y))
            ctx.stroke(line, with: .color(.primary.opacity(0.12)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: direction == 0 ? [2, 4] : []))
            guard direction != 0 else { return }
            let speed = 0.7 + min(abs(watts), 80) / 35
            let count = 3
            for i in 0..<count {
                var t = (time * speed + Double(i) / Double(count)).truncatingRemainder(dividingBy: 1)
                if direction < 0 { t = 1 - t }
                let x = 1 + (size.width - 2) * t
                let fade = sin(t * .pi)
                // 꼬리
                for k in 1...4 {
                    let tx = x - CGFloat(direction) * CGFloat(k) * 2.2
                    guard tx > 0, tx < size.width else { continue }
                    let r = 2.2 - Double(k) * 0.35
                    ctx.fill(Path(ellipseIn: CGRect(x: tx - r, y: y - r, width: r * 2, height: r * 2)),
                             with: .color(tint.opacity(0.35 * fade / Double(k))))
                }
                ctx.fill(Path(ellipseIn: CGRect(x: x - 5, y: y - 5, width: 10, height: 10)), with: .color(tint.opacity(0.22 * fade)))
                ctx.fill(Path(ellipseIn: CGRect(x: x - 2.8, y: y - 2.8, width: 5.6, height: 5.6)), with: .color(tint.opacity(0.5 + 0.5 * fade)))
            }
        }
        .frame(width: 30, height: 24)
    }
}

private struct FlowNode: View {
    let symbol: String
    let title: String
    let value: String
    let detail: String
    var dimmed = false
    var tint: Color = .primary
    /// 0 이면 빛나지 않는다. 0~1 로 테두리가 숨 쉬듯 밝아진다.
    var glow: Double = 0

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(tint)
                .frame(height: 24)
                .scaleEffect(1 + 0.06 * glow)
            Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
            Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.primary.opacity(0.06))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(0.15 + 0.55 * glow), lineWidth: 1.2))
                .shadow(color: tint.opacity(0.45 * glow), radius: 8)
        )
        .opacity(dimmed ? 0.45 : 1)
    }
}

/// 뒤에서 천천히 떠다니는 빛. 흐림 필터 대신 원형 그라데이션을 써서 가볍게 그린다.
private struct Aurora: View {
    let time: Double
    let colors: [Color]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let a = time * (0.22 + 0.07 * Double(i)) + Double(i) * 2.1
                    Circle()
                        .fill(RadialGradient(colors: [colors[i % 2].opacity(0.30), colors[i % 2].opacity(0)],
                                             center: .center, startRadius: 0, endRadius: 120))
                        .frame(width: 240, height: 240)
                        .position(x: geo.size.width * (0.5 + 0.38 * cos(a)), y: 70 + 46 * sin(a * 1.3))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct BatteryPanel: View {
    @ObservedObject var model: BatteryModel
    /// 상태 색 두 가지(그라데이션용)
    private var colors: [Color] {
        let r = model.reading
        if r.isCharging { return [Color(nsColor: Pastel.green), Color(nsColor: Pastel.teal)] }
        if r.lowPowerMode { return [Color(nsColor: Pastel.yellow), Color(nsColor: Pastel.peach)] }
        if r.percent <= 20, !r.onAC { return [Color(nsColor: Pastel.pink), Color(nsColor: Pastel.coral)] }
        return [Color(nsColor: Pastel.blue), Color(nsColor: Pastel.lavender)]
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !model.visible)) { timeline in
            content(time: timeline.date.timeIntervalSinceReferenceDate)
        }
        .frame(width: 340)
        .onAppear { model.replay() }
        .onChange(of: model.openTick) { _ in model.replay() }
        .onChange(of: model.reading.percent) { value in
            withAnimation(.easeInOut(duration: 0.8)) { model.shownPercent = Double(value) }
        }
    }

    @ViewBuilder
    private func content(time: Double) -> some View {
        let r = model.reading
        let pulse = 0.5 + 0.5 * sin(time * 3)
        VStack(alignment: .leading, spacing: 13) {
            // 잔량과 상태
            HStack(spacing: 12) {
                LiquidGauge(time: time, percent: r.percent, shown: model.shownPercent, limit: model.effectiveLimit,
                            colors: colors, charging: r.isCharging)
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.stateText).font(.system(size: 14, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(model.timeText).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 5) {
                        if r.isCharging { chip("bolt.fill", "충전 중", colors[1]) }
                        if r.lowPowerMode { chip("leaf.fill", "저전력", Color(nsColor: Pastel.yellow)) }
                        if let w = r.adapterWatts { chip("powerplug.fill", "\(w)W", Color.secondary.opacity(0.5)) }
                    }
                }
            }

            // 전력 흐름
            if model.shows(.flow) {
            HStack(spacing: 0) {
                FlowNode(symbol: "powerplug.fill", title: "충전기",
                         value: r.onAC ? BatteryModel.watts(r.inputWatts ?? 0) : "—",
                         detail: r.onAC ? (r.adapterWatts.map { "최대 \($0)W" } ?? "연결됨") : "연결 안 됨",
                         dimmed: !r.onAC, tint: r.onAC ? Color(nsColor: Pastel.green) : .primary)
                FlowLink(time: time, direction: (r.inputWatts ?? 0) > 0.5 ? 1 : 0, watts: r.inputWatts ?? 0, tint: Color(nsColor: Pastel.green))
                FlowNode(symbol: "laptopcomputer", title: "맥",
                         value: BatteryModel.watts(r.systemWatts ?? 0), detail: "지금 쓰는 전력", tint: colors[0])
                FlowLink(time: time, direction: r.batteryWatts > 0.5 ? 1 : (r.batteryWatts < -0.5 ? -1 : 0),
                         watts: r.batteryWatts, tint: Color(nsColor: r.batteryWatts > 0 ? Pastel.green : Pastel.peach))
                FlowNode(symbol: r.isCharging ? "battery.100.bolt" : "battery.75", title: "배터리",
                         value: BatteryModel.watts(r.batteryWatts),
                         detail: r.batteryWatts > 0.5 ? "충전되는 중" : (r.batteryWatts < -0.5 ? "쓰는 중" : "쉬는 중"),
                         tint: colors[1], glow: r.isCharging ? pulse : 0)
            }
            }

            // 전기를 많이 쓰는 앱
            if model.shows(.apps) {
            VStack(alignment: .leading, spacing: 5) {
                Text("전기를 많이 쓰는 앱").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                if model.users.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(0..<3, id: \.self) { i in
                            Circle().fill(Color.secondary)
                                .frame(width: 5, height: 5)
                                .opacity(0.3 + 0.7 * max(0, sin(time * 4 - Double(i) * 0.9)))
                        }
                        Text("재는 중").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .frame(height: 19 * 5, alignment: .top)
                } else {
                    let top = max(model.users.map(\.score).max() ?? 1, 1)
                    ForEach(Array(model.users.enumerated()), id: \.element.name) { index, u in
                        HStack(spacing: 8) {
                            Text(u.name).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                                .frame(width: 128, alignment: .leading)
                            GeometryReader { geo in
                                let width = max(4, geo.size.width * CGFloat(u.score / top)) * (model.barsIn ? 1 : 0.02)
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.06))
                                    Capsule()
                                        .fill(LinearGradient(colors: [Color(nsColor: Pastel.peach), Color(nsColor: Pastel.pink)], startPoint: .leading, endPoint: .trailing))
                                        .frame(width: width)
                                        .overlay(alignment: .leading) {
                                            // 막대 위를 지나가는 빛
                                            let sweep = (time * 0.6 + Double(index) * 0.17).truncatingRemainder(dividingBy: 1)
                                            Capsule().fill(Color.white.opacity(0.45))
                                                .frame(width: 14)
                                                .blur(radius: 3)
                                                .offset(x: (width + 14) * sweep - 14)
                                        }
                                        .clipShape(Capsule())
                                }
                                .frame(height: 7)
                                .frame(maxHeight: .infinity, alignment: .center)
                                .animation(.spring(response: 0.6, dampingFraction: 0.8), value: u.score)
                            }
                            Text(String(format: "%.0f", u.score))
                                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                                .frame(width: 30, alignment: .trailing)
                        }
                        .frame(height: 15)
                    }
                }
            }

            }
            if model.shows(.system) { systemSection() }

            if model.shows(.wifi) { wifiSection(time: time) }

            // 충전 한도
            if !model.limits.isEmpty, model.shows(.limit) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.limitDisabled ? "충전 한도 (지금은 임시 해제: 가득 충전)" : "충전 한도")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        ForEach(model.limits, id: \.self) { value in
                            let selected = !model.limitDisabled && model.limit == value
                            Button {
                                model.onSelectLimit?(value)
                            } label: {
                                Text("\(value)%")
                                    .font(.system(size: 12, weight: selected ? .bold : .regular).monospacedDigit())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7)
                                            .fill(selected
                                                  ? AnyShapeStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                                  : AnyShapeStyle(Color.primary.opacity(0.07)))
                                    )
                                    .foregroundStyle(selected ? Color(nsColor: Pastel.ink) : Color.primary)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .animation(.easeInOut(duration: 0.25), value: model.limit)
                }
            }

            Divider()
            HStack {
                if let h = r.healthPercent { Text("배터리 건강 \(h)%") }
                if let c = r.cycleCount { Text("· 충전 \(c)회") }
                Spacer()
            }
            .font(.system(size: 10)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Button {
                    model.onToggleLowPower?()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: r.lowPowerMode ? "leaf.fill" : "leaf").font(.system(size: 10))
                        Text(r.lowPowerMode ? "저전력 모드 켜짐" : "저전력 모드").font(.system(size: 11, weight: .semibold))
                            .lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(r.lowPowerMode ? Color(nsColor: Pastel.yellow) : Color.primary.opacity(0.09)))
                    .foregroundStyle(r.lowPowerMode ? Color(nsColor: Pastel.ink) : Color.primary)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Button {
                    model.onToggleAwake?()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: model.awake ? "sun.max.fill" : "moon.zzz").font(.system(size: 10))
                        Text(model.awake ? "화면 켜 두는 중" : "화면 켜 두기").font(.system(size: 11, weight: .semibold))
                            .lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(model.awake ? Color(nsColor: Pastel.yellow) : Color.primary.opacity(0.09)))
                    .foregroundStyle(model.awake ? Color(nsColor: Pastel.ink) : Color.primary)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    model.onSettings?()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "gearshape.fill").font(.system(size: 10))
                        Text("설정").font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.09)))
                    .foregroundStyle(.primary)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Aurora(time: time, colors: colors))
    }

    // 시스템: CPU, 메모리, 저장 공간
    @ViewBuilder
    private func systemSection() -> some View {
        let sys = model.system
        HStack(spacing: 8) {
            meter("cpu", "CPU", String(format: "%.0f%%", sys.cpuPercent), sys.cpuPercent / 100, Color(nsColor: Pastel.coral))
            meter("memorychip", "메모리", String(format: "%.0f%%", sys.memoryPercent), sys.memoryPercent / 100, Color(nsColor: Pastel.lavender))
            meter("internaldrive", "남은 공간", String(format: "%.0fGB", sys.diskFreeGB), sys.diskPercentUsed / 100, Color(nsColor: Pastel.teal))
        }
    }

    private func meter(_ symbol: String, _ title: String, _ value: String, _ fraction: Double, _ tint: Color) -> some View {
        HStack(spacing: 7) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.1), lineWidth: 4)
                Circle().trim(from: 0, to: max(0.02, min(1, fraction)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.6, dampingFraction: 0.8), value: fraction)
                Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
                Text(value).font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
            }
            Spacer(minLength: 0)
        }
        .padding(7)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
    }

    // Wi-Fi: 연결 상태, 신호, 지금 오가는 속도
    @ViewBuilder
    private func wifiSection(time: Double) -> some View {
        let w = model.wifi
        let tint = Color(nsColor: Pastel.blue)
        VStack(alignment: .leading, spacing: 7) {
            Text("Wi-Fi").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                // 신호 칸: 연결돼 있으면 안쪽부터 물결치듯 밝아진다
                Canvas { ctx, size in
                    let origin = CGPoint(x: size.width / 2, y: size.height - 4)
                    ctx.fill(Path(ellipseIn: CGRect(x: origin.x - 2.4, y: origin.y - 2.4, width: 4.8, height: 4.8)),
                             with: .color(w.connected ? tint : .secondary.opacity(0.4)))
                    for i in 1...3 {
                        var arc = Path()
                        arc.addArc(center: origin, radius: CGFloat(i) * 6.5, startAngle: .degrees(-135), endAngle: .degrees(-45), clockwise: false)
                        let lit = w.bars > i
                        let wave = 0.65 + 0.35 * sin(time * 4 - Double(i) * 0.9)
                        ctx.stroke(arc, with: .color(lit ? tint.opacity(wave) : .secondary.opacity(0.22)),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    }
                }
                .frame(width: 34, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(!w.powerOn ? "Wi-Fi 꺼짐" : (w.connected ? (w.name ?? "연결됨") : "연결 안 됨"))
                        .font(.system(size: 13, weight: .bold)).lineLimit(1)
                    if w.connected {
                        Text("신호 \(w.quality) (\(w.rssi)dBm) · 링크 \(Int(w.linkMbps))Mbps\(w.band.isEmpty ? "" : " · \(w.band)")")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            if w.connected {
                HStack(spacing: 10) {
                    speedTile("arrow.down", "받는 속도", w.downBps, model.downHistory, tint, time)
                    speedTile("arrow.up", "보내는 속도", w.upBps, model.upHistory, Color(nsColor: Pastel.lavender), time)
                }
            }
        }
    }

    private func speedTile(_ symbol: String, _ title: String, _ bps: Double, _ history: [Double],
                           _ tint: Color, _ time: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 9, weight: .heavy)).foregroundStyle(tint)
                    .offset(y: bps > 20_000 ? CGFloat(sin(time * 6)) * (symbol == "arrow.down" ? 1.5 : -1.5) : 0)
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Text(WiFiReading.speed(bps)).font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
            // 최근 40초 그래프
            Canvas { ctx, size in
                guard history.count > 1 else { return }
                let top = max(history.max() ?? 1, 50_000)
                let step = size.width / CGFloat(39)
                let offset = CGFloat(40 - history.count) * step
                var line = Path()
                for (i, v) in history.enumerated() {
                    let p = CGPoint(x: offset + CGFloat(i) * step, y: size.height - 1 - (size.height - 3) * CGFloat(v / top))
                    if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
                }
                var area = line
                area.addLine(to: CGPoint(x: size.width, y: size.height))
                area.addLine(to: CGPoint(x: offset, y: size.height))
                area.closeSubpath()
                ctx.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.45), tint.opacity(0.02)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                ctx.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                if let last = history.last {
                    let p = CGPoint(x: size.width, y: size.height - 1 - (size.height - 3) * CGFloat(last / top))
                    let r = 2.5 + 1.5 * (0.5 + 0.5 * sin(time * 5))
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - r - 1, y: p.y - r, width: r * 2, height: r * 2)), with: .color(tint.opacity(0.35)))
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 2, width: 4, height: 4)), with: .color(tint))
                }
            }
            .frame(height: 26)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
    }

    private func chip(_ symbol: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            Text(text).font(.system(size: 10.5, weight: .semibold))
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.55)))
        .foregroundStyle(.primary)
    }
}
