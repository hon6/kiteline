#if os(iOS)
import UIKit
import ObjectiveC

/// 输入框长按 / 点光标弹出的那排菜单（选择 / 全选 / 粘贴…）里加一项「换行」：对话页、新建任务页键盘上的回车是「发送」，
/// 要在消息里分段就从这里插一个换行（12-02）。只在正在编辑的输入框里出现（SwiftUI 的竖向 TextField 底下就是 UITextView）；
/// 消息气泡这类只读、可选字的文本不出现。
/// 用 iOS 16 起的编辑菜单接口：系统给输入框建菜单时会调它的 buildMenu(with:)（builder.system == .context），在那里加一项；
/// SwiftUI 占着 UITextView 的 delegate，拿不到 editMenuForTextIn，所以给 UITextView 补上 buildMenu
enum EditMenuNewline {
    /// 刚经菜单插了换行：输入框「末尾多一个换行 = 发送」的判断要跳过这一次
    static var justInserted: Bool { Date().timeIntervalSince(insertedAt) < 0.5 }
    fileprivate static var insertedAt = Date.distantPast
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        let cls: AnyClass = UITextView.self
        let original = #selector(UIResponder.buildMenu(with:))
        let replaced = #selector(UITextView.kl_buildMenu(with:))
        guard let replacedMethod = class_getInstanceMethod(cls, replaced),
              let inherited = class_getInstanceMethod(cls, original) else { return }
        // UITextView 自己没实现时先补一份（用父类的实现），再交换，免得换掉 UIResponder 上所有控件共用的那份
        if class_addMethod(cls, original, method_getImplementation(inherited), method_getTypeEncoding(inherited)),
           let own = class_getInstanceMethod(cls, original) {
            method_exchangeImplementations(own, replacedMethod)
        } else {
            method_exchangeImplementations(inherited, replacedMethod)
        }
    }
}

extension UITextView {
    /// 交换后这里的 kl_buildMenu 调用的是系统原来的实现
    @objc fileprivate func kl_buildMenu(with builder: UIMenuBuilder) {
        kl_buildMenu(with: builder)
        guard builder.system == .context, isEditable, isFirstResponder else { return }
        let item = UIAction(title: L("换行"), image: UIImage(systemName: "return")) { [weak self] _ in
            guard let self, self.isEditable else { return }
            EditMenuNewline.insertedAt = Date()
            self.insertText("\n")
        }
        builder.insertChild(UIMenu(options: .displayInline, children: [item]), atEndOfMenu: .root)
    }
}
#endif
