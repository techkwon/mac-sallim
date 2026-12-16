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
        return status
    }

    static func lidClosed() -> Bool {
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
    static var heatWarningAcknowledged: Bool {
        get { d.bool(forKey: "heatWarningAcknowledged") }
        set { d.set(newValue, forKey: "heatWarningAcknowledged") }
    }
}
