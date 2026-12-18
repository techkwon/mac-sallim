import CoreWLAN
import Foundation

/// Wi-Fi 연결 상태와 지금 오가는 속도
struct WiFiReading {
    var powerOn = false
    var connected = false
    /// 네트워크 이름. macOS 는 위치 권한이 없는 앱에 이름을 주지 않으므로 없을 수 있다.
    var name: String?
    /// 신호 세기(dBm). −50 근처면 아주 좋고 −80 아래면 약하다.
    var rssi = 0
    var noise = 0
    /// 공유기와 맺은 링크 속도(Mbps). 낼 수 있는 최대치에 가깝다.
    var linkMbps = 0.0
    var band = ""
    var channel = 0
    /// 지금 실제로 받는/보내는 속도(bit/s)
    var downBps = 0.0
    var upBps = 0.0

    /// 0~4 칸
    var bars: Int {
        guard connected else { return 0 }
        switch rssi {
        case (-55)...: return 4
        case (-67)...: return 3
        case (-75)...: return 2
        default: return 1
        }
    }

    var quality: String {
        switch bars {
        case 4: return "아주 좋음"
        case 3: return "좋음"
        case 2: return "보통"
        case 1: return "약함"
        default: return ""
        }
    }

    static func speed(_ bps: Double) -> String {
        if bps >= 1_000_000 { return String(format: bps >= 100_000_000 ? "%.0f Mbps" : "%.1f Mbps", bps / 1_000_000) }
        if bps >= 1_000 { return String(format: "%.0f Kbps", bps / 1_000) }
        return "0 Kbps"
    }
}

final class NetworkMonitor {
    private var lastIn: UInt32 = 0
    private var lastOut: UInt32 = 0
    private var lastTime: Date?
    private var lastInterface = ""

    func read() -> WiFiReading {
        var r = WiFiReading()
        guard let wifi = CWWiFiClient.shared().interface() else { return r }
        r.powerOn = wifi.powerOn()
        r.rssi = wifi.rssiValue()
        r.noise = wifi.noiseMeasurement()
        r.linkMbps = wifi.transmitRate()
        r.name = wifi.ssid()
        r.connected = r.powerOn && (r.linkMbps > 0 || r.rssi != 0)
        if let ch = wifi.wlanChannel() {
            r.channel = ch.channelNumber
            switch ch.channelBand {
            case .band2GHz: r.band = "2.4GHz"
            case .band5GHz: r.band = "5GHz"
            case .band6GHz: r.band = "6GHz"
            default: r.band = ""
            }
        }
        if let name = wifi.interfaceName, let counters = Self.byteCounters(interface: name) {
            let now = Date()
            if let t = lastTime, lastInterface == name {
                let dt = now.timeIntervalSince(t)
                if dt > 0.2 {
                    // 카운터가 32비트라 넘치면 0 으로 돌아간다. 넘침을 감안한 뺄셈을 쓴다.
                    r.downBps = Double(counters.inBytes &- lastIn) * 8 / dt
                    r.upBps = Double(counters.outBytes &- lastOut) * 8 / dt
                }
            }
            lastIn = counters.inBytes
            lastOut = counters.outBytes
            lastTime = now
            lastInterface = name
        }
        if let bars = Simulation.wifiBars {
            r.connected = bars > 0
            r.rssi = [0, -82, -72, -62, -50][max(0, min(4, bars))]
        }
        return r
    }

    /// 다음 측정이 긴 간격의 평균이 되지 않게 기준을 지운다(패널을 닫을 때)
    func reset() { lastTime = nil }

    private static func byteCounters(interface: String) -> (inBytes: UInt32, outBytes: UInt32)? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let p = cursor {
            defer { cursor = p.pointee.ifa_next }
            guard let addr = p.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  String(cString: p.pointee.ifa_name) == interface, let data = p.pointee.ifa_data else { continue }
            let d = data.assumingMemoryBound(to: if_data.self).pointee
            return (d.ifi_ibytes, d.ifi_obytes)
        }
        return nil
    }
}
