import Foundation
import ObjectiveC

/// 기능 3: macOS 내장 충전 한도(시스템 설정 > 배터리 > 충전, macOS 26.4+)를 읽고 바꾼다.
///
/// 한도를 지키는 일은 macOS(PowerUIAgent)가 한다. 이 앱은 설정 값만 바꾸므로 앱이 꺼져도 한도는 그대로 지켜지고,
/// 관리자 권한이나 SMC 접근이 필요 없다.
///
/// 통로: 시스템 설정이 쓰는 PowerUI.framework 의 PowerUISmartChargeClient (비공개 API).
/// 공개된 읽기 경로가 없고(단축어에는 ‘Set charge limit’ 동작만 있다) pmset 으로는 바꿀 수 없어서 이것을 쓴다.
/// 이 통로가 막히면 단축어 "맥살림 충전 80" 같은 이름의 단축어를 실행하는 것으로 물러난다.
final class ChargeLimiter {
    private let client: NSObject?

    private typealias BoolFn = @convention(c) (AnyObject, Selector) -> Bool
    private typealias GetFn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>) -> UInt8
    private typealias SetFn = @convention(c) (AnyObject, Selector, UInt8, UnsafeMutablePointer<NSError?>) -> Bool
    private typealias ListFn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>) -> AnyObject?

    private static let supportedSel = NSSelectorFromString("isMCLSupported")
    private static let getSel = NSSelectorFromString("getMCLLimitWithError:")
    private static let setSel = NSSelectorFromString("setMCLLimit:error:")
    private static let listSel = NSSelectorFromString("availableChargeLimitsWithError:")
    private static let stateSel = NSSelectorFromString("isMCLCurrentlyEnabled:")
    private typealias StateFn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>) -> UInt64

    init() {
        dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW)
        let initSel = NSSelectorFromString("initWithClientName:")
        guard let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type,
              cls.instancesRespond(to: initSel),
              cls.instancesRespond(to: Self.supportedSel),
              cls.instancesRespond(to: Self.getSel),
              cls.instancesRespond(to: Self.setSel),
              let allocated = cls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject,
              let object = allocated.perform(initSel, with: "com.techkwon.macsallim")?.takeUnretainedValue() as? NSObject
        else {
            client = nil
            return
        }
        client = object
    }

    /// 이 맥과 macOS 가 충전 한도를 지원하고, 우리가 그 설정에 닿을 수 있는가
    var isSupported: Bool {
        guard let client else { return false }
        let f = unsafeBitCast(client.method(for: Self.supportedSel), to: BoolFn.self)
        return f(client, Self.supportedSel)
    }

    /// 지금 시스템에 설정된 충전 한도(%). 한도가 없으면 100. 읽지 못하면 nil.
    func currentLimit() -> Int? {
        guard let client, isSupported else { return nil }
        var error: NSError?
        let f = unsafeBitCast(client.method(for: Self.getSel), to: GetFn.self)
        let value = Int(f(client, Self.getSel, &error))
        guard error == nil, (50...100).contains(value) else { return nil }
        return value
    }

    /// 한도가 ‘임시 해제’(배터리 메뉴·시스템 설정의 "지금 완전히 충전", 다음 날까지) 상태인가.
    /// 이 맥에서 잰 값: 한도 없음 0, 한도 적용 중 1, 임시 해제 3. 임시 해제 중에는 currentLimit 이 100 으로 읽힌다.
    var isTemporarilyDisabled: Bool {
        guard let client, isSupported, client.responds(to: Self.stateSel) else { return false }
        var error: NSError?
        let f = unsafeBitCast(client.method(for: Self.stateSel), to: StateFn.self)
        return f(client, Self.stateSel, &error) == 3 && error == nil
    }

    /// 시스템이 받아 주는 한도 목록(이 맥에서는 80·85·90·95·100)
    func availableLimits() -> [Int] {
        guard let client, isSupported, client.responds(to: Self.listSel) else { return [80, 100] }
        var error: NSError?
        let f = unsafeBitCast(client.method(for: Self.listSel), to: ListFn.self)
        let list = (f(client, Self.listSel, &error) as? [NSNumber])?.map { $0.intValue } ?? []
        return list.isEmpty ? [80, 100] : list.sorted(by: >)
    }

    /// 한도를 바꾸고, 다시 읽어 실제로 반영됐는지 확인한다.
    func setLimit(_ percent: Int) -> Bool {
        if let client, isSupported {
            var error: NSError?
            let f = unsafeBitCast(client.method(for: Self.setSel), to: SetFn.self)
            if f(client, Self.setSel, UInt8(percent), &error), error == nil, currentLimit() == percent {
                return true
            }
        }
        // 물러날 곳: 사용자가 만들어 둔 단축어(‘충전 한도 설정’ 동작 하나짜리)
        let result = runCommand("/usr/bin/shortcuts", ["run", "맥살림 충전 \(percent)"])
        guard result.status == 0 else { return false }
        if let now = currentLimit() { return now == percent }
        return true
    }
}
