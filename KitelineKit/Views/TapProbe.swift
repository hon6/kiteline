#if DEBUG && os(iOS) && !SNAPSHOT && !targetEnvironment(macCatalyst)
import UIKit

/// 调试版的点击探针（12-05 查「项目页左边两个筛选点不动」用）：每次手指落下，记下落点和最上层接住这次点击的视图链、
/// 链上挂着的手势，写到 Documents/tap-probe.jsonl（最多留 200 行）。不拦点击、不改行为，只记录。
/// 取回：xcrun devicectl device copy from --device <id> --domain-type appDataContainer --domain-identifier com.mrhong.tars.ios --source Documents/tap-probe.jsonl --destination ...
enum TapProbe {
    private final class Recorder: UIGestureRecognizer {
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            defer { state = .failed }
            guard let touch = touches.first, let window = view as? UIWindow else { return }
            let point = touch.location(in: window)
            var chain: [String] = []
            var node: UIView? = window.hitTest(point, with: event)
            while let v = node, chain.count < 40 {
                var line = String(describing: type(of: v))
                let f = v.convert(v.bounds, to: window)
                line += " [\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))]"
                if let gs = v.gestureRecognizers, !gs.isEmpty {
                    line += " g:" + gs.map { String(describing: type(of: $0)) + ($0.isEnabled ? "" : "(off)") }.joined(separator: ",")
                }
                if !v.isUserInteractionEnabled { line += " noUI" }
                chain.append(line)
                node = v.superview
            }
            TapProbe.write(["t": Date().timeIntervalSince1970, "x": Int(point.x), "y": Int(point.y),
                            "win": String(describing: type(of: window)), "chain": chain])
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    }

    private static var observer: NSObjectProtocol?
    private static let queue = DispatchQueue(label: "tap-probe")

    static func install() {
        observer = NotificationCenter.default.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? UIWindow,
                  !(window.gestureRecognizers ?? []).contains(where: { $0 is Recorder }) else { return }
            let r = Recorder(target: nil, action: nil)
            r.cancelsTouchesInView = false
            r.delaysTouchesBegan = false
            r.delaysTouchesEnded = false
            window.addGestureRecognizer(r)
        }
    }

    private static func write(_ row: [String: Any]) {
        queue.async {
            guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
                  let data = try? JSONSerialization.data(withJSONObject: row) else { return }
            let url = dir.appendingPathComponent("tap-probe.jsonl")
            var lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            lines.append(String(decoding: data, as: UTF8.self))
            if lines.count > 200 { lines.removeFirst(lines.count - 200) }
            try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
#endif
