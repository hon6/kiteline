import Foundation
#if canImport(UIKit)
import Photos
import UIKit

/// 「你可能要发送的截图」（同微信）：点「+」时，刚截的图（3 分钟内、还没提示过的）在旁边弹个小气泡，一点就加进要发的图里
enum RecentScreenshot {
    struct Shot: Identifiable {
        let id: String
        let thumb: UIImage
        let asset: PHAsset
    }

    private static let offeredKey = "offeredScreenshot"
    private static let window: TimeInterval = 180

    /// 找最近一张截图；第一次用会问相册权限（只问一次，不给就不弹）。
    /// ask = false：还没给过相册权限就不找、也不问（记待办这种打开就要打字的地方，别一打开先弹授权）
    /// includeOffered：点「最近截图」这种主动要的，提示过的也照样给
    /// 12-07 反馈：截了图点「最近截图」说没有。原来一找到就记成「提示过」，藏在别的页签里的对话页也在盯截屏，抢先找到记掉了，
    /// 用户什么都没看到、主动点也被挡住。现在只有点了、或气泡在屏幕上待满时间才算提示过（markOffered）
    static func find(ask: Bool = true, since: Date? = nil, includeOffered: Bool = false) async -> Shot? {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined, ask { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        guard status == .authorized || status == .limited else { return nil }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "creationDate > %@", (since ?? Date().addingTimeInterval(-window)) as NSDate)
        options.fetchLimit = 10
        var found: PHAsset?
        PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, stop in
            #if SNAPSHOT
            let isShot = true   // 模拟器测试包：没有截屏键，simctl addmedia 放进来的图都当截图
            #else
            let isShot = asset.mediaSubtypes.contains(.photoScreenshot)
            #endif
            if isShot {
                found = asset
                stop.pointee = true
            }
        }
        // 同一张只提示一次
        guard let asset = found, includeOffered || !wasOffered(asset.localIdentifier) else { return nil }
        guard let thumb = await thumbnail(asset) else { return nil }
        return Shot(id: asset.localIdentifier, thumb: thumb, asset: asset)
    }

    static func wasOffered(_ id: String) -> Bool { UserDefaults.standard.string(forKey: offeredKey) == id }
    /// 用户真看到了（点了 / 气泡显示够时间收起）：这张以后不再自动弹
    static func markOffered(_ id: String) { UserDefaults.standard.set(id, forKey: offeredKey) }

    /// 相册只给了「部分照片」：新截图不在选好的那些里，找不到（提示用户改成完全访问）
    static var limited: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited }

    /// 刚按了截屏：系统存进相册要一会儿（缩略图还在角上时可能还没存），每 0.6 秒找一次，最多等 15 秒
    static func afterCapture() async -> Shot? {
        #if SNAPSHOT
        let since = Date().addingTimeInterval(-3600)   // 模拟器 addmedia 记的拍摄时间不准
        #else
        let since = Date().addingTimeInterval(-10)
        #endif
        for _ in 0..<25 {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if Task.isCancelled { return nil }
            if let shot = await find(since: since) { return shot }
        }
        return nil
    }

    /// 原图数据（iCloud 里的会先下下来）
    static func data(_ asset: PHAsset) async -> Data? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private static func thumbnail(_ asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 240, height: 480),
                                                  contentMode: .aspectFit, options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}

import SwiftUI

/// 在这个界面里截屏：不用先点「+」，截图的缩略图直接浮在「+」上方（RecentShotBubble），点一下加进要发的图。
/// enabled = false（比如图已满、定时任务）时不弹
struct WatchScreenshots: ViewModifier {
    @Binding var current: RecentScreenshot.Shot?
    var enabled: Bool = true
    @State private var job: Task<Void, Never>?
    /// 只在屏幕上看得到时才盯：别的页签里留着的页面不抢
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .onAppear { visible = true }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
                guard enabled, visible else { return }
                job?.cancel()
                job = Task { @MainActor in
                    guard let shot = await RecentScreenshot.afterCapture(), !Task.isCancelled else { return }
                    withAnimation(.klSnappy) { current = shot }
                }
            }
            .onDisappear { visible = false; job?.cancel() }
    }
}

extension View {
    func watchScreenshots(_ current: Binding<RecentScreenshot.Shot?>, enabled: Bool = true) -> some View {
        modifier(WatchScreenshots(current: current, enabled: enabled))
    }
}
#endif
