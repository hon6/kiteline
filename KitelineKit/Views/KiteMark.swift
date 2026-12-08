import SwiftUI
import QuartzCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// Kiteline 的纸鸢在界面里的三种用法（形状本身在 KitelineKit/Shared/PaperKite.swift，和 App 图标同一份）：
// - KiteMark：静态标志（启动页、引导页、订阅页、思考步骤的小图标）
// - KiteSpinner：Claude 正在思考 / 干活时的小纸鸢，随风晃、时远时近（代替原来的 ✻）
// - KiteFlight：首页（iPhone）和主窗口（Mac）顶上一直在飞的那只，上下浮动、随风偏、燕尾摆、风筝线跟着摆
// （另有 PulseDot：运行中步骤的呼吸圆点，同样交给 Core Animation）
// 动的两种都是「纸鸢只画一次存成图片 + Core Animation 关键帧」：动画在系统的渲染进程里跑，App 主线程不逐帧重画，几乎不占 CPU。

/// 品牌橙：标志、图标都用它，不跟主题色走
public enum KiteColor {
    public static let brand = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
}

/// 在 Canvas 里按 384 格子画一只纸鸢：origin 是格子左上角在画布里的位置，unit 是每格多少点
private func drawKite(_ context: GraphicsContext, color: Color, origin: CGPoint, unit: CGFloat, detail: PaperKite.Detail,
                      pose: PaperKite.Pose = PaperKite.Pose(), bridle: CGFloat? = nil) {
    let cgColor = color.klCGColor(in: context.environment)
    context.withCGContext { cg in
        cg.translateBy(x: origin.x, y: origin.y)
        cg.scaleBy(x: unit, y: unit)
        PaperKite.draw(cg, color: cgColor, detail: detail, pose: pose, unit: unit, bridle: bridle)
    }
}

/// 静态的纸鸢标志。line 给了颜色就连提线、再从结往下拉一段主线（拉到框外为止）
struct KiteMark: KLView {
    var color: Color = KiteColor.brand
    var line: Color?

    var klBody: some View {
        Canvas { context, size in
            let unit = min(size.width, size.height) / PaperKite.size
            let detail: PaperKite.Detail = unit * PaperKite.size >= 48 ? .full : .glyph
            if let line {
                var path = Path()
                path.move(to: PaperKite.knot)
                path.addCurve(to: CGPoint(x: 276, y: 440), control1: CGPoint(x: 252, y: 260), control2: CGPoint(x: 262, y: 330))
                context.stroke(path.applying(CGAffineTransform(scaleX: unit, y: unit)), with: .color(line),
                               style: StrokeStyle(lineWidth: max(1.2 * unit, 0.6), lineCap: .round))
            }
            drawKite(context, color: color, origin: .zero, unit: unit, detail: detail, bridle: line == nil ? nil : 1.2)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

// MARK: - 预渲染的纸鸢图片

/// 把纸鸢（或其中几部分）画成一张正方形图片，按参数缓存：动画里只挪图片，不重画
@MainActor
enum KiteArt {
    private static var cache: [String: CGImage] = [:]

    /// side：图片边长（点）；scale：屏幕倍数
    static func image(side: CGFloat, scale: CGFloat, color: CGColor, detail: PaperKite.Detail,
                      parts: PaperKite.Parts = .all, bridle: CGFloat? = nil) -> CGImage? {
        let comps = (color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? [])
            .map { String(Int($0 * 255)) }.joined(separator: ",")
        let key = "\(Int(side * scale))|\(comps)|\(detail)|\(parts.rawValue)|\(bridle ?? 0)"
        if let hit = cache[key] { return hit }
        let pixels = Int((side * scale).rounded(.up))
        guard pixels > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // 翻成 y 朝下，和 PaperKite 的格子一致：画出来的图是正的
        ctx.translateBy(x: 0, y: CGFloat(pixels))
        ctx.scaleBy(x: 1, y: -1)
        let unitPixels = CGFloat(pixels) / PaperKite.size
        ctx.scaleBy(x: unitPixels, y: unitPixels)
        PaperKite.draw(ctx, color: color, detail: detail, unit: side / PaperKite.size, bridle: bridle, parts: parts)
        let image = ctx.makeImage()
        if cache.count > 64 { cache.removeAll() }
        cache[key] = image
        return image
    }
}

#if canImport(UIKit)
public typealias KitePlatformView = UIView
#else
public typealias KitePlatformView = NSView
#endif

/// 平台差异：iOS 的图层 y 朝下；Mac 的图层 y 朝上（换算 y、锚点、转向）
@MainActor
private struct KiteSpace {
    let height: CGFloat
    #if canImport(UIKit)
    func point(_ p: CGPoint) -> CGPoint { p }
    func anchor(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    func angle(_ a: CGFloat) -> CGFloat { a }
    func dy(_ v: CGFloat) -> CGFloat { v }
    #else
    func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: height - p.y) }
    func anchor(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: 1 - y) }
    func angle(_ a: CGFloat) -> CGFloat { -a }
    func dy(_ v: CGFloat) -> CGFloat { -v }
    #endif
}

private func screenScale(_ view: KitePlatformView) -> CGFloat {
    #if canImport(UIKit)
    return view.window?.screen.scale ?? view.traitCollection.displayScale
    #else
    return view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    #endif
}

private func repeating(_ keyPath: String, from: CGFloat, to: CGFloat, duration: Double, additive: Bool = false) -> CABasicAnimation {
    let animation = CABasicAnimation(keyPath: keyPath)
    animation.fromValue = from
    animation.toValue = to
    animation.duration = duration
    animation.autoreverses = true
    animation.repeatCount = .infinity
    animation.isAdditive = additive
    animation.isRemovedOnCompletion = false
    animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    return animation
}

// MARK: - 思考中：随风飘的小纸鸢

/// 小纸鸢的图层视图：一张剪影图，绕提线点左右晃、上下起伏、一会儿飞远（变小）一会儿飞近（变大）、左右飘。
/// 几个动作周期互相错开，像被风吹，不像钟摆。它是「正在工作」的指示器，和系统的转圈一样，开了「减弱动态效果」也照常动
public final class KiteSpinnerView: KitePlatformView {
    private let kite = CALayer()
    private var size: CGFloat = 16
    private var color: CGColor = CGColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)

    public override init(frame: CGRect) {
        super.init(frame: frame)
        #if canImport(UIKit)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.addSublayer(kite)
        NotificationCenter.default.addObserver(self, selector: #selector(restart), name: UIApplication.willEnterForegroundNotification, object: nil)
        #else
        layer = CALayer()
        wantsLayer = true
        layer?.addSublayer(kite)
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    #if !canImport(UIKit)
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif

    func configure(size: CGFloat, color: CGColor) {
        guard size != self.size || color != self.color || kite.contents == nil else { return }
        self.size = size
        self.color = color
        rebuild()
    }

    #if canImport(UIKit)
    public override func didMoveToWindow() { super.didMoveToWindow(); rebuild() }
    public override func layoutSubviews() { super.layoutSubviews(); place() }
    #else
    public override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); rebuild() }
    public override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); place() }
    #endif

    @objc private func restart() { rebuild() }

    private func place() {
        let space = KiteSpace(height: bounds.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        kite.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        kite.anchorPoint = space.anchor(PaperKite.center.x / PaperKite.size, PaperKite.center.y / PaperKite.size)
        let origin = CGPoint(x: (bounds.width - size) / 2, y: (bounds.height - size) / 2)
        kite.position = space.point(CGPoint(x: origin.x + size * PaperKite.center.x / PaperKite.size,
                                            y: origin.y + size * PaperKite.center.y / PaperKite.size))
        CATransaction.commit()
    }

    private func rebuild() {
        guard window != nil else { return }
        let scale = screenScale(self)
        kite.contents = KiteArt.image(side: size, scale: scale, color: color, detail: .glyph)
        kite.contentsScale = scale
        kite.contentsGravity = .resize
        place()
        let space = KiteSpace(height: bounds.height)
        kite.removeAllAnimations()
        kite.add(repeating("transform.rotation.z", from: space.angle(-10 * .pi / 180), to: space.angle(9 * .pi / 180), duration: 0.9), forKey: "sway")
        kite.add(repeating("transform.scale", from: 0.74, to: 1.06, duration: 2.3), forKey: "depth")
        kite.add(repeating("position.x", from: -size * 0.07, to: size * 0.08, duration: 1.7, additive: true), forKey: "drift")
        kite.add(repeating("position.y", from: space.dy(size * 0.06), to: space.dy(-size * 0.09), duration: 1.3, additive: true), forKey: "bob")
    }
}

/// SwiftUI 里用的小纸鸢（颜色跟着传进来的 Color，主题色变了会重新出图）
public struct KiteSpinner: KLView {
    var size: CGFloat
    var color: Color

    public init(size: CGFloat = 16, color: Color = KiteColor.brand) {
        self.size = size
        self.color = color
    }

    public var klBody: some View {
        KiteSpinnerRepresentable(size: size, color: color)
            .frame(width: size, height: size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

#if canImport(UIKit)
private struct KiteSpinnerRepresentable: UIViewRepresentable {
    let size: CGFloat
    let color: Color
    func makeUIView(context: Context) -> KiteSpinnerView { KiteSpinnerView(frame: CGRect(x: 0, y: 0, width: size, height: size)) }
    func updateUIView(_ view: KiteSpinnerView, context: Context) {
        view.configure(size: size, color: color.klCGColor(in: context.environment))
    }
}
#else
private struct KiteSpinnerRepresentable: NSViewRepresentable {
    let size: CGFloat
    let color: Color
    func makeNSView(context: Context) -> KiteSpinnerView { KiteSpinnerView(frame: CGRect(x: 0, y: 0, width: size, height: size)) }
    func updateNSView(_ view: KiteSpinnerView, context: Context) {
        view.configure(size: size, color: color.klCGColor(in: context.environment))
    }
}
#endif

// MARK: - 会呼吸的圆点（运行中的步骤、子 agent）

/// 一闪一闪的小圆点：和小纸鸢一样交给 Core Animation。原来用 SwiftUI 的 repeatForever，
/// 每闪一下整个窗口都要重新排版渲染，Claude 跑工具时 Mac 版 CPU 多占十几个点
public final class PulseDotView: KitePlatformView {
    private let dot = CALayer()
    private var color = CGColor(gray: 0.5, alpha: 1)
    private var low: CGFloat = 0.25
    private var period: Double = 0.7

    public override init(frame: CGRect) {
        super.init(frame: frame)
        #if canImport(UIKit)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.addSublayer(dot)
        NotificationCenter.default.addObserver(self, selector: #selector(restart), name: UIApplication.willEnterForegroundNotification, object: nil)
        #else
        layer = CALayer()
        wantsLayer = true
        layer?.addSublayer(dot)
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    #if !canImport(UIKit)
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
    public override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); restart() }
    public override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); place() }
    #else
    public override func didMoveToWindow() { super.didMoveToWindow(); restart() }
    public override func layoutSubviews() { super.layoutSubviews(); place() }
    #endif

    func configure(color: CGColor, low: CGFloat, period: Double) {
        guard color != self.color || low != self.low || period != self.period else { return }
        self.color = color
        self.low = low
        self.period = period
        restart()
    }

    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.frame = bounds
        dot.cornerRadius = min(bounds.width, bounds.height) / 2
        CATransaction.commit()
    }

    @objc private func restart() {
        place()
        dot.backgroundColor = color
        dot.removeAllAnimations()
        guard window != nil else { return }
        dot.add(repeating("opacity", from: 1, to: low, duration: period), forKey: "pulse")
    }
}

/// SwiftUI 里用的呼吸圆点
public struct PulseDot: KLView {
    var color: Color
    var size: CGFloat
    var low: CGFloat
    var period: Double

    public init(color: Color, size: CGFloat = 7, low: CGFloat = 0.25, period: Double = 0.7) {
        self.color = color
        self.size = size
        self.low = low
        self.period = period
    }

    public var klBody: some View {
        PulseDotRepresentable(color: color, low: low, period: period)
            .frame(width: size, height: size)
            .allowsHitTesting(false)
    }
}

#if canImport(UIKit)
private struct PulseDotRepresentable: UIViewRepresentable {
    let color: Color
    let low: CGFloat
    let period: Double
    func makeUIView(context: Context) -> PulseDotView { PulseDotView(frame: .zero) }
    func updateUIView(_ view: PulseDotView, context: Context) {
        view.configure(color: color.klCGColor(in: context.environment), low: low, period: period)
    }
}
#else
private struct PulseDotRepresentable: NSViewRepresentable {
    let color: Color
    let low: CGFloat
    let period: Double
    func makeNSView(context: Context) -> PulseDotView { PulseDotView(frame: .zero) }
    func updateNSView(_ view: PulseDotView, context: Context) {
        view.configure(color: color.klCGColor(in: context.environment), low: low, period: period)
    }
}
#endif
