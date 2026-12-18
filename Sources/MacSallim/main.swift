import AppKit

let commandNotification = Notification.Name("com.techkwon.macsallim.command")
let knownCommands = ["awake-on", "awake-off", "awake-toggle", "lid-on", "lid-off", "all-off",
                     "charge-80", "charge-85", "charge-90", "charge-95", "charge-100", "keep80-on", "keep80-off",
                     "hide-on", "hide-off", "hide-sim-in", "hide-sim-out", "hide-sim-real", "login-on", "login-off", "battery-on", "battery-off", "battery-panel", "network-on", "network-off", "wifiswitch-on", "wifiswitch-off", "lowpower-on", "lowpower-off", "settings", "avatar-maker", "avatar-main-on", "avatar-main-off", "avatar-flip-on", "avatar-flip-off", "avatar-slow-on", "avatar-slow-off"]

// 명령줄 조작: 실행 중인 맥살림에 명령을 보낸다(스크립트·단축어용).
//   MacSallim --cmd awake-on|awake-off|awake-toggle|lid-on|lid-off|all-off
//   MacSallim --cmd charge-80|charge-100|keep80-on|keep80-off|hide-on|hide-off
//   MacSallim --drag <x1>,<x2>     메뉴 막대 아이콘을 ⌘-드래그(손쉬운 사용 권한 필요)
//   MacSallim --status
let arguments = CommandLine.arguments
if let i = arguments.firstIndex(of: "--cmd") {
    guard i + 1 < arguments.count, knownCommands.contains(arguments[i + 1]) else {
        print("usage: MacSallim --cmd " + knownCommands.joined(separator: "|"))
        exit(2)
    }
    DistributedNotificationCenter.default().postNotificationName(
        commandNotification, object: arguments[i + 1], userInfo: nil, deliverImmediately: true)
    // 알림이 실제로 나갈 시간을 준다.
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    exit(0)
}
if let i = arguments.firstIndex(of: "--drag") {
    let xs = i + 1 < arguments.count ? arguments[i + 1].split(separator: ",").compactMap { Double($0) } : []
    guard xs.count == 2 else { print("usage: MacSallim --drag <x1>,<x2>"); exit(2) }
    DistributedNotificationCenter.default().postNotificationName(
        commandNotification, object: "drag=\(xs[0]),\(xs[1])", userInfo: nil, deliverImmediately: true)
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    exit(0)
}
// 달리는 캐릭터 고르기: MacSallim --avatar <이름>  (빈 문자열이면 끈다)
if let i = arguments.firstIndex(of: "--avatar") {
    DistributedNotificationCenter.default().postNotificationName(
        commandNotification, object: "avatar=" + (i + 1 < arguments.count ? arguments[i + 1] : ""), userInfo: nil, deliverImmediately: true)
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    exit(0)
}
// 안전장치 시험: MacSallim --sim lid=closed,ac=off,battery=5,sleep=dry  /  --sim clear
if let i = arguments.firstIndex(of: "--sim") {
    guard i + 1 < arguments.count else { print("usage: MacSallim --sim lid=closed,ac=off,battery=5,thermal=serious,sleep=dry | clear"); exit(2) }
    DistributedNotificationCenter.default().postNotificationName(
        commandNotification, object: "sim=" + arguments[i + 1], userInfo: nil, deliverImmediately: true)
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    exit(0)
}
if arguments.contains("--status") {
    if let text = try? String(contentsOf: Paths.statusFile, encoding: .utf8) { print(text) } else { print("{}") }
    exit(0)
}

// 이미 떠 있으면 하나만 남긴다.
if let bundleID = Bundle.main.bundleIdentifier {
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    if !others.isEmpty { exit(0) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
