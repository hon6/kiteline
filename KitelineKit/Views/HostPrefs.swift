import SwiftUI

/// 手机上改电脑那边的通知 / 对话设置（POST /api/prefs，12-03 起）：日报、早安简报时间，确认超时再次提醒，发送方式，自动关闭闲置会话。
/// 12-02 反馈：这些在手机设置里只能看、改不了，看着像是坏了。电脑是旧版（/api/info 没有 prefsEditable）时照旧只显示
enum HostPrefs {
    static let digestTimes = ["18:00", "19:00", "20:00", "21:00", "21:30", "22:00", "23:00"]
    static let morningTimes = ["07:00", "07:30", "08:00", "08:30", "09:00", "09:30", "10:00"]

    /// 先在界面上改（不等电脑回话），再发给电脑；失败就重读一次电脑上的值、弹出原因
    @MainActor
    static func set(_ model: AppModel, _ key: String, _ value: Any, info: Binding<MacInfo>, apply: (inout MacInfo) -> Void) async {
        apply(&info.wrappedValue)
        do {
            try await model.api.post("/api/prefs", body: [key: value])
        } catch {
            model.show(error)
            if let fresh = try? await model.api.getCaching(MacInfo.self, "/api/info") { info.wrappedValue = fresh }
        }
    }
}

/// 选推送时间的菜单：几个常用时间 + 关闭；电脑上设的不在常用里的也列出来（打着勾）
struct PrefTimeMenu<Label: View>: View {
    let current: String
    let presets: [String]
    let pick: (String) -> Void
    @ViewBuilder let label: Label

    private var options: [String] {
        current.isEmpty || presets.contains(current) ? presets : (presets + [current]).sorted()
    }

    var body: some View {
        Menu {
            Picker(selection: Binding(get: { current }, set: pick)) {
                ForEach(options, id: \.self) { Text($0).tag($0) }
                Text("不推送").tag("")
            } label: { EmptyView() }
            .pickerStyle(.inline)
        } label: { label }
    }
}

/// 发送方式菜单：发送即提交 / 仅填入输入框
struct PrefSubmitMenu<Label: View>: View {
    let submit: Bool
    let pick: (Bool) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            Picker(selection: Binding(get: { submit }, set: pick)) {
                Text("发送即提交").tag(true)
                Text("仅填入输入框").tag(false)
            } label: { EmptyView() }
            .pickerStyle(.inline)
        } label: { label }
    }
}
