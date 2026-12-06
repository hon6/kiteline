import Foundation
import Network
import Observation

#if !KITELINE_MAC   // 只在手机上用

/// 「帮电脑安装」（12-05 反馈：电脑开着、是 Mac 或 Linux 的话，手机一键帮它装好 Kiteline、配好）：
/// 找局域网里开着 SSH 的电脑 → 输电脑的账号密码 → 手机经 SSH（SSHExec）下载官网安装包、装好、启动，
/// 让它出一个 6 位配对码 → 手机拿这个码按地址配对（Pairing.pair(address:code:)）。
/// 只做 Mac 和 Linux（Windows 默认没有 SSH 服务器）。密码只在这次连接里用：经标准输入交给脚本，不进命令行、不保存。
enum RemoteInstall {
    /// 一台开着 SSH 的电脑
    struct Host: Identifiable, Hashable {
        var id: String { address }
        let address: String
        var name: String
        /// 从 SSH 欢迎语看出来的系统（Ubuntu、Debian、Windows……），看不出来为空
        var system: String = ""
        /// Windows 的 SSH：不支持远程安装
        var windows = false
    }

    /// 安装进度（脚本里 KL_STEP 打出来的）
    enum Step: String, CaseIterable {
        case connect, download, install, start, pair
        var title: String {
            switch self {
            case .connect: return L("连接电脑")
            case .download: return L("下载安装包")
            case .install: return L("安装")
            case .start: return L("启动 Kiteline")
            case .pair: return L("配对")
            }
        }
    }

    /// 跑完拿到的配对地址（带 HTTPS 端口）和配对码；出错抛 SSHExec.Failure（已翻成人话）
    static func install(host: String, user: String, password: String, step: @escaping @Sendable (Step) -> Void) async throws -> (address: String, code: String) {
        let feed = try await latest()
        let env = [
            "KL_MAC_URL": feed["mac"]?.url, "KL_MAC_SHA": feed["mac"]?.sha256,
            "KL_MAC12_URL": feed["mac12"]?.url ?? feed["mac"]?.url, "KL_MAC12_SHA": feed["mac12"]?.sha256 ?? feed["mac"]?.sha256,
            "KL_LINUX_URL": feed["linux"]?.url, "KL_LINUX_SHA": feed["linux"]?.sha256,
        ].map { key, value in "\(key)='\((value ?? "").replacingOccurrences(of: "'", with: ""))'" }.sorted().joined(separator: "\n")
        // 第一行是密码（脚本 read 进 KL_PW，装依赖时给 sudo -S），后面是脚本；整段经标准输入进去
        let input = Data((password + "\n" + env + "\n" + script).utf8)
        let collector = Collector()
        let target = Self.split(host)
        let status = try await SSHExec.run(host: target.host, port: target.port, user: user, password: password, command: launcher, input: input) { line in
            if line.hasPrefix("KL_STEP "), let value = Step(rawValue: String(line.dropFirst(8))) { step(value) }
            collector.add(line)
        }
        let lines = collector.lines
        if let code = lines.last(where: { $0.hasPrefix("KL_CODE ") })?.dropFirst(8), code.count == 6 {
            let port = lines.last(where: { $0.hasPrefix("KL_PORT ") }).flatMap { Int($0.dropFirst(8)) } ?? 8766
            let address = target.host.contains(":") ? "[\(target.host)]" : target.host
            return ("\(address):\(port)", String(code))
        }
        let reason = lines.last(where: { $0.hasPrefix("KL_ERR ") }).map { String($0.dropFirst(7)) }
        let detail = lines.filter { $0.hasPrefix("KL_LOG ") }.map { String($0.dropFirst(7)) }.suffix(3).joined(separator: "\n")
        throw SSHExec.Failure(message: message(reason, status: status, detail: detail))
    }

    /// 「地址」或「地址:SSH 端口」
    static func split(_ text: String) -> (host: String, port: Int) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let colon = trimmed.lastIndex(of: ":"), trimmed.filter({ $0 == ":" }).count == 1, let port = Int(trimmed[trimmed.index(after: colon)...]) {
            return (String(trimmed[..<colon]), port)
        }
        return (trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), 22)
    }

    /// 官网 latest.json 里各平台的下载地址和 SHA-256
    private static func latest() async throws -> [String: (url: String, sha256: String)] {
        guard let (data, _) = try? await URLSession.shared.data(from: AppUpdates.feed),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let platforms = json["platforms"] as? [String: [String: Any]] else {
            throw SSHExec.Failure(message: L("无法获取安装包信息，请检查手机网络后重试"))
        }
        var result: [String: (url: String, sha256: String)] = [:]
        for (key, value) in platforms {
            if let url = value["url"] as? String, let sha = value["sha256"] as? String { result[key] = (url, sha) }
        }
        return result
    }

    private static func message(_ reason: String?, status: Int32, detail: String) -> String {
        let text: String
        switch reason ?? "" {
        case "windows": text = L("暂不支持为 Windows 电脑远程安装，请在电脑上打开官网下载安装。")
        case "unsupported": text = L("暂不支持这台电脑的系统，请在电脑上打开官网下载安装。")
        case "notloggedin": text = L("这台 Mac 当前没有以该用户登录桌面。请先在 Mac 上登录这个账户，再重试。")
        case "download": text = L("电脑下载安装包失败，请确认电脑能访问互联网。")
        case "checksum": text = L("安装包校验未通过，请重试。")
        case "mount", "copy": text = L("安装到「应用程序」文件夹失败，请在 Mac 上手动安装。")
        case "nopython": text = L("这台电脑没有安装 Python 3（需要 3.10 或更新版本）。请先执行 sudo apt install python3 python3-venv。")
        case "oldpython": text = L("这台电脑的 Python 版本过旧，需要 3.10 或更新版本。")
        case "novenv": text = L("这台电脑缺少 python3-venv，且自动安装未成功。请在电脑上执行 sudo apt install python3-venv 后重试。")
        case "install": text = L("安装未完成。")
        case "start": text = L("Kiteline 已安装，但未能启动。请在电脑上打开 Kiteline 后，用配对码绑定。")
        case "token", "pair": text = L("Kiteline 已安装并启动，但未能取得配对码。请在电脑上打开 Kiteline，用扫码或配对码绑定。")
        default: text = L("安装未完成（退出码 %lld）。", Int(status))
        }
        return detail.isEmpty ? text : text + "\n" + detail
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [String] = []
        func add(_ line: String) { lock.lock(); all.append(line); lock.unlock() }
        var lines: [String] { lock.lock(); defer { lock.unlock() }; return all }
    }

    /// 远端先读第一行密码，余下的存成临时脚本再跑（脚本自己的标准输入是空的，sudo 只从 KL_PW 拿密码）
    private static let launcher = #"/bin/sh -c 'IFS= read -r KL_PW; export KL_PW; f=$(mktemp 2>/dev/null || mktemp -t kl); cat > "$f"; /bin/sh "$f" </dev/null; r=$?; rm -f "$f"; exit $r'"#

    /// 在电脑上跑的安装脚本（POSIX sh，Mac 和 Linux 共用）。输出约定：KL_STEP 步骤、KL_LOG 报错细节、KL_ERR 原因、KL_CODE 配对码
    static let script = #"""
    set -u
    step() { echo "KL_STEP $1"; }
    fail() { echo "KL_ERR $1"; exit 1; }
    T=$(mktemp -d 2>/dev/null || mktemp -d -t kl) || fail install
    trap 'rm -rf "$T"' EXIT
    sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
    fetch() { curl -fsSL --retry 2 --connect-timeout 15 -o "$2" "$1" || fail download; [ "$(sha "$2")" = "$3" ] || fail checksum; }
    up() { curl -s -o /dev/null -m 2 "http://127.0.0.1:$(port)/" ; }
    waitup() { i=0; while [ $i -lt 45 ]; do up && return 0; sleep 2; i=$((i+1)); done; return 1; }
    logtail() { tail -n 4 "$1" 2>/dev/null | sed 's/^/KL_LOG /'; }
    step connect
    case "$(uname -s)" in
    Darwin)
      [ "$(stat -f %Su /dev/console)" = "$(id -un)" ] || fail notloggedin
      APP=""
      for d in /Applications "$HOME/Applications"; do [ -d "$d/Kiteline.app" ] && APP="$d/Kiteline.app"; done
      if [ -z "$APP" ]; then
        step download
        major=$(sw_vers -productVersion | cut -d. -f1)
        if [ "$major" -lt 14 ]; then fetch "$KL_MAC12_URL" "$T/k.dmg" "$KL_MAC12_SHA"; else fetch "$KL_MAC_URL" "$T/k.dmg" "$KL_MAC_SHA"; fi
        step install
        hdiutil attach -nobrowse -readonly -quiet -mountpoint "$T/m" "$T/k.dmg" || fail mount
        DEST=/Applications
        [ -w /Applications ] || { mkdir -p "$HOME/Applications"; DEST="$HOME/Applications"; }
        ditto "$T/m/Kiteline.app" "$DEST/Kiteline.app" 2>"$T/log" || { logtail "$T/log"; hdiutil detach -quiet "$T/m"; fail copy; }
        hdiutil detach -quiet "$T/m"
        APP="$DEST/Kiteline.app"
      fi
      step start
      CFG="$HOME/Library/Application Support/TARS/config.json"
      port() { plutil -extract mobile.port raw -o - "$CFG" 2>/dev/null || echo 8765; }
      open -g "$APP" || fail start
      waitup || fail start
      sleep 1
      PORT=$(port)
      HP=$(plutil -extract mobile.httpsPort raw -o - "$CFG" 2>/dev/null || echo 0)
      TOKEN=$(plutil -extract mobile.token raw -o - "$CFG" 2>/dev/null)
      [ -n "$TOKEN" ] || fail token
      step pair
      R=$(curl -s -m 10 -X POST -H "X-CCP-Token: $TOKEN" -H 'Content-Type: application/json' -d '{}' "http://127.0.0.1:$PORT/api/computers/pairing")
      ;;
    Linux)
      command -v python3 >/dev/null 2>&1 || fail nopython
      python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' || fail oldpython
      if [ ! -x "$HOME/.local/bin/kiteline" ]; then
        if ! python3 -c 'import ensurepip, venv' >/dev/null 2>&1; then
          if command -v apt-get >/dev/null 2>&1 && [ -n "${KL_PW:-}" ]; then
            step install
            printf '%s\n' "$KL_PW" | sudo -S -p '' apt-get install -y python3-venv >"$T/apt.log" 2>&1 || { logtail "$T/apt.log"; fail novenv; }
          else
            fail novenv
          fi
        fi
        step download
        fetch "$KL_LINUX_URL" "$T/k.tgz" "$KL_LINUX_SHA"
        step install
        tar xzf "$T/k.tgz" -C "$T" || fail install
        GUI=0
        if command -v loginctl >/dev/null 2>&1; then
          for s in $(loginctl list-sessions --no-legend 2>/dev/null | awk -v u="$(id -un)" '$3 == u { print $1 }'); do
            case "$(loginctl show-session "$s" -p Type --value 2>/dev/null)" in x11|wayland) GUI=1 ;; esac
          done
        fi
        if [ $GUI = 1 ]; then
          bash "$T/Kiteline/install.sh" >"$T/log" 2>&1 || { logtail "$T/log"; fail install; }
        else
          bash "$T/Kiteline/install.sh" --service >"$T/log" 2>&1 || { logtail "$T/log"; fail install; }
        fi
      fi
      step start
      CFG="${XDG_CONFIG_HOME:-$HOME/.config}/kiteline/config.json"
      port() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("mobile", {}).get("port", 8765))' "$CFG" 2>/dev/null || echo 8765; }
      # systemd 用户服务：没开 linger 的话 SSH 一断就被停掉，手机还没来得及配对。自己开不了就用这次的密码 sudo
      if systemctl --user cat kiteline.service >/dev/null 2>&1 && [ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" != yes ]; then
        loginctl enable-linger "$(id -un)" >/dev/null 2>&1 || { [ -n "${KL_PW:-}" ] && printf '%s\n' "$KL_PW" | sudo -S -p '' loginctl enable-linger "$(id -un)" >/dev/null 2>&1; } || true
      fi
      if ! up; then
        if systemctl --user cat kiteline.service >/dev/null 2>&1; then
          systemctl --user start kiteline.service >/dev/null 2>&1
        else
          (setsid nohup "$HOME/.local/bin/kiteline" --background >/dev/null 2>&1 &)
        fi
      fi
      waitup || fail start
      sleep 1
      PORT=$(port)
      HP=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("mobile", {}).get("httpsPort") or 0)' "$CFG" 2>/dev/null || echo 0)
      TOKEN=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["mobile"]["token"])' "$CFG" 2>/dev/null)
      [ -n "$TOKEN" ] || fail token
      step pair
      R=$(curl -s -m 10 -X POST -H "X-CCP-Token: $TOKEN" -H 'Content-Type: application/json' -d '{}' "http://127.0.0.1:$PORT/api/desktop/pairing")
      ;;
    MINGW*|MSYS*|CYGWIN*|Windows*) fail windows ;;
    *) fail unsupported ;;
    esac
    CODE=$(printf '%s' "$R" | sed -n 's/.*"code"[^"]*"\([0-9][0-9][0-9][0-9][0-9][0-9]\)".*/\1/p')
    [ -n "$CODE" ] || fail pair
    case "$HP" in ''|0|*[!0-9]*) HP=$((PORT + 1)) ;; esac
    echo "KL_PORT $HP"
    echo "KL_CODE $CODE"
    """#
}

/// 找局域网里开着 SSH 的电脑：Bonjour（Mac 打开「远程登录」后会广播 _ssh._tcp）+ 扫本网段的 22 端口兜底（Linux 多半不广播）
@MainActor
final class SSHFinder: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    @Tracked var hosts: [RemoteInstall.Host] = []
    @Tracked var scanning = false
    private var browser: NWBrowser?
    private var task: Task<Void, Never>?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_ssh._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            for result in results {
                guard case .service(let name, _, _, _) = result.endpoint else { continue }
                Task { @MainActor in await self?.resolve(result.endpoint, name: name) }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
        scanning = true
        task = Task { [weak self] in
            await self?.scanSubnet()
            self?.scanning = false
        }
    }

    func stop() {
        browser?.cancel()
        browser = nil
        task?.cancel()
        task = nil
    }

    private func add(_ address: String, name: String?, banner: String = "") {
        let (system, windows) = Self.system(banner)
        if let index = hosts.firstIndex(where: { $0.address == address }) {
            if let name, hosts[index].name == address { hosts[index].name = name }
            if !system.isEmpty { hosts[index].system = system; hosts[index].windows = windows }
            return
        }
        hosts.append(RemoteInstall.Host(address: address, name: name ?? address, system: system, windows: windows))
        // 有名字的在前；同类按 IP 数值排（.20 在 .190 前面）
        hosts.sort { a, b in
            let named = (a.name != a.address, b.name != b.address)
            if named.0 != named.1 { return named.0 }
            if named.0 { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return Self.ipKey(a.address).lexicographicallyPrecedes(Self.ipKey(b.address))
        }
    }

    nonisolated private static func ipKey(_ address: String) -> [Int] { address.split(separator: ".").map { Int($0) ?? 0 } }

    /// SSH 欢迎语（如 SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13）里看系统
    nonisolated static func system(_ banner: String) -> (String, Bool) {
        let text = banner.lowercased()
        if text.contains("windows") { return ("Windows", true) }
        for (key, name) in [("ubuntu", "Ubuntu"), ("debian", "Debian"), ("raspbian", "Raspberry Pi OS"), ("freebsd", "FreeBSD")] where text.contains(key) {
            return (name, false)
        }
        if text.contains("dropbear") { return (L("路由器等设备"), false) }
        return ("", false)
    }

    /// Bonjour 名字 → IPv4 地址：连一下，看实际连到的地址
    private func resolve(_ endpoint: NWEndpoint, name: String) async {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let connection = NWConnection(to: endpoint, using: parameters)
        let address: String? = await withCheckedContinuation { continuation in
            var finished = false
            func done(_ value: String?) {
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: value)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case .hostPort(let host, _) = connection.currentPath?.remoteEndpoint {
                        done(Self.text(host))
                    } else { done(nil) }
                case .failed, .cancelled: done(nil)
                default: break
                }
            }
            connection.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { done(nil) }
        }
        if let address { add(address, name: name.replacingOccurrences(of: ".local", with: "")) }
    }

    nonisolated private static func text(_ host: NWEndpoint.Host) -> String? {
        switch host {
        case .ipv4(let address): return "\(address)".components(separatedBy: "%").first
        case .name(let name, _): return name
        default: return nil
        }
    }

    /// 本网段（/24 以内）逐个试 22 端口：最多 48 个同时连，每个 1.2 秒
    private func scanSubnet() async {
        guard let (base, own) = Self.localSubnet() else { return }
        let candidates = (1...254).map { "\(base).\($0)" }.filter { $0 != own }
        await withTaskGroup(of: (address: String, name: String?, banner: String)?.self) { group in
            var index = 0
            func next() {
                guard index < candidates.count else { return }
                let address = candidates[index]
                index += 1
                group.addTask {
                    guard let banner = await Self.probe(address) else { return nil }
                    return (address, await Self.hostName(address), banner)
                }
            }
            for _ in 0..<48 { next() }
            while let found = await group.next() {
                if Task.isCancelled { group.cancelAll(); return }
                if let found { add(found.address, name: found.name, banner: found.banner) }
                next()
            }
        }
    }

    /// 22 端口通不通；通的话顺便读 SSH 欢迎语（第一行，用来看系统）。不通返回 nil
    nonisolated private static func probe(_ address: String) async -> String? {
        let connection = NWConnection(host: NWEndpoint.Host(address), port: 22, using: .tcp)
        return await withCheckedContinuation { continuation in
            let lock = NSLock()
            var finished = false
            var connected = false
            @Sendable func done(_ value: String?) {
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: value)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    lock.lock(); connected = true; lock.unlock()
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 255) { data, _, _, _ in
                        let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                        done(text.components(separatedBy: "\n").first ?? "")
                    }
                    // 欢迎语没来也算通
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) { done("") }
                case .failed, .cancelled, .waiting: done(nil)
                default: break
                }
            }
            connection.start(queue: .global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) {
                lock.lock(); let ok = connected; lock.unlock()
                if !ok { done(nil) }
            }
        }
    }

    /// 反查名字（路由器给的局域网主机名）；查不到、太慢都返回 nil
    nonisolated private static func hostName(_ address: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var sin = sockaddr_in()
                sin.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                sin.sin_family = sa_family_t(AF_INET)
                guard inet_pton(AF_INET, address, &sin.sin_addr) == 1 else { continuation.resume(returning: nil); return }
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = withUnsafePointer(to: &sin) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &buffer, socklen_t(buffer.count), nil, 0, NI_NAMEREQD)
                    }
                }
                guard result == 0 else { continuation.resume(returning: nil); return }
                let name = String(cString: buffer).replacingOccurrences(of: ".local", with: "").replacingOccurrences(of: ".lan", with: "")
                continuation.resume(returning: name.isEmpty || name == address ? nil : name)
            }
        }
    }

    /// Wi-Fi（en0）的 IPv4 前三段和本机地址；子网比 /24 大的也只扫这 254 个
    nonisolated private static func localSubnet() -> (String, String)? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let item = cursor {
            defer { cursor = item.pointee.ifa_next }
            guard let addr = item.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  String(cString: item.pointee.ifa_name).hasPrefix("en") else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: buffer)
            let parts = ip.split(separator: ".")
            guard parts.count == 4, !ip.hasPrefix("169.254") else { continue }
            return (parts.prefix(3).joined(separator: "."), ip)
        }
        return nil
    }
}
#endif
