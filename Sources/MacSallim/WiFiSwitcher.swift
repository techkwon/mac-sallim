import CoreLocation
import CoreWLAN
import Foundation

/// 우선 Wi-Fi(예: 휴대폰 핫스팟)가 보이면 그쪽으로 옮긴다.
/// macOS 는 위치 권한이 있는 앱에만 Wi-Fi 이름을 알려 주므로, 이 기능을 켤 때만 위치 권한을 요청한다.
final class WiFiSwitcher: NSObject, CLLocationManagerDelegate {
    enum State: String {
        case off = "꺼짐"
        case needsPermission = "위치 권한을 기다리는 중"
        case denied = "위치 권한이 없어 동작하지 않음"
        case watching = "찾는 중"
        case connected = "연결됨"
        case paused = "직접 다른 Wi-Fi 를 골라 잠시 쉼"
        case failed = "옮기지 못함"
    }

    private let manager = CLLocationManager()
    private var timer: Timer?
    private var busy = false
    private var wasOnPreferred = false
    private var pausedByUser = false
    private var lastAttempt: Date?
    private(set) var state: State = .off
    private(set) var lastMessage = ""
    var onChange: (() -> Void)?
    var preferred = ""

    override init() {
        super.init()
        manager.delegate = self
    }

    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            state = .needsPermission
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            state = .denied
        default:
            state = .watching
        }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
        check()
        onChange?()
    }

    func stop() {
        timer?.invalidate(); timer = nil
        state = .off
        pausedByUser = false
        onChange?()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard timer != nil else { return }
        check()
    }

    private func set(_ s: State, _ message: String = "") {
        guard s != state || message != lastMessage else { return }
        state = s
        lastMessage = message
        onChange?()
    }

    private func check() {
        guard !preferred.isEmpty, !busy else { return }
        switch manager.authorizationStatus {
        case .notDetermined: set(.needsPermission); return
        case .denied, .restricted: set(.denied); return
        default: break
        }
        guard let wifi = CWWiFiClient.shared().interface(), wifi.powerOn() else { set(.watching); return }
        let current = wifi.ssid()
        if current == preferred {
            wasOnPreferred = true
            pausedByUser = false
            set(.connected)
            return
        }
        let name = preferred
        let leftPreferred = wasOnPreferred
        wasOnPreferred = false
        busy = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = (try? wifi.scanForNetworks(withName: name))?.contains { $0.rssiValue > -80 } ?? false
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                guard found else {
                    // 안 보이면 '직접 고름' 표시를 지운다. 다음에 보이면 다시 옮긴다.
                    self.pausedByUser = false
                    self.set(.watching)
                    return
                }
                // 우선 Wi-Fi 가 보이는데 방금까지 거기 있다가 다른 곳에 있다면 사용자가 직접 고른 것이다. 싸우지 않는다.
                if leftPreferred && current != nil { self.pausedByUser = true }
                if self.pausedByUser { self.set(.paused); return }
                if let last = self.lastAttempt, Date().timeIntervalSince(last) < 120 { return }
                self.lastAttempt = Date()
                self.join(name, interface: wifi.interfaceName ?? "en0")
            }
        }
    }

    private func join(_ name: String, interface: String) {
        busy = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            // 저장된 네트워크는 비밀번호 없이 붙는다(비밀번호는 키체인에 있고 앱은 건드리지 않는다)
            let result = runCommand("/usr/sbin/networksetup", ["-setairportnetwork", interface, name])
            let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if result.status == 0 && output.isEmpty {
                    self.set(.connected, "\(name)(으)로 옮겼어요.")
                } else {
                    self.set(.failed, output.isEmpty ? "옮기지 못했어요." : output)
                }
            }
        }
    }
}
