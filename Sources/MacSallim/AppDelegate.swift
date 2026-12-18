import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let awake = AwakeAssertion()
    private let lid = LidSleepBlocker()
    private let recorder = HotKeyRecorder()
    private let charge = ChargeLimiter()
    private let hider = MenuBarHider()
    private let batteryIndicator = BatteryIndicator()
    private var batteryItem: NSMenuItem!
    private let networkIndicator = NetworkIndicator()
    private var networkItem: NSMenuItem!
    private let avatar = AvatarRunner()
    private let avatarMenu = NSMenu()
    private var avatarItem: NSMenuItem!
    private let wifiSwitcher = WiFiSwitcher()
    private var wifiSwitchItem: NSMenuItem!
    private var wifiNameItem: NSMenuItem!
    private var lowPowerItem: NSMenuItem!
    private let windows = AuxWindows()
    static let avatarSeedPosition = 220.0
    static let networkSeedPosition = 150.0
    /// 배터리 표시기의 첫 자리: 앱 아이콘 바로 왼쪽(구분선보다는 오른쪽이라 숨김 대상이 아니다)
    static let batterySeedPosition = 70.0

    private var statusItem: NSStatusItem!
    private let menu = NSMenu()

    /// 사용자가 덮개 모드를 원한다(전원 어댑터 대기 중일 수도 있다)
    private var lidWanted = false
    private var deadline: Date?
    private var timer: Timer?
    private var tickCount = 0
    private var note: String?
    private var signalSources: [DispatchSourceSignal] = []
    private var didShutdown = false
    private var helperBusy = false
    private var housekeeping: Timer?
    private var mainMenuOpen = false
    private var chargeLimits: [Int] = []

    // 메뉴 항목
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let noteLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var awakeItem: NSMenuItem!
    private var lidItem: NSMenuItem!
    private let heatLine = NSMenuItem(title: "⚠︎ 덮개 모드 중엔 가방에 넣지 마세요 (과열 위험)", action: nil, keyEquivalent: "")
    private let batteryLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let chargeMenu = NSMenu()
    private var chargeItem: NSMenuItem!
    private var keepEightyItem: NSMenuItem!
    private var hideItem: NSMenuItem!
    private let hideHelpLine = NSMenuItem(title: "   숨길 아이콘을 ⌘-드래그로 ‹ 왼쪽에 놓으세요", action: nil, keyEquivalent: "")
    private let durationMenu = NSMenu()
    private let thresholdMenu = NSMenu()
    private var acOnlyItem: NSMenuItem!
    private var helperItem: NSMenuItem!
    private var clickItem: NSMenuItem!
    private var hotKeyItem: NSMenuItem!
    private var hotKeyClearItem: NSMenuItem!
    private var loginItem: NSMenuItem!

    private let durations: [(String, Int)] = [("계속", 0), ("15분", 15), ("30분", 30), ("1시간", 60), ("2시간", 120), ("5시간", 300)]
    private let thresholds = [10, 15, 20, 30, 40, 50]

    // MARK: - 시작과 끝

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.registerDefaults()

        // 새 아이콘은 원래 맨 왼쪽에 놓여, 메뉴 막대 숨김 앱(MenubarHider 등)이 있으면 처음부터 가려진다.
        // 켜짐/꺼짐을 늘 봐야 하므로 처음 한 번만 오른쪽(제어 센터 근처)에 놓는다. 그 뒤엔 ⌘-드래그한 자리를 기억한다.
        let positionKey = "NSStatusItem Preferred Position MacSallimIcon"
        if UserDefaults.standard.object(forKey: positionKey) == nil {
            UserDefaults.standard.set(30.0, forKey: positionKey)
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "MacSallimIcon"
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        chargeLimits = charge.availableLimits()
        buildMenu()

        batteryIndicator.limitProvider = { [weak self] in
            guard let self else { return (nil, false) }
            return (self.charge.currentLimit(), self.charge.isTemporarilyDisabled)
        }
        batteryIndicator.model.limits = chargeLimits.sorted()
        batteryIndicator.model.onSelectLimit = { [weak self] value in self?.setChargeLimit(value) }
        batteryIndicator.model.onSettings = { [weak self] in self?.showSettingsMenu() }
        batteryIndicator.setEnabled(Settings.showBattery, seedPosition: Self.batterySeedPosition)
        networkIndicator.onClick = { [weak self] view in self?.batteryIndicator.togglePanel(anchor: view) }
        networkIndicator.setEnabled(Settings.showNetwork, seedPosition: Self.networkSeedPosition)
        avatar.onClick = { [weak self] view, right in
            guard let self else { return }
            if right {
                self.batteryIndicator.closePanel()
                self.refresh()
                self.menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 6), in: view)
            } else {
                self.batteryIndicator.togglePanel(anchor: view)
            }
        }
        batteryIndicator.model.onToggleAwake = { [weak self] in self?.toggleAwake() }
        batteryIndicator.model.onToggleLowPower = { [weak self] in self?.toggleLowPower() }
        windows.prefs.setLowPower = { [weak self] in self?.setLowPower($0) }
        batteryIndicator.model.onToggleLid = { [weak self] in self?.toggleLid() }
        windows.prefs.toggleAwake = { [weak self] in self?.toggleAwake() }
        windows.prefs.toggleLid = { [weak self] in self?.toggleLid() }
        batteryIndicator.model.hiddenSections = Set(Settings.panelHidden)
        windows.prefs.setBattery = { [weak self] in self?.setBattery($0) }
        windows.prefs.setNetwork = { [weak self] in self?.setNetwork($0) }
        windows.prefs.setAvatar = { [weak self] in self?.setAvatar($0) }
        windows.prefs.setHide = { [weak self] in self?.setHide($0) }
        windows.prefs.setAvatarAsMain = { [weak self] on in
            Settings.avatarAsMain = on
            self?.refresh()
        }
        windows.prefs.setSection = { [weak self] section, on in
            var hidden = Set(Settings.panelHidden)
            if on { hidden.remove(section.rawValue) } else { hidden.insert(section.rawValue) }
            Settings.panelHidden = hidden.sorted()
            self?.batteryIndicator.model.hiddenSections = hidden
            self?.refresh()
        }
        windows.prefs.openMaker = { [weak self] in self?.openAvatarMaker() }
        windows.prefs.openMenu = { [weak self] in
            guard let self else { return }
            self.refresh()
            self.menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        windows.maker.onSaved = { [weak self] name in self?.setAvatar(name) }
        windows.maker.onDeleted = { [weak self] name in
            if Settings.avatarName == name { self?.setAvatar(AvatarRunner.builtInName) } else { self?.refresh() }
        }
        avatar.show(Settings.avatarName, seedPosition: Self.avatarSeedPosition)
        wifiSwitcher.onChange = { [weak self] in
            guard let self else { return }
            if !self.wifiSwitcher.lastMessage.isEmpty { self.note = self.wifiSwitcher.lastMessage }
            self.refresh()
        }
        wifiSwitcher.preferred = Settings.preferredWiFi
        if Settings.autoSwitchWiFi, !Settings.preferredWiFi.isEmpty { wifiSwitcher.start() }

        // 기능 4: 구분선은 앱 아이콘보다 왼쪽에 놓여야 앱 아이콘이 숨김 대상이 되지 않는다.
        MenuBarHider.seedPosition(Self.dividerSeedPosition, for: MenuBarHider.autosaveName)
        hider.holdExpanded = { [weak self] in self?.mainMenuOpen ?? false }
        hider.onDisableRequested = { [weak self] in self?.setHide(false) }
        if Settings.hideMenuBarIcons {
            if Self.legacyHiderRunning() {
                note = "기존 MenubarHider가 실행 중이라 메뉴 막대 숨기기를 켜지 않았어요."
            } else {
                hider.setEnabled(true)
            }
        }

        // 배터리 표시를 새로 고치고 ‘전원 연결 중 80% 유지’를 지키는 느린 타이머
        let hk = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            self?.enforceKeepEighty()
            self?.refresh()
        }
        hk.tolerance = 5
        RunLoop.main.add(hk, forMode: .common)
        housekeeping = hk
        enforceKeepEighty()

        // 지난번에 비정상 종료돼 잠자기 차단이 남아 있으면 되돌린다.
        if lid.isActive {
            if lid.deactivate() {
                note = "지난번 종료 때 남은 잠자기 차단을 원래대로 돌렸어요."
            } else {
                note = "잠자기 차단이 남아 있어요. 터미널에서 sudo pmset -a disablesleep 0 을 실행해 주세요."
            }
        }

        HotKey.shared.action = { [weak self] in self?.toggleAwake() }
        registerHotKey()

        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(handleCommand(_:)), name: commandNotification, object: nil,
            suspensionBehavior: .deliverImmediately)
        NotificationCenter.default.addObserver(
            self, selector: #selector(thermalChanged), name: ProcessInfo.thermalStateDidChangeNotification, object: nil)

        // kill(TERM) 등으로 끝날 때도 설정을 되돌린다.
        // 메뉴가 열려 있는 동안엔 메인 큐가 돌지 않으므로 별도 큐에서 처리한다(어서션은 종료와 함께 자동 해제).
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .global(qos: .userInitiated))
            source.setEventHandler {
                LidSleepBlocker().deactivate()
                try? FileManager.default.removeItem(at: Paths.statusFile)
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }

        // 아이콘이 메뉴 막대에 자리 잡은 뒤 상태 파일을 한 번 더 쓴다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refresh() }

        refresh()
    }

    /// 구분선이 처음 놓일 자리. 값이 클수록 왼쪽이다(앱 아이콘은 30).
    static let dividerSeedPosition: Double = 300

    static func legacyHiderRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.techkwon.menubarhider").isEmpty
    }

    func applicationWillTerminate(_ notification: Notification) {
        shutdown()
    }

    private func shutdown() {
        guard !didShutdown else { return }
        didShutdown = true
        awake.release()
        lidWanted = false
        lid.deactivate()
        try? FileManager.default.removeItem(at: Paths.statusFile)
    }

    // MARK: - 메뉴 구성

    private func item(_ title: String, _ action: Selector?, tag: Int = 0) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        i.tag = tag
        return i
    }

    private func buildMenu() {
        menu.delegate = self
        menu.autoenablesItems = false
        statusLine.isEnabled = false
        noteLine.isEnabled = false
        heatLine.isEnabled = false
        batteryLine.isEnabled = false
        hideHelpLine.isEnabled = false

        chargeItem = NSMenuItem(title: "충전 한도", action: nil, keyEquivalent: "")
        for limit in chargeLimits {
            chargeMenu.addItem(item("\(limit)%", #selector(selectChargeLimit(_:)), tag: limit))
        }
        chargeItem.submenu = chargeMenu
        keepEightyItem = item("전원 연결 중 80% 유지", #selector(toggleKeepEighty))
        hideItem = item("메뉴 막대 아이콘 숨기기", #selector(toggleHide))
        batteryItem = item("배터리 표시기 (누르면 전력 패널)", #selector(toggleBattery))
        networkItem = item("Wi-Fi 속도 표시기", #selector(toggleNetwork))
        lowPowerItem = item("저전력 모드", #selector(toggleLowPower))
        avatarItem = NSMenuItem(title: "달리는 캐릭터", action: nil, keyEquivalent: "")
        avatarItem.submenu = avatarMenu
        wifiSwitchItem = item("", #selector(toggleWiFiSwitch))
        wifiNameItem = item("우선 Wi-Fi 이름 정하기…", #selector(askPreferredWiFi))

        awakeItem = item("화면 켜 두기", #selector(toggleAwake))
        lidItem = item("덮개 닫아도 깨어 있기", #selector(toggleLid))

        let durationItem = NSMenuItem(title: "지속 시간", action: nil, keyEquivalent: "")
        for (title, minutes) in durations {
            durationMenu.addItem(item(title, #selector(selectDuration(_:)), tag: minutes))
        }
        durationMenu.addItem(.separator())
        durationMenu.addItem(item("직접 입력…", #selector(selectCustomDuration), tag: -1))
        durationItem.submenu = durationMenu

        let lidSettings = NSMenuItem(title: "덮개 모드 설정", action: nil, keyEquivalent: "")
        let lidMenu = NSMenu()
        acOnlyItem = item("전원 어댑터 연결 중에만", #selector(toggleACOnly))
        lidMenu.addItem(acOnlyItem)
        let thresholdItem = NSMenuItem(title: "배터리 하한 (덮개 닫힘 때 자동 끄기)", action: nil, keyEquivalent: "")
        for t in thresholds {
            thresholdMenu.addItem(item("\(t)%", #selector(selectThreshold(_:)), tag: t))
        }
        thresholdItem.submenu = thresholdMenu
        lidMenu.addItem(thresholdItem)
        lidMenu.addItem(.separator())
        helperItem = item("", #selector(toggleHelper))
        lidMenu.addItem(helperItem)
        lidSettings.submenu = lidMenu

        clickItem = item("아이콘 클릭으로 바로 켜고 끄기 (메뉴는 오른쪽 클릭)", #selector(toggleClickMode))
        hotKeyItem = item("", #selector(changeHotKey))
        hotKeyClearItem = item("전역 단축키 없애기", #selector(clearHotKey))
        loginItem = item("로그인 시 자동 실행", #selector(toggleLogin))

        for i in [statusLine, noteLine, .separator(),
                  awakeItem!, lidItem!, heatLine, .separator(),
                  durationItem, lidSettings, .separator(),
                  batteryLine, chargeItem!, keepEightyItem!, lowPowerItem!, batteryItem!, .separator(),
                  networkItem!, wifiSwitchItem!, wifiNameItem!, .separator(),
                  avatarItem!, .separator(),
                  hideItem!, hideHelpLine, .separator(),
                  clickItem!, hotKeyItem!, hotKeyClearItem!, loginItem!, .separator(),
                  item("설정…", #selector(showSettingsMenu)), item("맥살림 종료", #selector(quit))] {
            menu.addItem(i)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        mainMenuOpen = true
        refresh()
    }

    func menuDidClose(_ menu: NSMenu) {
        mainMenuOpen = false
        statusItem.menu = nil
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
            || event?.modifierFlags.contains(.option) == true
            || !Settings.leftClickToggles
        if wantsMenu {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
        } else {
            toggleAwake()
        }
    }

    // MARK: - 상태 반영

    private var anyOn: Bool { awake.isHeld || lidWanted }

    private func remainingText() -> String? {
        guard let deadline else { return nil }
        let s = max(0, Int(deadline.timeIntervalSinceNow.rounded()))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func durationTitle(_ minutes: Int) -> String {
        if minutes == 0 { return "계속" }
        if minutes % 60 == 0 { return "\(minutes / 60)시간" }
        return minutes > 60 ? "\(minutes / 60)시간 \(minutes % 60)분" : "\(minutes)분"
    }

    private func symbol(_ names: [String], _ description: String) -> NSImage? {
        for name in names {
            if let image = NSImage(systemSymbolName: name, accessibilityDescription: description) { return image }
        }
        return nil
    }

    private func composedIcon() -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        var parts: [NSImage] = []
        if awake.isHeld, let i = symbol(["sun.max.fill"], "화면 켜 두는 중") { parts.append(i) }
        if lid.isActive, let i = symbol(["laptopcomputer"], "덮개 닫아도 깨어 있는 중") { parts.append(i) }
        if parts.isEmpty, let i = symbol(["moon.zzz", "moon"], "꺼짐") { parts.append(i) }
        let images = parts.compactMap { $0.withSymbolConfiguration(config) }
        guard !images.isEmpty else { return nil }
        if images.count == 1 { images[0].isTemplate = true; return images[0] }
        let gap: CGFloat = 3
        let width = images.reduce(0) { $0 + $1.size.width } + gap * CGFloat(images.count - 1)
        let height = images.map { $0.size.height }.max() ?? 16
        let result = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for image in images {
                image.draw(at: NSPoint(x: x, y: (height - image.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
                x += image.size.width + gap
            }
            return true
        }
        result.isTemplate = true
        return result
    }

    private func refresh() {
        // 타이머: 켜진 것이 있을 때만 돈다.
        if anyOn, timer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
            t.tolerance = 0.2
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !anyOn {
            timer?.invalidate()
            timer = nil
            deadline = nil
        }

        let power = SystemState.power()
        let lidActive = lid.isActive
        let lidPending = lidWanted && !lidActive

        // 아이콘
        if let button = statusItem.button {
            if let icon = composedIcon() {
                button.image = icon
                button.title = ""
            } else {
                button.image = nil
                button.title = anyOn ? "●" : "○"
            }
            // 꺼져 있을 때는 흐리게 보여 켜짐과 한눈에 구분된다.
            button.appearsDisabled = !(awake.isHeld || lidActive)
            var tip = "맥살림 — "
            tip += awake.isHeld ? "화면 켜 두는 중" : "꺼짐"
            if lidActive { tip += " · 덮개 닫아도 깨어 있음" }
            if let r = remainingText() { tip += " · 남은 시간 \(r)" }
            button.toolTip = tip
        }

        // 상태 줄
        var parts: [String] = []
        if awake.isHeld { parts.append("화면 켜 두는 중") }
        if lidActive { parts.append("덮개 닫아도 깨어 있음") }
        if lidPending { parts.append("덮개 모드: 전원 어댑터 연결 대기") }
        var line = parts.isEmpty ? "꺼져 있음" : parts.joined(separator: " · ")
        if anyOn { line += remainingText().map { " — 남은 시간 \($0)" } ?? " — 계속" }
        statusLine.title = line
        noteLine.title = note ?? ""
        noteLine.isHidden = note == nil

        awakeItem.state = awake.isHeld ? .on : .off
        lidItem.state = lidActive ? .on : (lidPending ? .mixed : .off)
        lidItem.isEnabled = !helperBusy
        heatLine.isHidden = !lidWanted

        let selected = Settings.durationMinutes
        var matched = false
        for i in durationMenu.items where i.tag >= 0 && !i.isSeparatorItem {
            i.state = i.tag == selected ? .on : .off
            if i.tag == selected { matched = true }
        }
        if let custom = durationMenu.items.last {
            custom.state = matched ? .off : .on
            custom.title = matched ? "직접 입력…" : "직접 입력… (\(durationTitle(selected)))"
        }
        for i in thresholdMenu.items { i.state = i.tag == Settings.batteryThreshold ? .on : .off }
        acOnlyItem.state = Settings.acOnly ? .on : .off
        helperItem.title = lid.helperInstalled ? "도우미 제거 (관리자 인증)…" : "도우미 설치 (관리자 인증, 한 번만)…"
        helperItem.isEnabled = !helperBusy
        clickItem.state = Settings.leftClickToggles ? .on : .off
        let hk = Settings.hotKeyEnabled
            ? HotKey.describe(modifiers: UInt32(Settings.hotKeyModifiers), label: Settings.hotKeyLabel) : "없음"
        hotKeyItem.title = "전역 단축키 바꾸기… (지금: \(hk))"
        hotKeyClearItem.isHidden = !Settings.hotKeyEnabled
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off

        // 기능 3: 배터리·충전 한도
        let limit = charge.currentLimit()
        var battery: [String] = []
        if let percent = power.batteryPercent { battery.append("배터리 \(percent)%") }
        battery.append(!power.onAC ? "배터리 사용 중" : (power.isCharging ? "충전 중" : "전원 연결 · 충전 안 함"))
        if charge.isTemporarilyDisabled {
            // 배터리 메뉴나 시스템 설정에서 "지금 완전히 충전"을 고른 상태. 한도를 다시 고르면 풀린다.
            battery.append("충전 한도 임시 해제됨(가득 충전)")
        } else {
            battery.append(limit.map { $0 >= 100 ? "충전 한도 없음(100%)" : "충전 한도 \($0)%" } ?? "충전 한도 지원 안 함")
        }
        batteryLine.title = battery.joined(separator: " · ")
        chargeItem.isEnabled = limit != nil
        keepEightyItem.isEnabled = limit != nil
        for i in chargeMenu.items { i.state = i.tag == limit ? .on : .off }
        keepEightyItem.state = Settings.keepEighty ? .on : .off

        // 기능 4
        hideItem.state = hider.isEnabled ? .on : .off
        batteryItem.state = batteryIndicator.isEnabled ? .on : .off
        syncMainIcon()
        batteryIndicator.model.awake = awake.isHeld
        batteryIndicator.model.lid = lidWanted
        windows.prefs.awake = awake.isHeld
        windows.prefs.lid = lidWanted
        let p = windows.prefs
        p.battery = batteryIndicator.isEnabled
        p.network = networkIndicator.isEnabled
        p.avatarName = Settings.avatarName
        p.avatarAsMain = Settings.avatarAsMain
        p.hide = hider.isEnabled
        p.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        p.hiddenSections = Set(Settings.panelHidden)
        if windows.settingsVisible || p.avatars.isEmpty { p.avatars = AvatarRunner.available() }
        networkItem.state = networkIndicator.isEnabled ? .on : .off
        lowPowerItem.state = ProcessInfo.processInfo.isLowPowerModeEnabled ? .on : .off
        let wifiName = Settings.preferredWiFi
        wifiSwitchItem.title = wifiName.isEmpty ? "우선 Wi-Fi 가 보이면 자동 전환"
            : "\(wifiName) 보이면 자동 전환" + (wifiSwitcher.isRunning ? " (\(wifiSwitcher.state.rawValue))" : "")
        wifiSwitchItem.state = wifiSwitcher.isRunning ? .on : .off
        rebuildAvatarMenu()
        batteryIndicator.refresh()
        hideHelpLine.isHidden = !hider.isEnabled

        writeStatus(power: power, chargeLimit: limit)
    }

    private func writeStatus(power: PowerStatus, chargeLimit: Int?) {
        var dict: [String: Any] = [
            "awake": awake.isHeld,
            "lidWanted": lidWanted,
            "lidActive": lid.isActive,
            "guardRunning": lid.guardRunning,
            "onAC": power.onAC,
            "pid": ProcessInfo.processInfo.processIdentifier,
        ]
        if let frame = statusItem.button?.window?.frame {
            // 메뉴 막대에서 아이콘이 실제로 놓인 자리(안 보일 때 진단용)
            dict["iconFrame"] = "x=\(Int(frame.minX)) y=\(Int(frame.minY)) w=\(Int(frame.width)) h=\(Int(frame.height))"
            dict["iconOnScreen"] = statusItem.button?.window?.occlusionState.contains(.visible) ?? false
        }
        dict["isCharging"] = power.isCharging
        dict["keepEighty"] = Settings.keepEighty
        dict["mainIconVisible"] = statusItem.isVisible
        dict["avatar"] = avatar.currentName
        dict["cpuPercent"] = Int(avatar.cpuPercent.rounded())
        dict["wifiSwitch"] = wifiSwitcher.state.rawValue
        dict["wifiSwitchMessage"] = wifiSwitcher.lastMessage
        dict["lowPowerMode"] = ProcessInfo.processInfo.isLowPowerModeEnabled
        dict["networkIndicator"] = networkIndicator.isEnabled
        dict["networkIndicatorFrame"] = networkIndicator.frameDescription
        dict["batteryIndicator"] = batteryIndicator.isEnabled
        dict["batteryIndicatorFrame"] = batteryIndicator.frameDescription
        dict["batteryPanelOpen"] = batteryIndicator.isPanelOpen
        dict["chargeLimitTemporarilyDisabled"] = charge.isTemporarilyDisabled
        dict["loginItem"] = SMAppService.mainApp.status == .enabled
        dict["bundlePath"] = Bundle.main.bundlePath
        dict["sleepDisabledByUs"] = lid.isActive
        if Simulation.isActive {
            dict["simulation"] = Simulation.summary
            dict["simulatedSleepRequests"] = Simulation.sleepRequests
        }
        if let chargeLimit { dict["chargeLimit"] = chargeLimit }
        dict["hideEnabled"] = hider.isEnabled
        if let f = hider.separatorFrame { dict["dividerFrame"] = "x=\(Int(f.minX)) w=\(Int(f.width))" }
        if let p = power.batteryPercent { dict["batteryPercent"] = p }
        if let deadline { dict["remainingSeconds"] = max(0, Int(deadline.timeIntervalSinceNow.rounded())) }
        if let note { dict["note"] = note }
        if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: Paths.statusFile, options: .atomic)
        }
    }

    private func startSessionIfNeeded(wasOn: Bool) {
        guard !wasOn, anyOn else { return }
        let minutes = Settings.durationMinutes
        deadline = minutes > 0 ? Date().addingTimeInterval(TimeInterval(minutes * 60)) : nil
    }

    private func tick() {
        tickCount += 1
        if let deadline, deadline.timeIntervalSinceNow <= 0 {
            turnEverythingOff(reason: "정한 시간이 끝나 자동으로 껐어요.")
            return
        }
        if lidWanted, tickCount % 5 == 0 { safetyCheck() }
        refresh()
    }

    // MARK: - 기능 1: 화면 켜 두기

    @objc private func toggleAwake() {
        setAwake(!awake.isHeld)
    }

    private func setAwake(_ on: Bool) {
        let wasOn = anyOn
        if on {
            if !awake.acquire() { note = "전원 어서션을 만들지 못했어요." } else { note = nil }
        } else {
            awake.release()
        }
        startSessionIfNeeded(wasOn: wasOn)
        refresh()
    }

    private func turnEverythingOff(reason: String?) {
        awake.release()
        let closed = SystemState.lidClosed()
        let wasLidActive = lid.isActive
        lidWanted = false
        if !lid.deactivate() {
            note = "잠자기 차단을 되돌리지 못했어요. 터미널에서 sudo pmset -a disablesleep 0 을 실행해 주세요."
        } else if let reason {
            note = reason
        }
        refresh()
        if wasLidActive, closed { lid.sleepNow() }
    }

    // MARK: - 기능 2: 덮개 닫아도 깨어 있기

    @objc private func toggleLid() {
        if lidWanted { setLid(false) } else { requestLidOn() }
    }

    private func requestLidOn() {
        guard !helperBusy else { return }
        if !lid.helperInstalled {
            let alert = NSAlert()
            alert.messageText = "덮개 모드 도우미를 설치할까요?"
            alert.informativeText = """
            덮개를 닫아도 잠들지 않게 하려면 시스템 설정(pmset disablesleep)을 바꿔야 해서 관리자 권한이 필요해요.

            한 번만 승인하면 그다음부터는 묻지 않아요. 설치되는 것:
            • 이 계정이 ‘pmset -a disablesleep 0/1’ 두 명령만 비밀번호 없이 쓰게 하는 sudoers 규칙
            • 맥을 켤 때마다 잠자기 차단을 풀어 주는 안전장치

            비밀번호는 macOS 인증 창에만 입력하고, 맥살림은 받거나 저장하지 않아요.
            """
            alert.addButton(withTitle: "설치")
            alert.addButton(withTitle: "취소")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            runHelper(.install) { [weak self] ok in if ok { self?.requestLidOn() } }
            return
        }
        if !Settings.heatWarningAcknowledged {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "덮개를 닫아도 맥이 계속 켜져 있어요"
            alert.informativeText = """
            이 상태로 가방이나 파우치에 넣으면 열이 빠지지 못해 과열되고 배터리가 빨리 닳아요. 책상 위처럼 바람이 통하는 곳에서만 쓰세요.

            덮개가 닫힌 채 배터리가 \(Settings.batteryThreshold)% 이하로 내려가거나 과열 신호가 오면 자동으로 끄고 재웁니다.
            """
            alert.addButton(withTitle: "켜기")
            alert.addButton(withTitle: "취소")
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "다시 묻지 않기"
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            if alert.suppressionButton?.state == .on { Settings.heatWarningAcknowledged = true }
        }
        setLid(true)
    }

    private func setLid(_ on: Bool) {
        let wasOn = anyOn
        lidWanted = on
        if on {
            note = nil
            applyLid()
        } else if !lid.deactivate() {
            note = "잠자기 차단을 되돌리지 못했어요. 터미널에서 sudo pmset -a disablesleep 0 을 실행해 주세요."
        }
        startSessionIfNeeded(wasOn: wasOn)
        refresh()
    }

    /// 원하는 상태(lidWanted)와 전원 조건에 맞춰 실제 설정을 맞춘다.
    private func applyLid() {
        guard lidWanted else { lid.deactivate(); return }
        let power = SystemState.power()
        if Settings.acOnly && !power.onAC {
            lid.deactivate()   // 전원 어댑터를 기다린다
            return
        }
        if !lid.isActive && !lid.activate() {
            lidWanted = false
            note = "덮개 모드를 켜지 못했어요. ‘덮개 모드 설정 → 도우미 설치’를 다시 해 주세요."
        }
    }

    private func safetyCheck() {
        guard lidWanted else { return }
        let power = SystemState.power()
        let closed = SystemState.lidClosed()
        if lid.isActive {
            if closed, !power.onAC, let percent = power.batteryPercent, percent <= Settings.batteryThreshold {
                turnEverythingOff(reason: "덮개가 닫힌 채 배터리가 \(percent)%라서 덮개 모드를 끄고 재웠어요.")
            } else if closed, SystemState.thermalSerious() {
                turnEverythingOff(reason: "덮개가 닫힌 채 과열 신호가 와서 덮개 모드를 끄고 재웠어요.")
            } else if Settings.acOnly, !power.onAC {
                lid.deactivate()
                note = "전원 어댑터가 빠져 덮개 모드를 잠시 멈췄어요. 다시 꽂으면 이어집니다."
                refresh()
                if closed { lid.sleepNow() }
            }
        } else if !Settings.acOnly || power.onAC {
            applyLid()
            if lid.isActive { note = nil }
            refresh()
        }
    }

    @objc private func thermalChanged() {
        DispatchQueue.main.async { [weak self] in self?.safetyCheck() }
    }

    @objc private func toggleACOnly() {
        Settings.acOnly.toggle()
        if lidWanted { applyLid() }
        refresh()
    }

    @objc private func selectThreshold(_ sender: NSMenuItem) {
        Settings.batteryThreshold = sender.tag
        refresh()
    }

    @objc private func toggleHelper() {
        if lid.helperInstalled {
            setLid(false)
            runHelper(.uninstall) { _ in }
        } else {
            runHelper(.install) { _ in }
        }
    }

    private func runHelper(_ action: LidSleepBlocker.HelperAction, then: @escaping (Bool) -> Void) {
        guard !helperBusy else { return }
        helperBusy = true
        refresh()
        lid.runHelper(action) { [weak self] ok, output in
            guard let self else { return }
            self.helperBusy = false
            if ok {
                self.note = action == .install ? "도우미를 설치했어요." : "도우미를 제거했어요."
            } else if output.contains("-128") {
                self.note = "관리자 인증을 취소했어요."
            } else {
                self.note = "도우미 \(action == .install ? "설치" : "제거")에 실패했어요: \(output.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))"
            }
            self.refresh()
            then(ok)
        }
    }

    // MARK: - 기능 3: 충전 한도

    @objc private func selectChargeLimit(_ sender: NSMenuItem) {
        setChargeLimit(sender.tag)
    }

    private func setChargeLimit(_ percent: Int) {
        // 80% 가 아닌 한도를 고르면 ‘80% 유지’는 뜻이 없어지므로 함께 끈다.
        if percent != 80 { Settings.keepEighty = false }
        if charge.setLimit(percent) {
            note = percent >= 100 ? "충전 한도를 없앴어요(100%까지 충전)." : "충전 한도를 \(percent)%로 바꿨어요."
        } else {
            note = "충전 한도를 바꾸지 못했어요. 시스템 설정 > 배터리 > 충전에서 바꿔 주세요."
        }
        refresh()
    }

    @objc private func toggleKeepEighty() {
        setKeepEighty(!Settings.keepEighty)
    }

    private func setKeepEighty(_ on: Bool) {
        Settings.keepEighty = on
        if on {
            setChargeLimit(80)
            Settings.keepEighty = charge.currentLimit() == 80
        }
        refresh()
    }

    /// ‘전원 연결 중 80% 유지’가 켜져 있으면, 어댑터가 꽂혀 있는 동안 한도가 80%에서 벗어나지 않게 되돌린다
    /// (시스템 설정이나 ‘내일까지만’ 같은 임시 변경으로 바뀐 경우).
    private func enforceKeepEighty() {
        guard Settings.keepEighty, SystemState.power().onAC,
              let limit = charge.currentLimit(), limit != 80 else { return }
        if charge.setLimit(80) { note = "전원 연결 중이라 충전 한도를 80%로 되돌렸어요." }
    }

    // MARK: - 기능 4: 메뉴 막대 아이콘 숨기기

    // MARK: - 저전력 모드

    @objc private func toggleLowPower() {
        setLowPower(!ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    /// 저전력 모드는 `pmset -a lowpowermode` 로만 바꿀 수 있고 root 가 필요하다. 덮개 모드와 같은 도우미 규칙을 쓴다.
    private func setLowPower(_ on: Bool) {
        let args = ["-n", "/usr/bin/pmset", "-a", "lowpowermode", on ? "1" : "0"]
        // 예전에 설치한 도우미에는 저전력 모드 규칙이 없다. 그때는 도우미를 다시 설치한다(관리자 인증 한 번).
        let r = runCommand("/usr/bin/sudo", args)
        if r.status != 0, r.output.contains("password") {
            let alert = NSAlert()
            alert.messageText = "도우미를 한 번 다시 설치해야 해요"
            alert.informativeText = "저전력 모드를 바꾸려면 관리자 권한이 필요합니다. 도우미를 다시 설치하면 다음부터는 묻지 않습니다. 이어서 macOS 가 관리자 인증을 요청합니다."
            alert.addButton(withTitle: "다시 설치")
            alert.addButton(withTitle: "취소")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            runHelper(.install) { [weak self] ok in if ok { self?.setLowPower(on) } }
            return
        }
        note = r.status == 0 ? (on ? "저전력 모드를 켰어요." : "저전력 모드를 껐어요.")
                             : "저전력 모드를 바꾸지 못했어요: \(r.output.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.refresh() }
        refresh()
    }

    // MARK: - 달리는 캐릭터

    private func rebuildAvatarMenu() {
        avatarMenu.removeAllItems()
        let current = Settings.avatarName
        func add(_ title: String, _ name: String) {
            let i = NSMenuItem(title: title, action: #selector(selectAvatar(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = name
            i.state = current == name ? .on : .off
            avatarMenu.addItem(i)
        }
        add("끄기", "")
        avatarMenu.addItem(.separator())
        add(AvatarRunner.builtInName, AvatarRunner.builtInName)
        for name in AvatarRunner.available() { add(name, name) }
        avatarMenu.addItem(.separator())
        let flip = item("좌우 뒤집기", #selector(toggleAvatarFlip))
        flip.state = Settings.avatarFlipped ? .on : .off
        avatarMenu.addItem(flip)
        let slow = item("바쁠수록 느리게 달리기", #selector(toggleAvatarSlow))
        slow.state = Settings.avatarSlowUnderLoad ? .on : .off
        avatarMenu.addItem(slow)
        avatarMenu.addItem(.separator())
        avatarMenu.addItem(item("캐릭터 만들기…", #selector(openAvatarMaker)))
        avatarMenu.addItem(item("내 캐릭터 폴더 열기…", #selector(openAvatarFolder)))
    }

    @objc private func selectAvatar(_ sender: NSMenuItem) {
        setAvatar(sender.representedObject as? String ?? "")
    }

    private func setAvatar(_ name: String) {
        Settings.avatarName = name
        avatar.show(name, seedPosition: Self.avatarSeedPosition)
        refresh()
    }

    @objc private func toggleAvatarFlip() {
        Settings.avatarFlipped.toggle()
        avatar.applyOptions()
        refresh()
    }

    @objc private func toggleAvatarSlow() {
        Settings.avatarSlowUnderLoad.toggle()
        avatar.applyOptions()
        refresh()
    }

    /// 패널의 설정 버튼, 메뉴의 "설정…"
    @objc private func showSettingsMenu() {
        batteryIndicator.closePanel()
        refresh()
        windows.showSettings()
    }

    @objc private func openAvatarMaker() {
        windows.showMaker(editing: Settings.avatarName)
    }

    /// 캐릭터가 대표 아이콘이면 달 아이콘을 숨긴다. 캐릭터에는 켜짐 표식을 붙인다.
    private func syncMainIcon() {
        let hideMain = avatar.isEnabled && Settings.avatarAsMain
        if statusItem.isVisible == hideMain { statusItem.isVisible = !hideMain }
        avatar.setBadge(lid.isActive ? "laptopcomputer" : (awake.isHeld ? "sun.max.fill" : ""))
    }

    @objc private func openAvatarFolder() {
        try? FileManager.default.createDirectory(at: AvatarRunner.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(AvatarRunner.folder)
    }

    // MARK: - 우선 Wi-Fi 자동 전환

    @objc private func toggleWiFiSwitch() {
        if wifiSwitcher.isRunning { setWiFiSwitch(false); return }
        if Settings.preferredWiFi.isEmpty { askPreferredWiFi() }
        if !Settings.preferredWiFi.isEmpty { setWiFiSwitch(true) }
    }

    private func setWiFiSwitch(_ on: Bool) {
        Settings.autoSwitchWiFi = on
        wifiSwitcher.preferred = Settings.preferredWiFi
        if on { wifiSwitcher.start() } else { wifiSwitcher.stop() }
        refresh()
    }

    @objc private func askPreferredWiFi() {
        let alert = NSAlert()
        alert.messageText = "우선 Wi-Fi 이름"
        alert.informativeText = "이 Wi-Fi 가 보이면 그쪽으로 옮깁니다. 한 번 연결해서 맥에 저장된 Wi-Fi 여야 합니다. 대소문자까지 똑같이 적어 주세요."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = Settings.preferredWiFi
        alert.accessoryView = field
        alert.addButton(withTitle: "확인")
        alert.addButton(withTitle: "취소")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Settings.preferredWiFi = field.stringValue.trimmingCharacters(in: .whitespaces)
        wifiSwitcher.preferred = Settings.preferredWiFi
        if Settings.preferredWiFi.isEmpty { setWiFiSwitch(false) }
        refresh()
    }

    @objc private func toggleNetwork() {
        setNetwork(!networkIndicator.isEnabled)
    }

    private func setNetwork(_ on: Bool) {
        Settings.showNetwork = on
        networkIndicator.setEnabled(on, seedPosition: Self.networkSeedPosition)
        refresh()
    }

    @objc private func toggleBattery() {
        setBattery(!batteryIndicator.isEnabled)
    }

    private func setBattery(_ on: Bool) {
        Settings.showBattery = on
        batteryIndicator.setEnabled(on, seedPosition: Self.batterySeedPosition)
        refresh()
    }

    @objc private func toggleHide() {
        setHide(!hider.isEnabled)
    }

    private func setHide(_ on: Bool) {
        if on, Self.legacyHiderRunning() {
            let alert = NSAlert()
            alert.messageText = "기존 MenubarHider가 실행 중이에요"
            alert.informativeText = "두 앱이 함께 아이콘을 숨기면 서로 부딪쳐요. MenubarHider를 종료하고 맥살림에서 숨기기를 켤까요?"
            alert.addButton(withTitle: "종료하고 켜기")
            alert.addButton(withTitle: "취소")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.techkwon.menubarhider").forEach { $0.terminate() }
        }
        Settings.hideMenuBarIcons = on
        hider.setEnabled(on)
        refresh()
        if on {
            // 앱 아이콘이 구분선 왼쪽에 놓였으면 함께 숨겨지므로 알려 준다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.checkIconSide() }
        }
    }

    private func checkIconSide() {
        guard hider.isEnabled, !hider.isCollapsed, let divider = hider.separatorFrame,
              let icon = statusItem.button?.window?.frame, icon.minY > 0 else { return }
        if icon.minX < divider.minX {
            note = "맥살림 아이콘이 ‹ 왼쪽에 있어 함께 숨겨져요. ⌘-드래그로 ‹ 오른쪽에 옮겨 주세요."
            refresh()
        }
    }

    // MARK: - 지속 시간

    @objc private func selectDuration(_ sender: NSMenuItem) {
        applyDuration(sender.tag)
    }

    @objc private func selectCustomDuration() {
        let alert = NSAlert()
        alert.messageText = "지속 시간 직접 입력"
        alert.informativeText = "몇 분 동안 켜 둘까요? (1~1440분)"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        field.stringValue = String(Settings.customMinutes)
        field.alignment = .right
        alert.accessoryView = field
        alert.addButton(withTitle: "확인")
        alert.addButton(withTitle: "취소")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let minutes = Int(field.stringValue.trimmingCharacters(in: .whitespaces)), (1...1440).contains(minutes) else {
            NSSound.beep()
            return
        }
        Settings.customMinutes = minutes
        applyDuration(minutes)
    }

    private func applyDuration(_ minutes: Int) {
        Settings.durationMinutes = minutes
        // 켜져 있는 중에 바꾸면 지금부터 다시 센다.
        if anyOn { deadline = minutes > 0 ? Date().addingTimeInterval(TimeInterval(minutes * 60)) : nil }
        refresh()
    }

    // MARK: - 단축키·로그인 항목·기타

    private func registerHotKey() {
        guard Settings.hotKeyEnabled else { HotKey.shared.unregister(); return }
        if !HotKey.shared.register(keyCode: UInt32(Settings.hotKeyCode), carbonModifiers: UInt32(Settings.hotKeyModifiers)) {
            note = "전역 단축키를 등록하지 못했어요(다른 앱이 쓰는 중일 수 있어요)."
        }
    }

    @objc private func changeHotKey() {
        HotKey.shared.unregister()   // 녹화 중에는 기존 단축키가 가로채지 않게
        let current = Settings.hotKeyEnabled
            ? HotKey.describe(modifiers: UInt32(Settings.hotKeyModifiers), label: Settings.hotKeyLabel) : ""
        recorder.begin(current: current, completion: { code, modifiers, label in
            Settings.hotKeyCode = Int(code)
            Settings.hotKeyModifiers = Int(modifiers)
            Settings.hotKeyLabel = label
            Settings.hotKeyEnabled = true
        }, onClose: { [weak self] in
            self?.registerHotKey()
            self?.refresh()
        })
    }

    @objc private func clearHotKey() {
        Settings.hotKeyEnabled = false
        registerHotKey()
        refresh()
    }

    @objc private func toggleClickMode() {
        Settings.leftClickToggles.toggle()
        refresh()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            note = nil
        } catch {
            note = "로그인 항목을 바꾸지 못했어요: \(error.localizedDescription)"
        }
        refresh()
    }

    @objc private func handleCommand(_ notification: Notification) {
        guard let command = notification.object as? String else { return }
        switch command {
        case "awake-on": setAwake(true)
        case "awake-off": setAwake(false)
        case "awake-toggle": toggleAwake()
        case "lid-on": if !lidWanted { requestLidOn() }
        case "lid-off": setLid(false)
        case "all-off": turnEverythingOff(reason: nil)
        case "keep80-on": setKeepEighty(true)
        case "keep80-off": setKeepEighty(false)
        case "hide-on": setHide(true)
        case "hide-off": setHide(false)
        case "hide-sim-in": hider.simulatedMouseInBar = true
        case "hide-sim-out": hider.simulatedMouseInBar = false
        case "hide-sim-real": hider.simulatedMouseInBar = nil
        case "wifiswitch-on": if !Settings.preferredWiFi.isEmpty { setWiFiSwitch(true) }
        case "wifiswitch-off": setWiFiSwitch(false)
        case let c where c.hasPrefix("avatar="): setAvatar(String(c.dropFirst("avatar=".count)))
        case "lowpower-on": setLowPower(true)
        case "lowpower-off": setLowPower(false)
        case "settings": showSettingsMenu()
        case "avatar-maker": openAvatarMaker()
        case "avatar-flip-on": Settings.avatarFlipped = true; avatar.applyOptions(); refresh()
        case "avatar-flip-off": Settings.avatarFlipped = false; avatar.applyOptions(); refresh()
        case "avatar-slow-on": Settings.avatarSlowUnderLoad = true; avatar.applyOptions(); refresh()
        case "avatar-slow-off": Settings.avatarSlowUnderLoad = false; avatar.applyOptions(); refresh()
        case "avatar-main-on": Settings.avatarAsMain = true; refresh()
        case "avatar-main-off": Settings.avatarAsMain = false; refresh()
        case "network-on": setNetwork(true)
        case "network-off": setNetwork(false)
        case "battery-on": setBattery(true)
        case "battery-off": setBattery(false)
        case "battery-panel": batteryIndicator.togglePanel(); refresh()
        case "login-on", "login-off":
            do {
                if command == "login-on" {
                    if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                note = nil
            } catch {
                note = "로그인 항목을 바꾸지 못했어요: \(error.localizedDescription)"
            }
            refresh()
        case let c where c.hasPrefix("sim="):
            Simulation.apply(String(c.dropFirst("sim=".count)))
            safetyCheck()
            refresh()
        case let c where c.hasPrefix("charge-"):
            if let percent = Int(c.dropFirst("charge-".count)), chargeLimits.contains(percent) { setChargeLimit(percent) }
        case let c where c.hasPrefix("drag="):
            let xs = c.dropFirst("drag=".count).split(separator: ",").compactMap { Double($0) }
            if xs.count == 2 {
                if MenuBarHider.canPostEvents {
                    MenuBarHider.postCommandDrag(fromX: xs[0], toX: xs[1])
                } else {
                    _ = MenuBarHider.requestPostEvents()
                    note = "⌘-드래그를 대신 보내려면 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 맥살림을 허용해 주세요."
                    refresh()
                }
            }
        default: break
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
