using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 工单使用说明（同 Mac 版 DeskGuide.swift，12-06 反馈：「工单功能，做详细使用说明，用户打开工单功能后，弹出使用引导。
/// 引导用户配置，如何使用。引导教程左下角可以勾选不再提示」）。五页：概览（流程）、接入机器人、设置客服、接待与建单、处理与完成。
/// 版式同「多 Agent 协作」教程（TeamGuideWindow）。文案里的按钮名和工单窗口一致（界面改了字要同步这里和 Mac 版）。
/// 什么时候弹：设置 →「实验性功能」打开「启用工单」时；左下角勾了「不再提示」就不再自动弹（Prefs deskGuideHidden）。
/// 「实验性功能」页的「使用说明」随时能再开。最后一页「去配置」打开工单窗口的「客服设置 → 渠道与项目」
public sealed class DeskGuideWindow : Window
{
    static DeskGuideWindow? shown;
    /// 自测截图用
    public static Window? Current => shown;
    public const string HiddenKey = "deskGuideHidden";

    int step;
    readonly Grid bar = new() { ColumnDefinitions = new ColumnDefinitions("*,*,*,*,*") };
    readonly ContentControl page = new();
    readonly ContentControl footer = new();
    readonly ScrollViewer scroll;

    static string[] Ordinals => [L("概览"), L("第一步"), L("第二步"), L("第三步"), L("第四步")];
    static string[] Titles => [L("怎么运转"), L("接入机器人"), L("设置客服"), L("接待与建单"), L("处理与完成")];

    /// owner：从工单窗口顶栏「?」打开时传工单窗口：居中压在它上面、跟着它置顶（不然被置顶的工单窗口挡住）
    public static void Open(int step = 0, Window? owner = null)
    {
        if (shown is null)
        {
            shown = new DeskGuideWindow();
            shown.Closed += (_, _) => shown = null;
            WindowChrome.FitToScreen(shown);
            if (owner is { IsVisible: true })
            {
                shown.WindowStartupLocation = WindowStartupLocation.CenterOwner;
                shown.Topmost = owner.Topmost;
                shown.Show(owner);
            }
            else shown.Show();
        }
        shown.Go(step);
        shown.Activate();
    }

    /// 打开工单功能时调：没勾「不再提示」就弹
    public static void ShowIfWanted()
    {
        if (Program.Headless || Prefs.Bool(HiddenKey)) return;
        DispatcherTimer.RunOnce(() => Open(), TimeSpan.FromSeconds(0.3));
    }

    DeskGuideWindow()
    {
        Width = 800;
        Height = 720;
        MinWidth = 720;
        MinHeight = 560;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        FontFamily = Look.Family;
        Title = L("工单使用说明");
        this.Res(BackgroundProperty, "Window");
        scroll = new ScrollViewer { Content = page, HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled };
        var top = new Border { Child = bar, Padding = new Thickness(32, 22, 32, 8) };
        var bottom = new Border { Child = footer, Padding = new Thickness(24, 12), BorderThickness = new Thickness(0, 0.5, 0, 0) }.Res(Border.BorderBrushProperty, "Separator");
        var dock = new DockPanel();
        DockPanel.SetDock(top, Dock.Top);
        DockPanel.SetDock(bottom, Dock.Bottom);
        dock.Children.Add(top);
        dock.Children.Add(bottom);
        dock.Children.Add(scroll);
        Content = new Panel { Children = { dock, new ToastLayer(24) } };
        KeyDown += (_, e) => { if (e.Key == Key.Escape) Close(); };
        void Relabel() { Title = L("工单使用说明"); FontFamily = Look.Family; Go(step); }
        Lang.Changed += Relabel;
        Closed += (_, _) => Lang.Changed -= Relabel;
    }

    public void Go(int index)
    {
        step = Math.Clamp(index, 0, 4);
        DrawBar();
        DrawFooter();
        page.Content = (step switch
        {
            0 => Overview(),
            1 => ChannelStep(),
            2 => SetupStep(),
            3 => ChatStep(),
            _ => TicketStep(),
        }).Margin(40, 18, 40, 24);
        scroll.Offset = default;
    }

    void DrawBar()
    {
        bar.Children.Clear();
        for (var i = 0; i < 5; i++)
        {
            var index = i;
            var current = i == step;
            var done = i < step;
            var dot = new Border
            {
                Width = 22, Height = 22, CornerRadius = new CornerRadius(11),
                Child = done ? Ui.Sym("checkmark", 11, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center)
                    : Ui.Text($"{i + 1}", 11, FontWeight.Bold, current ? "White" : "Text2").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center),
            }.Res(Border.BackgroundProperty, current || done ? "Accent" : "Fill08");
            var label = Ui.VFill(1, Ui.Text(Ordinals[i], 10.5, color: "Text2").Trim(),
                Ui.Text(Titles[i], 12.5, current ? FontWeight.SemiBold : FontWeight.Normal, current ? "Text" : "Text2").Trim());
            var cell = Ui.Box(Ui.H(9, dot, label.Shrink()), new Thickness(10, 7), current ? "AccentFill14" : null, 10, current ? "AccentEdge32" : "Separator", 0.5);
            var tap = new Tap(cell, () => Go(index), 10).Margin(i == 0 ? 0 : 4, 0, i == 4 ? 0 : 4, 0);
            Grid.SetColumn(tap, i);
            bar.Children.Add(tap);
        }
    }

    void DrawFooter()
    {
        // 左下角「不再提示」：勾上马上记住
        var hide = new CheckBox { Content = Ui.Text(L("不再提示"), 13), IsChecked = Prefs.Bool(HiddenKey) };
        ToolTip.SetTip(hide, L("勾选后打开工单功能时不再自动弹出；可在设置 →「实验性功能」中点「使用说明」再次查看"));
        hide.IsCheckedChanged += (_, _) => Prefs.Set(HiddenKey, hide.IsChecked == true);
        footer.Content = Ui.H(10, hide, new Spacer(),
            step > 0 ? new GlassButton(L("上一步"), null, () => Go(step - 1), height: 32) : null,
            step < 4 ? new GlassButton(L("下一步"), null, () => Go(step + 1), prominent: true, height: 32)
                : new GlassButton(L("去配置"), null, Configure, prominent: true, height: 32));
    }

    /// 「去配置」：打开工单窗口的「客服设置 → 渠道与项目」
    public void Configure()
    {
        Close();
        DeskWindow.OpenSettings("channels");
    }

    // MARK: 共用的小部件

    static Control Header(string title, string detail) =>
        Ui.VFill(6, Ui.Text(title, 21, FontWeight.SemiBold), Ui.Text(detail, 13, color: "Text2", lines: 0).Wrap());

    /// 示意图的底（同多 Agent 协作教程）
    static Control Stage(Control content)
    {
        content.HorizontalAlignment = HorizontalAlignment.Center;
        return Ui.Box(content, new Thickness(20, 22), "GroupBackground", 14, "Fill08", 0.5);
    }

    static Control Steps(params string[] items)
    {
        var list = new StackPanel { Spacing = 10 };
        for (var i = 0; i < items.Length; i++)
            list.Children.Add(Ui.HTop(10,
                Ui.Box(Ui.Text($"{i + 1}", 10.5, FontWeight.Bold, "Accent").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), new Thickness(0), null, 10, "AccentEdge40", 1).Size(19, 19),
                Ui.Text(items[i], 12.5, lines: 0).Wrap().Margin(0, 1, 0, 0).Shrink()));
        return Card.Make(list, 16);
    }

    /// 白底小卡片（不挂 BoxShadow：离屏截图里内容会画歪，同 TeamGuideWindow）
    static Border Panel(double width, params Control?[] rows)
    {
        var box = Ui.Box(Ui.VFill(10, rows), new Thickness(14), "Card", 12, "Fill08", 0.5);
        box.Width = width;
        return box;
    }

    static Control Pill(string text, string color = "Text2", string? symbol = null, bool solid = false) =>
        Ui.Box(Ui.H(3, symbol is null ? null : Ui.Sym(symbol, 8.5, solid ? "White" : color), Ui.Text(text, 10, solid ? FontWeight.SemiBold : FontWeight.Normal, solid ? "White" : color)),
            new Thickness(7, 2), solid ? color : "Fill05", 9);

    static Control Button(string title)
    {
        var b = Ui.Box(Ui.Text(title, 11, FontWeight.SemiBold, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), new Thickness(10, 0), "Accent", 7);
        b.Height = 24;
        return b;
    }

    /// 流程图里的一站：圆角图标块 + 两行字
    static Control Node(string symbol, string title, string sub, string tint = "Accent")
    {
        var tile = Ui.Box(Ui.Sym(symbol, 17, tint).HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), new Thickness(0),
            tint == "Accent" ? "AccentFill14" : "Fill08", 11, tint == "Accent" ? "AccentEdge32" : null, 0.5).Size(42, 42);
        tile.HorizontalAlignment = HorizontalAlignment.Center;
        var node = Ui.VFill(7, tile, Ui.Text(title, 12, FontWeight.SemiBold).HAlign(HorizontalAlignment.Center),
            Centered(Ui.Text(sub, 10, color: "Text2", lines: 0).Wrap()));
        node.Width = 104;
        return node;
    }

    static TextBlock Centered(TextBlock text) { text.TextAlignment = TextAlignment.Center; return text; }

    static Control Arrow() => Ui.Sym("arrow.right", 11, "Text3").Margin(0, 14, 0, 0);

    static Control Points(params (string symbol, string title, string detail)[] items)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,12,*,12,*") };
        for (var i = 0; i < items.Length; i++)
        {
            var (symbol, title, detail) = items[i];
            var card = Card.Make(Ui.VFill(6, Ui.Sym(symbol, 15, "Accent").HAlign(HorizontalAlignment.Left), Ui.Text(title, 13, FontWeight.SemiBold),
                Ui.Text(detail, 11.5, color: "Text2", lines: 0).Wrap()), 14);
            card.VerticalAlignment = VerticalAlignment.Stretch;
            Grid.SetColumn(card, i * 2);
            grid.Children.Add(card);
        }
        return grid;
    }

    // MARK: 概览

    Control Overview()
    {
        var flow = Ui.HTop(6,
            Node("person.2", L("提问人"), L("企业微信 / 飞书里提问")), Arrow(),
            Node("bubble.left.and.bubble.right", L("AI 客服"), L("答疑、内部核实")), Arrow(),
            Node("doc.text", L("工单"), L("按规则自动指派")), Arrow(),
            Node("terminal", L("处理会话"), L("改代码、交付测试报告")), Arrow(),
            Node("checkmark.seal", L("你"), L("发版后标记完成"), "Green"));
        return Ui.VFill(18,
            Header(L("用 AI 客服接待提问，问题自动变成工单"),
                L("把企业微信智能机器人或飞书自建应用接到 Kiteline：AI 客服在群聊和私聊里接待提问人，按知识库答疑、内部核实问题；确认是系统问题或需求时提交工单，并自动开一个会话处理。处理完、你发版上线后标记完成，客服再告诉提问人。")),
            Stage(flow),
            Points(("lock.shield", L("只排查、不动手"), L("客服只读知识库和项目资料，查询数据只用于内部核实，不把查到的数据发给提问人。")),
                ("checkmark.shield", L("工单只在团队内部"), L("提问人看不到工单和编号，只在问题处理好时收到告知。")),
                ("bolt.horizontal", L("直连、免费"), L("机器人从值守电脑直连企业微信或飞书，不经 Kiteline 服务器。"))));
    }

    // MARK: 第一步 接入机器人

    Control ChannelStep()
    {
        Control Field(string label) => Ui.H(4, Ui.Text(label, 10.5, color: "Text2"), new Spacer(),
            Ui.Box(null, new Thickness(0), "Fill06", 5).Size(130, 20));
        Control Channel(string symbol, string tint, string name, string how, string a, string b) => Panel(260,
            Ui.H(7, Ui.Sym(symbol, 13, tint), Ui.Text(name, 12.5, FontWeight.SemiBold)),
            Ui.Text(how, 10.5, color: "Text2", lines: 0).Wrap(), Field(a), Field(b));
        return Ui.VFill(18,
            Header(L("第一步：接入机器人"), L("在工单窗口的「客服设置 → 渠道与项目」里添加渠道。机器人连在值守电脑上（默认是这台电脑），这台电脑开着，客服才在线。")),
            Stage(Ui.HTop(14,
                Channel("bubble.left", "Green", L("企业微信"), L("管理后台 → 应用管理 → 智能机器人 → 创建，连接方式选「长连接」"), "Bot ID", "Secret"),
                Channel("paperplane", "Blue", L("飞书"), L("开放平台 → 企业自建应用 → 添加「机器人」能力，事件用长连接接收"), "App ID", "App Secret"))),
            Steps(L("打开工单窗口，切到顶部的「客服设置」，在左边选「渠道与项目」，点「添加渠道」。"),
                L("企业微信：在企业微信管理后台 → 应用管理 → 智能机器人中创建机器人，连接方式选「长连接」，把 Bot ID 和 Secret 填进来。"),
                L("飞书：在飞书开放平台创建企业自建应用并添加「机器人」能力；事件订阅选「使用长连接接收事件」，订阅「接收消息」和「用户进入与机器人的会话」；开通读取与发送单聊、群聊消息、获取用户基本信息的权限（要收图片和文件，再开通「获取与上传图片或文件资源」）；发布应用后把 App ID 和 App Secret 填进来。"),
                L("在渠道里勾选「服务的项目」：客服会查阅这些项目的文档和项目记忆来回答，工单也会开在对应的项目里。服务多个项目时，客服会先问清是哪个项目。"),
                L("保存后打开左上角「工单模式」总开关，机器人即开始接待。密钥只保存在值守电脑上。")));
    }

    // MARK: 第二步 设置客服

    Control SetupStep()
    {
        Control Row(string symbol, string title, string sub)
        {
            var name = Ui.Text(title, 12, FontWeight.SemiBold);
            name.Width = 84;
            return Ui.H(10, Ui.Sym(symbol, 12, "Accent").Size(22, 16), name, Ui.Text(sub, 11, color: "Text2").Trim().Shrink());
        }
        return Ui.VFill(18,
            Header(L("第二步：设置客服怎么接待"), L("「客服设置」左边每一节管一件事，都有默认值，可以先用默认值跑起来，再按需要调整。改完点「保存」。")),
            Stage(Panel(520,
                Row("bubble.left.and.bubble.right", L("渠道与项目"), L("接入的机器人、各自服务的项目")),
                Row("cpu", L("客服与模型"), L("客服用的 Agent 和模型，锁成只读")),
                Row("book", L("知识与口径"), L("知识库文件夹、回答的口径和边界")),
                Row("magnifyingglass", L("数据查询"), L("内部核实用的只读查询")),
                Row("clock", L("工作时间"), L("几点到几点受理、时区、休息话术")),
                Row("text.bubble", L("接待话术"), L("欢迎语、兜底话术、完成告知")),
                Row("arrow.triangle.branch", L("自动指派"), L("建单后开在哪台电脑、哪个项目、用哪个 Agent")),
                Row("bell", L("推送"), L("哪些事推送给你")))),
            Steps(L("知识与口径：选一个知识库文件夹（产品说明、常见问题都放进去），客服按它回答；超出范围的会请你插话。"),
                L("自动指派：按工单类型和影响端添加规则，选好电脑、项目文件夹和 Agent；机器人绑了项目时直接开在那个项目里。"),
                L("工作时间：设置受理时段和时区，其他时间自动回复休息话术。"),
                L("接待话术：改欢迎语、兜底话术和问题处理好后告诉提问人的话。"),
                L("值守电脑：左下角可以换一台电脑值守，对话、工单、设置和知识库会一起搬过去。")));
    }

    // MARK: 第三步 接待与建单

    Control ChatStep()
    {
        Control Bubble(string text, bool mine)
        {
            var b = Ui.Box(Ui.Text(text, 11.5, color: mine ? "White" : "Text"), new Thickness(11, 7), mine ? "Accent" : "Card", 11);
            b.HorizontalAlignment = mine ? HorizontalAlignment.Right : HorizontalAlignment.Left;
            return b;
        }
        var suggest = Ui.Box(Ui.H(10, Ui.Sym("lightbulb", 12, "Accent"),
                Ui.VFill(2, Ui.Text(L("建议创建工单"), 11.5, FontWeight.SemiBold), Ui.Text(L("提问人需要修改套餐次数，系统暂不支持"), 10.5, color: "Text2")).Shrink(),
                new Spacer(), Ui.Text(L("忽略"), 11, color: "Text2"), Button(L("一键创建工单"))),
            new Thickness(10), "AccentFill14", 10, "AccentEdge32", 0.5);
        var chat = Ui.VFill(10, Bubble(L("这个套餐我想改一下次数，要怎么操作？"), false), Bubble(L("已记录下来，稍后由同事回复您。"), true), suggest);
        chat.Width = 520;
        return Ui.VFill(18,
            Header(L("第三步：接待提问、创建工单"), L("每位提问人一段独立的对话。客服自动回复，你可以随时插话；需要你处理的对话排在最前面。")),
            Stage(chat),
            Steps(L("客服确认是系统问题时，会以提问人的名义提交工单并自动开会话处理，不用你操作。"),
                L("提问人提的是需求时，客服先核实现状，再提醒你「建议创建工单」：点「一键创建工单」，在弹出的窗口里勾选相关聊天记录、修改标题、补充给处理会话的说明，确认后建单；不需要就点「忽略」，自己回复提问人。"),
                L("在对话里直接输入即可插话，提问人看到的仍是客服；可以发常用话术、语音、图片和文件。"),
                L("对话右侧的「工单」页签列出这位提问人的全部工单；下方「创建工单」可随时勾选聊天记录手动建单。")));
    }

    // MARK: 第四步 处理与完成

    Control TicketStep()
    {
        Control Stop(string title, bool done, bool current = false)
        {
            var dot = Ui.Box(null, new Thickness(0), done ? (current ? "Accent" : "Green") : "Fill10", 5).Size(10, 10);
            dot.HorizontalAlignment = HorizontalAlignment.Center;
            return Ui.VFill(4, dot, Ui.Text(title, 10, current ? FontWeight.SemiBold : FontWeight.Normal, current ? "Text" : "Text2").HAlign(HorizontalAlignment.Center));
        }
        Control Link(bool done) => new Border { Height = 1.5, Margin = new Thickness(0, 4, 0, 0), VerticalAlignment = VerticalAlignment.Top }
            .Res(Border.BackgroundProperty, done ? "Green" : "Fill10");
        var progress = new Grid { ColumnDefinitions = new ColumnDefinitions("Auto,*,Auto,*,Auto,*,Auto") };
        Control[] parts = [Stop(L("已创建"), true), Link(true), Stop(L("处理中"), true), Link(true), Stop(L("待发版"), true, true), Link(false), Stop(L("已完成"), false)];
        for (var i = 0; i < parts.Length; i++) { Grid.SetColumn(parts[i], i); progress.Children.Add(parts[i]); }
        var card = Panel(470,
            Ui.H(7, Ui.Text("T-0012", 10.5, FontWeight.SemiBold, "Text2").Mono(), Ui.Text(L("套餐次数支持修改"), 12.5, FontWeight.SemiBold).Shrink(), new Spacer(), Pill(L("待发版"), "Green", solid: true)),
            progress,
            Ui.H(6, Pill("web", symbol: "folder"), Pill(L("测试 5/5"), "Green"), new Spacer(), Button(L("已发版，标记完成"))));
        return Ui.VFill(18,
            Header(L("第四步：跟进处理、发版后标记完成"), L("工单按自动指派规则开会话处理。处理会话交付原因、改动和测试报告后，工单进入「待发版」并推送给你。")),
            Stage(card),
            Steps(L("工单详情顶上是处理会话：点开就是平常的会话页，可以继续发消息；会话回复完毕后工单自动回到「待发版」。"),
                L("处理中的工单可以暂停、继续、改派到其他指派规则，或标记为不处理。"),
                L("发版上线后，在「工单」页勾选工单点「已完成」（可附带版本号、修改告知内容），客服会告诉提问人问题已经处理好。"),
                L("iPhone、iPad 和微信小程序上同步显示工单入口，可以在手机上接待、插话和跟进工单。")));
    }
}
