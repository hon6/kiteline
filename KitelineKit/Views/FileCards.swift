import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// 对话里提到的文件画成卡片（12-02 用户要的）：
// - 图片直接显示；视频是带封面的小播放器（卡片里播、进度、倍速、旋转、全屏）；音频是小播放条；
// - PDF、Word、Excel、PPT、网页、压缩包……是文件卡片：名称、类型、大小、电脑上的存放路径，轻点预览，旁边能下载（存到手机 /「下载」文件夹）、转发。
// 文件留在电脑上：卡片信息走 /api/fileinfo，封面 / 第一页走 /api/filethumb，音视频按段取（/api/download?offset=&length=）边下边播，
// 电脑端太旧（没有 fileCards 特性）时只按文件名画卡片，播放前整份取回。

/// 文件按什么样子显示
enum FileKind: Equatable {
    case image, video, audio, pdf, word, sheet, slides, html, text, archive, other

    static func of(_ path: String) -> FileKind {
        switch FileLink.ext(path) {
        case "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tif", "tiff", "svg": return .image
        case "mp4", "mov", "m4v", "avi", "mkv", "webm", "3gp", "wmv", "flv", "mpg", "mpeg": return .video
        case "mp3", "m4a", "wav", "aac", "flac", "ogg", "opus", "aiff", "aif", "amr", "wma", "caf": return .audio
        case "pdf": return .pdf
        case "doc", "docx", "pages", "rtf", "odt": return .word
        case "xls", "xlsx", "xlsm", "csv", "numbers", "ods", "tsv": return .sheet
        case "ppt", "pptx", "key", "odp": return .slides
        case "html", "htm": return .html
        case "txt", "md", "markdown", "log", "json", "jsonl", "yaml", "yml", "xml", "srt", "vtt", "epub": return .text
        case "zip", "rar", "7z", "gz", "tgz", "bz2", "xz", "tar", "dmg", "pkg", "apk", "ipa", "exe", "msi", "deb", "appimage": return .archive
        default: return .other
        }
    }

    /// 回复里提到了就画卡片的：办公文档、图片、音视频、网页、压缩包；代码文件不画（改了哪些源文件那种回复会满屏卡片），
    /// 文本类（.md、.txt、.json……）只认绝对路径（「报告写到 ~/Desktop/总结.md」）
    static func wantsCard(_ path: String) -> Bool {
        let kind = of(path)
        if kind == .other { return false }
        if kind == .text { return FileLink.isAbsolute(path) }
        return true
    }

    var symbol: String {
        switch self {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .pdf: return "doc.richtext"
        case .word: return "doc.text"
        case .sheet: return "tablecells"
        case .slides: return "rectangle.on.rectangle"
        case .html: return "globe"
        case .text: return "doc.plaintext"
        case .archive: return "doc.zipper"
        case .other: return "doc"
        }
    }

    /// 能在手机 / 电脑上直接预览的
    var previewable: Bool { self != .archive && self != .other }
}

/// 电脑上一个文件的信息（/api/fileinfo 的一项）
struct RemoteFileInfo: Equatable {
    var ref: String
    var path: String?
    var name: String?
    var size: Int?
    var mtime: Double?
    var mime: String?
    var error: String?
    var secret = false
    /// 会话在别的电脑上、文件却是在这台电脑（Kiteline 所在的电脑）上找到的
    var local = false

    init(json: [String: Any]) {
        ref = json["ref"] as? String ?? ""
        path = json["path"] as? String
        name = json["name"] as? String
        size = (json["size"] as? NSNumber)?.intValue
        mtime = (json["mtime"] as? NSNumber)?.doubleValue
        mime = json["mime"] as? String
        error = json["error"] as? String
        secret = json["secret"] as? Bool ?? false
        local = json["local"] as? Bool ?? false
    }

    var missing: Bool { error != nil }
}

/// 视频 / 音频的时长、画面大小
struct MediaMeta: Equatable {
    var duration: Double?
    var width: Int?
    var height: Int?
}

/// 文件卡片的数据：信息、预览图、时长，按「会话 key + 消息里写的路径」记在内存里，同一个文件只问一次电脑
@MainActor
final class FileCardStore: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    static let shared = FileCardStore()

    @Tracked private(set) var infos: [String: RemoteFileInfo] = [:]
    @Tracked private(set) var thumbs: [String: PlatformImage] = [:]
    @Tracked private(set) var metas: [String: MediaMeta] = [:]
    /// 取过预览图的（取到没有都记，不反复问）
    private var thumbAsked: Set<String> = []
    private var infoAsked: Set<String> = []

    static func id(_ key: String, _ ref: String) -> String { key + "\n" + ref }

    func info(_ key: String, _ ref: String) -> RemoteFileInfo? { infos[Self.id(key, ref)] }
    func thumb(_ key: String, _ ref: String) -> PlatformImage? { thumbs[Self.id(key, ref)] }
    func meta(_ key: String, _ ref: String) -> MediaMeta? { metas[Self.id(key, ref)] }

    func setMeta(_ key: String, _ ref: String, _ meta: MediaMeta) {
        var merged = metas[Self.id(key, ref)] ?? MediaMeta()
        merged.duration = meta.duration ?? merged.duration
        merged.width = meta.width ?? merged.width
        merged.height = meta.height ?? merged.height
        metas[Self.id(key, ref)] = merged
    }

    static func cwd(_ model: AppModel, _ key: String) -> String? { model.session(key)?.cwd ?? model.pastMeta[key]?.cwd }

    // Mac 主包的 ChatDeck 先把新行挂上量高度，再摘下、正式显示。测量时的 .task 会被取消，
    // 新行却可能已经因为 infoAsked / thumbAsked 跳过了请求。让共享缓存的请求独立于行的生命周期。
    private func fetch(_ api: MacAPI, _ path: String, _ query: [String: String]) async throws -> [String: Any] {
        #if os(macOS) && KL_MODERN
        return try await Task { try await api.get(path, query) }.value
        #else
        return try await api.get(path, query)
        #endif
    }

    /// 一条消息里的几个文件一起问（电脑端旧版没有这个接口：不问，卡片只按文件名显示）
    func load(_ model: AppModel, key: String, refs: [String]) async {
        guard model.hostFeatures.contains("fileCards") else { return }
        let wanted = refs.filter { !infoAsked.contains(Self.id(key, $0)) }
        guard !wanted.isEmpty else { return }
        wanted.forEach { infoAsked.insert(Self.id(key, $0)) }
        var query = ["key": key]
        if let cwd = Self.cwd(model, key) { query["cwd"] = cwd }
        guard let json = try? JSONSerialization.data(withJSONObject: wanted), let text = String(data: json, encoding: .utf8) else { return }
        query["paths"] = text
        do {
            let result = try await fetch(model.api, "/api/fileinfo", query)
            for item in result["files"] as? [[String: Any]] ?? [] {
                let info = RemoteFileInfo(json: item)
                infos[Self.id(key, info.ref)] = info
            }
        } catch {
            // 没连上：下次再显示时重问
            wanted.forEach { infoAsked.remove(Self.id(key, $0)) }
        }
    }

    /// 预览图（视频封面、PDF 第一页、图片缩小版）+ 视频时长、画面大小
    func loadThumb(_ model: AppModel, key: String, ref: String, size: Int = 640) async {
        let id = Self.id(key, ref)
        guard model.hostFeatures.contains("fileCards"), !thumbAsked.contains(id) else { return }
        thumbAsked.insert(id)
        var query = ["key": key, "path": ref, "size": "\(size)"]
        if let cwd = Self.cwd(model, key) { query["cwd"] = cwd }
        do {
            let result = try await fetch(model.api, "/api/filethumb", query)
            if let text = result["thumb"] as? String, let data = Data(base64Encoded: text), let image = PlatformImage(data: data) {
                thumbs[id] = image
            }
            let meta = MediaMeta(duration: (result["duration"] as? NSNumber)?.doubleValue,
                                 width: (result["w"] as? NSNumber)?.intValue, height: (result["h"] as? NSNumber)?.intValue)
            if meta != MediaMeta() { setMeta(key, ref, meta) }
        } catch {
            thumbAsked.remove(id)
        }
    }

    /// 电脑上做不出封面（Linux / Windows 没装 ffmpeg）：手机自己从视频里取一帧（边下边播的那套，只读开头和要的那一帧）
    func posterFromVideo(_ model: AppModel, key: String, ref: String, info: RemoteFileInfo?) async {
        let id = Self.id(key, ref)
        guard thumbs[id] == nil, let asset = MediaSource.asset(model, key: key, ref: ref, info: info) else { return }
        let generator = AVAssetImageGenerator(asset: asset.asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        let duration = try? await asset.asset.load(.duration)
        let seconds = duration.map(CMTimeGetSeconds) ?? 0
        if seconds.isFinite, seconds > 0 { setMeta(key, ref, MediaMeta(duration: seconds)) }
        let at = CMTime(seconds: seconds > 2 ? 1 : 0, preferredTimescale: 600)
        let frame: CGImage?
        if #available(macOS 13, iOS 16, *) {
            frame = try? await generator.image(at: at).image
        } else {
            frame = await Task.detached { try? generator.copyCGImage(at: at, actualTime: nil) }.value
        }
        guard let cgImage = frame else { return }
        #if os(iOS)
        thumbs[id] = UIImage(cgImage: cgImage)
        #else
        thumbs[id] = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #endif
        setMeta(key, ref, MediaMeta(width: cgImage.width, height: cgImage.height))
        _ = asset   // 取完帧之前加载器不能放掉
    }
}

// MARK: - 边下边播

/// 电脑上的音视频：AVPlayer 用自定义网址，数据由 StreamLoader 一段一段向电脑要（经现在连着的那条路：局域网、远程访问、直连的另一台电脑）
struct MediaSource {
    let asset: AVURLAsset
    let loader: StreamLoader?

    static let scheme = "kiteline-stream"

    /// 本机会话（Mac）且文件就在这台电脑上：直接放原文件。电脑端支持分段取：边下边播。都不行返回 nil（要先整份取回）
    @MainActor static func asset(_ model: AppModel, key: String, ref: String, info: RemoteFileInfo?) -> MediaSource? {
        #if os(macOS)
        if model.session(key)?.sourceKind ?? (key.hasPrefix("local") ? "local" : nil) == "local" {
            var local = ((info?.path ?? ref) as NSString).expandingTildeInPath
            if !local.hasPrefix("/"), let cwd = FileCardStore.cwd(model, key) { local = (cwd as NSString).appendingPathComponent(local) }
            if FileManager.default.fileExists(atPath: local) { return MediaSource(asset: AVURLAsset(url: URL(fileURLWithPath: local)), loader: nil) }
        }
        #endif
        guard model.hostFeatures.contains("fileCards"), let info, let size = info.size, size > 0, !info.secret else { return nil }
        var query = ["key": key, "path": ref]
        if let cwd = FileCardStore.cwd(model, key) { query["cwd"] = cwd }
        let ext = FileLink.ext(ref)
        let type = UTType(filenameExtension: ext)?.identifier ?? (info.mime.flatMap { UTType(mimeType: $0)?.identifier } ?? "public.mpeg-4")
        let loader = StreamLoader(api: model.api, query: query, size: Int64(size), contentType: type)
        let url = URL(string: "\(scheme)://file/\(UUID().uuidString).\(ext.isEmpty ? "mp4" : ext)")!
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        return MediaSource(asset: asset, loader: loader)
    }
}

/// AVPlayer 要哪段给哪段：一次向电脑要一段（头一段 512 KB 起播快，之后每段 2 MB），播放器取消了就停
final class StreamLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "kiteline.stream")
    private let api: MacAPI
    private let query: [String: String]
    private let size: Int64
    private let contentType: String
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(api: MacAPI, query: [String: String], size: Int64, contentType: String) {
        self.api = api
        self.query = query
        self.size = size
        self.contentType = contentType
    }

    deinit { tasks.values.forEach { $0.cancel() } }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = contentType
            info.contentLength = size
            info.isByteRangeAccessSupported = true
        }
        guard let request = loadingRequest.dataRequest else {
            loadingRequest.finishLoading()
            return true
        }
        let start = request.currentOffset
        let end = request.requestsAllDataToEndOfResource ? size : min(size, request.requestedOffset + Int64(request.requestedLength))
        let id = ObjectIdentifier(loadingRequest)
        let api = api, query = query, queue = queue
        let pending = loadingRequest
        tasks[id] = Task.detached { [weak self] in
            var offset = start
            var chunk: Int64 = 512 * 1024
            do {
                while offset < end, !Task.isCancelled {
                    var q = query
                    q["offset"] = "\(offset)"
                    q["length"] = "\(min(chunk, end - offset))"
                    let data = try await api.data("/api/download", q)
                    if data.isEmpty || Task.isCancelled { break }
                    queue.sync { if !pending.isCancelled { pending.dataRequest?.respond(with: data) } }
                    offset += Int64(data.count)
                    chunk = 2 * 1024 * 1024
                }
                queue.async { if !pending.isCancelled && !pending.isFinished { pending.finishLoading() } }
            } catch {
                queue.async { if !pending.isCancelled && !pending.isFinished { pending.finishLoading(with: error) } }
            }
            queue.async { self?.tasks[id] = nil }
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        tasks.removeValue(forKey: ObjectIdentifier(loadingRequest))?.cancel()
    }
}

/// 一个音视频卡片的播放状态（卡片和全屏页共用一个，全屏接着卡片的进度放）。同一时间只放一个：开始放这个就停掉别的
@MainActor
final class MediaPlayback: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    private static weak var current: MediaPlayback?
    nonisolated static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    let key: String
    let ref: String
    @Tracked private(set) var player: AVPlayer?
    @Tracked private(set) var playing = false
    @Tracked private(set) var loading = false
    @Tracked private(set) var current: Double = 0
    @Tracked private(set) var duration: Double = 0
    @Tracked var rate: Float = 1 { didSet { if playing { player?.rate = rate } } }
    /// 画面转了几个 90°（拍歪了的视频）
    @Tracked var turns = 0
    @Tracked var fullscreen = false
    @Tracked private(set) var failure: String?
    @Tracked var scrubbing = false
    private var source: MediaSource?
    private var observer: Any?
    private var ended: NSObjectProtocol?
    private var local: URL?

    /// 卡片显示时填上（自测命令用它们照点按钮那样放）
    weak var model: AppModel?
    var info: RemoteFileInfo?
    private static var live: [Weak] = []
    private struct Weak { weak var value: MediaPlayback? }

    init(key: String, ref: String) {
        self.key = key
        self.ref = ref
        Self.live = Self.live.filter { $0.value != nil } + [Weak(value: self)]
    }

    /// 自测：按出现顺序第 n 个（从 1 起）播放器做一件事。play / pause / rate=1.5 / seek=10 / turn / full / state
    static func debug(_ command: String) -> String {
        let alive = live.compactMap(\.value).filter { $0.model != nil }
        let parts = command.split(separator: ":").map(String.init)
        guard parts.count == 2, let n = Int(parts[0]), n >= 1, n <= alive.count, let model = alive[n - 1].model else {
            return "没有第 \(command) 个播放器（共 \(alive.count) 个）"
        }
        let item = alive[n - 1]
        let action = parts[1]
        switch action {
        case "play": if !item.playing { item.toggle(model, info: item.info) }
        case "pause": item.pause()
        case "turn": item.turns = (item.turns + 1) % 4
        case "full": item.fullscreen.toggle()
        default:
            if action.hasPrefix("rate="), let rate = Float(action.dropFirst(5)) { item.rate = rate }
            if action.hasPrefix("seek="), let at = Double(action.dropFirst(5)) { item.seek(at) }
        }
        return "\(FileLink.displayName(item.ref))：\(item.playing ? "播放中" : "未播放") \(clock(item.current))/\(clock(item.duration)) 倍速 \(item.rate) 旋转 \(item.turns * 90)° 全屏 \(item.fullscreen) \(item.failure ?? "")"
    }

    func toggle(_ model: AppModel, info: RemoteFileInfo?) {
        if playing { pause(); return }
        Self.current?.pause()
        Self.current = self
        if let player {
            if duration > 0, current >= duration - 0.3 { player.seek(to: .zero) }
            start(player)
            return
        }
        failure = nil
        if let source = MediaSource.asset(model, key: key, ref: ref, info: info) {
            self.source = source
            attach(AVPlayer(playerItem: AVPlayerItem(asset: source.asset)))
            return
        }
        // 电脑端不支持分段取：整份取回再放（同点开预览，有 50 MB 上限）
        loading = true
        Task {
            var query = ["key": key, "path": ref]
            if let cwd = FileCardStore.cwd(model, key) { query["cwd"] = cwd }
            do {
                let data = try await model.api.data("/api/download", query)
                let file = try FileOpener.save(data, name: FileLink.displayName(ref))
                local = file
                loading = false
                attach(AVPlayer(url: file))
            } catch {
                loading = false
                failure = error.localizedDescription
            }
        }
    }

    private func attach(_ player: AVPlayer) {
        self.player = player
        loading = true
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let item = self.player?.currentItem else { return }
                if !self.scrubbing { self.current = max(0, CMTimeGetSeconds(time)) }
                let total = CMTimeGetSeconds(item.duration)
                if total.isFinite, total > 0, self.duration != total {
                    self.duration = total
                    self.note("可以播放：时长 \(MediaPlayback.clock(total))")
                }
                if item.status == .failed, self.failure == nil {
                    self.note("播放失败：\(item.error?.localizedDescription ?? "")")
                    self.failure = L("无法播放这个文件")
                    self.playing = false
                }
                self.loading = self.playing && player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            }
        }
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.playing = false }
        }
        start(player)
    }

    private func start(_ player: AVPlayer) {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        player.playImmediately(atRate: rate)
        playing = true
        note("开始播放 \(FileLink.displayName(ref)) 倍速 \(rate)")
    }

    /// Mac 上记进日志（自测时核对播没播起来）
    private func note(_ text: String) {
        #if os(macOS)
        KitelineKit.log("[媒体] \(text)")
        #endif
    }

    func pause() {
        if playing { note("暂停 \(FileLink.displayName(ref)) 于 \(MediaPlayback.clock(current))") }
        player?.pause()
        playing = false
        loading = false
    }

    func seek(_ seconds: Double) {
        current = seconds
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(_ delta: Double) { seek(min(max(0, current + delta), max(duration, 0))) }

    func stop() {
        pause()
        if let observer { player?.removeTimeObserver(observer) }
        if let ended { NotificationCenter.default.removeObserver(ended) }
        observer = nil
        ended = nil
        player = nil
        source = nil
    }

    nonisolated static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    nonisolated static func rateText(_ rate: Float) -> String {
        rate == Float(Int(rate)) ? "\(Int(rate))x" : String(format: "%gx", rate)
    }
}

/// AVPlayer 的画面（AVPlayerLayer）
struct PlayerLayerView: View {
    let player: AVPlayer
    var body: some View { Representable(player: player) }

    #if os(iOS)
    private struct Representable: UIViewRepresentable {
        let player: AVPlayer
        func makeUIView(context: Context) -> LayerView { let view = LayerView(); view.playerLayer.player = player; return view }
        func updateUIView(_ view: LayerView, context: Context) { if view.playerLayer.player !== player { view.playerLayer.player = player } }
    }
    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        override init(frame: CGRect) { super.init(frame: frame); playerLayer.videoGravity = .resizeAspect; backgroundColor = .black }
        required init?(coder: NSCoder) { fatalError() }
    }
    #else
    private struct Representable: NSViewRepresentable {
        let player: AVPlayer
        func makeNSView(context: Context) -> LayerView { let view = LayerView(); view.playerLayer.player = player; return view }
        func updateNSView(_ view: LayerView, context: Context) { if view.playerLayer.player !== player { view.playerLayer.player = player } }
    }
    final class LayerView: NSView {
        let playerLayer = AVPlayerLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer = CALayer()
            layer?.backgroundColor = NSColor.black.cgColor
            playerLayer.videoGravity = .resizeAspect
            layer?.addSublayer(playerLayer)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }
    }
    #endif
}

// MARK: - 卡片

/// 一条消息里的文件卡片（画在气泡下面）。refs：消息里写的路径（按出现顺序、已去重）。最多画 6 张，多的给「还有 N 个文件」
struct MessageFiles: KLView {
    @EnvModel private var model
    let key: String
    let refs: [String]
    var mine = false
    @State private var picking = false
    @State private var store = FileCardStore.shared

    static let limit = 8

    /// 画哪几张：回复里提到的要等电脑确认文件在才画（只写了个文件名、是别的目录或别的电脑上的，不画「文件不存在」的卡片，
    /// 正文里那段字照旧）；我发的附件先画上，确认不在了才去掉。电脑端旧版问不了：只画绝对路径的
    private var visible: [String] {
        guard model.hostFeatures.contains("fileCards") else { return mine ? refs : refs.filter(FileLink.isAbsolute) }
        return refs.filter { ref in
            guard let info = store.info(key, ref) else { return mine }
            return !info.missing
        }
    }

    var klBody: some View {
        let all = visible
        let shown = Array(all.prefix(Self.limit))
        VStack(alignment: mine ? .trailing : .leading, spacing: 8) {
            ForEach(shown, id: \.self) { ref in
                FileCard(key: key, ref: ref)
            }
            if all.count > shown.count {
                Button { picking = true } label: {
                    Label(L("还有 %@ 个文件", "\(all.count - shown.count)"), systemImage: "ellipsis.circle")
                        .font(.ui(.caption)).foregroundStyle(.secondary)
                }
                .buttonStyle(.steady(.plain))
            }
        }
        .task(id: refs) { await FileCardStore.shared.load(model, key: key, refs: refs) }
        .sheetPanel(isPresented: $picking) { FilePickSheet(key: key, paths: all) }
    }
}

/// 一个文件：按类型画成图片 / 视频 / 音频 / 文件卡片
struct FileCard: KLView {
    @EnvModel private var model
    let key: String
    let ref: String
    @State private var store = FileCardStore.shared
    @State private var folder: FolderTarget?
    static let folderRequest = Notification.Name("kiteline.fileFolder")
    static let dragRequest = Notification.Name("kiteline.fileDrag")
    /// 自检结果写到哪（Mac：日志；iPhone / iPad：remote-notes.txt）
    @MainActor static var dragLog: (String) -> Void = { _ in }
    @MainActor static var claimed: Set<String> = []

    var klBody: some View {
        let info = store.info(key, ref)
        let kind = FileKind.of(info?.name ?? ref)
        Group {
            if info?.missing == true {
                DocFileCard(key: key, ref: ref, kind: kind, info: info)
            } else {
                switch kind {
                case .image: ImageFileCard(key: key, ref: ref, info: info).fileDrag(key: key, ref: ref, info: info)
                case .video: VideoFileCard(key: key, ref: ref, info: info)   // 拖动只挂在名称那一行：画面上的进度条要能拖
                case .audio: AudioFileCard(key: key, ref: ref, info: info)
                default: DocFileCard(key: key, ref: ref, kind: kind, info: info).fileDrag(key: key, ref: ref, info: info)
                }
            }
        }
        .contextMenu { FileCardMenu(key: key, ref: ref, info: info) { folder = $0 } }
        .sheetPanel(item: $folder) { FileFolderSheet(target: $0) }
        // 自检 / 调试遥控：folder <路径> = 当作在这张卡片的菜单里点了「打开所在文件夹」（只认第一张同路径的卡片）；
        // 路径前加「!」= 不管会话在不在本机都用 App 里的面板（在 Mac 上测面板，不弹访达）
        .onReceive(NotificationCenter.default.publisher(for: Self.folderRequest)) { note in
            guard let raw = note.object as? String else { return }
            let force = raw.hasPrefix("!")
            guard (force ? String(raw.dropFirst()) : raw) == ref, folder == nil, !FileCard.claimed.contains(ref) else { return }
            FileCard.claimed.insert(ref)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { FileCard.claimed.remove(ref) }
            if force { folder = FolderTarget(key: key, path: info?.path ?? ref, local: info?.local == true) }
            else { FileCardActions.revealFolder(model, key: key, ref: ref, info: info) { folder = $0 } }
        }
        // 自检：拖出这张卡片时交出的文件（只认第一张同路径的卡片）
        .onReceive(NotificationCenter.default.publisher(for: Self.dragRequest)) { note in
            guard note.object as? String == ref, !FileCard.claimed.contains("drag:" + ref) else { return }
            FileCard.claimed.insert("drag:" + ref)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { FileCard.claimed.remove("drag:" + ref) }
            let provider = FileCardActions.dragProvider(model, key: key, ref: ref, info: info)
            let type = provider.registeredTypeIdentifiers.first ?? "public.data"
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                let size = url.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? -1
                let text = "[拖出] \(ref) 类型 \(type) 名字 \(provider.suggestedName ?? "-") → \(url?.path ?? "无") 大小 \(size) \(error.map { "出错 \($0.localizedDescription)" } ?? "")"
                DispatchQueue.main.async { FileCard.dragLog(text) }
            }
        }
    }
}

/// 把文件卡片拖到桌面、访达、微信等别的 App 里：本机的文件给原文件；别的电脑上的，放手时才从电脑取回
extension FileCardActions {
    @MainActor static func dragProvider(_ model: AppModel, key: String, ref: String, info: RemoteFileInfo?) -> NSItemProvider {
        let name = info?.name ?? FileLink.displayName(ref)
        #if os(macOS)
        if isLocal(model, key) || info?.local == true {
            var local = ((info?.path ?? ref) as NSString).expandingTildeInPath
            if !local.hasPrefix("/"), let cwd = model.session(key)?.cwd ?? model.pastMeta[key]?.cwd { local = (cwd as NSString).appendingPathComponent(local) }
            if FileManager.default.fileExists(atPath: local), let provider = NSItemProvider(contentsOf: URL(fileURLWithPath: local)) {
                provider.suggestedName = name
                return provider
            }
        }
        #endif
        let provider = NSItemProvider()
        provider.suggestedName = (name as NSString).deletingPathExtension
        let type = UTType(filenameExtension: FileLink.ext(name)) ?? .data
        provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { completion in
            Task { @MainActor in
                do { completion(try await FileOpener.fetchForDrag(model, key: key, path: ref), false, nil) }
                catch { completion(nil, false, error) }
            }
            return nil
        }
        return provider
    }
}

private struct FileDragModifier: ViewModifier {
    @EnvModel private var model
    let key: String
    let ref: String
    let info: RemoteFileInfo?

    func body(content: Content) -> some View {
        if info?.missing == true || info?.secret == true {
            content
        } else {
            content.onDrag { FileCardActions.dragProvider(model, key: key, ref: ref, info: info) }
        }
    }
}

extension View {
    /// 文件卡片可拖出（拖到桌面、别的 App）
    func fileDrag(key: String, ref: String, info: RemoteFileInfo?) -> some View {
        modifier(FileDragModifier(key: key, ref: ref, info: info))
    }
}

/// 卡片上「…」和右键菜单里的操作
struct FileCardMenu: View {
    @EnvModel private var model
    let key: String
    let ref: String
    let info: RemoteFileInfo?
    /// 「打开所在文件夹」在 App 里列出（会话不在这台电脑上时）；nil = 不放这一项（所在文件夹面板里的文件）
    var openFolder: ((FolderTarget) -> Void)? = nil

    var body: some View {
        Button { FileOpener.shared.open(model, key: key, path: ref) } label: { Label(L("打开预览"), systemImage: "eye") }
        if let openFolder, model.hostFeatures.contains("folder") || FileCardActions.isLocal(model, key) {
            Button { FileCardActions.revealFolder(model, key: key, ref: ref, info: info, open: openFolder) } label: {
                #if os(macOS)
                Label(FileCardActions.isLocal(model, key) || info?.local == true ? L("在访达中显示") : L("打开所在文件夹"), systemImage: "folder")
                #else
                Label(L("打开所在文件夹"), systemImage: "folder")
                #endif
            }
        }
        #if os(iOS)
        Divider()
        Button { FileOpener.shared.open(model, key: key, path: ref, forward: true) } label: { Label(L("转发到会话"), systemImage: "bubble.left.and.text.bubble.right") }
        Button { FileOpener.shared.open(model, key: key, path: ref, share: true) } label: { Label(L("转发到其他 App"), systemImage: "square.and.arrow.up") }
        Button { FileOpener.shared.open(model, key: key, path: ref, download: true) } label: { Label(L("存储到「文件」"), systemImage: "arrow.down.circle") }
        #else
        if !(FileCardActions.isLocal(model, key) || info?.local == true) {
            Button { FileOpener.shared.open(model, key: key, path: ref, download: true) } label: { Label(L("下载到「下载」文件夹"), systemImage: "arrow.down.circle") }
        }
        #endif
        Button { Clipboard.copy(info?.path ?? ref) } label: { Label(L("拷贝路径"), systemImage: "doc.on.doc") }
    }
}

enum FileCardActions {
    @MainActor static func isLocal(_ model: AppModel, _ key: String) -> Bool {
        (model.session(key)?.sourceKind ?? (key.hasPrefix("local") ? "local" : nil)) == "local"
    }

    /// 打开所在文件夹：Mac 上文件就在本机的（本机会话，或别的电脑的会话、文件在本机找到的）在访达中显示并选中；
    /// 其余（手机、远端电脑上的）在 App 里列出那个文件夹
    @MainActor static func revealFolder(_ model: AppModel, key: String, ref: String, info: RemoteFileInfo?, open: (FolderTarget) -> Void) {
        #if os(macOS)
        if isLocal(model, key) || info?.local == true {
            var local = ((info?.path ?? ref) as NSString).expandingTildeInPath
            if !local.hasPrefix("/"), let cwd = model.session(key)?.cwd ?? model.pastMeta[key]?.cwd { local = (cwd as NSString).appendingPathComponent(local) }
            if FileManager.default.fileExists(atPath: local) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: local)])
                return
            }
        }
        #endif
        open(FolderTarget(key: key, path: info?.path ?? ref, local: info?.local == true))
    }

    /// 「PDF · 2.3 MB · 12月2日 14:31」
    static func detail(_ kind: FileKind, ref: String, info: RemoteFileInfo?, meta: MediaMeta? = nil) -> String {
        if let error = info?.error {
            return error.hasPrefix("文件不存在") ? L("电脑上找不到这个文件") : error
        }
        let ext = FileLink.ext(info?.name ?? ref).uppercased()
        var parts: [String] = [ext.isEmpty ? L("文件") : ext]
        if let width = meta?.width, let height = meta?.height { parts.append("\(width)×\(height)") }
        if let duration = meta?.duration, duration > 0 { parts.append(MediaPlayback.clock(duration)) }
        if let size = info?.size { parts.append(Bytes.size(size)) }
        if let mtime = info?.mtime, mtime > 0 {
            parts.append(Date(timeIntervalSince1970: mtime / 1000).formatted(.dateTime.month().day().hour().minute()))
        }
        return parts.joined(separator: " · ")
    }

    /// 存放路径：电脑上的完整路径（家目录写成 ~）
    static func location(ref: String, info: RemoteFileInfo?) -> String { Bytes.shortPath(info?.path ?? ref) }
}

/// 卡片的外框：同助手气泡的底色、圆角
private struct CardFrame: ViewModifier {
    var width: CGFloat = 300
    func body(content: Content) -> some View {
        content
            .frame(width: width, alignment: .leading)
            .background(Theme.botBubble, in: RoundedRectangle(cornerRadius: ChatType.radius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: ChatType.radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: ChatType.radius, style: .continuous))
    }
}

/// 名称、详情、路径三行（卡片底部共用）
private struct FileCaption: View {
    let name: String
    let detail: String
    let location: String
    var missing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.ui(.subheadline)).fontWeight(.medium).lineLimit(2).truncationMode(.middle)
                .multilineTextAlignment(.leading).foregroundStyle(missing ? .secondary : .primary)
            Text(detail).font(.ui(.caption2)).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 3) {
                Image(systemName: "folder").font(.system(size: 9))
                Text(location).lineLimit(1).truncationMode(.middle)
            }
            .font(.ui(.caption2)).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 下载按钮（卡片右侧）：手机上存到「文件」，Mac 上存进「下载」文件夹（本机的文件在访达中显示）
private struct DownloadButton: View {
    @EnvModel private var model
    let key: String
    let ref: String

    var body: some View {
        Button { FileOpener.shared.open(model, key: key, path: ref, download: true) } label: {
            Image(systemName: "arrow.down.circle").font(.system(size: 20, weight: .regular)).foregroundStyle(.secondary)
                .frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.steady(.plain))
        .accessibilityLabel(Text("下载"))
    }
}

/// PDF、Word、Excel、PPT、网页、压缩包……：图标（有第一页预览就用预览）+ 名称 / 类型大小 / 路径，轻点预览，右边下载
struct DocFileCard: KLView {
    @EnvModel private var model
    let key: String
    let ref: String
    let kind: FileKind
    let info: RemoteFileInfo?
    @State private var store = FileCardStore.shared

    var klBody: some View {
        let missing = info?.missing == true
        let thumb = store.thumb(key, ref)
        HStack(spacing: 10) {
            ZStack {
                if let thumb {
                    Image(platform: thumb).resizable().scaledToFill()
                } else {
                    Color.primary.opacity(0.06)
                    Image(systemName: kind.symbol).font(.system(size: 20, weight: .regular)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).hairlineBorder(Color.primary.opacity(0.08)))
            FileCaption(name: info?.name ?? FileLink.displayName(ref),
                        detail: FileCardActions.detail(kind, ref: ref, info: info),
                        location: FileCardActions.location(ref: ref, info: info), missing: missing)
            if !missing { DownloadButton(key: key, ref: ref) }
        }
        .padding(10)
        .modifier(CardFrame())
        .opacity(missing ? 0.7 : 1)
        .onTapGesture { guard TouchTravel.isTap, !missing else { return }; FileOpener.shared.open(model, key: key, path: ref) }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("轻点打开预览"))
        .task(id: info?.mtime) {
            // PDF、文稿、表格、幻灯片：要一张第一页的小图（电脑上做得出才有）
            guard [.pdf, .word, .sheet, .slides, .html].contains(kind), info?.path != nil, info?.secret == false else { return }
            await store.loadThumb(model, key: key, ref: ref, size: 160)
        }
    }
}

/// 图片：直接显示（电脑上缩好的图），下面一行名称和大小；轻点看原图（可缩放、可转发）
struct ImageFileCard: KLView {
    @EnvModel private var model
    let key: String
    let ref: String
    let info: RemoteFileInfo?
    @State private var store = FileCardStore.shared

    var klBody: some View {
        let thumb = store.thumb(key, ref)
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let thumb {
                    Image(platform: thumb).resizable().aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 300, maxHeight: 320)
                } else {
                    ZStack {
                        Color.primary.opacity(0.06)
                        Image(systemName: "photo").font(.system(size: 26)).foregroundStyle(.tertiary)
                    }
                    .frame(width: 300, height: 180)
                }
            }
            .frame(width: 300)
            .background(Color.primary.opacity(0.04))
            HStack(spacing: 6) {
                FileCaption(name: info?.name ?? FileLink.displayName(ref), detail: FileCardActions.detail(.image, ref: ref, info: info),
                            location: FileCardActions.location(ref: ref, info: info))
                DownloadButton(key: key, ref: ref)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .modifier(CardFrame())
        .onTapGesture { guard TouchTravel.isTap else { return }; FileOpener.shared.open(model, key: key, path: ref) }
        .accessibilityAddTraits(.isButton)
        .task(id: info?.mtime) {
            guard info?.secret != true else { return }
            await store.loadThumb(model, key: key, ref: ref, size: 900)
        }
    }
}

/// 视频：封面 + 播放键 + 时长；点了就在卡片里放（进度、倍速、旋转、全屏）。下面是名称、格式 · 分辨率 · 时长 · 大小、路径
struct VideoFileCard: KLView {
    @EnvModel private var model
    let key: String
    let ref: String
    let info: RemoteFileInfo?
    @State private var store = FileCardStore.shared
    @State private var playback: MediaPlayback

    init(key: String, ref: String, info: RemoteFileInfo?) {
        self.key = key
        self.ref = ref
        self.info = info
        _playback = State(initialValue: MediaPlayback(key: key, ref: ref))
    }

    var klBody: some View {
        let meta = store.meta(key, ref)
        let aspect = Self.aspect(meta, turns: playback.turns)
        VStack(alignment: .leading, spacing: 0) {
            VideoStage(playback: playback, poster: store.thumb(key, ref), info: info, meta: meta, compact: true)
                .frame(width: 300, height: 300 / aspect)
                .clipped()
            HStack(spacing: 6) {
                FileCaption(name: info?.name ?? FileLink.displayName(ref), detail: FileCardActions.detail(.video, ref: ref, info: info, meta: meta),
                            location: FileCardActions.location(ref: ref, info: info))
                DownloadButton(key: key, ref: ref)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .fileDrag(key: key, ref: ref, info: info)
        }
        .modifier(CardFrame())
        .task(id: info?.mtime) {
            guard info?.secret != true else { return }
            await store.loadThumb(model, key: key, ref: ref, size: 720)
            if store.thumb(key, ref) == nil { await store.posterFromVideo(model, key: key, ref: ref, info: info) }
        }
        .onAppear { playback.model = model; playback.info = info }
        .klOnChange(of: info) { _, info in playback.info = info }
        .onDisappear { if !playback.fullscreen { playback.stop() } }
        .klOnChange(of: playback.duration) { _, duration in
            if duration > 0, meta?.duration == nil { store.setMeta(key, ref, MediaMeta(duration: duration)) }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: Binding(get: { playback.fullscreen }, set: { playback.fullscreen = $0 })) {
            FullscreenVideo(playback: playback, poster: store.thumb(key, ref), info: info, meta: meta)
        }
        #else
        .klOnChange(of: playback.fullscreen) { _, on in if on { MacVideoWindow.show(model, playback, poster: store.thumb(key, ref), info: info, meta: meta) } }
        #endif
    }

    /// 宽高比：知道画面大小就按它（转了 90° 的对调），竖的视频最高到 3:4，不知道按 16:9
    static func aspect(_ meta: MediaMeta?, turns: Int) -> CGFloat {
        guard let w = meta?.width, let h = meta?.height, w > 0, h > 0 else { return 16 / 9 }
        let ratio = turns % 2 == 0 ? CGFloat(w) / CGFloat(h) : CGFloat(h) / CGFloat(w)
        return min(max(ratio, 3 / 4), 21 / 9)
    }
}

/// 视频画面区：没开始放是封面 + 大播放键；放起来是画面 + 底部控制条
struct VideoStage: KLView {
    @EnvModel private var model
    let playback: MediaPlayback
    let poster: PlatformImage?
    let info: RemoteFileInfo?
    let meta: MediaMeta?
    /// 卡片里（全屏页是 false）
    var compact: Bool
    @State private var controlsShown = true
    @State private var hideTask: Task<Void, Never>?

    var klBody: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let player = playback.player, !(compact && playback.fullscreen) {
                    let turned = playback.turns % 2 == 1
                    PlayerLayerView(player: player)
                        .frame(width: turned ? geo.size.height : geo.size.width, height: turned ? geo.size.width : geo.size.height)
                        .rotationEffect(.degrees(Double(playback.turns) * 90))
                        .frame(width: geo.size.width, height: geo.size.height)
                        .allowsHitTesting(false)
                } else if let poster {
                    Image(platform: poster).resizable().aspectRatio(contentMode: .fit)
                        .rotationEffect(.degrees(Double(playback.turns) * 90))
                }
                if compact && playback.fullscreen {
                    Label(L("正在全屏播放"), systemImage: "arrow.up.left.and.arrow.down.right").font(.ui(.caption)).foregroundStyle(.white.opacity(0.8))
                } else if playback.player == nil || (!playback.playing && playback.current == 0) {
                    bigPlay
                } else if playback.loading {
                    ProgressView().tint(.white)
                }
                if let failure = playback.failure {
                    Text(failure).font(.ui(.caption)).foregroundStyle(.white).padding(8)
                        .background(.black.opacity(0.6), in: Capsule())
                }
                if playback.player != nil, !(compact && playback.fullscreen) {
                    VStack {
                        Spacer()
                        MediaControls(playback: playback, info: info, video: true, dark: true)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                    }
                    .opacity(controlsShown || !playback.playing ? 1 : 0)
                    .animation(.easeInOut(duration: 0.2), value: controlsShown)
                } else if let duration = meta?.duration, duration > 0, playback.player == nil {
                    VStack { Spacer(); HStack { Spacer()
                        Text(MediaPlayback.clock(duration)).font(.ui(.caption2)).monospacedDigit().foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(.black.opacity(0.55), in: Capsule()).padding(8)
                    } }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard TouchTravel.isTap else { return }
                if playback.player == nil { playback.toggle(model, info: info); poke() } else { controlsShown.toggle(); if controlsShown { poke() } }
            }
        }
        .klOnChange(of: playback.playing) { _, on in if on { poke() } else { controlsShown = true } }
    }

    private var bigPlay: some View {
        Button { playback.toggle(model, info: info); poke() } label: {
            ZStack {
                Circle().fill(.black.opacity(0.45)).frame(width: 52, height: 52)
                Image(systemName: playback.loading ? "hourglass" : "play.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                    .offset(x: playback.loading ? 0 : 2)
            }
        }
        .buttonStyle(.steady(.plain))
        .accessibilityLabel(Text("播放"))
    }

    /// 播放时 3 秒不动就收起控制条
    private func poke() {
        controlsShown = true
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, playback.playing, !playback.scrubbing else { return }
            controlsShown = false
        }
    }
}

/// 控制条：播放 / 暂停、进度（可拖）、时间、倍速；视频多旋转、全屏
struct MediaControls: KLView {
    @EnvModel private var model
    let playback: MediaPlayback
    let info: RemoteFileInfo?
    var video: Bool
    var dark: Bool

    var klBody: some View {
        HStack(spacing: 10) {
            // 音频卡片左边已经有大的播放键，这一排不再放
            if video {
                Button { playback.toggle(model, info: info) } label: {
                    Image(systemName: playback.playing ? "pause.fill" : "play.fill").font(.system(size: 15, weight: .semibold))
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.steady(.plain))
                .accessibilityLabel(Text(playback.playing ? "暂停" : "播放"))
            }
            Text(MediaPlayback.clock(playback.current)).monospacedDigit()
            Slider(value: Binding(get: { min(playback.current, max(playback.duration, 0.01)) }, set: { playback.seek($0) }),
                   in: 0...max(playback.duration, 0.01)) { editing in playback.scrubbing = editing }
                .controlSize(.mini)
                .tint(dark ? .white : Theme.claude)
            Text(MediaPlayback.clock(playback.duration)).monospacedDigit()
            Menu {
                ForEach(MediaPlayback.rates, id: \.self) { rate in
                    Button { playback.rate = rate } label: {
                        if rate == playback.rate { Label(MediaPlayback.rateText(rate), systemImage: "checkmark") } else { Text(MediaPlayback.rateText(rate)) }
                    }
                }
            } label: {
                Text(MediaPlayback.rateText(playback.rate)).fontWeight(.semibold).frame(minWidth: 26, minHeight: 26).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel(Text("播放速度"))
            if video {
                Button { playback.turns = (playback.turns + 1) % 4 } label: {
                    Image(systemName: "rotate.right").frame(width: 24, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.steady(.plain))
                .accessibilityLabel(Text("旋转画面"))
                Button { playback.fullscreen.toggle() } label: {
                    Image(systemName: playback.fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .frame(width: 24, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.steady(.plain))
                .accessibilityLabel(Text(playback.fullscreen ? "退出全屏" : "全屏"))
            }
        }
        .font(.ui(.caption2))
        .foregroundStyle(dark ? Color.white : Color.primary)
    }
}

/// 音频：播放键 + 名称 + 进度条 + 时间 + 倍速，下面一行类型大小和路径
struct AudioFileCard: KLView {
    @EnvModel private var model
    let key: String
    let ref: String
    let info: RemoteFileInfo?
    @State private var store = FileCardStore.shared
    @State private var playback: MediaPlayback

    init(key: String, ref: String, info: RemoteFileInfo?) {
        self.key = key
        self.ref = ref
        self.info = info
        _playback = State(initialValue: MediaPlayback(key: key, ref: ref))
    }

    var klBody: some View {
        let meta = store.meta(key, ref)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { playback.toggle(model, info: info) } label: {
                    ZStack {
                        Circle().fill(Theme.claude).frame(width: 40, height: 40)
                        if playback.loading && !playback.playing {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: playback.playing ? "pause.fill" : "play.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                                .offset(x: playback.playing ? 0 : 1.5)
                        }
                    }
                }
                .buttonStyle(.steady(.plain))
                .accessibilityLabel(Text(playback.playing ? "暂停" : "播放"))
                FileCaption(name: info?.name ?? FileLink.displayName(ref), detail: FileCardActions.detail(.audio, ref: ref, info: info, meta: meta),
                            location: FileCardActions.location(ref: ref, info: info))
                    .fileDrag(key: key, ref: ref, info: info)
                DownloadButton(key: key, ref: ref)
            }
            if playback.player != nil {
                MediaControls(playback: playback, info: info, video: false, dark: false)
            }
            if let failure = playback.failure { Text(failure).font(.ui(.caption2)).foregroundStyle(.secondary) }
        }
        .padding(10)
        .modifier(CardFrame())
        .task(id: info?.mtime) { await store.loadThumb(model, key: key, ref: ref, size: 64) }
        .onAppear { playback.model = model; playback.info = info }
        .klOnChange(of: info) { _, info in playback.info = info }
        .onDisappear { playback.stop() }
        .klOnChange(of: playback.duration) { _, duration in
            if duration > 0, meta?.duration == nil { store.setMeta(key, ref, MediaMeta(duration: duration)) }
        }
    }
}

/// 全屏放视频（iPhone、iPad 盖满整屏；Mac 是单独的全屏窗口）：接着卡片的进度放，退出全屏回卡片接着放。
/// iPhone 进全屏后跟着手机转（横过来就横屏），也可以点「旋转画面」转拍歪了的视频
struct FullscreenVideo: KLView {
    let playback: MediaPlayback
    let poster: PlatformImage?
    let info: RemoteFileInfo?
    let meta: MediaMeta?
    var close: (() -> Void)? = nil

    var klBody: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            VideoStage(playback: playback, poster: poster, info: info, meta: meta, compact: false)
                .ignoresSafeArea(edges: .horizontal)
            Button { if let close { close() } else { playback.fullscreen = false } } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(.black.opacity(0.45), in: Circle())
            }
            .buttonStyle(.steady(.plain))
            .padding(14)
            .accessibilityLabel(Text("退出全屏"))
        }
        #if os(iOS)
        .statusBarHidden()
        .onAppear { Rotation.shared.follow = true }
        .onDisappear { Rotation.shared.follow = false; Rotation.shared.set(false) }
        #endif
    }
}

#if os(macOS)
/// Mac：全屏放视频用一个单独的窗口（进系统全屏），关掉窗口 / 按 Esc 回到卡片接着放
@MainActor
enum MacVideoWindow {
    private static var window: NSWindow?
    private static var closing: NSObjectProtocol?

    static func show(_ model: AppModel, _ playback: MediaPlayback, poster: PlatformImage?, info: RemoteFileInfo?, meta: MediaMeta?) {
        window?.close()
        let view = FullscreenVideo(playback: playback, poster: poster, info: info, meta: meta) { MacVideoWindow.window?.close() }
            .environment(\.colorScheme, .dark)
        let host = NSHostingController(rootView: AnyView(view.environment(\.appModelSlot, model)))
        let win = NSWindow(contentViewController: host)
        win.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.backgroundColor = .black
        win.isReleasedWhenClosed = false
        win.setContentSize(NSSize(width: 960, height: 600))
        win.center()
        win.collectionBehavior.insert(.fullScreenPrimary)
        window = win
        if let closing { NotificationCenter.default.removeObserver(closing) }
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { _ in
            MainActor.assumeIsolated {
                playback.fullscreen = false
                MacVideoWindow.window = nil
            }
        }
        win.makeKeyAndOrderFront(nil)
        win.toggleFullScreen(nil)
    }
}
#endif
