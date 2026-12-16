import Foundation
import IOKit.pwr_mgt

/// 기능 1: IOKit 전원 어서션으로 디스플레이·시스템 잠자기를 막는다.
/// 어서션은 프로세스가 끝나면 시스템이 자동으로 거둬 가므로 따로 복구할 것이 없다.
final class AwakeAssertion {
    private var displayID: IOPMAssertionID = 0
    private var systemID: IOPMAssertionID = 0
    private(set) var isHeld = false

    @discardableResult
    func acquire() -> Bool {
        guard !isHeld else { return true }
        let reason = "MacSallim: keep display awake" as CFString  // pmset 은 한글 이름을 빈칸으로 보여 준다
        let r1 = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                             IOPMAssertionLevel(kIOPMAssertionLevelOn), reason, &displayID)
        let r2 = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                             IOPMAssertionLevel(kIOPMAssertionLevelOn), reason, &systemID)
        if r1 != kIOReturnSuccess || r2 != kIOReturnSuccess {
            if r1 == kIOReturnSuccess { IOPMAssertionRelease(displayID) }
            if r2 == kIOReturnSuccess { IOPMAssertionRelease(systemID) }
            displayID = 0; systemID = 0
            return false
        }
        isHeld = true
        return true
    }

    func release() {
        guard isHeld else { return }
        IOPMAssertionRelease(displayID)
        IOPMAssertionRelease(systemID)
        displayID = 0; systemID = 0
        isHeld = false
    }
}
