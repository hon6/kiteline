import Foundation

/// 开源版不含电脑之间经中继连接：替身（同样的接口，隧道一律连不上；电脑之间照常直连——局域网、公网 IP、自己的组网）
final class PeerTunnel {
    typealias Reply = PeerComputers.Reply

    let relay: String
    let hostKey: Data
    private(set) var closed = true
    private(set) var why = "not included in this build"
    var alive: Bool { false }

    init(relay: String, hostKey: Data, keys: MPKeys, pass: String) {
        self.relay = relay
        self.hostKey = hostKey
    }

    func connect(timeout: TimeInterval, completion: @escaping (RemoteError?) -> Void) {
        DispatchQueue.main.async { completion(RemoteError("此版本不支持经中继连接其他电脑，请填对方电脑的地址")) }
    }

    func close(_ reason: String) {}

    func request(_ method: String, _ path: String, query: [String: String], headers: [String: String], body: Data?, timeout: TimeInterval,
                 completion: @escaping (Result<Reply, RemoteError>) -> Void) {
        DispatchQueue.main.async { completion(.failure(RemoteError(self.why))) }
    }

    func stream(_ method: String, _ path: String, query: [String: String], headers: [String: String],
                onData: @escaping (Data) -> Void, onEnd: @escaping (String) -> Void) -> PeerCancellable {
        DispatchQueue.main.async { onEnd(self.why) }
        return TunnelStreamHandle()
    }
}

/// 可以取消的长连接：直连是 URLSessionDataTask
protocol PeerCancellable: AnyObject {
    func cancel()
}

extension URLSessionDataTask: PeerCancellable {}

final class TunnelStreamHandle: PeerCancellable {
    var cancelAction: (() -> Void)?
    func cancel() { cancelAction?() }
}

final class PeerTunnels {
    func ready(_ peer: PeerComputer) -> (Bool, String) { (false, "此版本不支持经中继连接其他电脑") }

    func get(_ peer: PeerComputer, timeout: TimeInterval = 15, completion: @escaping (Result<PeerTunnel, RemoteError>) -> Void) {
        DispatchQueue.main.async { completion(.failure(RemoteError("此版本不支持经中继连接其他电脑"))) }
    }

    func drop(_ id: String) {}
}
