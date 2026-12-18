import AppKit

/// 기능 4: 구분선(‹) status item 하나의 폭을 늘렸다 줄여, 그 왼쪽 아이콘들을 숨기고 보여 준다.
/// menubar-hider 프로토타입의 HiderController 를 옮겨 온 것이다.
///
/// macOS 27(1800pt 폭 화면)에서 잰 결과:
///   폭  ~300      : 왼쪽 아이콘이 그만큼 밀리고, 자리가 모자란 것부터 '«' 넘침으로 들어간다.
///   폭 500~600    : 왼쪽 아이콘이 모두 사라지고 '«'가 남는다.
///   폭 650~884    : 왼쪽 아이콘이 모두 사라지고 '«'도 없다.  ← 접힘 상태로 쓰는 구간
///   폭 885 이상   : macOS가 구분선 자체를 빼 버려서 숨겼던 아이콘이 전부 돌아온다(예전 10000 방식이 안 되는 이유).
/// 위쪽 경계는 (폭 + 여백 16) > 화면 폭의 절반일 때로 보이므로, 접힘 폭은 화면 폭 비율로 정한다.
final class MenuBarHider: NSObject, NSMenuDelegate {
    static let expandedLength: CGFloat = 14
    static let collapseDelay: TimeInterval = 0.5
    /// 접힘 폭 = 화면 폭 × 이 비율 (1800pt 화면에서 774 → 동작 구간 650~884의 가운데쯤).
    static let collapsedWidthRatio: CGFloat = 0.43
    static let collapsedLengthKey = "CollapsedLength"
    static let autosaveName = "MacSallimDivider2"
    /// 숨기기를 껐을 때의 구분선 폭(보이지 않지만 자리는 지킨다)
    static let parkedLength: CGFloat = 1

    private var separator: NSStatusItem?
    private(set) var isCollapsed = false
    private(set) var isEnabled = false
    private var ownMenuOpen = false
    /// 시험용: 마우스 위치를 흉내 낸다(nil 이면 실제 마우스)
    var simulatedMouseInBar: Bool? { didSet { evaluateMouse() } }
    /// 앱의 다른 메뉴가 열려 있는 동안에는 접지 않게 바깥에서 알려 준다
    var holdExpanded: (() -> Bool)?
    var onDisableRequested: (() -> Void)?

    private var collapseTimer: Timer?
    private var pollTimer: Timer?
    private var monitors: [Any] = []

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// 새 status item 은 맨 왼쪽에 놓여 메뉴 막대가 꽉 찬 맥에서는 곧바로 '«' 안으로 들어간다.
    /// 처음 한 번만 자리를 정해 준다. 한 번 놓인 뒤에는 macOS 가 기억한다(⌘-드래그한 자리 포함).
    static func seedPosition(_ position: Double, for autosaveName: String) {
        let key = "NSStatusItem Preferred Position \(autosaveName)"
        if UserDefaults.standard.object(forKey: key) == nil {
            UserDefaults.standard.set(position, forKey: key)
        }
    }

    // MARK: - 켜고 끄기

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            if separator == nil {
                let item = NSStatusBar.system.statusItem(withLength: Self.expandedLength)
                item.autosaveName = Self.autosaveName
                item.behavior = []
                let menu = NSMenu()
                menu.delegate = self
                let help = NSMenuItem(title: "숨길 아이콘을 ⌘-드래그로 ‹ 왼쪽에 놓으세요", action: nil, keyEquivalent: "")
                help.isEnabled = false
                menu.addItem(help)
                menu.addItem(.separator())
                let off = NSMenuItem(title: "메뉴 막대 아이콘 숨기기 끄기", action: #selector(requestDisable), keyEquivalent: "")
                off.target = self
                menu.addItem(off)
                item.menu = menu
                separator = item
            }
            isCollapsed = false
            separator?.length = Self.expandedLength
            applyAppearance()
            installMouseMonitors()
            evaluateMouse()
        } else {
            removeMouseMonitors()
            collapseTimer?.invalidate()
            collapseTimer = nil
            // 끌 때는 구분선을 지우지 않고 폭 1pt 의 빈 칸으로 줄여 둔다. 숨겼던 아이콘은 모두 제자리로 돌아온다.
            // 아이템을 지우거나 isVisible = false 로 감췄다가 다시 만들면 macOS 가 자리를 잊고
            // 구분선을 '«' 넘침 안에 넣어 버려서(직접 확인), 자리를 지키려고 이렇게 한다.
            isCollapsed = false
            separator?.length = Self.parkedLength
            separator?.button?.title = ""
            separator?.button?.toolTip = nil
        }
    }

    @objc private func requestDisable() {
        onDisableRequested?()
    }

    /// 구분선이 실제로 놓인 자리(화면 좌표). 메뉴 막대에 없으면 nil.
    var separatorFrame: NSRect? {
        guard isEnabled, let window = separator?.button?.window, window.frame.minY > 0 else { return nil }
        return window.frame
    }

    // MARK: - 접기/펼치기

    /// 접힘 상태의 구분선 폭. `defaults write com.techkwon.macsallim CollapsedLength -float <값>` 으로 덮어쓸 수 있다.
    private var collapsedLength: CGFloat {
        let override = UserDefaults.standard.double(forKey: Self.collapsedLengthKey)
        if override > Double(Self.expandedLength) { return CGFloat(override) }
        let width = NSScreen.screens.first?.frame.width ?? 1800
        return (width * Self.collapsedWidthRatio).rounded()
    }

    func setCollapsed(_ collapsed: Bool) {
        guard isEnabled, collapsed != isCollapsed else { return }
        isCollapsed = collapsed
        separator?.length = collapsed ? collapsedLength : Self.expandedLength
        applyAppearance()
    }

    private func applyAppearance() {
        guard let button = separator?.button else { return }
        button.image = nil
        button.title = isCollapsed ? "" : "‹"
        button.toolTip = "맥살림 — 숨길 아이콘을 ⌘-드래그로 이 표시 왼쪽에 놓으세요"
    }

    @objc private func screensChanged(_ note: Notification) {
        if isEnabled, isCollapsed { separator?.length = collapsedLength }
    }

    // MARK: - 마우스 감시

    private func installMouseMonitors() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.evaluateMouse()
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.evaluateMouse()
            return event
        }) { monitors.append(l) }
        // 전역 모니터가 이벤트를 못 받는 상황(보안 입력 등)에 대비한 느린 보조 확인.
        let poll = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in self?.evaluateMouse() }
        poll.tolerance = 0.1
        RunLoop.main.add(poll, forMode: .common)
        pollTimer = poll
    }

    private func removeMouseMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// 마우스가 어느 화면이든 메뉴 막대 띠 안에 있는가.
    private func mouseInMenuBar() -> Bool {
        if let simulated = simulatedMouseInBar { return simulated }
        let p = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let f = screen.frame
            let barHeight = max(f.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness)
            let strip = NSRect(x: f.minX, y: f.maxY - barHeight, width: f.width, height: barHeight + 1)
            if strip.contains(p) { return true }
        }
        return false
    }

    private func evaluateMouse() {
        guard isEnabled else { return }
        if mouseInMenuBar() {
            collapseTimer?.invalidate()
            collapseTimer = nil
            setCollapsed(false)
        } else if !isCollapsed && collapseTimer == nil {
            scheduleCollapse()
        }
    }

    private func scheduleCollapse() {
        collapseTimer?.invalidate()
        let t = Timer(timeInterval: Self.collapseDelay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.collapseTimer = nil
            guard self.isEnabled, !self.mouseInMenuBar() else { return }
            if self.shouldHoldExpanded() {
                self.scheduleCollapse()  // 메뉴가 열려 있거나 드래그 중이면 닫힐 때까지 미룬다.
            } else {
                self.setCollapsed(true)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        collapseTimer = t
    }

    /// 접으면 곤란한 상황: 버튼을 누르고 있거나(⌘-드래그), 메뉴 막대에서 내려온 메뉴·팝오버가 떠 있을 때.
    private func shouldHoldExpanded() -> Bool {
        if ownMenuOpen || holdExpanded?() == true || NSEvent.pressedMouseButtons != 0 { return true }
        return Self.menuBarPopupIsOpen()
    }

    /// 메뉴 막대 바로 아래에 붙어 떠 있는 메뉴·팝오버 창(다른 앱 것 포함)이 있는가.
    /// 창의 레벨과 위치만 보므로 화면 기록 권한이 필요 없다.
    static func menuBarPopupIsOpen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let barHeight = NSStatusBar.system.thickness
        for w in list {
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard layer >= Int(CGWindowLevelForKey(.statusWindow)),
                  layer <= Int(CGWindowLevelForKey(.popUpMenuWindow)),
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let y = b["Y"], let width = b["Width"], let height = b["Height"] else { continue }
            // 메뉴와 팝오버는 메뉴 막대 아래쪽에서 시작한다. 화면 맨 위(y=0)부터 덮는 창은
            // 노치 둘레에 늘 떠 있는 다른 앱의 장식 창이라 메뉴가 아니다(이런 창 때문에 영영 안 접히던 문제).
            if width > 20, height > 20, y > 10, y <= barHeight + 24 { return true }
        }
        return false
    }

    func menuWillOpen(_ menu: NSMenu) { ownMenuOpen = true }

    func menuDidClose(_ menu: NSMenu) {
        ownMenuOpen = false
        evaluateMouse()
    }

    // MARK: - ⌘-드래그 대신 보내기

    static var canPostEvents: Bool { CGPreflightPostEventAccess() }
    static func requestPostEvents() -> Bool { CGRequestPostEventAccess() }

    /// 메뉴 막대 아이콘을 ⌘-드래그한다(좌표는 화면 왼쪽 위 기준 pt). 손쉬운 사용 권한이 있어야 동작한다.
    /// macOS 27.2 에서 사람이 하는 ⌘-드래그가 클릭으로만 처리되는 일이 있어 넣어 둔 우회로다.
    static func postCommandDrag(fromX: Double, toX: Double, y: Double = 19) {
        DispatchQueue.global(qos: .userInitiated).async {
            let source = CGEventSource(stateID: .hidSystemState)
            let restore = CGEvent(source: nil)?.location
            let commandKey: CGKeyCode = 55
            func mouse(_ type: CGEventType, _ x: Double, _ y: Double, command: Bool = true) {
                let e = CGEvent(mouseEventSource: source, mouseType: type,
                                mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)
                e?.flags = command ? .maskCommand : []
                e?.post(tap: .cghidEventTap)
            }
            func key(down: Bool) {
                let e = CGEvent(keyboardEventSource: source, virtualKey: commandKey, keyDown: down)
                e?.flags = down ? .maskCommand : []
                e?.post(tap: .cghidEventTap)
            }
            mouse(.mouseMoved, fromX, y, command: false)
            usleep(200_000)
            key(down: true)
            usleep(100_000)
            mouse(.leftMouseDown, fromX, y)
            usleep(350_000)
            let steps = 30
            for i in 1...steps {
                mouse(.leftMouseDragged, fromX + (toX - fromX) * Double(i) / Double(steps), y)
                usleep(20_000)
            }
            usleep(350_000)
            mouse(.leftMouseUp, toX, y)
            usleep(100_000)
            key(down: false)
            if let restore { mouse(.mouseMoved, restore.x, restore.y, command: false) }
        }
    }
}
