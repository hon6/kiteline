import Foundation

/// 开源版不含这个入口：替身（start 直接报错，入口不启动；其余代码照常编译）
final class MPGate {
    static var remoteAllowed: Bool { false }
    let keys = MPKeys()
    private(set) var port: UInt16 = 0
    var relay: MPRelayLink?

    init(route: @escaping (HTTPRequest, @escaping (HTTPServer.Reply) -> Void) -> Void, hostName: @escaping () -> String) {}

    func start(host: String, port: UInt16) throws {
        throw NSError(domain: "MPGate", code: 1, userInfo: [NSLocalizedDescriptionKey: "not included in this build"])
    }

    func startSecure(host: String, port: UInt16, identity: SecIdentity) {}

    func stop() {}
}

/// 本机小程序通道的长期密钥（替身：没有密钥，也不记绑定）
final class MPKeys {
    var publicB64URL: String { "" }
    func boundKey(_ token: String) -> String? { nil }
    func bind(_ token: String, _ clientKey: Data) {}
}

final class MPRelayLink {
    init?(gate: MPGate, relay: String) { return nil }
    func start() {}
    func stop() {}
}
