import Foundation
import IOKit
import IOKit.ps

// MARK: - 경로

enum Paths {
    static let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("MacSallim", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    /// 덮개 모드가 SleepDisabled 를 바꿔 둔 동안에만 있는 표식 파일. 내용은 바꾸기 전 값("0"/"1").
    static let lidMarker = supportDir.appendingPathComponent("lid-active").path
    static let statusFile = supportDir.appendingPathComponent("status.json")
    static let sudoersFile = "/private/etc/sudoers.d/macsallim-lid"
    /// 앱 이름이 ‘밤샘’이던 때 설치한 도우미. 허용하는 명령이 같아 그대로 쓴다.
    static let legacySudoersFile = "/private/etc/sudoers.d/bamsaem-lid"
    static let daemonFile = "/Library/LaunchDaemons/com.techkwon.macsallim.resetsleep.plist"
}

// MARK: - 외부 명령

struct ShellResult {
    let status: Int32
    let output: String
}

@discardableResult
func runCommand(_ path: String, _ arguments: [String]) -> ShellResult {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return ShellResult(status: -1, output: "\(error)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return ShellResult(status: p.terminationStatus, output: String(data: data, encoding: .utf8) ?? "")
}

// MARK: - 시험용 모의 입력

/// 안전장치를 실제 상황 없이 시험하기 위한 모의 입력. `MacSallim --sim lid=closed,ac=off,battery=5` 로 넣고
/// `--sim clear` 로 지운다. 센서 값만 바꿔치기하고, 그 뒤의 판단과 pmset 변경은 실제로 일어난다.
enum Simulation {
    static var lidClosed: Bool?
    static var onAC: Bool?
    static var batteryPercent: Int?
    static var thermalSerious: Bool?
    /// 배터리 표시기 화면 시험용
    static var charging: Bool?
    static var lowPower: Bool?
    /// Wi-Fi 신호 칸(0 = 끊김) 화면 시험용
    static var wifiBars: Int?
    /// true 면 `pmset sleepnow` 를 실제로 부르지 않고 횟수만 센다
    static var drySleep = false
    static var sleepRequests = 0

    static var isActive: Bool {
        lidClosed != nil || onAC != nil || batteryPercent != nil || thermalSerious != nil || drySleep
    }

    static func clear() {
        lidClosed = nil; onAC = nil; batteryPercent = nil; thermalSerious = nil
        charging = nil; lowPower = nil; wifiBars = nil
        drySleep = false; sleepRequests = 0
    }

    /// "lid=closed,ac=off,battery=5,thermal=serious,sleep=dry" 형식
    static func apply(_ spec: String) {
        if spec == "clear" { clear(); return }
        for pair in spec.split(separator: ",") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            switch (kv[0], kv[1]) {
            case ("lid", "closed"): lidClosed = true
            case ("lid", "open"): lidClosed = false
            case ("lid", "real"): lidClosed = nil
            case ("ac", "on"): onAC = true
            case ("ac", "off"): onAC = false
            case ("ac", "real"): onAC = nil
            case ("battery", "real"): batteryPercent = nil
            case ("battery", let v): batteryPercent = Int(v)
            case ("thermal", "serious"): thermalSerious = true
            case ("thermal", "normal"): thermalSerious = false
            case ("thermal", "real"): thermalSerious = nil
            case ("charging", "on"): charging = true
            case ("charging", "off"): charging = false
            case ("charging", "real"): charging = nil
            case ("lowpower", "on"): lowPower = true
            case ("lowpower", "off"): lowPower = false
            case ("lowpower", "real"): lowPower = nil
            case ("wifi", "real"): wifiBars = nil
            case ("wifi", let v): wifiBars = Int(v)
            case ("sleep", "dry"): drySleep = true
            case ("sleep", "real"): drySleep = false
            default: break
            }
        }
    }

    static var summary: String {
        var parts: [String] = []
        if let v = lidClosed { parts.append("lid=\(v ? "closed" : "open")") }
        if let v = onAC { parts.append("ac=\(v ? "on" : "off")") }
        if let v = batteryPercent { parts.append("battery=\(v)") }
        if let v = thermalSerious { parts.append("thermal=\(v ? "serious" : "normal")") }
        if let v = charging { parts.append("charging=\(v ? "on" : "off")") }
        if let v = lowPower { parts.append("lowpower=\(v ? "on" : "off")") }
        if drySleep { parts.append("sleep=dry") }
        return parts.joined(separator: ",")
    }
}

// MARK: - 전원·덮개 상태

struct PowerStatus {
    var onAC: Bool
    var batteryPercent: Int?   // 배터리가 없는 맥은 nil
    var isCharging = false
}

enum SystemState {
    static func power() -> PowerStatus {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return PowerStatus(onAC: true, batteryPercent: nil)
        }
        let providing = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue() as String?
        var status = PowerStatus(onAC: providing != kIOPMBatteryPowerKey, batteryPercent: nil)
        let list = (IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]) ?? []
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  desc[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = desc[kIOPSCurrentCapacityKey] as? Int,
                  let max = desc[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            status.batteryPercent = Int((Double(current) / Double(max) * 100).rounded())
            status.isCharging = desc[kIOPSIsChargingKey] as? Bool ?? false
        }
        if let v = Simulation.onAC { status.onAC = v }
        if let v = Simulation.batteryPercent { status.batteryPercent = v }
        return status
    }

    static func thermalSerious() -> Bool {
        if let v = Simulation.thermalSerious { return v }
        return ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    static func lidClosed() -> Bool {
        if let v = Simulation.lidClosed { return v }
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let value = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
        return value as? Bool ?? false
    }

    /// `pmset -g` 의 SleepDisabled 값. 읽지 못하면 nil.
    static func sleepDisabled() -> Bool? {
        let result = runCommand("/usr/bin/pmset", ["-g"])
        guard result.status == 0 else { return nil }
        for line in result.output.split(separator: "\n") {
            // pmset 은 이름과 값을 탭으로 띄운다.
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.count >= 2, parts[0] == "SleepDisabled" { return parts[1] == "1" }
        }
        return false
    }
}

// MARK: - 설정

enum Settings {
    private static let d = UserDefaults.standard

    static func registerDefaults() {
        d.register(defaults: [
            "durationMinutes": 0,
            "customMinutes": 45,
            "batteryThreshold": 20,
            "acOnly": false,
            "leftClickToggles": true,
            "hotKeyEnabled": true,
            "hotKeyCode": 11,                 // B
            "hotKeyModifiers": 0x1900,        // ⌃⌥⌘ (Carbon: controlKey|optionKey|cmdKey)
            "hotKeyLabel": "B",
            "heatWarningAcknowledged": false,
            "keepEighty": false,
            "hideMenuBarIcons": false,
            "showBattery": true,
            "showNetwork": true,
            "avatarName": "",
            // 설명 풍선(도움말)이 뜨기까지의 시간(ms). 시스템 기본은 1초쯤이라 줄인다.
            "NSInitialToolTipDelay": 150,
            "avatarFlipped": false,
            "avatarAsMain": true,
            "panelHidden": [String](),
            "avatarSlowUnderLoad": false,
            "preferredWiFi": "",
            "autoSwitchWiFi": false,
        ])
    }

    /// 0 = 계속
    static var durationMinutes: Int {
        get { d.integer(forKey: "durationMinutes") }
        set { d.set(newValue, forKey: "durationMinutes") }
    }
    static var customMinutes: Int {
        get { d.integer(forKey: "customMinutes") }
        set { d.set(newValue, forKey: "customMinutes") }
    }
    static var batteryThreshold: Int {
        get { d.integer(forKey: "batteryThreshold") }
        set { d.set(newValue, forKey: "batteryThreshold") }
    }
    static var acOnly: Bool {
        get { d.bool(forKey: "acOnly") }
        set { d.set(newValue, forKey: "acOnly") }
    }
    static var leftClickToggles: Bool {
        get { d.bool(forKey: "leftClickToggles") }
        set { d.set(newValue, forKey: "leftClickToggles") }
    }
    static var hotKeyEnabled: Bool {
        get { d.bool(forKey: "hotKeyEnabled") }
        set { d.set(newValue, forKey: "hotKeyEnabled") }
    }
    static var hotKeyCode: Int {
        get { d.integer(forKey: "hotKeyCode") }
        set { d.set(newValue, forKey: "hotKeyCode") }
    }
    static var hotKeyModifiers: Int {
        get { d.integer(forKey: "hotKeyModifiers") }
        set { d.set(newValue, forKey: "hotKeyModifiers") }
    }
    static var hotKeyLabel: String {
        get { d.string(forKey: "hotKeyLabel") ?? "" }
        set { d.set(newValue, forKey: "hotKeyLabel") }
    }
    static var keepEighty: Bool {
        get { d.bool(forKey: "keepEighty") }
        set { d.set(newValue, forKey: "keepEighty") }
    }
    static var hideMenuBarIcons: Bool {
        get { d.bool(forKey: "hideMenuBarIcons") }
        set { d.set(newValue, forKey: "hideMenuBarIcons") }
    }
    /// 빈 문자열이면 달리는 캐릭터를 끈다
    static var avatarName: String {
        get { d.string(forKey: "avatarName") ?? "" }
        set { d.set(newValue, forKey: "avatarName") }
    }
    /// 캐릭터가 켜져 있으면 달 모양 대표 아이콘을 숨긴다
    static var avatarAsMain: Bool {
        get { d.bool(forKey: "avatarAsMain") }
        set { d.set(newValue, forKey: "avatarAsMain") }
    }
    /// 패널에서 끈 구역(PanelSection 의 rawValue)
    static var panelHidden: [String] {
        get { d.stringArray(forKey: "panelHidden") ?? [] }
        set { d.set(newValue, forKey: "panelHidden") }
    }
    static var avatarFlipped: Bool {
        get { d.bool(forKey: "avatarFlipped") }
        set { d.set(newValue, forKey: "avatarFlipped") }
    }
    static var avatarSlowUnderLoad: Bool {
        get { d.bool(forKey: "avatarSlowUnderLoad") }
        set { d.set(newValue, forKey: "avatarSlowUnderLoad") }
    }
    static var preferredWiFi: String {
        get { d.string(forKey: "preferredWiFi") ?? "" }
        set { d.set(newValue, forKey: "preferredWiFi") }
    }
    static var autoSwitchWiFi: Bool {
        get { d.bool(forKey: "autoSwitchWiFi") }
        set { d.set(newValue, forKey: "autoSwitchWiFi") }
    }
    static var showNetwork: Bool {
        get { d.bool(forKey: "showNetwork") }
        set { d.set(newValue, forKey: "showNetwork") }
    }
    static var showBattery: Bool {
        get { d.bool(forKey: "showBattery") }
        set { d.set(newValue, forKey: "showBattery") }
    }
    static var heatWarningAcknowledged: Bool {
        get { d.bool(forKey: "heatWarningAcknowledged") }
        set { d.set(newValue, forKey: "heatWarningAcknowledged") }
    }
}
