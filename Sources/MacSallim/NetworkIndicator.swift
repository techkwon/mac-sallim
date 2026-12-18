import AppKit

/// 메뉴 막대의 Wi-Fi 표시기: 신호 칸과 지금 받는/보내는 속도. 누르면 전력 패널이 이 자리에서 열린다.
final class NetworkIndicator: NSObject {
    static let autosaveName = "MacSallimNetwork"

    var onClick: ((NSView) -> Void)?
    private var item: NSStatusItem?
    private var timer: Timer?
    private let monitor = NetworkMonitor()
    private var lastKey = ""

    var isEnabled: Bool { item != nil }
    var frameDescription: String {
        guard let f = item?.button?.window?.frame else { return "" }
        return "x=\(Int(f.minX)) w=\(Int(f.width))"
    }

    func setEnabled(_ on: Bool, seedPosition: Double) {
        if on {
            guard item == nil else { return }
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
                button.setAccessibilityLabel("Wi-Fi 속도")
            }
            item = it
            lastKey = ""
            _ = monitor.read()   // 첫 측정은 기준만 잡는다
            let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
            t.tolerance = 0.3
            RunLoop.main.add(t, forMode: .common)
            timer = t
            refresh()
        } else {
            timer?.invalidate(); timer = nil
            if let it = item { NSStatusBar.system.removeStatusItem(it) }
            item = nil
        }
    }

    @objc private func clicked() {
        if let button = item?.button { onClick?(button) }
    }

    private func refresh() {
        guard let button = item?.button else { return }
        let w = monitor.read()
        let down = Self.compact(w.downBps), up = Self.compact(w.upBps)
        let key = "\(w.powerOn)|\(w.connected)|\(w.bars)"
        defer { lastKey = key }
        button.toolTip = tooltip(w)
        guard key != lastKey else { return }
        button.image = Self.glyph(w, down: down, up: up)
    }

    private func tooltip(_ w: WiFiReading) -> String {
        !w.powerOn ? "Wi-Fi 꺼짐" : (w.connected
            ? "\(w.name ?? "Wi-Fi") · 신호 \(w.quality) (\(w.rssi)dBm) · 링크 \(Int(w.linkMbps))Mbps\n받는 속도 \(WiFiReading.speed(w.downBps)) · 보내는 속도 \(WiFiReading.speed(w.upBps))"
            : "Wi-Fi 연결 안 됨")
    }

    /// 좁은 자리에 맞춘 속도 표기(bit/s): 850K, 1.2M, 45M, 1.2G
    static func compact(_ bps: Double) -> String {
        if bps >= 1_000_000_000 { return String(format: "%.1fG", bps / 1_000_000_000) }
        if bps >= 10_000_000 { return String(format: "%.0fM", bps / 1_000_000) }
        if bps >= 1_000_000 { return String(format: "%.1fM", bps / 1_000_000) }
        if bps >= 1_000 { return String(format: "%.0fK", bps / 1_000) }
        return "0K"
    }

    /// 신호 상태 색(파스텔): 좋음 파랑, 보통 노랑, 약함 복숭아, 끊김 분홍빛 빨강
    static func color(_ w: WiFiReading) -> NSColor? {
        guard w.powerOn else { return nil }
        guard w.connected else { return Pastel.coral }
        switch w.bars {
        case 3...: return Pastel.blue
        case 2: return Pastel.yellow
        default: return Pastel.peach
        }
    }

    /// 기본 Wi-Fi 아이콘만 그린다. 색이 신호 상태이고(좋음 파랑, 보통 노랑, 약함 복숭아, 끊김 분홍빛 빨강),
    /// 칸 수가 신호 세기다. 속도는 도움말 풍선과 패널에 나온다.
    static func glyph(_ w: WiFiReading, down: String, up: String) -> NSImage {
        let tint = color(w) ?? NSColor.labelColor.withAlphaComponent(0.45)
        let config = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
        let symbol: NSImage? = w.connected
            ? NSImage(systemSymbolName: "wifi", variableValue: Double(w.bars) / 4, accessibilityDescription: nil)?.withSymbolConfiguration(config)
            : NSImage(systemSymbolName: "wifi.slash", accessibilityDescription: nil)?.withSymbolConfiguration(config)
        let image = symbol ?? NSImage(size: NSSize(width: 18, height: 14))
        image.isTemplate = false
        return image
    }
}
