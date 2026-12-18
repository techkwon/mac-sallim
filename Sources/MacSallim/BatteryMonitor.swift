import Foundation
import IOKit

/// 배터리와 충전기의 지금 값. 모두 IORegistry 의 AppleSmartBattery 에서 읽는다(권한 필요 없음).
struct BatteryReading {
    var percent = 0
    var isCharging = false
    var onAC = false
    var lowPowerMode = false
    /// 충전기가 낼 수 있는 최대 와트
    var adapterWatts: Int?
    /// 충전기에서 들어오는 전력(W)
    var inputWatts: Double?
    /// 맥이 쓰는 전력(W)
    var systemWatts: Double?
    /// 배터리로 들어가면 +, 배터리에서 나오면 − (W)
    var batteryWatts: Double = 0
    var minutesToFull: Int?
    var minutesToEmpty: Int?
    var cycleCount: Int?
    /// 설계 용량 대비 지금 최대 용량(%)
    var healthPercent: Int?
    var rawCurrent: Int?
    var rawMax: Int?
    var amperage: Int = 0

    /// 한도(%)까지 남은 시간(분). 지금 충전 전류로 어림한다.
    func minutesToLimit(_ limit: Int) -> Int? {
        guard isCharging, amperage > 0, let cur = rawCurrent, let max = rawMax else { return nil }
        let target = Double(max) * Double(limit) / 100
        let left = target - Double(cur)
        guard left > 0 else { return nil }
        return Int((left / Double(amperage) * 60).rounded())
    }
}

struct EnergyUser: Identifiable {
    let id = UUID()
    let name: String
    /// top 의 POWER 값(활성 상태 보기의 '에너지 영향'과 같은 상대 점수. 와트가 아니다)
    let score: Double
}

enum BatteryMonitor {
    static func read() -> BatteryReading {
        var r = BatteryReading()
        r.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return r }
        defer { IOObjectRelease(service) }
        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let d = unmanaged?.takeRetainedValue() as? [String: Any] else { return r }

        func int(_ dict: [String: Any], _ key: String) -> Int? {
            // 음수가 부호 없는 64비트로 들어오는 값이 있어 비트 그대로 옮긴다
            guard let n = dict[key] as? NSNumber else { return nil }
            return Int(truncatingIfNeeded: n.int64Value)
        }
        r.percent = int(d, "CurrentCapacity") ?? 0
        r.isCharging = (d["IsCharging"] as? Bool) ?? false
        r.onAC = (d["ExternalConnected"] as? Bool) ?? false
        r.cycleCount = int(d, "CycleCount")
        r.amperage = int(d, "Amperage") ?? 0
        let millivolts = int(d, "Voltage") ?? 0
        r.batteryWatts = Double(r.amperage) * Double(millivolts) / 1_000_000

        if let t = int(d, "AvgTimeToFull"), t > 0, t < 65535 { r.minutesToFull = t }
        if let t = int(d, "AvgTimeToEmpty"), t > 0, t < 65535 { r.minutesToEmpty = t }

        if let adapter = d["AdapterDetails"] as? [String: Any], let w = int(adapter, "Watts"), w > 0, r.onAC {
            r.adapterWatts = w
        }
        if let t = d["PowerTelemetryData"] as? [String: Any] {
            if let v = int(t, "SystemPowerIn") { r.inputWatts = Double(v) / 1000 }
            if let v = int(t, "SystemLoad") { r.systemWatts = Double(v) / 1000 }
            if let v = int(t, "BatteryPower") { r.batteryWatts = Double(v) / 1000 }
        }
        // 전원이 빠져 있으면 배터리는 충전될 수 없다. 뽑은 직후 측정값이 잠깐 양수로 남는 경우를 바로잡는다.
        if !r.onAC, r.batteryWatts > 0 { r.batteryWatts = -r.batteryWatts }
        if let b = d["BatteryData"] as? [String: Any] {
            r.rawCurrent = int(b, "AppleRawCurrentCapacity")
            r.rawMax = int(b, "AppleRawMaxCapacity")
            if let max = r.rawMax, let design = int(b, "DesignCapacity"), design > 0 {
                r.healthPercent = min(100, Int((Double(max) / Double(design) * 100).rounded()))
            }
        }
        if Simulation.isActive {
            if let v = Simulation.onAC { r.onAC = v; if !v { r.isCharging = false } }
            if let v = Simulation.batteryPercent { r.percent = v }
        }
        if let v = Simulation.charging { r.isCharging = v; if v { r.onAC = true } }
        if let v = Simulation.lowPower { r.lowPowerMode = v }
        return r
    }

    /// 전기를 많이 쓰는 프로세스. `top` 을 두 번 샘플링해 둘째 표본을 쓴다(약 1초 걸리므로 배경 큐에서 부른다).
    static func topEnergyUsers(count: Int = 5) -> [EnergyUser] {
        let out = runCommand("/usr/bin/top", ["-l", "2", "-n", "\(count + 6)", "-o", "power", "-stats", "pid,power"]).output
        guard let last = out.components(separatedBy: "PID").last else { return [] }
        var rows: [(pid: String, score: Double)] = []
        for line in last.split(separator: "\n").dropFirst() {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2, let score = Double(parts[1]), score >= 0.1 else { continue }
            rows.append((String(parts[0]).trimmingCharacters(in: CharacterSet(charactersIn: "*-+")), score))
        }
        guard !rows.isEmpty else { return [] }
        // top 은 이름을 16자에서 자르므로 이름은 ps 로 다시 읽는다
        let ps = runCommand("/bin/ps", ["-o", "pid=,comm=", "-p", rows.map(\.pid).joined(separator: ",")]).output
        var names: [String: String] = [:]
        for line in ps.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let space = t.firstIndex(of: " ") else { continue }
            let path = String(t[t.index(after: space)...]).trimmingCharacters(in: .whitespaces)
            names[String(t[..<space])] = (path as NSString).lastPathComponent
        }
        // 같은 이름의 프로세스(도우미 여러 개)는 하나로 합친다
        var users: [EnergyUser] = []
        for row in rows {
            guard let name = names[row.pid], name != "top" else { continue }
            if let i = users.firstIndex(where: { $0.name == name }) {
                users[i] = EnergyUser(name: name, score: users[i].score + row.score)
            } else {
                users.append(EnergyUser(name: name, score: row.score))
            }
        }
        return Array(users.sorted { $0.score > $1.score }.prefix(count))
    }
}
