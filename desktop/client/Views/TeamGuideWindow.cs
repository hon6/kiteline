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

/// 「多 Agent 协作」教程（同 Mac 版 TeamGuide.swift，12-03 起：多 agent 怎么用要有引导教程，电脑端第一次要弹）。五页：
/// 概览（你 → 负责人 → 成员）、建群、拉 Agent 分工、交代需求（计划卡片）、跟进验收（任务板、等确认、其他电脑上的 Agent）。
/// 示意图照真实界面画的简化版，文案里的按钮名和界面上一致（界面改了字要同步这里和 Mac 版）。
/// 什么时候弹：主窗口打开时弹一次（新手引导开着就先不弹，等它点「开始使用」再弹；中途关掉也算弹过）；
/// 设置 → 关于、主窗口欢迎页随时能再开。最后一页「开始组队」打开拉群面板
public sealed class TeamGuideWindow : Window
{
    static TeamGuideWindow? shown;
    /// 自测截图用
    public static Window? Current => shown;
    const string ShownKey = "teamGuideShown";
    const string Claude = "claude-code";

    int step;
    readonly Grid bar = new() { ColumnDefinitions = new ColumnDefinitions("*,*,*,*,*") };
    readonly ContentControl page = new();
    readonly ContentControl footer = new();
    readonly ScrollViewer scroll;

    static string[] Ordinals => [L("概览"), L("第一步"), L("第二步"), L("第三步"), L("第四步")];
    static string[] Titles => [L("组队方式"), L("建群"), L("拉 Agent"), L("交代需求"), L("跟进验收")];

    public static void Open(int step = 0)
    {
        if (shown is null)
        {
            shown = new TeamGuideWindow();
            shown.Closed += (_, _) => shown = null;
            WindowChrome.FitToScreen(shown);
            shown.Show();
        }
        shown.Go(step);
        shown.Activate();
    }

    /// 主窗口打开时、新手引导点「开始使用」时调：没弹过才弹（新手引导还开着就先不弹、不记），弹过一次就不再自动弹
    public static void ShowOnce()
    {
        if (Program.Headless || Prefs.Bool(ShownKey)) return;
        DispatcherTimer.RunOnce(() =>
        {
            if (Prefs.Bool(ShownKey) || shown is not null || OnboardingWindow.Current is not null) return;
            Prefs.Set(ShownKey, true);
            Open();
        }, TimeSpan.FromSeconds(1.4));
    }

    TeamGuideWindow()
    {
        Width = 800;
        Height = 720;
        MinWidth = 720;
        MinHeight = 560;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        FontFamily = Look.Family;
        Title = L("多 Agent 协作");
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
        void Relabel() { Title = L("多 Agent 协作"); FontFamily = Look.Family; Go(step); }
        Lang.Changed += Relabel;
        Closed += (_, _) => Lang.Changed -= Relabel;
    }

    void Go(int index)
    {
        step = Math.Clamp(index, 0, 4);
        DrawBar();
        DrawFooter();
        page.Content = (step switch
        {
            0 => Overview(),
            1 => CreateStep(),
            2 => MembersStep(),
            3 => PlanStep(),
            _ => FollowStep(),
        }).Margin(40, 18, 40, 24);
        scroll.Offset = default;
    }

    /// 顶上的五页（同新手引导的步骤条）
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
        footer.Content = Ui.H(10,
            new Tap(Ui.Text(L("稍后再说"), 13, FontWeight.Medium, "Text2").Pad(6, 3), Close, 6).Keys("Transparent", "Fill08"),
            Ui.Text(L("可随时在「设置 → 关于」中再次打开多 Agent 协作教程"), 11, color: "Text3").Shrink(),
            new Spacer(),
            step > 0 ? new GlassButton(L("上一步"), null, () => Go(step - 1), height: 32) : null,
            step < 4 ? new GlassButton(L("下一步"), null, () => Go(step + 1), prominent: true, height: 32)
                : new GlassButton(L("开始组队"), null, StartTeam, prominent: true, height: 32));
    }

    /// 「开始组队」：回到主窗口打开拉群面板
    public void StartTeam()
    {
        Close();
        if (MainWindow.Current is Window main)
        {
            if (main.WindowState == WindowState.Minimized) main.WindowState = WindowState.Normal;
            main.Show();
            main.Activate();
        }
        Dispatcher.UIThread.Post(() => GroupPicker.Open([], null));
    }

    // MARK: 共用的小部件

    static Control Header(string title, string detail) =>
        Ui.VFill(6, Ui.Text(title, 21, FontWeight.SemiBold), Ui.Text(detail, 13, color: "Text2", lines: 0).Wrap());

    /// 示意图的底：群聊页那种暖底、圆角、细边，内容居中
    static Control Stage(Control content)
    {
        content.HorizontalAlignment = HorizontalAlignment.Center;
        return Ui.Box(content, new Thickness(20, 22), "GroupBackground", 14, "Fill08", 0.5);
    }

    /// 「怎么做」：编号的几条
    static Control Steps(params string[] items)
    {
        var list = new StackPanel { Spacing = 10 };
        for (var i = 0; i < items.Length; i++)
            list.Children.Add(Ui.HTop(10,
                Ui.Box(Ui.Text($"{i + 1}", 10.5, FontWeight.Bold, "Accent").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), new Thickness(0), null, 10, "AccentEdge40", 1).Size(19, 19),
                Ui.Text(items[i], 12.5, lines: 0).Wrap().Margin(0, 1, 0, 0).Shrink()));
        return Card.Make(list, 16);
    }

    static Control Logo(string agent, double size) => AgentFaceView.Make(agent, null, size, 0.26);

    /// 成员条上的一个成员：agent 标志 + 角色 + 「Agent · 在哪」；负责人暖色描边，在干活的右下角一个绿点
    static Control Chip(string agent, string role, string sub, bool lead = false, bool busy = false)
    {
        Control face = Logo(agent, 26);
        if (busy)
        {
            var dot = Ui.Box(null, new Thickness(0), "Green", 4.5, "Card", 1.5).Size(9, 9);
            dot.HorizontalAlignment = HorizontalAlignment.Right;
            dot.VerticalAlignment = VerticalAlignment.Bottom;
            dot.Margin = new Thickness(0, 0, -2, -2);
            face = new Panel { Width = 26, Height = 26, Children = { face, dot } };
        }
        var chip = Ui.Box(Ui.H(7, face, Ui.VFill(1, Ui.Text(role, 11.5, FontWeight.SemiBold), Ui.Text(sub, 10, color: "Text2"))),
            new Thickness(6, 0, 12, 0), "Card", 19, lead ? "GroupTint" : "Fill08", lead ? 1.2 : 0.6);
        chip.Height = 38;
        chip.HorizontalAlignment = HorizontalAlignment.Center;
        return chip;
    }

    /// 白底小卡片（面板、计划卡片的样子）
    static Border Panel(double width, params Control?[] rows)
    {
        var box = Ui.Box(Ui.VFill(10, rows), new Thickness(14), "Card", 12, "Fill08", 0.5);
        box.Width = width;
        // 不挂 BoxShadow：带阴影的 Border 里的内容会被吞掉、画歪（离屏截图实测，同 GroupsPage）；只留细边
        return box;
    }

    static Control Check(bool on) => on
        ? Ui.Box(Ui.Sym("checkmark", 8.5, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), new Thickness(0), "Green", 8.5).Size(17, 17)
        : Ui.Box(null, new Thickness(0), null, 8.5, "Text3", 1).Size(17, 17);

    static Control Tag(string text, bool on = false) =>
        Ui.Box(Ui.Text(text, 10, on ? FontWeight.SemiBold : FontWeight.Normal, on ? "Accent" : "Text2"), new Thickness(7, 2), on ? "AccentFill14" : "Fill05", 9, on ? "AccentEdge32" : null, 0.5);

    static Control Field(string label, string value) =>
        Ui.H(4, Ui.Text(label, 11, color: "Text2"), new Spacer(), Ui.Text(value, 11), Ui.Sym("chevron.down", 8, "Text2"));

    static Control Button(string title, bool prominent, double width = double.NaN)
    {
        var b = Ui.Box(Ui.Text(title, 11.5, prominent ? FontWeight.SemiBold : FontWeight.Medium, prominent ? "White" : "Text").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center),
            new Thickness(12, 0), prominent ? "Accent" : "Fill08", 7);
        b.Height = 26;
        if (!double.IsNaN(width)) b.Width = width;
        return b;
    }

    enum Mark { Done, Review, Blocked, Todo }

    static Control TaskMark(Mark mark) => mark switch
    {
        Mark.Done => Ui.Box(Ui.Sym("checkmark", 7, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), new Thickness(0), "Green", 6.5).Size(13, 13),
        Mark.Review => Ui.Box(null, new Thickness(0), "Accent", 6.5).Size(13, 13),
        Mark.Blocked => Ui.Box(Ui.Text("!", 8.5, FontWeight.Bold, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), new Thickness(0), "Orange", 6.5).Size(13, 13),
        // 待派发：Mac 上是虚线圈；Border 画不了虚线，用淡一点的实线圈
        _ => Ui.Box(null, new Thickness(0), null, 6.5, "Text3", 1).Size(13, 13),
    };

    static Control TaskRow(Mark mark, string id, string title, string sub) =>
        Ui.H(8, TaskMark(mark), Ui.Text(id, 10.5, FontWeight.SemiBold, "Text2").Mono(), Ui.Text(title, 11.5).Shrink(), new Spacer(), Ui.Text(sub, 10, color: "Text2"));

    // MARK: 概览

    Control Overview()
    {
        var you = Ui.Box(Ui.H(8, Ui.Sym("person.crop.circle", 24, "Text2"),
                Ui.VFill(1, Ui.Text(L("你"), 11.5, FontWeight.SemiBold), Ui.Text(L("说需求 · 确认计划 · 处理确认"), 10, color: "Text2"))),
            new Thickness(7, 0, 12, 0), "Card", 19, "Fill08", 0.6);
        you.Height = 38;
        you.HorizontalAlignment = HorizontalAlignment.Center;

        Control Line(double width, double height) => new Border { Width = width, Height = height }.Res(Border.BackgroundProperty, "Text4");
        // 分叉线：六等分，横线从第 1/6 到第 5/6（三列的正中），再往下三根
        var fork = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*,*,*,*,*"), RowDefinitions = new RowDefinitions("13,1,13") };
        var stem = Line(1, 13).HAlign(HorizontalAlignment.Center);
        Grid.SetColumnSpan(stem, 6);
        fork.Children.Add(stem);
        var across = Line(double.NaN, 1);
        across.HorizontalAlignment = HorizontalAlignment.Stretch;
        Grid.SetRow(across, 1);
        Grid.SetColumn(across, 1);
        Grid.SetColumnSpan(across, 4);
        fork.Children.Add(across);
        for (var i = 0; i < 3; i++)
        {
            var leg = Line(1, 13).HAlign(HorizontalAlignment.Center);
            Grid.SetRow(leg, 2);
            Grid.SetColumn(leg, i * 2);
            Grid.SetColumnSpan(leg, 2);
            fork.Children.Add(leg);
        }
        var members = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*,*") };
        Control[] chips =
        [
            Chip("codex", L("前端"), L("Codex · 这台电脑"), busy: true),
            Chip(Claude, L("后端"), L("Claude Code · 另一台电脑"), busy: true),
            Chip("gemini-cli", L("评审"), L("Gemini CLI · 只读")),
        ];
        for (var i = 0; i < 3; i++) { Grid.SetColumn(chips[i], i); members.Children.Add(chips[i]); }

        var diagram = Ui.VFill(0, you, Line(1, 18).HAlign(HorizontalAlignment.Center),
            Chip(Claude, L("负责人"), L("Claude Code · 拆任务、派活、验收"), lead: true, busy: true), fork, members);
        diagram.Width = 600;

        Control Point(string symbol, string title, string detail) => Card.Make(Ui.VFill(6,
            Ui.Sym(symbol, 15, "Accent").HAlign(HorizontalAlignment.Left), Ui.Text(title, 13, FontWeight.SemiBold),
            Ui.Text(detail, 11.5, color: "Text2", lines: 0).Wrap()), 14);
        var points = new Grid { ColumnDefinitions = new ColumnDefinitions("*,12,*,12,*") };
        Control[] cards =
        [
            Point("desktopcomputer", L("跨电脑、跨项目"), L("成员可以在不同电脑、不同项目里，各用各的 Agent 和模型。")),
            Point("list.bullet.rectangle", L("负责人统筹"), L("负责人拆任务、按依赖派活、验收交付，你只需确认计划。")),
            Point("iphone", L("手机上也能跟"), L("iPhone、iPad 和微信小程序上同样能看群、确认计划、处理确认。")),
        ];
        for (var i = 0; i < 3; i++) { Grid.SetColumn(cards[i], i * 2); points.Children.Add(cards[i]); }

        return Ui.VFill(18,
            Header(L("让几个 Agent 组队干活"),
                L("把不同电脑、不同项目里的 Agent 拉进一个会话群，指定一位负责人：它把你的需求拆成任务、派给成员、验收交付。你只需要说清楚要做什么、确认计划，进度在电脑和手机上都看得到。")),
            Stage(diagram), points);
    }

    // MARK: 第一步 建群

    Control CreateStep()
    {
        Control Row(string agent, string title, string sub, bool on) => Ui.H(10, Check(on), Logo(agent, 24),
            Ui.VFill(1, Ui.Text(title, 12, FontWeight.Medium), Ui.Text(sub, 10, color: "Text2"))).Pad(10, 7);
        var rows = Ui.Box(Ui.VFill(0,
                Row(Claude, L("重构登录接口"), L("api-server · 这台电脑"), true), Ui.Rule("Fill08", 0.5).Margin(64, 0, 0, 0),
                Row("codex", L("首页改版"), L("web · 这台电脑"), true), Ui.Rule("Fill08", 0.5).Margin(64, 0, 0, 0),
                Row(Claude, L("数据迁移"), L("infra · 另一台电脑"), false)),
            new Thickness(0), "Fill03", 9);
        var create = Ui.Box(Ui.Text(L("建群（%lld 个会话）", 2), 12.5, FontWeight.SemiBold, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center),
            new Thickness(0), "Green", 9);
        create.Height = 32;
        return Ui.VFill(18,
            Header(L("第一步：建一个会话群"), L("群是协作的地方：成员的往来、任务和进度都在群里。先用正在运行的会话建群，之后再按需要拉更多 Agent。")),
            Stage(Panel(380, Ui.Text(L("拉群协作"), 13, FontWeight.SemiBold), rows, create)),
            Steps(
                L("在主窗口左边栏切到「群」，点最上面的「创建多 Agent 协作群」；也可以在会话上右键选「拉群协作…」。"),
                L("勾选要一起协作的会话（至少两个，可以在不同电脑、不同项目），可按电脑、项目筛选；把一个会话拖到另一个会话上也能直接建群。"),
                L("「要它们协作什么」可以先空着，建好后在群里说。"),
                L("保存过阵容模板的，点模板一键建群：成员、角色、模型都照模板开好。")));
    }

    // MARK: 第二步 拉 Agent、分工

    Control MembersStep()
    {
        var manage = Ui.Box(Ui.Text(L("管理成员"), 11, FontWeight.Medium, "Text2").VAlign(VerticalAlignment.Center), new Thickness(12, 0), null, 19, "Accent", 1.2);
        manage.Height = 38;
        var strip = Ui.H(8, Chip(Claude, L("负责人"), "Claude Code · Opus", lead: true), Chip("codex", L("前端"), "Codex"), manage).HAlign(HorizontalAlignment.Center);

        Control AgentRow(string agent, string name, string[] devices, bool on) => Ui.H(8, Check(on), Logo(agent, 22),
            Ui.VFill(3, Ui.Text(name, 11.5, FontWeight.Medium), Ui.H(4, devices.Select(d => Tag(d)).ToArray())));
        var list = Panel(250,
            Ui.Text(L("选择参与的 agent"), 12, FontWeight.SemiBold),
            AgentRow(Claude, "Claude Code", [L("这台电脑"), L("另一台电脑")], true),
            AgentRow("codex", "Codex", [L("这台电脑")], true),
            AgentRow("gemini-cli", "Gemini CLI", [L("这台电脑")], false));
        var toggle = Ui.Box(Ui.Box(null, new Thickness(0), "White", 6.5).Size(13, 13).HAlign(HorizontalAlignment.Left).Margin(1.5, 0, 0, 0), new Thickness(0), "Fill12", 8).Size(28, 16);
        var settings = Panel(270,
            Ui.H(7, Logo("codex", 20), Ui.Text(L("Codex · 这台电脑"), 12, FontWeight.SemiBold)),
            Field(L("项目"), "web"),
            Ui.H(4, Ui.Text(L("群负责人"), 11, color: "Text2"), new Spacer(), toggle),
            Ui.VFill(5, Ui.Text(L("角色"), 11, color: "Text2"), Ui.H(5, Tag(L("前端"), true), Tag(L("后端")), Tag(L("测试")), Tag(L("评审")))),
            Field(L("模型"), L("跟随设置")),
            Field(L("思考强度"), "high"),
            Button(L("确定并返回"), true));
        var panels = Ui.HTop(14, list, settings).HAlign(HorizontalAlignment.Center);
        return Ui.VFill(18,
            Header(L("第二步：拉 Agent 进群、分好工"),
                L("拉进群的是 Agent，不是现成的会话：选好电脑和项目，Kiteline 会在那里后台为它开一个会话。每个成员可以有自己的角色、模型和思考强度。")),
            Stage(Ui.VFill(16, strip, panels)),
            Steps(
                L("打开群聊页，点标题下成员条末尾的「管理成员」。"),
                L("勾选要参与的 Agent，Kiteline 会在你选的电脑和项目里后台为它开一个会话；同一个 Agent 装在多台电脑上时，点进去选电脑。"),
                L("点一个 Agent 设置群负责人、角色、职责、模型、思考强度，点「确定」才生效。"),
                L("一个群只有一位负责人。评审、调研类角色默认只读；打开「锁定」后负责人不能改它的角色和模型。"),
                L("常用的组合可以在名单页「存为阵容模板」，下次一键建群。")));
    }

    // MARK: 第三步 交代需求

    Control PlanStep()
    {
        var bubble = Ui.Box(Ui.Text(L("做一个带登录的待办应用：前端用 React，接口用 Go，做完互相评审。"), 12, color: "White", lines: 0).Wrap(), new Thickness(12, 8), "Accent", 12);
        bubble.MaxWidth = 330;
        var mine = Ui.Stack(Orientation.Vertical, 4, Align.End, [bubble, Ui.Text(L("发给负责人"), 10, color: "Text2")]).HAlign(HorizontalAlignment.Right);
        var plan = Panel(400,
            Ui.H(7, Logo(Claude, 20), Ui.Text(L("负责人提交了计划"), 12, FontWeight.SemiBold), new Spacer(), Ui.Text(L("等你确认"), 10, FontWeight.Medium, "Orange")),
            Ui.VFill(6,
                TaskRow(Mark.Todo, "T1", L("接口与数据表"), L("后端")),
                TaskRow(Mark.Todo, "T2", L("登录页与待办列表"), L("前端 · 等 T1")),
                TaskRow(Mark.Todo, "T3", L("代码评审"), L("评审 · 等 T1、T2"))),
            Ui.H(8, new Spacer(), Button(L("提意见"), false), Button(L("确认派发"), true)));
        plan.HorizontalAlignment = HorizontalAlignment.Left;
        var chat = Ui.VFill(12, mine, plan);
        chat.Width = 560;
        return Ui.VFill(18,
            Header(L("第三步：把需求交给负责人"), L("在群里像平常一样说要做什么。负责人会拆成任务、排好先后，把计划发到群里等你确认，确认后才派给成员。")),
            Stage(chat),
            Steps(
                L("在群里直接说要做什么。有负责人时消息默认只发给负责人；输入「@」可以点名某个成员，或选「所有人」。"),
                L("负责人拆好任务后把计划发到群里：点「确认派发」开始执行，点「提意见」让它修改。"),
                L("不想每次都确认，可以在任务板里关掉「计划先给我确认」。"),
                L("负责人想拉新的 Agent 进群时会发来请求，每次都要你点「允许」。")));
    }

    // MARK: 第四步 跟进验收

    Control FollowStep()
    {
        var progress = new Grid { ColumnDefinitions = new ColumnDefinitions("2*,1*,2*"), Height = 5, ClipToBounds = true };
        string[] colors = ["Green", "Accent", "Fill10"];
        for (var i = 0; i < 3; i++)
        {
            var part = new Border { CornerRadius = new CornerRadius(i == 0 ? 2.5 : 0, i == 2 ? 2.5 : 0, i == 2 ? 2.5 : 0, i == 0 ? 2.5 : 0) }.Res(Border.BackgroundProperty, colors[i]);
            Grid.SetColumn(part, i);
            progress.Children.Add(part);
        }
        var head = Ui.H(8, Ui.Text("2/5", 12, FontWeight.SemiBold), progress.Grow(), Ui.Text(L("1 项待验收 · 1 项受阻"), 10.5, color: "Text2"));
        var board = Panel(420, head, Ui.Rule("Fill08", 0.5),
            Ui.VFill(8,
                TaskRow(Mark.Done, "T1", L("接口与数据表"), L("后端 · 已完成")),
                TaskRow(Mark.Done, "T2", L("登录页与待办列表"), L("前端 · 已完成")),
                TaskRow(Mark.Review, "T3", L("接口文档"), L("后端 · 待验收")),
                TaskRow(Mark.Blocked, "T4", L("部署到测试环境"), L("后端 · 受阻：缺少服务器地址")),
                TaskRow(Mark.Todo, "T5", L("代码评审"), L("评审 · 等 T3、T4"))));
        var peers = Card.Make(Ui.HTop(12, Ui.Sym("desktopcomputer", 18, "Accent").Width(24),
            Ui.VFill(6,
                Ui.Text(L("拉其他电脑上的 Agent"), 13, FontWeight.SemiBold),
                Ui.Text(L("在「设置 → 来源」中点「添加 Kiteline 电脑」，那台电脑上的 Agent 就能拉进群。能直接连通（同一局域网、公网地址或自己的组网）时免费；连不上时经中继连接，需要 Kiteline Pro。"), 12, color: "Text2", lines: 0).Wrap(),
                Form.Button(L("添加 Kiteline 电脑"), () => SettingsWindow.Open("sources")).HAlign(HorizontalAlignment.Left).Margin(0, 2, 0, 0)).Shrink()), 16);
        return Ui.VFill(18,
            Header(L("第四步：看进度、验收交付"), L("任务板记着每项任务的执行者、先后和状态。成员交付后由负责人验收，全部完成时通知你。")),
            Stage(board),
            Steps(
                L("成员条下面的进度条显示完成了几项、几项待验收或受阻，点它打开任务板。"),
                L("成员交付后由负责人验收；全部完成时推送通知，负责人会在群里向你汇报。"),
                L("成员停下来等你确认（权限、提问）时，确认卡片直接出现在群聊输入栏上方。"),
                L("成员的会话收在群里，不占会话列表；点成员 →「查看过程」可以看它的完整对话。")),
            peers);
    }
}
