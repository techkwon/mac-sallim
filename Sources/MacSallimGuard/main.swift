// MacSallimGuard — 맥살림 앱이 (강제 종료·충돌 포함) 어떤 식으로든 끝나면
// 덮개 모드가 바꿔 둔 잠자기 설정(SleepDisabled)을 원래대로 돌린다.
// 사용법: MacSallimGuard <앱 pid> <표식 파일 경로>
import Foundation
import IOKit

let args = CommandLine.arguments
guard args.count == 3, let pid = pid_t(args[1]) else {
    FileHandle.standardError.write("usage: MacSallimGuard <pid> <marker>\n".data(using: .utf8)!)
    exit(2)
}
let marker = args[2]

// 로그아웃·터미널 종료 때 앱보다 먼저 죽지 않도록 한다.
signal(SIGHUP, SIG_IGN)
signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)

// 앱 프로세스가 끝날 때까지 기다린다.
let kq = kqueue()
var change = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC),
                    flags: UInt16(EV_ADD | EV_ONESHOT), fflags: UInt32(NOTE_EXIT), data: 0, udata: nil)
if kevent(kq, &change, 1, nil, 0, nil) != -1 {
    var event = kevent()
    while kevent(kq, nil, 0, &event, 1, nil) == -1 && errno == EINTR {}
}
// (등록 실패 = 이미 끝난 프로세스)

// 정상 종료라면 앱이 직접 되돌리고 표식을 지운다. 잠깐 기다렸다 확인한다.
usleep(300_000)
guard let previous = try? String(contentsOfFile: marker, encoding: .utf8) else { exit(0) }

func run(_ path: String, _ arguments: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run(); p.waitUntilExit() } catch {}
}

// 우리가 켜기 전에 이미 1이었다면(사용자가 직접 설정) 건드리지 않는다.
if previous.trimmingCharacters(in: .whitespacesAndNewlines) != "1" {
    run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", "0"])
}
try? FileManager.default.removeItem(atPath: marker)

// 덮개가 닫혀 있으면 바로 재운다(가방 속 과열 방지).
let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
if root != 0 {
    let closed = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? Bool ?? false
    IOObjectRelease(root)
    if closed { run("/usr/bin/pmset", ["sleepnow"]) }
}
exit(0)
