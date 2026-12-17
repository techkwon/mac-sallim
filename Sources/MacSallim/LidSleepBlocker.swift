import Foundation

/// 기능 2의 저수준 부분: `pmset -a disablesleep` 로 덮개를 닫아도 잠들지 않게 한다.
/// root 권한은 한 번 설치하는 sudoers 규칙(scripts/lid-helper.sh)으로 얻는다.
/// 앱은 비밀번호를 받거나 저장하지 않는다. 인증 창은 macOS 가 띄운다.
final class LidSleepBlocker {
    private var guardProcess: Process?
    /// 지금 이 앱이 SleepDisabled 를 1 로 만들어 둔 상태인가
    var isActive: Bool { FileManager.default.fileExists(atPath: Paths.lidMarker) }

    var helperInstalled: Bool {
        FileManager.default.fileExists(atPath: Paths.sudoersFile)
            || FileManager.default.fileExists(atPath: Paths.legacySudoersFile)
    }

    private func pmsetDisableSleep(_ on: Bool) -> Bool {
        let r = runCommand("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", on ? "1" : "0"])
        return r.status == 0
    }

    /// 잠자기 차단을 켠다. 실패하면 false.
    func activate() -> Bool {
        if isActive { return true }
        guard let before = SystemState.sleepDisabled() else { return false }
        // 표식을 먼저 남긴다: 켠 직후 죽어도 다음 실행 때 복구할 수 있다.
        do { try (before ? "1" : "0").write(toFile: Paths.lidMarker, atomically: true, encoding: .utf8) }
        catch { return false }
        guard pmsetDisableSleep(true), SystemState.sleepDisabled() == true else {
            // 켜졌는지 확인하지 못했으면 켜진 채 남지 않도록 반드시 되돌린다.
            if !before { _ = pmsetDisableSleep(false) }
            try? FileManager.default.removeItem(atPath: Paths.lidMarker)
            return false
        }
        startGuard()
        return true
    }

    /// 원래 값으로 돌린다. 되돌리지 못하면 false(표식은 남겨 다음에 다시 시도).
    @discardableResult
    func deactivate() -> Bool {
        guard let before = try? String(contentsOfFile: Paths.lidMarker, encoding: .utf8) else { return true }
        // 이미 0 이면(재시동·수동 복구 등) 표식만 지운다.
        if before.trimmingCharacters(in: .whitespacesAndNewlines) != "1", SystemState.sleepDisabled() != false {
            guard pmsetDisableSleep(false) else { return false }
        }
        try? FileManager.default.removeItem(atPath: Paths.lidMarker)
        return true
    }

    /// 앱이 죽어도 설정을 되돌려 줄 감시 프로그램을 띄운다(앱과 이름이 달라 killall 에도 남는다).
    private func startGuard() {
        if let g = guardProcess, g.isRunning { return }
        let guardURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/MacSallimGuard")
        let fallback = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent("MacSallimGuard")
        let url = FileManager.default.isExecutableFile(atPath: guardURL.path) ? guardURL : fallback
        guard FileManager.default.isExecutableFile(atPath: url.path) else { return }
        let p = Process()
        p.executableURL = url
        p.arguments = [String(ProcessInfo.processInfo.processIdentifier), Paths.lidMarker]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        guardProcess = p
    }

    var guardRunning: Bool { guardProcess?.isRunning ?? false }

    func sleepNow() {
        if Simulation.drySleep { Simulation.sleepRequests += 1; return }
        runCommand("/usr/bin/pmset", ["sleepnow"])
    }

    // MARK: 도우미 설치/제거 — macOS 관리자 인증 창을 한 번 띄운다

    enum HelperAction: String { case install, uninstall }

    func runHelper(_ action: HelperAction, completion: @escaping (Bool, String) -> Void) {
        guard let script = Bundle.main.path(forResource: "lid-helper", ofType: "sh") else {
            completion(false, "앱 번들에서 lid-helper.sh 를 찾지 못했습니다. scripts/bundle.sh 로 만든 앱에서 실행해 주세요.")
            return
        }
        let prompt = action == .install
            ? "맥살림이 ‘덮개 닫아도 깨어 있기’ 도우미를 설치하려고 합니다."
            : "맥살림이 ‘덮개 닫아도 깨어 있기’ 도우미를 제거하려고 합니다."
        // 경로·인자는 argv 로 넘기고 AppleScript 의 quoted form 으로 감싼다.
        let source = """
        on run argv
            do shell script "/bin/sh " & quoted form of (item 1 of argv) & " " & quoted form of (item 2 of argv) & " " & quoted form of (item 3 of argv) with prompt (item 4 of argv) with administrator privileges
        end run
        """
        let uid = String(getuid())
        DispatchQueue.global(qos: .userInitiated).async {
            let r = runCommand("/usr/bin/osascript", ["-e", source, script, action.rawValue, uid, prompt])
            DispatchQueue.main.async { completion(r.status == 0, r.output) }
        }
    }
}
