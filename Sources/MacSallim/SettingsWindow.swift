import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 패널에서 켜고 끌 수 있는 구역
enum PanelSection: String, CaseIterable {
    case flow, apps, system, wifi, limit

    var title: String {
        switch self {
        case .flow: return "전력 흐름"
        case .apps: return "전기를 많이 쓰는 앱"
        case .system: return "CPU · 메모리 · 저장 공간"
        case .wifi: return "Wi-Fi 상태와 속도"
        case .limit: return "충전 한도 버튼"
        }
    }
}

/// 설정 창이 보여 주는 값과, 바꿀 때 부르는 동작(동작은 AppDelegate 가 채운다)
final class PrefsModel: ObservableObject {
    @Published var battery = false
    @Published var network = false
    @Published var avatarName = ""
    @Published var avatars: [String] = []
    @Published var avatarAsMain = true
    @Published var hide = false
    @Published var lowPower = false
    @Published var awake = false
    @Published var lid = false
    @Published var hiddenSections: Set<String> = []

    var setBattery: (Bool) -> Void = { _ in }
    var setNetwork: (Bool) -> Void = { _ in }
    var setAvatar: (String) -> Void = { _ in }
    var setAvatarAsMain: (Bool) -> Void = { _ in }
    var setHide: (Bool) -> Void = { _ in }
    var setLowPower: (Bool) -> Void = { _ in }
    var toggleAwake: () -> Void = {}
    var toggleLid: () -> Void = {}
    var setSection: (PanelSection, Bool) -> Void = { _, _ in }
    var openMaker: () -> Void = {}
    var openMenu: () -> Void = {}
}

struct SettingsView: View {
    @ObservedObject var model: PrefsModel

    private func row(_ title: String, _ detail: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium))
                if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
    }

    private func card<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            card("메뉴 막대에 보일 것") {
                row("배터리 표시기", "잔량 숫자와 상태 색", Binding(get: { model.battery }, set: { model.setBattery($0) }))
                row("Wi-Fi 표시기", "신호 상태를 색으로", Binding(get: { model.network }, set: { model.setNetwork($0) }))
                row("달리는 캐릭터", "CPU 를 많이 쓸수록 빨리 달려요",
                    Binding(get: { !model.avatarName.isEmpty },
                            set: { model.setAvatar($0 ? (model.avatars.first ?? AvatarRunner.builtInName) : "") }))
                if !model.avatarName.isEmpty {
                    HStack {
                        Text("캐릭터").font(.system(size: 12)).foregroundStyle(.secondary)
                        Picker("", selection: Binding(get: { model.avatarName }, set: { model.setAvatar($0) })) {
                            Text(AvatarRunner.builtInName).tag(AvatarRunner.builtInName)
                            ForEach(model.avatars, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 190)
                        Spacer()
                        Button("캐릭터 만들기…") { model.openMaker() }
                    }
                    row("캐릭터를 대표 아이콘으로", "달 모양 맥살림 아이콘을 숨겨요. 캐릭터를 누르면 패널, 오른쪽 클릭하면 메뉴가 열려요.",
                        Binding(get: { model.avatarAsMain }, set: { model.setAvatarAsMain($0) }))
                }
                row("다른 앱 아이콘 숨기기", "‹ 왼쪽의 아이콘을 접어 둬요", Binding(get: { model.hide }, set: { model.setHide($0) }))
            }
            card("깨어 있기와 전력") {
                row("화면 켜 두기", "화면이 꺼지거나 맥이 잠들지 않게 해요.",
                    Binding(get: { model.awake }, set: { _ in model.toggleAwake() }))
                row("덮개 닫아도 깨어 있기", "덮개를 닫아도 작업이 계속 돌아가요. 가방에 넣기 전에는 꺼 주세요.",
                    Binding(get: { model.lid }, set: { _ in model.toggleLid() }))
                row("저전력 모드", "맥이 쓰는 전력을 줄여요. 같은 충전기로 더 빨리 충전돼요.",
                    Binding(get: { model.lowPower }, set: { model.setLowPower($0) }))
            }
            card("패널에 보일 것") {
                ForEach(PanelSection.allCases, id: \.rawValue) { section in
                    row(section.title, "", Binding(get: { !model.hiddenSections.contains(section.rawValue) },
                                                   set: { model.setSection(section, $0) }))
                }
            }
            HStack {
                Text("지속 시간, 덮개 모드 안전장치, 충전 한도, 단축키는 메뉴에 있어요.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("전체 메뉴 열기") { model.openMenu() }
            }
        }
        .padding(16)
        .frame(width: 440)
    }
}

// MARK: - 캐릭터 만들기

struct AvatarFrame: Identifiable {
    let id = UUID()
    let image: NSImage
}

final class AvatarMakerModel: ObservableObject {
    @Published var name = ""
    @Published var frames: [AvatarFrame] = []
    @Published var existing: [String] = []
    @Published var message = ""
    /// 고쳐 쓰는 중인 캐릭터 이름(새로 만들면 빈 문자열)
    @Published var editing = ""
    var onSaved: (String) -> Void = { _ in }
    var onDeleted: (String) -> Void = { _ in }

    func reload() { existing = AvatarRunner.available() }

    func startNew() {
        editing = ""; name = ""; frames = []; message = ""
    }

    func load(_ avatar: String) {
        editing = avatar
        name = avatar
        frames = Self.images(in: AvatarRunner.folder.appendingPathComponent(avatar)).map { AvatarFrame(image: $0) }
        message = ""
    }

    private static func images(in dir: URL) -> [NSImage] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["png", "gif", "jpg", "jpeg", "tiff"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { NSImage(contentsOf: $0) }
    }

    /// 그림 파일을 고른다. 움직이는 GIF 는 장면마다 한 장으로 나눈다.
    func addImages() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .gif, .jpeg, .tiff]
        panel.message = "캐릭터 그림을 고르세요. 여러 장을 한꺼번에 골라도 되고, 움직이는 GIF 한 개도 됩니다."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for url in urls {
            if url.pathExtension.lowercased() == "gif", let data = try? Data(contentsOf: url),
               let rep = NSBitmapImageRep(data: data),
               let count = rep.value(forProperty: .frameCount) as? Int, count > 1 {
                for i in 0..<min(count, 60) {
                    rep.setProperty(.currentFrame, withValue: i)
                    if let cg = rep.cgImage?.copy() {
                        frames.append(AvatarFrame(image: NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))))
                    }
                }
            } else if let image = NSImage(contentsOf: url) {
                frames.append(AvatarFrame(image: image))
            }
        }
        if name.isEmpty, let first = urls.first { name = first.deletingPathExtension().lastPathComponent }
        message = "\(frames.count)장"
    }

    func move(_ frame: AvatarFrame, by offset: Int) {
        guard let i = frames.firstIndex(where: { $0.id == frame.id }) else { return }
        let j = i + offset
        guard frames.indices.contains(j) else { return }
        frames.swapAt(i, j)
    }

    func remove(_ frame: AvatarFrame) { frames.removeAll { $0.id == frame.id } }

    func reverse() { frames.reverse() }

    /// 세로 36픽셀(메뉴 막대 18pt 의 두 배)로 줄여 PNG 로 저장한다
    func save() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard !clean.isEmpty, clean != AvatarRunner.builtInName, !clean.hasPrefix(".") else { message = "이름을 적어 주세요."; return }
        guard !frames.isEmpty else { message = "그림을 한 장 이상 넣어 주세요."; return }
        let fm = FileManager.default
        let dir = AvatarRunner.folder.appendingPathComponent(clean, isDirectory: true)
        let temp = AvatarRunner.folder.appendingPathComponent(".saving-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
            for (i, frame) in frames.enumerated() {
                guard let data = Self.png(frame.image) else { continue }
                try data.write(to: temp.appendingPathComponent(String(format: "frame-%02d.png", i)))
            }
            if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
            try fm.moveItem(at: temp, to: dir)
            // 이름을 바꿔 저장했으면 옛 폴더는 지운다
            if !editing.isEmpty, editing != clean {
                try? fm.removeItem(at: AvatarRunner.folder.appendingPathComponent(editing))
            }
        } catch {
            try? fm.removeItem(at: temp)
            message = "저장하지 못했어요: \(error.localizedDescription)"
            return
        }
        editing = clean
        name = clean
        message = "저장했어요. 메뉴 막대에서 달리고 있어요."
        reload()
        onSaved(clean)
    }

    func deleteCurrent() {
        guard !editing.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "‘\(editing)’ 캐릭터를 지울까요?"
        alert.informativeText = "그림 파일이 함께 지워집니다. 되돌릴 수 없어요."
        alert.addButton(withTitle: "지우기")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let gone = editing
        try? FileManager.default.removeItem(at: AvatarRunner.folder.appendingPathComponent(gone))
        startNew()
        reload()
        onDeleted(gone)
    }

    private static func png(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), cg.height > 0 else { return nil }
        let height = 36
        let width = max(1, min(120, Int((Double(cg.width) / Double(cg.height) * Double(height)).rounded())))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        ctx.cgContext.interpolationQuality = .high
        ctx.cgContext.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return rep.representation(using: .png, properties: [:])
    }
}

struct AvatarMakerView: View {
    @ObservedObject var model: AvatarMakerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Menu(model.editing.isEmpty ? "새 캐릭터" : "고치는 중: \(model.editing)") {
                    Button("새 캐릭터") { model.startNew() }
                    if !model.existing.isEmpty { Divider() }
                    ForEach(model.existing, id: \.self) { name in
                        Button(name) { model.load(name) }
                    }
                }
                .frame(width: 190)
                TextField("캐릭터 이름", text: $model.name)
                    .textFieldStyle(.roundedBorder)
            }

            // 미리 보기: 크게 한 번, 메뉴 막대 크기로 한 번
            HStack(spacing: 16) {
                TimelineView(.animation(minimumInterval: 1.0 / 8, paused: model.frames.isEmpty)) { timeline in
                    let index = model.frames.isEmpty ? 0 : Int(timeline.date.timeIntervalSinceReferenceDate * 8) % model.frames.count
                    HStack(spacing: 16) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.06))
                            if model.frames.indices.contains(index) {
                                Image(nsImage: model.frames[index].image).resizable().interpolation(.high).scaledToFit().padding(12)
                            } else {
                                Text("그림을 추가하면\n여기서 움직여요").font(.system(size: 12)).multilineTextAlignment(.center).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 150, height: 110)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("메뉴 막대에서는 이렇게 보여요").font(.system(size: 11)).foregroundStyle(.secondary)
                            ZStack {
                                RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.42, green: 0.42, blue: 0.68))
                                if model.frames.indices.contains(index) {
                                    Image(nsImage: model.frames[index].image).resizable().interpolation(.high).scaledToFit().frame(height: 18)
                                }
                            }
                            .frame(width: 90, height: 24)
                            Text(model.frames.isEmpty ? "PNG 여러 장이나 움직이는 GIF 를 넣어요.\n배경이 투명한 그림이 잘 어울려요."
                                 : "\(model.frames.count)장 · 저장할 때 세로 36픽셀로 줄여요.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            // 장면 순서
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(model.frames.enumerated()), id: \.element.id) { index, frame in
                        VStack(spacing: 4) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06))
                                Image(nsImage: frame.image).resizable().interpolation(.high).scaledToFit().padding(5)
                            }
                            .frame(width: 66, height: 52)
                            Text("\(index + 1)").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
                            HStack(spacing: 2) {
                                Button { model.move(frame, by: -1) } label: { Image(systemName: "chevron.left") }
                                    .disabled(index == 0)
                                Button { model.remove(frame) } label: { Image(systemName: "xmark") }
                                Button { model.move(frame, by: 1) } label: { Image(systemName: "chevron.right") }
                                    .disabled(index == model.frames.count - 1)
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 10, weight: .bold))
                        }
                    }
                    if model.frames.isEmpty {
                        Text("아직 그림이 없어요").font(.system(size: 12)).foregroundStyle(.secondary).frame(height: 90)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: 104)

            HStack {
                Button("그림 추가…") { model.addImages() }
                Button("순서 뒤집기") { model.reverse() }.disabled(model.frames.count < 2)
                Button("모두 빼기") { model.frames = [] }.disabled(model.frames.isEmpty)
                Spacer()
                if !model.editing.isEmpty {
                    Button("캐릭터 지우기", role: .destructive) { model.deleteCurrent() }
                }
                Button("저장하고 쓰기") { model.save() }
                    .keyboardShortcut(.defaultAction)
            }
            Text(model.message).font(.system(size: 11)).foregroundStyle(.secondary).frame(height: 14, alignment: .leading)
        }
        .padding(16)
        .frame(width: 520)
    }
}

/// 설정 창과 캐릭터 만들기 창을 띄운다
final class AuxWindows {
    let prefs = PrefsModel()
    let maker = AvatarMakerModel()
    private var settingsWindow: NSWindow?
    private var makerWindow: NSWindow?

    private func make(_ title: String, _ controller: NSViewController) -> NSWindow {
        let w = NSWindow(contentViewController: controller)
        w.title = title
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        return w
    }

    func showSettings() {
        if settingsWindow == nil {
            settingsWindow = make("맥살림 설정", NSHostingController(rootView: SettingsView(model: prefs)))
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func showMaker(editing: String) {
        maker.reload()
        if makerWindow == nil {
            makerWindow = make("캐릭터 만들기", NSHostingController(rootView: AvatarMakerView(model: maker)))
        }
        if makerWindow?.isVisible != true {
            if maker.existing.contains(editing) { maker.load(editing) } else { maker.startNew() }
        }
        NSApp.activate(ignoringOtherApps: true)
        makerWindow?.makeKeyAndOrderFront(nil)
    }

    var settingsVisible: Bool { settingsWindow?.isVisible == true }
    var makerVisible: Bool { makerWindow?.isVisible == true }
}
