#if !KITELINE_MAC
import SwiftUI
import UIKit

// iPhone 底部的工单按钮（12-03）：电脑端配好工单后才出现；和原来的 Tab 栏分开、在最右边，圆形，高度和玻璃样式同 Tab 栏，
// 原来的 Tab 栏跟着变窄。右上角数字角标 = 要你处理的件数；右下角状态点：工作中绿、休息中灰、值守电脑离线灰色空心且按钮变淡。
//   开了工单就用自己画的悬浮 Tab 栏（LegacyTabBar，iOS 26 起是系统液态玻璃），右边并排画这颗圆钮（DeskLegacyButton）。
//   不用系统 Tab 栏的搜索格：系统 Tab 栏连同搜索格最多 5 格，第 6 个会把「概览」收进「更多」（iOS 27 模拟器实测）

/// 底部工单按钮要显示的东西（MainView 经 TabBadgeProbe 拿，数变了才重画）
struct DeskTabState: Equatable {
    var shown = false
    var badge = 0
    /// working / rest / offline
    var phase = "working"
}

/// 悬浮 Tab 栏右边那颗工单圆钮（60×60，同 LegacyTabBar 的玻璃）。
/// 交互同 Tab 栏里的格子（12-05 反馈：要和 Tab 栏一致、点了图标有动画）：玻璃圆不动、里面的图标和字按下缩到 0.88；
/// 选中时里面一块浅灰圆底淡入（同 Tab 栏滑过去的那块浅色底）、图标换实心并弹一下（symbolEffect bounce）、图标和字用主题色
struct DeskLegacyButton: KLView {
    let state: DeskTabState
    let on: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var klBody: some View {
        let dark = scheme == .dark
        let ink = on ? Theme.claude : (dark ? Color.white.opacity(0.92) : Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255))
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: on ? "tray.full.fill" : "tray.full")
                    .font(.system(size: 19, weight: on ? .semibold : .regular))
                    .frame(height: 24)
                    .symbolEffect(.bounce, value: on)
                    .overlay(alignment: .bottomTrailing) { statusDot(dark: dark).offset(x: 5, y: 2) }
                    .overlay(alignment: .topTrailing) {
                        if state.badge > 0 {
                            Text(state.badge > 99 ? "99+" : "\(state.badge)")
                                .font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white)
                                .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                                .background(Capsule().fill(Theme.claude))
                                .offset(x: 11, y: -5)
                        }
                    }
                Text("工单").font(.system(size: 10, weight: on ? .semibold : .medium)).lineLimit(1)
            }
            .foregroundStyle(ink)
            .frame(width: LegacyTabBar.height, height: LegacyTabBar.height)
            .contentShape(Circle())
        }
        .buttonStyle(LiquidPressStyle(scale: 0.88))
        .background {
            ZStack {
                glass(dark: dark)
                // 选中的浅色底：同 Tab 栏那块（四周留 4）
                Circle()
                    .fill(dark ? Color.white.opacity(0.12) : Color(red: 120 / 255, green: 120 / 255, blue: 128 / 255).opacity(0.14))
                    .padding(4)
                    .scaleEffect(on ? 1 : 0.6)
                    .opacity(on ? 1 : 0)
                    .animation(Liquid.flow, value: on)
            }
        }
        .clipShape(Circle())
        .shadow(color: .black.opacity(dark ? 0.55 : 0.12), radius: 12, y: 6)
        .opacity(state.phase == "offline" ? 0.55 : 1)
        .accessibilityLabel(Text(state.badge > 0 ? L("工单，%lld 件要你处理", state.badge) : L("工单")))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// 右下角状态点：工作中绿、休息中灰、值守电脑离线灰色空心；外圈一道底色描边（同设计稿）
    private func statusDot(dark: Bool) -> some View {
        let gray = Color(red: 0.42, green: 0.42, blue: 0.44)
        return ZStack {
            Circle().fill(dark ? Color(white: 0.12) : .white).frame(width: 13, height: 13)
            switch state.phase {
            case "working": Circle().fill(Color(red: 0.553, green: 0.71, blue: 0.588)).frame(width: 10, height: 10)
            case "offline": Circle().strokeBorder(gray, lineWidth: 1.5).frame(width: 10, height: 10)
            default: Circle().fill(gray).frame(width: 10, height: 10)
            }
        }
    }

    /// 玻璃底：iOS 26 起系统液态玻璃，以前同 LegacyTabBar 的磨砂 + 细边 + 顶上高光
    @ViewBuilder
    private func glass(dark: Bool) -> some View {
        if #available(iOS 26.0, *), Theme.liquidGlass {
            Circle().fill(.clear).glassEffect(.regular, in: Circle())
        } else {
            ZStack {
                Circle().fill(Theme.floatFill)
                Circle().fill(dark ? Color(red: 30 / 255, green: 30 / 255, blue: 32 / 255).opacity(0.6) : Color(red: 249 / 255, green: 249 / 255, blue: 251 / 255).opacity(0.6))
            }
            .overlay(Circle().strokeBorder(dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08), lineWidth: 0.5))
            .overlay(Circle().strokeBorder(LinearGradient(colors: [Color.white.opacity(dark ? 0.18 : 0.7), .clear], startPoint: .top, endPoint: .center), lineWidth: 1))
        }
    }
}
#endif
