import Foundation

#if canImport(NIOSSH)
import NIOCore
import NIOPosix
import NIOSSH

/// 手机直接经 SSH 在一台电脑上跑一段命令（「帮电脑安装」用：PairView 的 RemoteInstallSheet）。
/// 用的是 Apple 的 swift-nio-ssh（Apache 2.0）；只用密码登录，密码只在这一次连接里用，不保存、不写日志。
/// 主机指纹不核对（第一次连这台电脑，没有可比的）：跟 ssh 第一次连接时选「yes」一样。
enum SSHExec {
    static let available = true

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// 在 host 上跑 command：input 写进它的标准输入后关掉；输出按行交给 line（标准输出、标准错误合在一起）；返回退出码
    static func run(host: String, port: Int = 22, user: String, password: String, command: String, input: Data,
                    line: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        defer { group.shutdownGracefully { _ in } }
        let loop = group.next()
        let finish = Finish(loop.makePromise(of: Int32.self))
        let auth = PasswordAuth(user: user, password: password) { finish.fail(Failure(message: $0)) }
        let bootstrap = ClientBootstrap(group: loop)
            .connectTimeout(.seconds(8))
            .channelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_NODELAY), value: 1)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    let ssh = NIOSSHHandler(role: .client(.init(userAuthDelegate: auth, serverAuthDelegate: AnyHostKey())),
                                            allocator: channel.allocator, inboundChildChannelInitializer: nil)
                    try channel.pipeline.syncOperations.addHandler(ssh)
                    try channel.pipeline.syncOperations.addHandler(ErrorCatcher(finish: finish))
                }
            }
        let channel: Channel
        do {
            channel = try await bootstrap.connect(host: host, port: port).get()
        } catch {
            throw Failure(message: connectMessage(error))
        }
        defer { channel.close(promise: nil) }
        // 连接断了（比如密码错了对方直接断开）：不再等
        channel.closeFuture.whenComplete { _ in finish.fail(Failure(message: L("连接已断开"))) }
        let child = loop.makePromise(of: Channel.self)
        child.futureResult.whenFailure { finish.fail($0) }
        channel.pipeline.handler(type: NIOSSHHandler.self).whenComplete { result in
            switch result {
            case .success(let ssh):
                ssh.createChannel(child, channelType: .session) { childChannel, type in
                    guard type == .session else { return childChannel.eventLoop.makeFailedFuture(Failure(message: L("连接失败"))) }
                    return childChannel.eventLoop.makeCompletedFuture {
                        try childChannel.pipeline.syncOperations.addHandler(ExecHandler(command: command, input: input, line: line, finish: finish))
                    }
                }
            case .failure(let error):
                child.fail(error)
            }
        }
        return try await withTaskCancellationHandler {
            try await finish.promise.futureResult.get()
        } onCancel: {
            channel.close(promise: nil)
        }
    }

    private static func connectMessage(_ error: Error) -> String {
        let text = String(describing: error).lowercased()
        if text.contains("refused") {
            return L("这台电脑没有开启 SSH。Mac 请在「系统设置 › 通用 › 共享」中打开「远程登录」；Linux 请安装并启动 openssh-server。")
        }
        if text.contains("timeout") || text.contains("timed out") {
            return L("连接超时，请确认电脑已开机，并和手机在同一网络中。")
        }
        if text.contains("unreachable") || text.contains("no route") {
            return L("无法访问这个地址，请确认电脑和手机在同一网络中。")
        }
        return L("无法连接到这台电脑：%@", error.localizedDescription)
    }
}

/// 结果只交一次（成功、出错、断开谁先到算谁）；都在同一个事件循环上调
private final class Finish: @unchecked Sendable {
    let promise: EventLoopPromise<Int32>
    private var done = false
    init(_ promise: EventLoopPromise<Int32>) { self.promise = promise }
    func succeed(_ code: Int32) { promise.futureResult.eventLoop.execute { [self] in guard !done else { return }; done = true; promise.succeed(code) } }
    func fail(_ error: Error) { promise.futureResult.eventLoop.execute { [self] in guard !done else { return }; done = true; promise.fail(error) } }
}

/// 只试一次密码：对方不收密码登录、或者密码错了，直接报给用户
private final class PasswordAuth: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private var offer: NIOSSHUserAuthenticationOffer?
    private let failed: (String) -> Void
    init(user: String, password: String, failed: @escaping (String) -> Void) {
        offer = NIOSSHUserAuthenticationOffer(username: user, serviceName: "", offer: .password(.init(password: password)))
        self.failed = failed
    }

    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        guard availableMethods.contains(.password) else {
            nextChallengePromise.succeed(nil)
            failed(L("这台电脑不允许用密码登录 SSH，请在电脑上手动安装 Kiteline。"))
            return
        }
        if let offer {
            self.offer = nil
            nextChallengePromise.succeed(offer)
        } else {
            nextChallengePromise.succeed(nil)
            failed(L("用户名或密码不正确"))
        }
    }
}

private final class AnyHostKey: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        validationCompletePromise.succeed(())
    }
}

private final class ErrorCatcher: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = Any
    let finish: Finish
    init(finish: Finish) { self.finish = finish }
    func errorCaught(context: ChannelHandlerContext, error: Error) {
        finish.fail(SSHExec.Failure(message: L("连接出错：%@", String(describing: error))))
        context.close(promise: nil)
    }
}

/// 一条 exec 会话：发命令 → 写标准输入并关掉 → 收输出（按行）→ 退出码
private final class ExecHandler: ChannelDuplexHandler, @unchecked Sendable {
    typealias InboundIn = SSHChannelData
    typealias InboundOut = ByteBuffer
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = SSHChannelData

    private let command: String
    private let input: Data
    private let line: @Sendable (String) -> Void
    private let finish: Finish
    private var pending = Data()
    private var status: Int32?

    init(command: String, input: Data, line: @escaping @Sendable (String) -> Void, finish: Finish) {
        self.command = command
        self.input = input
        self.line = line
        self.finish = finish
    }

    func handlerAdded(context: ChannelHandlerContext) {
        context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { error in
            context.fireErrorCaught(error)
        }
    }

    func channelActive(context: ChannelHandlerContext) {
        let request = SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true)
        let promise = context.eventLoop.makePromise(of: Void.self)
        context.triggerUserOutboundEvent(request, promise: promise)
        promise.futureResult.whenComplete { [self] result in
            switch result {
            case .success:
                let buffer = context.channel.allocator.buffer(bytes: input)
                context.writeAndFlush(wrapOutboundOut(SSHChannelData(type: .channel, data: .byteBuffer(buffer)))).whenComplete { _ in
                    context.close(mode: .output, promise: nil)
                }
            case .failure:
                finish.fail(SSHExec.Failure(message: L("电脑拒绝执行命令")))
            }
        }
        context.fireChannelActive()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let data = unwrapInboundIn(data)
        guard case .byteBuffer(let bytes) = data.data else { return }
        pending.append(contentsOf: bytes.readableBytesView)
        while let newline = pending.firstIndex(of: 0x0A) {
            let chunk = pending[pending.startIndex..<newline]
            pending.removeSubrange(pending.startIndex...newline)
            line(String(decoding: chunk, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let exit = event as? SSHChannelRequestEvent.ExitStatus {
            status = Int32(exit.exitStatus)
        } else {
            context.fireUserInboundEventTriggered(event)
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        if !pending.isEmpty { line(String(decoding: pending, as: UTF8.self)); pending.removeAll() }
        finish.succeed(status ?? -1)
        context.fireChannelInactive()
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        let buffer = unwrapOutboundIn(data)
        context.write(wrapOutboundOut(SSHChannelData(type: .channel, data: .byteBuffer(buffer))), promise: promise)
    }
}
#else
/// 没编进 SSH 库的版本（截图版、命令行检查）：没有「帮电脑安装」
enum SSHExec {
    static let available = false
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
    static func run(host: String, port: Int = 22, user: String, password: String, command: String, input: Data,
                    line: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        throw Failure(message: L("此版本不支持"))
    }
}
#endif
