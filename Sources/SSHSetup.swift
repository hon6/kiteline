import Foundation
import KitelineKit

/// 引导式添加 Remote-SSH 主机（来源页「添加设备 / Agent」→「Linux / Mac 服务器」）：
/// 填用户名、IP、密码 → 用密码连上并检查远端有 python3 → 一键把本机公钥加进远端 authorized_keys（本机没有就生成一把 ed25519）→
/// 确认已能免密（BatchMode）再加成来源。密码只在这一步交给 ssh（经 SSH_ASKPASS 从环境变量读），不写进任何文件、不保存。
/// VS Code 的 Remote-SSH 默认也读 ~/.ssh/id_* 这几把钥匙，所以装好后它也能免密连。
enum SSHSetup {
    struct Target {
        var user: String
        var host: String
        var port: Int?
        /// ssh 命令里的写法：user@host（没填用户名就只写主机，按 ~/.ssh/config 或本机用户名）
        var destination: String { user.isEmpty ? host : "\(user)@\(host)" }
        var portArgs: [String] { port.map { ["-p", String($0)] } ?? [] }
    }

    enum Check {
        case keyless          // 本来就能免密登录（ssh 配置 / 已有钥匙），直接加
        case password         // 密码登录成功，可以装钥匙
    }

    private static let ssh = URL(fileURLWithPath: "/usr/bin/ssh")
    private static let common = ["-o", "ConnectTimeout=8", "-o", "StrictHostKeyChecking=accept-new", "-o", "ServerAliveInterval=5"]
    /// 远端检查：有 python3（观察器要用），顺带报系统名
    private static let probe = "command -v python3 >/dev/null && echo KL_OK $(uname -s 2>/dev/null)"

    /// 先试免密，不行且给了密码再用密码试。completion 在主线程回
    static func check(_ target: Target, password: String, completion: @escaping (Result<Check, RemoteError>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            func finish(_ result: Result<Check, RemoteError>) { DispatchQueue.main.async { completion(result) } }
            let batch = run(["-o", "BatchMode=yes"] + common + target.portArgs + [target.destination, probe], password: nil)
            if batch.out.contains("KL_OK") { finish(.success(.keyless)); return }
            // ssh 自己出错退出码是 255；别的退出码是远端命令的，说明已经登录上了、只是没有 python3
            if batch.status != 255, batch.status >= 0 {
                finish(.failure(RemoteError(L("远端未安装 python3，请先在这台主机上安装（如 sudo apt install python3）")))); return
            }
            guard !password.isEmpty else {
                finish(.failure(RemoteError(reason(batch.err, status: batch.status, passwordTried: false)))); return
            }
            let pw = run(passwordOptions + common + target.portArgs + [target.destination, probe], password: password)
            if pw.out.contains("KL_OK") { finish(.success(.password)); return }
            if pw.status != 255, pw.status >= 0 {
                finish(.failure(RemoteError(L("已登录，但远端未安装 python3，请先在这台主机上安装（如 sudo apt install python3）")))); return
            }
            finish(.failure(RemoteError(reason(pw.err, status: pw.status, passwordTried: true))))
        }
    }

    /// 一键免密：本机公钥（没有就生成）加进远端 ~/.ssh/authorized_keys，再用 BatchMode 确认能免密登录
    static func installKey(_ target: Target, password: String, completion: @escaping (Result<Void, RemoteError>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            func finish(_ result: Result<Void, RemoteError>) { DispatchQueue.main.async { completion(result) } }
            let key: String
            do { key = try publicKey() } catch let error as RemoteError { finish(.failure(error)); return } catch {
                finish(.failure(RemoteError(error.localizedDescription))); return
            }
            let quoted = "'" + key.replacingOccurrences(of: "'", with: "'\\''") + "'"
            // 末行没换行先补一个，免得和上一把钥匙连成一行；已有同一把不重复加；SELinux 的机器顺手恢复标签
            let script = """
            k=\(quoted)
            umask 077
            mkdir -p "$HOME/.ssh" && touch "$HOME/.ssh/authorized_keys" || exit 3
            chmod 700 "$HOME/.ssh"; chmod 600 "$HOME/.ssh/authorized_keys"
            f="$HOME/.ssh/authorized_keys"
            if ! grep -qxF "$k" "$f"; then
              if [ -s "$f" ] && [ -n "$(tail -c 1 "$f")" ]; then echo >> "$f"; fi
              printf '%s\\n' "$k" >> "$f" || exit 3
            fi
            command -v restorecon >/dev/null 2>&1 && restorecon -R "$HOME/.ssh" >/dev/null 2>&1
            echo KL_KEY_OK
            """
            let done = run(passwordOptions + common + target.portArgs + [target.destination, "sh", "-s"], password: password, input: script)
            guard done.out.contains("KL_KEY_OK") else {
                finish(.failure(RemoteError(L("未能写入远端的 authorized_keys：%@", lastLine(done.err) ?? L("退出码 %@", "\(done.status)"))))); return
            }
            let verify = run(["-o", "BatchMode=yes"] + common + target.portArgs + [target.destination, probe], password: nil)
            guard verify.out.contains("KL_OK") else {
                finish(.failure(RemoteError(L("公钥已加入远端，但仍无法免密登录（%@）。可能是本机私钥设置了口令，或远端 sshd 禁用了公钥登录。",
                                               lastLine(verify.err) ?? L("退出码 %@", "\(verify.status)"))))); return
            }
            Log.write("已为 \(target.destination) 配置免密登录")
            finish(.success(()))
        }
    }

    // MARK: - 内部

    /// 只用密码 / 键盘交互登录：本机钥匙有口令时 askpass 会被问口令，答成登录密码就错了
    private static let passwordOptions = ["-o", "BatchMode=no", "-o", "PubkeyAuthentication=no",
                                          "-o", "PreferredAuthentications=keyboard-interactive,password",
                                          "-o", "NumberOfPasswordPrompts=1"]

    /// 本机公钥：ssh 默认会试的那几把里第一把有 .pub 的；都没有就生成 ~/.ssh/id_ed25519（无口令，同 ssh-keygen 默认位置）
    static func publicKey() throws -> String {
        let dir = (NSHomeDirectory() as NSString).appendingPathComponent(".ssh")
        for name in ["id_ed25519", "id_ecdsa", "id_rsa"] {
            let pub = (dir as NSString).appendingPathComponent("\(name).pub")
            if FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent(name)),
               let text = try? String(contentsOfFile: pub, encoding: .utf8),
               let line = text.split(separator: "\n").first, !line.isEmpty {
                return String(line).trimmingCharacters(in: .whitespaces)
            }
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = (dir as NSString).appendingPathComponent("id_ed25519")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        let comment = "kiteline@" + (Host.current().localizedName ?? "mac").replacingOccurrences(of: " ", with: "-")
        process.arguments = ["-q", "-t", "ed25519", "-N", "", "-C", comment, "-f", file]
        process.standardInput = FileHandle.nullDevice
        let err = Pipe()
        process.standardError = err
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let text = try? String(contentsOfFile: file + ".pub", encoding: .utf8),
              let line = text.split(separator: "\n").first else {
            let reason = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw RemoteError(L("生成本机 SSH 密钥失败：%@", reason.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        Log.write("已生成本机 SSH 密钥 ~/.ssh/id_ed25519")
        return String(line)
    }

    private static func lastLine(_ text: String) -> String? {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty && !$0.hasPrefix("Warning: Permanently added") }
    }

    /// 把 ssh 的报错换成新手看得懂的话
    private static func reason(_ err: String, status: Int32, passwordTried: Bool) -> String {
        let text = err.lowercased()
        if text.contains("could not resolve") { return L("找不到这台主机，请检查 IP 或域名") }
        if status == -2 || text.contains("timed out") || text.contains("no route") { return L("连接超时：请确认 IP 正确、这台主机已开机，且与本机网络互通") }
        if text.contains("connection refused") { return L("对方拒绝连接：这台主机可能没有开启 SSH 服务，或端口不对") }
        if text.contains("host key verification failed") || text.contains("remote host identification has changed") {
            return L("这台主机的身份标识与之前记录的不一致（可能重装过系统）。如确认无误，请在终端运行 ssh-keygen -R 主机地址 后重试")
        }
        if text.contains("connection closed") || text.contains("connection reset") {
            // 新版 OpenSSH 输错密码后会按来源暂时拒绝连接（PerSourcePenalties），连接一上来就被关
            return L("服务器暂时拒绝了连接（可能刚才尝试次数过多）。请稍等半分钟后重试")
        }
        if text.contains("permission denied") {
            return passwordTried ? L("用户名或密码不正确") : L("需要密码：请填写这台主机的登录密码")
        }
        return lastLine(err) ?? L("ssh 退出码 %@", "\(status)")
    }

    /// 跑一次 ssh。给了密码就经 SSH_ASKPASS 交给它：临时脚本只是 printf 环境变量，密码本身不落盘
    private static func run(_ arguments: [String], password: String?, input: String? = nil, timeout: TimeInterval = 40)
        -> (status: Int32, out: String, err: String) {
        let process = Process()
        process.executableURL = ssh
        process.arguments = arguments
        var askpass: URL?
        if let password {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("kiteline-askpass-\(UUID().uuidString).sh")
            try? "#!/bin/sh\nprintf '%s\\n' \"$KITELINE_SSH_SECRET\"\n".write(to: url, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            askpass = url
            var env = ProcessInfo.processInfo.environment
            env["SSH_ASKPASS"] = url.path
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["DISPLAY"] = env["DISPLAY"] ?? "kiteline:0"   // 老版本 ssh 要有 DISPLAY 才用 askpass
            env["KITELINE_SSH_SECRET"] = password
            process.environment = env
        }
        defer { if let askpass { try? FileManager.default.removeItem(at: askpass) } }
        let out = Pipe(), err = Pipe(), inPipe = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = input == nil ? FileHandle.nullDevice : inPipe
        do { try process.run() } catch { return (-1, "", error.localizedDescription) }
        if let input {
            inPipe.fileHandleForWriting.write(Data(input.utf8))
            try? inPipe.fileHandleForWriting.close()
        }
        let timer = DispatchWorkItem(block: { if process.isRunning { process.terminate() } })
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        // 超时被结束的（信号退出）记成 -2，别当成远端命令的退出码
        let status = process.terminationReason == .uncaughtSignal ? -2 : process.terminationStatus
        return (status, String(data: outData, encoding: .utf8) ?? "", String(data: errData, encoding: .utf8) ?? "")
    }
}
