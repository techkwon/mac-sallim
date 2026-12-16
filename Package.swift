// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacSallim",
    platforms: [.macOS(.v13)],
    targets: [
        // 메뉴 막대 앱 본체
        .executableTarget(
            name: "MacSallim",
            path: "Sources/MacSallim",
            swiftSettings: [.unsafeFlags(["-swift-version", "5"])]
        ),
        // 앱이 비정상 종료돼도 잠자기 설정을 되돌리는 작은 감시 프로그램
        .executableTarget(
            name: "MacSallimGuard",
            path: "Sources/MacSallimGuard",
            swiftSettings: [.unsafeFlags(["-swift-version", "5"])]
        ),
    ]
)
