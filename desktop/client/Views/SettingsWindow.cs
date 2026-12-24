using System.Diagnostics;
using System.Globalization;
using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform.Storage;
using Avalonia.Threading;
using Kiteline.Model;
using Kiteline.UI;
using QRCoder;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// Kiteline 设置（同 Mac 版 SettingsWindow）：顶上一排页签（图标 + 名字），下面是这一页。
/// 改的是本机 Kiteline 后台的配置（经 /api/desktop/*、/api/profile 等接口），外观、字体这些只改这个客户端
public sealed class SettingsWindow : Window
{
    static SettingsWindow? shown;
    /// 自测截图用
    public static Window? Current => shown;

    /// 顶上的标签。英文另写一套短的（同 Mac 版 SettingsTab.title）：11 个标签要在 800 宽的窗口里摆下，表里的长译名放不下
    static readonly (string Id, string Symbol, string Title, string English)[] Tabs =
    [
        ("general", "gearshape", "通用", "General"), ("phrases", "text.bubble", "快捷短语", "Replies"), ("schedules", "alarm", "定时任务", "Schedules"),
        ("phone", "iphone", "手机访问", "Phone"), ("remote", "globe", "远程访问", "Remote"), ("devices", "person.badge.key", "设备", "Devices"),
        ("watch", "applewatch", "Apple Watch", "Watch"), ("sources", "server.rack", "来源", "Sources"), ("plugins", "puzzlepiece.extension", "插件", "Plugins"),
        ("permissions", "lock.shield", "权限", "Privacy"),
        ("audit", "list.bullet.rectangle", "操作记录", "Log"), ("labs", "sparkles", "实验性功能", "Labs"), ("about", "info.circle", "关于", "About"),
    ];

    static string TabTitle(string id) => Tabs.First(t => t.Id == id) is var tab && Lang.IsEnglish ? tab.English : tab.Title;

    readonly StackPanel tabs = new() { Orientation = Orientation.Horizontal, Spacing = 2, HorizontalAlignment = HorizontalAlignment.Center };
    readonly ContentControl page = new();
    string current = "general";
    DispatcherTimer? ticker;

    public static void Open(string tab)
    {
        if (shown is null)
        {
            shown = new SettingsWindow();
            shown.Closed += (_, _) => shown = null;
            WindowChrome.FitToScreen(shown);
            shown.Show();
        }
        shown.Select(Tabs.Any(t => t.Id == tab) ? tab : "general");
        shown.Activate();
    }

    SettingsWindow()
    {
        // 12 个标签（12-05 加了「实验性功能」）要一排摆下
        Width = 880;
        Height = 720;
        MinWidth = 880;
        MinHeight = 480;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        FontFamily = Look.Family;
        this.Res(BackgroundProperty, "Window");
        var bar = new Border { Child = tabs, Padding = new Thickness(0, 10, 0, 10), BorderThickness = new Thickness(0, 0, 0, 0.5) }
            .Res(Border.BorderBrushProperty, "Separator");
        var dock = new DockPanel();
        DockPanel.SetDock(bar, Dock.Top);
        dock.Children.Add(bar);
        dock.Children.Add(new ScrollViewer { Content = page, HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled });
        Content = new Panel { Children = { dock, new ToastLayer(24) } };
        KeyDown += (_, e) => { if (e.Key == Key.Escape) Close(); };
        // 换了界面语言：标签栏和当前页按新语言重画
        void Relabel() { FontFamily = Look.Family; Select(current); }
        Lang.Changed += Relabel;
        Closed += (_, _) => { ticker?.Stop(); Lang.Changed -= Relabel; };
    }

    void Select(string id)
    {
        current = id;
        tabs.Children.Clear();
        foreach (var (tabId, symbol, _, _) in Tabs)
        {
            var on = tabId == id;
            var content = Ui.Stack(Orientation.Vertical, 3, Align.Center, [Ui.Sym(symbol, 20, on ? "Text" : "Text2"), Ui.Text(TabTitle(tabId), 12, on ? FontWeight.SemiBold : FontWeight.Normal, on ? "Text" : "Text2")]);
            var tap = new Tap(content.Pad(8, 6), () => Select(tabId), 8) { MinWidth = 60 };
            if (on) tap.Keys("Fill10", "Fill10"); else tap.Keys("Transparent", "Fill05");
            tabs.Children.Add(tap);
        }
        Title = id == "general" ? L("Kiteline 设置") : TabTitle(id);
        ticker?.Stop();
        ticker = null;
        page.Content = id switch
        {
            "general" => General(),
            "phrases" => Phrases(),
            "schedules" => Schedules(),
            "phone" => Phone(),
            "remote" => Remote(),
            "devices" => Devices(),
            "watch" => Watch(),
            "sources" => Sources(),
            "plugins" => PluginsPage.Build(),
            "permissions" => Permissions(),
            "audit" => Audit(),
            "labs" => Labs(),
            _ => About(),
        };
    }

    static Kiteline.Net.Api Api => AppModel.Shared.Api;
    /// 关后台送达插件的后果（同 Mac 版 SettingsWindow.bridgeOffWarning）
    static string BridgeOffWarning => L("关闭后，Claude Code 在 VS Code 等编辑器里弹出的提问和权限确认可能无法在手机上显示，手机上无法作出选择，只能回到电脑上处理；手机发来的消息也要切换到 VS Code 或终端才能送达。建议保持开启。");

    internal static async void Post(string path, JsonObject body, Action<JsonNode?>? done = null)
    {
        // 是拨开关触发的：保存失败、或后台回来的值和拨的不一样，就把开关拨回去并说明（GitHub #10）
        var toggle = MacSwitch.Firing;
        var wanted = toggle?.IsOn;
        try
        {
            var reply = await Api.Post(path, body);
            if (path == "/api/desktop/config" && reply is JsonObject saved)
            {
                // 配置接口回的是改完后的整份设置：拨的几项逐个核对
                foreach (var (key, value) in body)
                    if (value is JsonValue v && v.TryGetValue<bool>(out var want) && saved[key] is JsonValue got && got.TryGetValue<bool>(out var have) && have != want)
                        throw new InvalidOperationException(L("电脑端没有接受这项修改"));
            }
            done?.Invoke(reply);
        }
        catch (Exception e)
        {
            if (toggle is not null && wanted is bool w && toggle.IsOn == w) toggle.IsOn = !w;
            AppModel.Shared.Flash(toggle is null ? e.Message : L("没有保存成功：%@", e.Message));
        }
    }

    /// 先放一个转圈，数据回来再画
    static Control Loading(Func<Task<Control>> build)
    {
        var host = new ContentControl { Content = Skeleton.Page(SkeletonKind.Form, count: 6) };
        Dispatcher.UIThread.Post(async () =>
        {
            try { host.Content = (await build()).FadeIn(); }
            catch (Exception e) { host.Content = Form.Section(null, [], e.Message); }
        });
        return host;
    }

    // MARK: 实验性功能（12-05 反馈：正式版先不上线的放这里，打开了才有入口；第一个是工单，同 Mac LabsPane）

    Control Labs() => Loading(async () =>
    {
        var config = await Api.Get("/api/desktop/config") ?? new JsonObject();
        var form = Form.Page();
        form.Children.Add(Form.Section(null, [DeskCard(config.Truthy("deskOn"))],
            L("实验性功能还在打磨，可能随版本调整。关闭工单后各端隐藏入口，客服停止自动回复。")));
        return form;
    });

    /// 同 Mac LabsPane 和插件页的行：左边图标块，标题旁边一个问号打开使用说明（12-06 反馈：别单放一个「使用说明」按钮），右边开关；
    /// 开着时下面一行说入口在哪，带「打开工单」
    static Control DeskCard(bool on)
    {
        var glyph = new Border
        {
            Width = 28, Height = 28, CornerRadius = new CornerRadius(8), VerticalAlignment = VerticalAlignment.Top,
        };
        void Paint(bool value)
        {
            glyph.Child = Ui.Sym("tray.fill", 14, value ? "Accent" : "Text2").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center);
            glyph.Res(Border.BackgroundProperty, value ? "AccentFill14" : "Fill06");
        }
        Paint(on);
        var help = new Tap(Ui.Sym("questionmark.circle", 13, "Text2").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center),
            () => DeskGuideWindow.Open(), 9) { Width = 20, Height = 20 }.Keys("Transparent", "Fill08");
        help.Tip(L("工单使用说明"));
        var title = Ui.H(4, Ui.Text(L("工单"), 13, FontWeight.SemiBold).Trim(), help);
        var lines = Ui.VFill(3, title,
            Ui.Text(L("接入企业微信智能机器人或飞书自建应用，AI 客服在群聊和私聊里接待提问人，确认是系统问题时提交工单，并自动开会话处理。"), 11.5, color: "Text2", lines: 0).Wrap());
        var status = Ui.H(6,
            Ui.Sym("checkmark.circle.fill", 11, "Green"),
            Ui.Text(L("已启用：侧边栏出现「工单」入口，手机上同步显示"), 11.5, color: "Text2").Trim().Shrink(),
            new Spacer(),
            Form.Button(L("打开工单"), () => DeskWindow.Open()));
        status.Margin = new Thickness(40, 10, 0, 0);
        status.IsVisible = on;
        var toggle = new MacSwitch(on, value =>
        {
            status.IsVisible = value;
            Paint(value);
            Post("/api/desktop/config", new JsonObject { ["deskOn"] = value }, __ => { _ = DeskState.Shared.Refresh(); });
            // 打开时弹使用说明（12-06 起；说明左下角勾了「不再提示」就不弹）
            if (value) DeskGuideWindow.ShowIfWanted();
        }) { VerticalAlignment = VerticalAlignment.Top };
        toggle.Tip(L("启用工单"));
        var card = new StackPanel();
        card.Children.Add(Ui.HTop(12, glyph, lines.Grow(), toggle));
        card.Children.Add(status);
        return card.Pad(10, 12);
    }

    // MARK: 通用

    Control General() => Loading(async () =>
    {
        var config = await Api.Get("/api/desktop/config") ?? new JsonObject();
        var status = await Api.Get("/api/desktop/status");
        var profile = await Api.Get("/api/profile");
        var budget = await Api.Get("/api/budget");
        var bark = await Api.Get("/api/bark");
        var form = Form.Page();
        void Set(string key, JsonNode? value) => Post("/api/desktop/config", new JsonObject { [key] = value });

        form.Children.Add(ProfileSection(profile));
        form.Children.Add(LookSection(status));
        // 消息翻译（同 Mac 版 设置 → 通用 →「翻译」）：存在这台电脑的客户端偏好里
        form.Children.Add(TranslateUi.Section());
        form.Children.Add(Form.Section(L("会话之间的消息"), [
            Form.Toggle(L("对话中显示「致 / 来自」某会话的信件"), PeerPrefs.Cards, on => PeerPrefs.Set(PeerPrefs.CardsKey, on)),
            Form.Toggle(L("分屏中的信绳：同一封信的两张信件用绳子连起"), PeerPrefs.Ropes, on => PeerPrefs.Set(PeerPrefs.RopesKey, on)),
        ], L("会话之间用 SendMessage 互发消息时显示。")));

        // 提醒：免打扰时段开了才出两个时间
        var quietTimes = new ContentControl();
        void DrawQuiet(string start, string end) => quietTimes.Content = start.Length == 0 ? null
            : Form.Row(L("时段"), Ui.H(8, Ui.Text(L("从"), 13, color: "Text2"), TimeBox(start, t => Set("quietStart", t)), Ui.Text(L("到"), 13, color: "Text2"), TimeBox(end, t => Set("quietEnd", t))));
        DrawQuiet(config.Str("quietStart") ?? "", config.Str("quietEnd") ?? "");
        form.Children.Add(Form.Section(L("提醒"), [
            Form.Toggle(L("Claude 请求确认时提醒"), config.Truthy("notifyOnNeedsAttention"), on => Set("notifyOnNeedsAttention", on)),
            Form.Toggle(L("Claude 完成任务时提醒"), config.Truthy("notifyOnConclusion"), on => Set("notifyOnConclusion", on)),
            Form.Toggle(L("等待确认超过 10 分钟、30 分钟时再次提醒"), config.Truthy("remindWaiting"), on => Set("remindWaiting", on)),
            Form.Toggle(L("免打扰时段（仅推送需要确认的消息）"), (config.Str("quietStart") ?? "").Length > 0, on =>
            {
                Set("quietStart", on ? "23:00" : "");
                Set("quietEnd", on ? "08:00" : "");
                DrawQuiet(on ? "23:00" : "", on ? "08:00" : "");
            }),
            quietTimes,
        ]));

        if (config["autoCloseIdle"] is not null)   // 旧版后台没有这项
            form.Children.Add(Form.Section(L("会话"), [
                Form.Toggle(L("自动关闭 24 小时未查看的会话"), config.Truthy("autoCloseIdle"), on => Set("autoCloseIdle", on)),
            ], L("24 小时内未在 Kiteline 中打开过详情的会话（包括已标记、已置顶的），将自动关闭其在电脑上的标签页并移入「历史会话」；其他会话发来消息、会话在后台回复均不计为打开。正在运行的会话待本轮结束后再关闭；需要切换 VS Code 时，等电脑 10 分钟无人操作后进行。在历史会话中打开并发送消息即可恢复。")));

        form.Children.Add(Form.Section(L("日报"), [
            TimedToggle(L("每天推送日报"), L("推送时间"), config.Str("digestTime") ?? "", "21:30", t => Set("digestTime", t)),
            TimedToggle(L("早安简报（昨晚动态及待确认会话）"), L("早安简报时间"), config.Str("morningTime") ?? "", "08:30", t => Set("morningTime", t)),
        ], L("按时汇总当天各项目的工作内容（对话轮数、改动文件、测试结果、截图），推送到手机。")));

        form.Children.Add(BarkSection(bark));
        form.Children.Add(BudgetSection(budget));

        var locales = new[] { ("zh-CN", L("普通话")), ("zh-HK", L("粤语")), ("zh-TW", L("台湾国语")), ("en-US", "English") };
        var localeBox = new ComboBox { Width = 160, ItemsSource = locales.Select(l => l.Item2).ToList(), SelectedIndex = Math.Max(0, Array.FindIndex(locales, l => l.Item1 == config.Str("voiceLocale"))) };
        localeBox.SelectionChanged += (_, _) => { if (localeBox.SelectedIndex >= 0) Set("voiceLocale", locales[localeBox.SelectedIndex].Item1); };
        form.Children.Add(Form.Section(L("从手机或本机发送消息"), [
            Form.Toggle(L("发送后直接提交给 Claude"), config.Truthy("submitOnSend"), on => Set("submitOnSend", on)),
            Form.Row(L("「按住说话」识别语言"), localeBox),
        ]));
        // VS Code 在虚拟屏幕中运行（同 Mac 版 VirtualScreenSection、侧栏底栏的显示器按钮）
        VirtualScreenState.Shared.Apply(status.Obj("virtualScreen"));
        if (VirtualScreenState.Shared.Supported) form.Children.Add(VirtualScreenSection());
        form.Children.Add(Form.Section(L("Agent 集成"), [
            // 三项技能（同 Mac 版）：由各台电脑上的 watcher 装给 Claude Code、Codex、OpenCode、DeepSeek Harness 等，关掉就删掉
            Form.Toggle(L("安装截图技能"), config["installAgentSkill"] is null || config.Truthy("installAgentSkill"), on => Set("installAgentSkill", on)),
            Form.Toggle(L("安装网页测试技能"), config["installTestSkill"] is null || config.Truthy("installTestSkill"), on => Set("installTestSkill", on)),
            Form.Toggle(L("安装待办与关键信息技能"), config["installTodoSkill"] is null || config.Truthy("installTodoSkill"), on => Set("installTodoSkill", on)),
            Form.Toggle(L("安装任务阶段技能"), config["installStageSkill"] is null || config.Truthy("installStageSkill"), on => Set("installStageSkill", on)),
            Form.Toggle(L("安装后台送达插件（Claude Code）"), config["installBridgeMod"] is null || config.Truthy("installBridgeMod"), async on =>
            {
                // 关掉前先讲清后果（12-11 用户关了它，提问卡片出不来、手机上没法选）
                var toggle = MacSwitch.Firing;
                if (!on && !await Dialogs.Confirm(BridgeOffWarning, L("仍要关闭"), destructive: true, title: L("关闭后台送达插件？")))
                {
                    if (toggle != null) toggle.IsOn = true;
                    return;
                }
                Set("installBridgeMod", on);
            }),
            config["installBridgeMod"] is null || config.Truthy("installBridgeMod")
                ? null
                : Form.Block(Ui.Text("⚠ " + BridgeOffWarning, 11.5, color: "Orange", lines: 0).Wrap()),
            Form.Toggle(L("安装额度记录插件（Claude Code）"), config["installUsageMod"] is null || config.Truthy("installUsageMod"), on => Set("installUsageMod", on)),
            Form.Row(L("其他编程 agent"), Form.Button(L("在「插件」中管理"), () => Select("plugins"))),
        ], L("技能会装给这台电脑和远端电脑上的各个编程 agent（Claude Code、Codex、OpenCode、DeepSeek Harness 等）。截图技能使 agent 回复时尽量附带相关截图；网页测试技能使 agent 完成网页功能后在浏览器中实际操作一遍，并发来带截图的测试报告；待办与关键信息技能使 agent 把需要以后处理的事加入待办，并把账号、密码等关键信息单独发来，方便收藏；任务阶段技能使 agent 按任务的实际做法规划步骤，并在进入每一步时主动报告，会话列表据此显示「2/4 开发中」；Claude Code 进入下一步却没有报告时，Kiteline 会提醒它补报（未安装时按 agent 的操作自动识别）。后台送达插件让手机发来的消息和确认直接交给 Claude Code 会话，不切换窗口（未安装时切到 VS Code 或终端送达）；额度记录插件在每次回复后记下 Claude Code 的 5 小时和每周额度（未安装时看不到）。各 agent 的接入、开关和兼容情况在「插件」页查看和管理。")));
        // 节省 token（同 Mac 版）：图片先缩小再给 Agent 看、上下文到多大自动整理；由各台电脑上的 watcher 装上 / 写进 Claude Code 的设置
        var compactChoices = new[] { (0, L("按 Claude Code 默认")), (200000, L("到 20 万 token 时")), (300000, L("到 30 万 token 时")), (400000, L("到 40 万 token 时")) };
        var compactBox = new ComboBox { Width = 200, ItemsSource = compactChoices.Select(c => c.Item2).ToList(),
                                        SelectedIndex = Math.Max(0, Array.FindIndex(compactChoices, c => c.Item1 == (config.Int("compactWindow") ?? 0))) };
        compactBox.SelectionChanged += (_, _) => { if (compactBox.SelectedIndex >= 0) Set("compactWindow", compactChoices[compactBox.SelectedIndex].Item1); };
        // 开关下面的说明：图片缩小省了多少、哪几台电脑没有能缩图的工具（主机汇总各台 watcher 的）
        var savers = status.Obj("savers");
        var leanNotes = new List<string>();
        if ((savers?.Int("images") ?? 0) > 0) leanNotes.Add(L("已缩小 %lld 张图片，少占上下文约 %@ token", savers!.Int("images") ?? 0, Format.Tokens(savers.Int("saved") ?? 0)));
        var leanUnable = savers?.Arr("unable").Items().Select(n => n.ToString()).Where(n => n.Length > 0).ToList() ?? [];
        if (config.Truthy("shrinkAgentImages") && leanUnable.Count > 0) leanNotes.Add(L("%@ 上没有可用的缩图工具，图片不会缩小", string.Join("、", leanUnable)));
        form.Children.Add(Form.Section(L("节省 token"), [
            Form.Toggle(L("图片先缩小再给 Agent 看"), config.Truthy("shrinkAgentImages"), on => Set("shrinkAgentImages", on), leanNotes.Count > 0 ? string.Join("\n", leanNotes) : null),
            Form.Row(L("上下文自动整理"), compactBox),
        ], L("图片按像素计算 token，进入上下文后每次请求都会重新读取。打开后，Agent 读取的大图会先缩小到长边 1280 像素，需要看清细节时再读一次即可得到原图；在新开的会话中生效。上下文越大，每次请求重新读取的内容越多；选择大小后，上下文达到该大小时自动整理一次，较早的对话细节会被概括。两项均在本机完成，不联网，目前只对 Claude Code 生效。")));
        // Agent 浏览器（同 Mac 版）：开在哪、最多几个、空闲多久关闭
        var places = new[] { ("client", L("这台电脑")), ("server", L("Agent 所在的电脑")) };
        var placeBox = new ComboBox { Width = 180, ItemsSource = places.Select(p => p.Item2).ToList(), SelectedIndex = config.Str("browserOn") == "server" ? 1 : 0 };
        placeBox.SelectionChanged += (_, _) => { if (placeBox.SelectedIndex >= 0) Set("browserOn", places[placeBox.SelectedIndex].Item1); };
        var counts = new[] { 1, 2, 3, 4, 5, 6, 8, 10, 12, 16 };
        var countBox = new ComboBox { Width = 120, ItemsSource = counts.Select(n => string.Format(L("{0} 个"), n)).ToList(),
                                      SelectedIndex = Math.Max(0, Array.IndexOf(counts, config.Int("browserMax") ?? 4)) };
        countBox.SelectionChanged += (_, _) => { if (countBox.SelectedIndex >= 0) Set("browserMax", counts[countBox.SelectedIndex]); };
        var idles = new[] { (5, L("5 分钟")), (10, L("10 分钟")), (30, L("30 分钟")), (60, L("1 小时")) };
        var idleBox = new ComboBox { Width = 120, ItemsSource = idles.Select(i => i.Item2).ToList(),
                                     SelectedIndex = Math.Max(0, Array.FindIndex(idles, i => i.Item1 == (config.Int("browserIdle") ?? 10))) };
        idleBox.SelectionChanged += (_, _) => { if (idleBox.SelectedIndex >= 0) Set("browserIdle", idles[idleBox.SelectedIndex].Item1); };
        form.Children.Add(Form.Section(L("Agent 浏览器"), [
            Form.Row(L("浏览器运行在"), placeBox),
            Form.Row(L("最多同时打开"), countBox),
            Form.Row(L("空闲多久后关闭"), idleBox),
            Form.Toggle(L("录下浏览器操作，可以回放"), config["browserRecord"] is null || config.Truthy("browserRecord"), on => Set("browserRecord", on)),
        ], L("Agent 操作网页时使用 Kiteline 提供的浏览器，会话中会显示实时画面，可以放大查看，也可以接管操作。选择「这台电脑」时，远端服务器上的会话也使用这台电脑上的浏览器，网页的登录状态保存在这台电脑上，服务器上不运行浏览器；选择「Agent 所在的电脑」时，浏览器运行在会话所在的电脑上。浏览器在 Agent 首次使用时打开，空闲到设定时间后自动关闭，同时打开的数量还会根据可用内存自动减少。录下的操作可以倍速回放、跳过等待，只保存画面有变化的部分，保留 3 天。")));
        // 模拟器（同 Mac 版）：最多同时开几台（自动 = 按内存的建议值，主机算好给 deviceSuggest）、多久没用就关闭
        var deviceCounts = new[] { 0, 1, 2, 3, 4, 6, 8 };
        var deviceBox = new ComboBox { Width = 220, ItemsSource = deviceCounts.Select(n => n == 0
                                           ? L("自动（这台电脑建议 %lld 台）", status.Int("deviceSuggest") ?? 2) : L("%lld 台", n)).ToList(),
                                       SelectedIndex = Math.Max(0, Array.IndexOf(deviceCounts, config.Int("deviceMax") ?? 0)) };
        deviceBox.SelectionChanged += (_, _) => { if (deviceBox.SelectedIndex >= 0) Set("deviceMax", deviceCounts[deviceBox.SelectedIndex]); };
        var deviceIdles = new[] { (10, L("10 分钟")), (30, L("30 分钟")), (60, L("1 小时")) };
        var deviceIdleBox = new ComboBox { Width = 120, ItemsSource = deviceIdles.Select(i => i.Item2).ToList(),
                                           SelectedIndex = Math.Max(0, Array.FindIndex(deviceIdles, i => i.Item1 == (config.Int("deviceIdle") ?? 30))) };
        deviceIdleBox.SelectionChanged += (_, _) => { if (deviceIdleBox.SelectedIndex >= 0) Set("deviceIdle", deviceIdles[deviceIdleBox.SelectedIndex].Item1); };
        form.Children.Add(Form.Section(L("模拟器"), [
            Form.Row(L("最多同时开启"), deviceBox),
            Form.Row(L("多久没用就关闭"), deviceIdleBox),
        ], L("Agent 需要 iOS 模拟器或安卓模拟器时向 Kiteline 申请，会话中会显示模拟器的实时画面。模拟器占用内存较多（iOS 约 1.5 GB，安卓约 3 GB）：达到上限或可用内存不足时，后来的申请排队等候，前面的用完后依次轮到；每开一台前都会检查当时的可用内存，确保开启后仍有余量。会话结束、或持续设定时间没有使用的模拟器会自动关闭。「自动」按每台电脑的内存给出建议数量，远端电脑按它自己的内存计算。只会关闭 Kiteline 或 Agent 开启的模拟器，你自己打开的不受影响。")));
        // 12-05 反馈：使用 Git 控制版本，默认开、可关（同 Mac 设置 → 版本控制）
        form.Children.Add(Form.Section(L("版本控制"), [
            Form.Toggle(L("使用 Git 控制版本"), config["gitAuto"] is null || config.Truthy("gitAuto"), on => Set("gitAuto", on)),
        ], L("Agent 在还没有使用 Git 的项目里工作时，自动在项目文件夹里建立本地 Git 仓库（不连接任何远端），并先提交一次当前文件作为初始快照；之后 Agent 改坏了，可以在「改动」「历史」里查看和回滚。没有 .gitignore 的项目会补一份常见的忽略规则（依赖、构建产物等）。主目录、临时目录和文件特别多的文件夹不会自动建立。新建项目时也可以对单个项目关闭。")));
        form.Children.Add(StorageSection(config, Set));
        form.Children.Add(Form.Section(L("启动"), [
            Form.Toggle(OperatingSystem.IsWindows() ? L("开机时自动启动 Kiteline") : L("登录时自动启动 Kiteline"), status.Truthy("autostart"),
                on => Post("/api/desktop/settings", new JsonObject { ["autostart"] = on })),
        ], L("自动启动时只在后台运行（托盘图标），不打开主窗口。")));
        if (config["autoUpdate"] is not null)   // 旧版后台没有这项
            form.Children.Add(Form.Section(L("更新"), [
                Form.Toggle(L("自动更新"), config.Truthy("autoUpdate"), on => Set("autoUpdate", on)),
            ], L("发现新版本后在后台下载并安装，只下载有变化的部分；等电脑无人操作 10 分钟、没有会话在运行或等待确认、手机也没在查看时，自动重启完成更新，不会切到前台。关闭后，发现新版本时会询问是否更新。")));
        form.Children.Add(Form.Section(L("帮助改进 Kiteline"), [
            Form.Toggle(L("发送使用统计"), config.Truthy("usageStats"), on => Set("usageStats", on)),
        ], L("定期发送设备数量与型号、会话的 Agent、模型、token 用量、上下文长度与时长，以及你在 Kiteline 中的名字，用于改进产品。不包含对话、代码、文件和项目路径。")));
        return form;
    });

    /// 存储清理（同 Mac 版 设置 → 存储）：超过 N 天没使用的会话缓存（图片缓存、会话浏览器数据、手机发来的图片、旧报告）自动清，也可以立即清；
    /// 口径是最后一次使用的时间；清掉的都能从 Agent 的会话记录里重新取（会话浏览器的登录状态要重登）
    static Control StorageSection(JsonNode? config, Action<string, JsonNode?> set)
    {
        var days = config.Int("storageDays") ?? 14;
        var host = new StackPanel { Spacing = 0 };
        var rowsHost = new ContentControl { Content = Form.Row(L("正在统计…"), null) };
        var freed = Ui.Text("", 13, color: "Text2");
        string Size(long n) => n < 1000000 ? string.Format("{0:0.#} KB", n / 1000.0) : n < 1000000000 ? string.Format("{0:0.#} MB", n / 1e6) : string.Format("{0:0.##} GB", n / 1e9);   // 1000 进制，同 Mac / iPhone 的 ByteCountFormatter
        async void Refresh()
        {
            try
            {
                var info = await Api.Get("/api/storage?days=" + days);
                var rows = (info?.Arr("categories")?.Items() ?? []).Select(item => (Control?)Form.Value(L(item.Str("name") ?? ""),
                    L("%@，可清 %@", Size((long)(item.Num("bytes") ?? 0)), Size((long)(item.Num("cleanable") ?? 0))))).ToList();
                var stack = new StackPanel();
                foreach (var row in rows) stack.Children.Add(row!);
                rowsHost.Content = stack;
            }
            catch (Exception e) { rowsHost.Content = Form.Row(e.Message, null); }
        }
        var choices = new[] { 7, 14, 30, 60 };
        var box = new ComboBox { Width = 120, ItemsSource = choices.Select(n => string.Format(L("{0} 天"), n)).ToList(),
                                 SelectedIndex = Math.Max(0, Array.IndexOf(choices, days)) };
        box.SelectionChanged += (_, _) => { if (box.SelectedIndex >= 0) { days = choices[box.SelectedIndex]; set("storageDays", days); Refresh(); } };
        var button = Form.Button(L("立即清理"), () =>
        {
            freed.Text = L("清理中…");
            Post("/api/storage/clean", new JsonObject { ["days"] = days }, reply =>
            {
                freed.Text = L("已清理 %@", Size((long)(reply.Num("freed") ?? 0)));
                Refresh();
            });
        });
        Refresh();
        return Form.Section(L("存储"), [
            Form.Toggle(L("自动清理长期没用的缓存"), config["storageAuto"] is null || config.Truthy("storageAuto"), on => set("storageAuto", on)),
            Form.Row(L("超过多久没使用就清"), box),
            rowsHost,
            Form.Row("", Ui.H(8, button, freed)),
        ], L("这些都是从 Agent 的会话记录衍生出来的缓存：手机看过的图片、会话浏览器的用户数据、手机发来的图片、旧的测试报告。按最后一次使用的时间算，超过设定天数没用过的会清掉，需要时会重新从 Agent 的会话记录里获取。清掉会话浏览器的数据后，网页的登录状态需要重新登录。Agent 自己的会话记录、待办、收藏和设置不会被清理。"));
    }

    /// 「VS Code 在虚拟屏幕中运行」：开关 + 开着时虚拟屏幕里有几个窗口；底栏按钮、托盘菜单里开关了也跟着变
    static Control VirtualScreenSection()
    {
        var screen = VirtualScreenState.Shared;
        var host = new ContentControl();
        void Draw() => host.Content = Form.Section("VS Code", [
            Form.Toggle(L("VS Code 在虚拟屏幕中运行"), screen.On, on => { if (on != screen.On) screen.Toggle(on); }),
            screen.On ? Form.Value(L("虚拟屏幕中的窗口"), L("%lld 个", screen.Windows)) : null,
        ], L("将 VS Code 的窗口移到一块看不见的虚拟屏幕上：Kiteline 发送消息、按键时，VS Code 不会出现在你面前，完成后自动回到你原来使用的程序。鼠标不会进入虚拟屏幕。需要查看 VS Code 时，关闭此项或点击「在 VS Code 中打开」即可移回；退出 Kiteline 时窗口自动回到原处。"));
        void Changed(object? _, System.ComponentModel.PropertyChangedEventArgs e) => Dispatcher.UIThread.Post(Draw);
        screen.PropertyChanged += Changed;
        host.DetachedFromVisualTree += (_, _) => screen.PropertyChanged -= Changed;
        Draw();
        return host;
    }

    /// 带时间的开关：开了才出时间框
    static Control TimedToggle(string label, string timeLabel, string value, string fallback, Action<string> changed)
    {
        var holder = new StackPanel();
        var time = new ContentControl();
        void Draw(string v) => time.Content = v.Length == 0 ? null : Ui.Rule("Separator", 0.5).Margin(10, 0, 10, 0) is var rule
            ? new StackPanel { Children = { rule, Form.Row(timeLabel, TimeBox(v, changed)) } } : null;
        holder.Children.Add(Form.Toggle(label, value.Length > 0, on => { var v = on ? fallback : ""; changed(v); Draw(v); }));
        holder.Children.Add(time);
        Draw(value);
        return holder;
    }

    /// 时间框（同 Mac 表单里的时分选择）：小小一格「21:30」，改完回车或点别处生效；写错了恢复原样
    static TextBox TimeBox(string value, Action<string> changed)
    {
        var box = Form.Field(value, "00:00", 72);
        box.TextAlignment = TextAlignment.Center;
        var last = value;
        void Apply()
        {
            var text = (box.Text ?? "").Trim().Replace('：', ':');
            if (!text.Contains(':') && text.Length is 3 or 4) text = text[..^2] + ":" + text[^2..];
            var parts = text.Split(':');
            if (parts.Length == 2 && int.TryParse(parts[0], out var h) && int.TryParse(parts[1], out var m) && h is >= 0 and < 24 && m is >= 0 and < 60)
            {
                var normalized = $"{h:00}:{m:00}";
                box.Text = normalized;
                if (normalized != last) { last = normalized; changed(normalized); }
            }
            else box.Text = last;
        }
        box.LostFocus += (_, _) => Apply();
        box.KeyDown += (_, e) => { if (e.Key == Key.Enter) Apply(); };
        return box;
    }

    // MARK: 我

    Control ProfileSection(JsonNode? profile)
    {
        var defaultName = profile.Str("macName") ?? "";
        var name = Form.Field(profile.Str("myName"), defaultName, 260);
        var faceHost = new ContentControl();
        void DrawFace(JsonNode? p)
        {
            var shownName = (p.Str("myName") ?? "").Trim() is { Length: > 0 } n ? n : defaultName;
            var avatar = p.Obj("me").Str("avatar") ?? "";
            var face = new Border { Width = 52, Height = 52, CornerRadius = new CornerRadius(52 * 0.22), ClipToBounds = true };
            if (avatar.Length > 0)
            {
                var image = new Image { Stretch = Stretch.UniformToFill };
                face.Child = image;
                ImageCache.Load("/api/avatar", new Dictionary<string, string> { ["v"] = avatar }, b => image.Source = b);
            }
            else
            {
                face.Res(Border.BackgroundProperty, "IconTile");
                face.Child = Ui.Text(Format.Initials(shownName), 52 * 0.38, FontWeight.SemiBold, "Accent").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center);
            }
            faceHost.Content = face;
        }
        DrawFace(profile);
        void SaveName() => Post("/api/profile", new JsonObject { ["name"] = name.Text ?? "" }, DrawFace);
        name.LostFocus += (_, _) => SaveName();
        name.KeyDown += (_, e) => { if (e.Key == Key.Enter) SaveName(); };
        var change = Form.Button(L("更换头像…"), () => { });
        change.Click = () =>
        {
            var menu = new ContextMenu
            {
                ItemsSource = new Control[]
                {
                    Ui.Item(L("选择图片…"), async () =>
                    {
                        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions { Title = L("选择头像"), FileTypeFilter = [FilePickerFileTypes.ImageAll] });
                        if (files.FirstOrDefault()?.TryGetLocalPath() is string path)
                            Post("/api/profile", new JsonObject { ["image"] = Convert.ToBase64String(File.ReadAllBytes(path)) }, DrawFace);
                    }),
                    Ui.Item(L("使用名字首字"), () => Post("/api/profile", new JsonObject { ["avatar"] = "text" }, DrawFace)),
                },
            };
            menu.Open(change);
        };
        var block = Ui.H(14, faceHost, Ui.VFill(8, Ui.H(8, Ui.Text(L("名字"), 13), new Spacer(), name), Ui.H(0, new Spacer(), change)).Grow());
        return Form.Section(L("我"), [Form.Block(block)], L("对话中你一侧显示的头像和名字，手机与电脑共用。名字留空时使用电脑的用户名。"));
    }

    // MARK: 外观（只改这个客户端）

    /// 「跟随系统 / 浅色 / 深色」这类三段：英文「Follow System」放不进 260
    static double SegmentWidth => Lang.IsEnglish ? 330 : 260;

    Control LookSection(JsonNode? status)
    {
        var appearance = new LookSegmented([("system", L("跟随系统")), ("light", L("浅色")), ("dark", L("深色"))], Prefs.String("appearance") ?? "system", Appearance.Set) { Width = SegmentWidth };
        var language = new LookSegmented([("system", L("跟随系统")), ("zh", L("简体中文")), ("en", "English")], status.Str("uiLanguage") ?? "system",
            v => Post("/api/desktop/settings", new JsonObject { ["uiLanguage"] = v }, _ => Lang.Use(v))) { Width = SegmentWidth };
        var themes = new WrapPanel();
        void DrawThemes()
        {
            themes.Children.Clear();
            foreach (var theme in LookTheme.All.Append(Look.Theme.Id == "custom" ? Look.Theme : LookTheme.Custom(Prefs.String("lookCustom") is string hex && uint.TryParse(hex.TrimStart('#'), NumberStyles.HexNumber, null, out var c) ? c : 0xD97757)))
            {
                var on = theme.Id == Look.Theme.Id;
                var dark = ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark;
                var swatch = new Panel { Width = 28, Height = 28 };
                if (theme.Id == "custom")
                    swatch.Children.Add(new Avalonia.Controls.Shapes.Ellipse { Width = 28, Height = 28, Fill = new ConicGradientBrush
                    {
                        GradientStops = { new GradientStop(Colors.Red, 0), new GradientStop(Colors.Orange, 0.17), new GradientStop(Colors.Yellow, 0.33), new GradientStop(Colors.Green, 0.5),
                                          new GradientStop(Colors.Cyan, 0.67), new GradientStop(Colors.Blue, 0.83), new GradientStop(Colors.Red, 1) },
                    } });
                else swatch.Children.Add(new Avalonia.Controls.Shapes.Ellipse { Width = 28, Height = 28, Fill = Palette.Brush(dark ? theme.AccentDark : theme.Accent) });
                swatch.Children.Add(new Avalonia.Controls.Shapes.Ellipse { Width = 17, Height = 17, Fill = Palette.Brush(dark ? theme.BubbleDark : theme.Bubble),
                    HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
                if (on) swatch.Children.Add(Ui.Sym("checkmark", 9, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center));
                var ring = new Border { Width = 34, Height = 34, CornerRadius = new CornerRadius(17), BorderThickness = new Thickness(on ? 2 : 0), Child = swatch.HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center) };
                if (on) ring.BorderBrush = Palette.Brush(dark ? theme.AccentDark : theme.Accent);
                var cell = Ui.Stack(Orientation.Vertical, 6, Align.Center, [ring, Ui.Text(L(theme.Name), 12, on ? FontWeight.SemiBold : FontWeight.Normal, on ? "Text" : "Text2")]);
                var picked = theme;
                themes.Children.Add(new Tap(cell.Pad(4, 4), () => { Look.SetTheme(picked); DrawThemes(); }, 8) { Width = 82 }.Keys("Transparent", "Fill05"));
            }
        }
        DrawThemes();
        var custom = new TextBox { Width = 110, Watermark = "#D97757", Text = Prefs.String("lookCustom") ?? "", FontSize = Look.Pt(13) };
        custom.Classes.Add("search");
        void ApplyCustom()
        {
            var text = (custom.Text ?? "").Trim().TrimStart('#');
            if (text.Length == 6 && uint.TryParse(text, NumberStyles.HexNumber, null, out var hex)) { Look.SetTheme(LookTheme.Custom(hex)); DrawThemes(); }
        }
        custom.LostFocus += (_, _) => ApplyCustom();
        custom.KeyDown += (_, e) => { if (e.Key == Key.Enter) ApplyCustom(); };

        var fonts = new StackPanel();
        void DrawFonts()
        {
            fonts.Children.Clear();
            foreach (var group in LookFont.All.Select(f => f.Group).Distinct())
            {
                fonts.Children.Add(Ui.Text(L(group), 11.5, color: "Text2").Margin(0, 8, 0, 4));
                var list = new StackPanel();
                var options = LookFont.All.Where(f => f.Group == group).ToList();
                for (var i = 0; i < options.Count; i++)
                {
                    var option = options[i];
                    var family = new FontFamily(string.Join(", ", option.Families.Append("sans-serif")));
                    var on = option.Id == Look.Font.Id;
                    var row = Ui.H(10, new TextBlock { Text = L(option.Name), FontFamily = family, FontSize = Look.Pt(14) },
                        new TextBlock { Text = L("Aa 你好"), FontFamily = family, FontSize = Look.Pt(14) },
                        Ui.Text(option.Available ? L(option.Note) : L("这台电脑上没有安装"), 11.5, color: "Text2").Trim().Shrink(), new Spacer(),
                        on ? Ui.Sym("checkmark", 13, "Accent") : null);
                    var tap = new Tap(row.Pad(10, 8), () => { if (option.Available) { Look.SetFont(option); DrawFonts(); } }, 0).Keys("Transparent", "Fill05");
                    tap.Opacity = option.Available ? 1 : 0.5;
                    list.Children.Add(tap);
                    if (i < options.Count - 1) list.Children.Add(Ui.Rule("Separator", 0.5).Margin(10, 0, 0, 0));
                }
                fonts.Children.Add(new Border { CornerRadius = new CornerRadius(8), Child = list, ClipToBounds = true }.Res(Border.BackgroundProperty, "Fill03"));
            }
        }
        DrawFonts();
        var size = new Slider { Minimum = 0, Maximum = LookSize.All.Length - 1, TickFrequency = 1, IsSnapToTickEnabled = true, Width = 220,
            Value = Array.FindIndex(LookSize.All, s => s.Id == Look.Size.Id) };
        var sizeName = Ui.Text(L(Look.Size.Name), 13, color: "Text2").Width(40);
        // 滑块用主题色（同 Mac 的 tint），不用系统强调色
        foreach (var key in new[] { "SliderTrackValueFill", "SliderTrackValueFillPointerOver", "SliderTrackValueFillPressed", "SliderThumbBackground", "SliderThumbBackgroundPointerOver", "SliderThumbBackgroundPressed" })
            size.Resources[key] = Palette.Get("Accent");
        size.PropertyChanged += (_, e) =>
        {
            if (e.Property != Avalonia.Controls.Primitives.RangeBase.ValueProperty) return;
            var picked = LookSize.All[(int)Math.Round(size.Value)];
            if (picked.Id == Look.Size.Id) return;
            Look.SetSize(picked);
            sizeName.Text = L(picked.Name);
        };
        return Form.Section(L("外观"), [
            Form.Row(L("外观"), appearance),
            Form.Row(L("语言"), language),
            Form.Block(Ui.VFill(10, Ui.Text(L("主题色"), 13), themes)),
            Form.Row(L("自定义颜色"), custom),
            Form.Block(Ui.VFill(4, Ui.Text(L("字体"), 13), fonts)),
            Form.Row(L("字号"), Ui.H(10, Ui.Text("A", 11), size, new TextBlock { Text = "A", FontSize = 17 }, sizeName)),
        ], L("主题色用于强调色、主按钮以及你发送的消息气泡。代码始终使用等宽字体。此处设置仅作用于这台电脑上的 Kiteline：iPhone 请在 iPhone 的设置中修改，Apple Watch 请在「Apple Watch」页修改。"));
    }

    // MARK: Bark、花费

    static Control BarkSection(JsonNode? bark)
    {
        var url = Form.Field(bark.Str("url"), L("https://api.day.app/你的密钥"), 300);
        var modes = new[] { ("attention", L("仅推送需要确认的消息（及花费提醒）")), ("all", L("全部提醒")), ("off", L("暂停")) };
        var mode = new ComboBox { Width = 260, ItemsSource = modes.Select(m => m.Item2).ToList(), SelectedIndex = Math.Max(0, Array.FindIndex(modes, m => m.Item1 == bark.Str("mode"))) };
        var key = new TextBox { Width = 240, PasswordChar = '•', Watermark = L("16 / 24 / 32 个字符"), FontSize = Look.Pt(13) };
        key.Classes.Add("search");
        void Save() => Post("/api/bark", new JsonObject { ["url"] = (url.Text ?? "").Trim(), ["mode"] = modes[Math.Max(0, mode.SelectedIndex)].Item1, ["key"] = key.Text ?? "" });
        url.LostFocus += (_, _) => Save();
        key.LostFocus += (_, _) => { if ((key.Text ?? "").Length > 0) Save(); };
        mode.SelectionChanged += (_, _) => Save();
        var test = Form.Button(L("发送测试"), () => Post("/api/bark/test", new JsonObject(), r => AppModel.Shared.Flash(r.Truthy("ok") ? L("已发送，请在手机上的 Bark 中确认是否收到。") : r.Str("error") ?? L("发送失败"))));
        // 填了地址才出推送范围、加密、测试（同 Mac）
        var more = new StackPanel { IsVisible = (bark.Str("url") ?? "").Length > 0 };
        foreach (var row in new[] { Form.Row(L("推送范围"), mode), Form.Row(L("加密密钥（可选）"), key), Form.Row("", test) })
        {
            more.Children.Add(Ui.Rule("Separator", 0.5).Margin(10, 0, 10, 0));
            more.Children.Add(row);
        }
        url.TextChanged += (_, _) => more.IsVisible = (url.Text ?? "").Trim().StartsWith("https://", StringComparison.OrdinalIgnoreCase);
        return Form.Section(L("Bark 备用推送"), [
            new StackPanel { Children = { Form.Row(L("Bark 地址"), url), more } },
        ], L("当网页推送被专注模式屏蔽，或因未安装证书而无法接收时，可作为备用通道：安装免费的 Bark App，并将其提供的地址填入此处。需要确认的消息以「时效性」级别推送，专注模式下同样会提醒。推送内容会经过 Bark 服务器；如需保护隐私，请在 Bark App 中开启加密，并在此填入相同的密钥。"));
    }

    static Control BudgetSection(JsonNode? budget)
    {
        var daily = budget.Num("daily") ?? 0;
        var cap = budget.Num("cap") ?? 0;
        void Save() => Post("/api/budget", new JsonObject { ["daily"] = daily, ["cap"] = cap });
        Control Amount(string label, Func<double> get, Action<double> set)
        {
            var box = Form.Field(get().ToString("0", CultureInfo.InvariantCulture), null, 90);
            box.TextAlignment = TextAlignment.Right;
            void Apply() { if (double.TryParse(box.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out var v) && v >= 1) { set(v); Save(); } }
            box.LostFocus += (_, _) => Apply();
            box.KeyDown += (_, e) => { if (e.Key == Key.Enter) Apply(); };
            return Form.Row(label, box);
        }
        var budgetRow = new ContentControl();
        var capRow = new ContentControl();
        void Draw()
        {
            budgetRow.Content = daily > 0 ? Amount(L("每日预算（美元）"), () => daily, v => daily = v) : null;
            capRow.Content = cap > 0 ? Amount(L("每日上限（美元）"), () => cap, v => cap = v) : null;
        }
        Draw();
        return Form.Section(L("花费提醒与上限"), [
            Form.Toggle(L("每日花费超出预算时提醒"), daily > 0, on => { daily = on ? 100 : 0; Save(); Draw(); }),
            budgetRow,
            Form.Toggle(L("每日花费达到上限后拦截"), cap > 0, on => { cap = on ? 300 : 0; Save(); Draw(); }),
            capRow,
        ], L("提醒：当日所有机器的总花费达到预算的 80% 和 100% 时各推送一次。上限：达到上限后跳过定时任务，新建任务、恢复会话和手机发送消息需先确认（允许操作与回答提问不受影响）。花费数据取自 Claude Code 的记录。"));
    }

    // MARK: 快捷短语

    Control Phrases()
    {
        var items = AppModel.Shared.QuickReplies.ToList();
        var list = new StackPanel();
        var page = Form.Page();
        page.Children.Add(Ui.Text(L("显示在对话页输入框上方：点击直接发送给 Claude，右键则填入输入框以便编辑。手机与电脑共用此列表。"), 12, color: "Text2", lines: 0).Wrap().Margin(0, 12, 0, 10));
        void Save()
        {
            var cleaned = items.Select(t => t.Trim()).Where(t => t.Length > 0).Distinct().Take(24).ToList();
            Post("/api/quick-replies", new JsonObject { ["replies"] = new JsonArray(cleaned.Select(t => (JsonNode)t).ToArray()) });
        }
        void Draw()
        {
            list.Children.Clear();
            for (var i = 0; i < items.Count; i++)
            {
                var index = i;
                var box = new TextBox { Text = items[i], Watermark = L("短语"), Background = Brushes.Transparent, BorderThickness = new Thickness(0), FontSize = Look.Pt(13) };
                box.Classes.Add("plain");
                box.TextChanged += (_, _) => items[index] = box.Text ?? "";
                box.LostFocus += (_, _) => Save();
                Control Arrow(string symbol, int delta) => new Tap(Ui.Sym(symbol, 10, "Text3").Pad(4, 2), () =>
                {
                    var j = index + delta;
                    if (j < 0 || j >= items.Count) return;
                    (items[index], items[j]) = (items[j], items[index]);
                    Save();
                    Draw();
                }, 4).Keys("Transparent", "Fill08");
                var remove = new Tap(Ui.Sym("minus.circle", 13, "Text3").Pad(4, 2), () => { items.RemoveAt(index); Save(); Draw(); }, 4).Keys("Transparent", "Fill08").Tip(L("删除"));
                var row = Ui.H(6, Ui.Sym("line.3.horizontal", 11, "Text3"), box.Grow(), Arrow("chevron.up", -1), Arrow("chevron.down", 1), remove).Pad(10, 2);
                row.Background = i % 2 == 1 ? Palette.Get("Fill03") : Brushes.Transparent;
                list.Children.Add(row);
            }
            if (items.Count == 0) list.Children.Add(Ui.Text(L("暂无短语"), 13, color: "Text2").Margin(10, 10, 0, 10));
        }
        Draw();
        page.Children.Add(new Border { CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(0.5), Child = list, MinHeight = 300, ClipToBounds = true }
            .Res(Border.BackgroundProperty, "Surface").Res(Border.BorderBrushProperty, "Separator"));
        var add = Form.Button("+", () => { if (items.Count < 24) { items.Add(""); Draw(); } });
        add.Tip(L("添加"));
        page.Children.Add(Ui.H(8, add, new Spacer(),
            Form.Button(L("恢复默认"), () => { items = ["继续", "按此方案执行", "截图查看效果", "运行测试并发送结果", "总结本次改动", "暂停，等我回来再继续"]; Save(); Draw(); }),
            Form.Button(L("保存"), Save, prominent: true)).Margin(0, 10, 0, 0));
        return page;
    }

    // MARK: 定时任务

    Control Schedules() => Loading(async () =>
    {
        var reply = await Api.Get("/api/schedules");
        var page = Form.Page();
        var refresh = PageBar.Button("arrow.clockwise", L("刷新"), () => Select("schedules"));
        page.Children.Add(Ui.HTop(10, Ui.Text(L("到达设定时间后，在项目的 VS Code 窗口中新建会话并将任务发送给 Claude。新建方式：在主窗口「新任务」或手机端新任务中选择「定时」。"), 12, color: "Text2", lines: 0).Wrap().Shrink(), new Spacer(), refresh).Margin(0, 12, 0, 10));
        var list = new StackPanel();
        var tasks = reply.Arr("schedules").Items().ToList();
        if (tasks.Count == 0) list.Children.Add(Ui.Text(L("暂无定时任务"), 13, color: "Text2").Margin(10, 10, 0, 10));
        foreach (var task in tasks)
        {
            var id = task.Str("id") ?? "";
            var toggle = new MacSwitch(task.Truthy("enabled"), on => Post("/api/schedules/update", new JsonObject { ["id"] = id, ["enabled"] = on }));
            var meta = Ui.H(10);
            if (task.Num("nextRun") is double next) meta.Children.Add(Ui.Text(L("下次 %@", Format.Short(next)), 11, color: "Accent"));
            if (task.Num("lastRun") is double last)
                meta.Children.Add(Ui.Text(L("上次 %@：%@", Format.Short(last), task.Str("lastResult") ?? ""), 11, color: task.Bool("lastOk") == false ? "Red" : "Text2").Trim().Shrink());
            var body = Ui.VFill(3, Ui.H(6, Ui.Text(task.Str("label") ?? "", 13, FontWeight.Bold), Ui.Text(System.IO.Path.GetFileName((task.Str("cwd") ?? "").TrimEnd('/', '\\')), 12, FontWeight.SemiBold, "Text2")),
                Ui.Text(task.Str("prompt") ?? "", 12, lines: 2).Wrap(), meta);
            var run = Form.Button(L("运行"), () => Post("/api/schedules/run", new JsonObject { ["id"] = id }, _ => Select("schedules")));
            run.Tip(L("立即运行一次"));
            var delete = new Tap(Ui.Sym("trash", 13, "Text2").Pad(6, 4), () => Post("/api/schedules/delete", new JsonObject { ["id"] = id }, _ => Select("schedules")), 6).Keys("Transparent", "Fill08").Tip(L("删除"));
            list.Children.Add(Ui.HTop(10, toggle.Margin(0, 2, 0, 0), body.Grow(), run, delete).Pad(10, 8));
            list.Children.Add(Ui.Rule("Separator", 0.5));
        }
        page.Children.Add(new Border { CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(0.5), Child = list, MinHeight = 340, ClipToBounds = true }
            .Res(Border.BackgroundProperty, "Surface").Res(Border.BorderBrushProperty, "Separator"));
        return page;
    });

    // MARK: 手机访问

    /// 重置配对令牌（同 Mac 版）：手机丢失、链接泄露时用，所有已配对的手机失效、要重新扫码
    Control ResetTokenButton()
    {
        var button = Form.Button(L("重置令牌…"), async () =>
        {
            if (!await Dialogs.Confirm(L("所有已配对的手机都将失效，需重新扫码。适用于手机丢失或链接泄露的情况。"), L("重置"), destructive: true, title: L("重置配对令牌？"))) return;
            try
            {
                var reply = await Api.Post("/api/desktop/reset-token");
                if (reply.Str("token") is not { Length: > 0 } token) return;
                // 后台把所有连接（包括这个客户端的）都断开了：换上新令牌重连，再刷新二维码
                AppModel.Shared.Api.UseToken(token);
                AppModel.Shared.Stop();
                AppModel.Shared.Start();
                Select("phone");
            }
            catch (Exception e) { AppModel.Shared.Flash(e.Message); }
        });
        // 危险操作，字用红色（同 Mac 的 role: .destructive）
        foreach (var label in Avalonia.LogicalTree.LogicalExtensions.GetLogicalDescendants(button).OfType<TextBlock>()) label.Res(TextBlock.ForegroundProperty, "Removed");
        return button;
    }

    // 配对前手机还连不上，放行入口必须在电脑的二维码旁也能找到。
    internal sealed class PhoneFirewall : ContentControl
    {
        string? lastDetail;
        public bool NeedsRefresh { get; private set; }

        public PhoneFirewall() => IsVisible = false;

        public void UpdateFrom(JsonNode? status)
        {
            if (!OperatingSystem.IsWindows()) return;
            var wall = status.Arr("readiness").Items().FirstOrDefault(i => i.Str("id") == "firewall");
            NeedsRefresh = wall.Str("level") != "ok";
            var detail = wall.Str("level") is "warn" or "bad" ? wall.Str("detail") : null;
            if (lastDetail == detail) return;
            lastDetail = detail;
            IsVisible = !string.IsNullOrEmpty(detail);
            Content = IsVisible ? Card.Make(Ui.VFill(6,
                Ui.Text(detail ?? "", 12, color: "Orange", lines: 0).Wrap(),
                Form.Button(L("一键放行"), () => SettingsWindow.Post("/api/readiness/fix",
                    new JsonObject { ["action"] = "allow-firewall" },
                    r => AppModel.Shared.Flash(r.Str("message") ?? ""))).HAlign(HorizontalAlignment.Left)), 12) : null;
        }
    }

    Control Phone() => Loading(async () =>
    {
        var pairing = await Api.Post("/api/desktop/pairing", new JsonObject { ["renew"] = false });
        var status = await Api.Get("/api/desktop/status");
        var addresses = pairing.Arr("addresses").Items().Select(a => (Label: L(a.Str("label") ?? ""), Base: a.Str("base") ?? "")).Where(a => a.Base.Length > 0).ToList();
        var query = pairing.Str("query") ?? "";
        var selected = Math.Max(0, addresses.FindIndex(a => a.Label == L("局域网")));
        string Link() => addresses.Count > 0 ? $"{addresses[selected].Base}/?{query}" : pairing.Str("link") ?? "";

        var qr = new QrView(Link());
        var qrCard = new Border { Width = 246, Height = 246, CornerRadius = new CornerRadius(22), Background = Brushes.White, Padding = new Thickness(14), Child = qr };
        var shadow = new Border { Width = 246, Height = 246, CornerRadius = new CornerRadius(22), Background = Brushes.White, BoxShadow = BoxShadows.Parse("0 6 14 0 #2E000000") };
        var address = new ComboBox { Width = 246, FontSize = Look.Pt(12), ItemsSource = addresses.Select(a => $"{a.Label}  {a.Base}").ToList(), SelectedIndex = selected };
        address.SelectionChanged += (_, _) => { if (address.SelectedIndex >= 0) { selected = address.SelectedIndex; qr.Text = Link(); } };
        var copy = Form.Button(L("复制链接"), () => { _ = Clipboard?.SetTextAsync(Link()); AppModel.Shared.Flash(L("已复制配对链接")); });
        var left = Ui.Stack(Orientation.Vertical, 12, Align.Center, [new Panel { Children = { shadow, qrCard } }, address, copy]);

        var code = pairing.Str("code") ?? "";
        var expiry = pairing.Num("expiry") ?? 0;
        var codeText = new TextBlock { Text = Spaced(code), FontFamily = Look.Mono, FontSize = Look.Pt(36), FontWeight = FontWeight.SemiBold, LetterSpacing = 3 };
        codeText.Res(TextBlock.ForegroundProperty, "Text");
        var expiryText = Ui.Text("", 11.5, color: "Text2");
        var firewall = new PhoneFirewall();
        firewall.UpdateFrom(status);
        var checking = false;
        var ticks = 0;
        async void CheckFirewall()
        {
            if (checking || !firewall.NeedsRefresh) return;
            checking = true;
            try { firewall.UpdateFrom(await Api.Get("/api/desktop/status")); }
            catch { } // 暂时失联保留上次提示
            finally { checking = false; }
        }
        async void Renew()
        {
            var fresh = await Api.Post("/api/desktop/pairing", new JsonObject { ["renew"] = true });
            code = fresh.Str("code") ?? "";
            expiry = fresh.Num("expiry") ?? 0;
            query = fresh.Str("query") ?? query;
            codeText.Text = Spaced(code);
            qr.Text = Link();
        }
        void Tick()
        {
            var leftSeconds = Math.Max(0, (int)((expiry - Format.NowMs) / 1000));
            expiryText.Text = leftSeconds > 0 ? L("%@ 后失效 · 仅可使用一次", $"{leftSeconds / 60}:{leftSeconds % 60:00}") : L("正在生成新配对码…");
            if (leftSeconds == 0 && expiry > 0) { expiry = 0; Renew(); }
            if (++ticks % 5 == 0) CheckFirewall();
        }
        Tick();
        ticker = new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Background, (_, _) => Tick());
        ticker.Start();
        var codeCard = Card.Make(Ui.VFill(6, Ui.Text(L("或在手机上输入配对码"), 12, color: "Text2"), codeText,
            Ui.H(10, expiryText, new Spacer(), Form.Button(L("刷新"), Renew))));
        Control Status(string symbol, string title, string value) =>
            Ui.H(8, Ui.Sym(symbol, 12, "Text2").Width(18), Ui.Text(title, 12), new Spacer(), Ui.Text(value, 12, color: "Text2").Trim());
        var devices = status.Arr("devices").Items().Count();
        var statusCard = Card.Make(Ui.VFill(8,
            Status("antenna.radiowaves.left.and.right", L("服务"), status.Str("https") ?? ""),
            Status("iphone", L("在线的手机"), L("%lld 台", status.Int("clients") ?? 0)),
            Status("person.badge.key", L("已配对的设备"), L("%lld 台设备", devices))));
        Control Tip(string number, string text) => Ui.HTop(6,
            new Border { Width = 16, Height = 16, CornerRadius = new CornerRadius(8), Child = Ui.Text(number, 10, FontWeight.Bold).HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center) }.Res(Border.BackgroundProperty, "Fill10"),
            Ui.Text(text, 11.5, color: "Text2", lines: 0).Wrap().Shrink());
        var right = new StackPanel
        {
            Width = 350, Spacing = 16,
            Children =
            {
                Ui.VFill(4, Ui.Text(L("使用手机上的 Kiteline 扫码"), 17, FontWeight.SemiBold), Ui.Text(L("从 App Store 安装 Kiteline，打开后扫描此二维码即可完成配对。"), 12, color: "Text2", lines: 0).Wrap()),
                firewall, codeCard, statusCard,
                Ui.VFill(5, Tip("1", L("局域网：手机与电脑连接同一 Wi-Fi 时，选择「局域网」地址。")), Tip("2", L("外部网络：在设置中开启「远程访问」后，手机可通过 5G 或其他 Wi-Fi 连接（端到端加密）。"))),
                ResetTokenButton().HAlign(HorizontalAlignment.Left),
            },
        };
        return Ui.HTop(22, left, right).HAlign(HorizontalAlignment.Center).Margin(24, 24, 24, 24);
    });

    static string Spaced(string code) => code.Length == 6 ? $"{code[..3]} {code[3..]}" : code.Length == 0 ? "------" : code;

    /// 二维码（QRCoder 算模块，自己画方块：白底黑块，不糊）；新手引导第三步也用
    internal sealed class QrView : Control
    {
        bool[,]? modules;
        string text = "";

        public QrView(string text) { Text = text; }

        public string Text
        {
            get => text;
            set
            {
                text = value;
                try
                {
                    using var generator = new QRCodeGenerator();
                    var data = generator.CreateQrCode(value, QRCodeGenerator.ECCLevel.M);
                    var size = data.ModuleMatrix.Count;
                    modules = new bool[size, size];
                    for (var y = 0; y < size; y++)
                        for (var x = 0; x < size; x++) modules[x, y] = data.ModuleMatrix[y][x];
                }
                catch { modules = null; }
                InvalidateVisual();
            }
        }

        public override void Render(DrawingContext context)
        {
            if (modules is null) return;
            var count = modules.GetLength(0);
            var cell = Math.Floor(Math.Min(Bounds.Width, Bounds.Height) / count * 2) / 2;
            var offset = (Math.Min(Bounds.Width, Bounds.Height) - cell * count) / 2;
            for (var y = 0; y < count; y++)
                for (var x = 0; x < count; x++)
                    if (modules[x, y]) context.FillRectangle(Brushes.Black, new Rect(offset + x * cell, offset + y * cell, cell + 0.3, cell + 0.3));
        }
    }

    // MARK: 远程访问

    Control Remote() => Loading(async () =>
    {
        var status = await Api.Get("/api/desktop/status");
        var config = await Api.Get("/api/desktop/config");
        var state = status.Obj("remote").Str("state") ?? "stopped";
        var (dot, text) = state switch
        {
            "online" => ("Green", L("已连接中继")),
            "connecting" or "starting" => ("Orange", L("连接中…")),
            _ => ("Red", status.Obj("remote").Str("error") is { Length: > 0 } e ? e : L("未运行")),
        };
        var relay = Form.Field(config.Str("relayURL"), L("留空则使用 Kiteline 中继（%@）", (config.Str("builtinRelay") ?? "").Replace("https://", "")), 320);
        var apply = Form.Button(L("应用"), () => Post("/api/desktop/config", new JsonObject { ["relayURL"] = (relay.Text ?? "").Trim() }, _ => AppModel.Shared.Flash(L("已保存"))));
        var page = Form.Page();
        page.Children.Add(Form.Section(null, [
            Form.Toggle(L("开启远程访问"), status.Truthy("remoteEnabled"), on => Post("/api/desktop/settings", new JsonObject { ["remoteEnabled"] = on }, _ => Select("remote"))),
        ], L("手机不在同一 Wi-Fi 时（如办公室、外出、4G/5G 网络）也能连接这台电脑。优先直连，无法直连时经中继转发；全程端到端加密，中继无法查看内容。无需注册账号。")));
        page.Children.Add(Form.Section(L("状态"), [
            Form.Row(L("连接"), Ui.H(6, Ui.Dot(7, dot), Ui.Text(text, 13, color: "Text2"))),
        ]));
        page.Children.Add(Form.Section(L("中继服务器"), [Form.Row(L("中继地址"), relay), Form.Row("", apply)]));
        // 电脑之间经中继要 Kiteline Pro（同 Mac 版 RemotePane.peerRelaySection）；老版本的电脑端没有这个接口，不显示
        JsonNode? pro = null;
        try { pro = await Api.Get("/api/desktop/pro"); } catch (Kiteline.Net.ApiError) { }
        if (pro is not null) page.Children.Add(ProSection(pro));
        return page;
    });

    static readonly HttpClient codeHttp = new() { Timeout = TimeSpan.FromSeconds(15) };

    /// 这台电脑的 Kiteline Pro：电脑端不卖，在 iPhone / iPad / 小程序上订阅过、连一次这台电脑就自动开通；没订阅的扫小程序码订阅
    Control ProSection(JsonNode pro)
    {
        var on = pro.Truthy("pro");
        var until = DateTimeOffset.FromUnixTimeSeconds((long)(pro.Num("until") ?? 0)).LocalDateTime;
        var rows = new List<Control?>
        {
            Form.Row("Kiteline Pro", Ui.H(6, Ui.Dot(7, on ? "Green" : "Text3"),
                Ui.Text(on ? L("已开通，有效期至 %@", L("%@年%@月%@日", until.Year, until.Month, until.Day)) : L("未开通"), 13, color: "Text2"))),
        };
        if (!on)
        {
            var code = new Image { Stretch = Stretch.Uniform };
            var hint = Ui.Text(L("正在加载小程序码…"), 10.5, color: "Text2", lines: 0).Wrap().HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center);
            hint.TextAlignment = TextAlignment.Center;
            var tile = new Border { Width = 112, Height = 112, CornerRadius = new CornerRadius(8), ClipToBounds = true, Padding = new Thickness(6), Child = new Panel { Children = { hint, code } } }
                .Res(Border.BackgroundProperty, "Fill05");
            if (pro.Str("bindcode") is { Length: > 0 } url)
            {
                _ = Task.Run(async () =>
                {
                    try
                    {
                        var bytes = await codeHttp.GetByteArrayAsync(url);
                        Dispatcher.UIThread.Post(() =>
                        {
                            try { code.Source = new Bitmap(new MemoryStream(bytes)); hint.IsVisible = false; }
                            catch (Exception) { hint.Text = L("小程序码加载失败，请点「刷新状态」重试"); }
                        });
                    }
                    catch (Exception) { Dispatcher.UIThread.Post(() => hint.Text = L("小程序码加载失败，请点「刷新状态」重试")); }
                });
            }
            rows.Add(Form.Block(Ui.HTop(14, tile, Ui.VFill(6,
                Ui.Text(L("开通方式"), 12, FontWeight.SemiBold),
                Ui.Text(L("1. 已在 iPhone 或 iPad 上订阅：打开 Kiteline 连接这台电脑一次，即自动开通。"), 12, color: "Text2", lines: 0).Wrap(),
                Ui.Text(L("2. 已在微信小程序中订阅：在小程序中连接这台电脑一次，即自动开通。"), 12, color: "Text2", lines: 0).Wrap(),
                Ui.Text(L("3. 尚未订阅：用微信扫描左侧小程序码，订阅后即为这台电脑开通。"), 12, color: "Text2", lines: 0).Wrap()).Shrink())));
        }
        if (pro.Str("error") is { Length: > 0 } error) rows.Add(Form.Block(Ui.Text(error, 11.5, color: "Orange", lines: 0).Wrap()));
        var refresh = Form.Button(L("刷新状态"), () => { });
        refresh.Click = () =>
        {
            refresh.IsEnabled = false;
            if (refresh.Child is TextBlock t) t.Text = L("正在查询…");
            Post("/api/desktop/pro/refresh", new JsonObject(), _ => Select("remote"));
        };
        rows.Add(Form.Row("", refresh));
        return Form.Section(L("电脑之间经中继"), rows,
            L("互联的电脑在同一网络中，或可通过公网地址、自建组网直接连接时，免费使用。都无法直接连接时，经 Kiteline 中继连接（端到端加密），需要 Kiteline Pro。电脑端不单独购买，在 iPhone、iPad 或微信小程序上订阅即可。"));
    }

    // MARK: 设备

    Control Devices() => Loading(async () =>
    {
        var reply = await Api.Get("/api/devices");
        var page = Form.Page();
        page.Children.Add(Ui.Text(L("每台已配对的手机都有独立的密钥。如手机丢失或不再使用，可在此停用：密钥将失效、连接断开，并停止向其推送。"), 12, color: "Text2", lines: 0).Wrap().Margin(0, 12, 0, 10));
        var list = new StackPanel();
        var devices = reply.Arr("devices").Items().ToList();
        if (devices.Count == 0) list.Children.Add(Ui.Text(L("暂无已配对的设备。请使用「手机访问」中的二维码或配对码进行配对。"), 13, color: "Text2", lines: 0).Wrap().Margin(10, 10, 10, 10));
        for (var i = 0; i < devices.Count; i++)
        {
            var d = devices[i];
            var name = d.Str("name") ?? "";
            var online = d.Truthy("online");
            var symbol = name.Contains("iPad") ? "ipad" : name.Contains("Watch") ? "applewatch" : "iphone";
            var title = Ui.H(6, Ui.Text(name, 13, FontWeight.SemiBold).Trim().Shrink(),
                online ? new Border { Padding = new Thickness(5, 1), CornerRadius = new CornerRadius(8), Child = Ui.Text(L("在线"), 10, FontWeight.Medium, "Green") }.Res(Border.BackgroundProperty, "GreenFill13") : null);
            var detail = Ui.Text(L("最后使用 %@ · %@ · %@配对于 %@", Format.Short(d.Num("lastSeen")), d.Str("lastIP") ?? "", d.Str("via") ?? "", Format.Short(d.Num("createdAt"))), 11, color: "Text2").Trim();
            var id = d.Str("id") ?? "";
            var revoke = Form.Button(L("停用"), async () =>
            {
                if (await Dialogs.Confirm(L("此设备将立即断开，之后需重新扫码或输入配对码才能连接。"), L("停用"), destructive: true, title: L("停用「%@」？", name)))
                    Post("/api/desktop/revoke", new JsonObject { ["id"] = id }, _ => Select("devices"));
            });
            var row = Ui.H(10, Ui.Sym(symbol, 18, online ? "Green" : "Text2").Width(26), Ui.VFill(2, title, detail).Grow(), revoke).Pad(10, 6);
            row.Background = i % 2 == 1 ? Palette.Get("Fill03") : Brushes.Transparent;
            list.Children.Add(row);
        }
        page.Children.Add(new Border { CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(0.5), Child = list, MinHeight = 300, ClipToBounds = true }
            .Res(Border.BackgroundProperty, "Surface").Res(Border.BorderBrushProperty, "Separator"));
        page.Children.Add(Ui.HTop(10, Ui.Text(L("扫码链接本身也是一把密钥（手机首次打开后会换成专属密钥），10 分钟内有效、只能用一次。"), 11, color: "Text3", lines: 0).Wrap().Shrink(), new Spacer(),
            PageBar.Button("arrow.clockwise", L("刷新"), () => Select("devices"))).Margin(0, 10, 0, 0));
        return page;
    });

    // MARK: Apple Watch

    Control Watch() => Loading(async () =>
    {
        var reply = await Api.Get("/api/watch");
        var prefs = reply.Obj("prefs");
        void Set(string key, bool on) => Post("/api/watch", new JsonObject { [key] = on });
        var page = Form.Page();
        page.Children.Add(Form.Section(null, [
            Form.Block(Ui.HTop(12, new DuoIcon("applewatch", 40), Ui.VFill(4, Ui.Text(L("手表经由 iPhone 连接，无需单独配对"), 13, FontWeight.SemiBold),
                Ui.Text(L("iPhone 上的 Kiteline 连接此电脑后，打开手表上的 Kiteline 即可查看会话进度、允许操作、回答提问和语音回复。手表版 Kiteline 随 iPhone App 一同提供：iPhone「Watch」App → 可安装的 App → Kiteline。"), 12, color: "Text2", lines: 0).Wrap()).Shrink())),
        ]));
        var watches = reply.Arr("watches").Items().ToList();
        page.Children.Add(Form.Section(L("已配对手表的 iPhone"), watches.Count == 0
            ? [Form.Block(Ui.Text(L("暂无 iPhone 上报已配对的 Apple Watch。在已配对手表的 iPhone 上打开一次 Kiteline 后将显示在此处。"), 12, color: "Text2", lines: 0).Wrap())]
            : watches.Select(w => Form.Value(w.Str("device") ?? "", w.Str("label") ?? ""))));
        page.Children.Add(Form.Section(L("确认"), [
            Form.Toggle(L("双指互点 = 允许"), prefs.Truthy("doubleTap"), on => Set("doubleTap", on)),
            Form.Toggle(L("危险命令需在手表上二次确认"), prefs.Truthy("guardDanger"), on => Set("guardDanger", on)),
            Form.Toggle(L("确认框中显示「总是允许」"), prefs.Truthy("alwaysAllow"), on => Set("alwaysAllow", on)),
        ]));
        page.Children.Add(Form.Section(L("显示"), [
            Form.Toggle(L("隐藏已静音的会话"), prefs.Truthy("hideMuted"), on => Set("hideMuted", on)),
            Form.Toggle(L("显示花费"), prefs.Truthy("showCost"), on => Set("showCost", on)),
            Form.Toggle(L("触感反馈"), prefs.Truthy("haptics"), on => Set("haptics", on)),
        ]));
        return page;
    });

    // MARK: 来源

    /// 来源（同 Mac 版 SourcesPane）：本机和 Remote-SSH 主机，每个可改名、重新连接、重新部署观察器、停用、移除；
    /// 「添加 Remote-SSH 主机」先用 ssh 免密测一下连接再加。VS Code 里连过、还没加的主机列在下面，一键添加
    Control Sources() => Loading(async () =>
    {
        var reply = await Api.Get("/api/desktop/sources");
        var page = Form.Page();
        page.Children.Add(Ui.Text(L("Kiteline 监听以下机器上的 Claude Code：本机、你在 VS Code 中通过 Remote-SSH 连接的远端主机，以及添加的其他 Kiteline 电脑。首次连接远端时将自动部署观察器。"), 12, color: "Text2", lines: 0).Wrap().Margin(0, 12, 0, 10));
        void Reload() => Select("sources");
        var list = new StackPanel();
        var rows = reply.Arr("sources").Items().ToList();
        // 有能后台运行、还没开的远端设备：问一声要不要开（选了「不再提示」就不问，各行的按钮照旧在；同 Mac 版 SourcesPane）。
        // 只问远端的：本机默认就开着，用户自己关掉的不再问
        var candidates = rows.Where(r => r.Str("kind") == "ssh" && r.Str("hosted") == "off" && r.Truthy("online")).Select(r => Lang.Machine(r.Str("name") ?? "")).ToList();
        if (candidates.Count > 0 && !AppModel.Shared.HostedTipOff)
        {
            var hint = new StackPanel { Spacing = 8 };
            hint.Children.Add(Ui.Text(L("「%@」支持在后台运行 Claude Code：新建任务、恢复会话不再打开 VS Code，可减少 VS Code 的内存占用。是否开启？",
                string.Join("」「", candidates)), 12, lines: 0).Wrap());
            var never = new Tap(Ui.Text(L("不再提示"), 12, color: "Text2").Pad(6, 3), null, 6).Keys("Transparent", "Fill08");
            never.Click = async () => { await AppModel.Shared.SetHosted(tipOff: true); Reload(); };
            hint.Children.Add(Ui.H(12, Form.Button(L("检测出口并开启…"), () => HostedSetup.Open(changed: Reload), prominent: true), never));
            page.Children.Add(Card.Make(Ui.HTop(10, Ui.Sym("moon.stars", 14, "Accent"), hint.Grow()), 12, 12).Margin(0, 0, 0, 12));
        }
        for (var i = 0; i < rows.Count; i++)
        {
            list.Children.Add(SourceRow(rows[i], Reload));
            if (i < rows.Count - 1) list.Children.Add(Ui.Rule("Separator", 0.5).Margin(46, 0, 0, 0));
        }
        page.Children.Add(Card.Make(list, 6, 6));

        // 会话都在后台运行后自动关闭项目的 VS Code 窗口（同 Mac 版 EditorWindowsCard）；老版本的电脑端没有这个接口，不显示
        if (AppModel.Shared.Features.Contains("editorWindows") && await EditorWindowsCard(Reload) is Control windowsCard)
            page.Children.Add(windowsCard.Margin(0, 12, 0, 0));

        // 已添加的 Kiteline 电脑（互联，同 Mac 版 PeerComputersCard）：在线状态、连不上的原因、移除
        var peers = reply.Arr("peers").Items().ToList();
        if (peers.Count > 0)
        {
            var box = new StackPanel();
            for (var i = 0; i < peers.Count; i++)
            {
                var peer = peers[i];
                var peerId = peer.Str("id") ?? "";
                var problem = peer.Str("problem");
                var remove = new Tap(Ui.Text(L("移除"), 11.5, color: "Text2").Pad(6, 3), () => RemovePeer(peerId, peer.Str("name") ?? "", Reload), 6).Keys("Transparent", "Fill08");
                box.Children.Add(Ui.H(10, new Border { Width = 28, Child = Ui.Sym("desktopcomputer", 14, "Text") },
                    new StackPanel { Spacing = 2, Children = {
                        Ui.Text(peer.Str("name") ?? "", 12.5, FontWeight.SemiBold).Trim(),
                        Ui.H(5, Ui.Dot(6, problem is null ? "Green" : "Red"),
                             Ui.Text(problem is not null ? problem : peer.Str("via") == "relay" ? L("已互联 · 经 Kiteline 中继") : L("已互联 · %@", (peer.Str("address") ?? "").Split(':')[0]), 11, color: "Text2").Trim().Shrink()) } }.Grow(),
                    remove).Pad(8, 7));
                if (i < peers.Count - 1) box.Children.Add(Ui.Rule("Separator", 0.5).Margin(46, 0, 0, 0));
            }
            page.Children.Add(Card.Make(box, 6, 6).Margin(0, 12, 0, 0));
        }

        // VS Code 里连过的 Remote-SSH 主机（正开着的在前）：一键添加
        var suggestions = reply.Arr("suggestions").Items().ToList();
        var message = Ui.Text("", 11.5, color: "Text2", lines: 0).Wrap();
        message.IsVisible = false;
        async void Add(string host, string name, Action<bool>? busy = null)
        {
            busy?.Invoke(true);
            message.IsVisible = true;
            message.Text = L("正在通过 ssh 连接 %@…", host);
            try
            {
                await Api.Post("/api/desktop/sources/add", new JsonObject { ["host"] = host, ["name"] = name });
                Reload();
            }
            catch (Exception e) { message.Text = e.Message; busy?.Invoke(false); }
        }
        if (suggestions.Count > 0)
        {
            var box = new StackPanel { Spacing = 6 };
            box.Children.Add(Ui.Text(L("VS Code 中连接过的 Remote-SSH 主机"), 12, FontWeight.Medium, "Text2"));
            foreach (var item in suggestions)
            {
                var host = item.Str("host") ?? "";
                var add = Form.Button(L("添加"), () => { });
                add.Click = () => Add(host, "", on => add.IsEnabled = !on);
                box.Children.Add(Ui.H(10, Ui.Sym("server.rack", 14, "Text2"), Ui.Text(host, 13).Trim().Shrink(),
                    item.Truthy("open") ? new Border { Padding = new Thickness(6, 1), CornerRadius = new CornerRadius(8), Child = Ui.Text(L("已连接"), 10.5, FontWeight.Medium, "Green") }.Res(Border.BackgroundProperty, "GreenFill13") : null,
                    new Spacer(), add));
            }
            page.Children.Add(Card.Make(box, 12, 10).Margin(0, 12, 0, 0));
        }

        // 添加都走引导（12-05，同 Mac 版 AddSourceWizard）：选类型 → 安装 Agent / SSH 服务器（用户名、IP、密码 → 一键免密）/ Kiteline 电脑
        var openGuide = Form.Button(L("添加设备 / Agent"), () => AddSourceGuide.Open("choose", Reload), prominent: true);
        var openAgents = Form.Button(L("一键安装 Agent"), () => AddSourceGuide.Open("agents", Reload))
            .Tip(L("在本机或已添加的设备上安装 Claude Code、Codex 等编程 Agent"));
        var reconnect = Form.Button(L("全部重新连接"), () => Post("/api/desktop/sources/reconnect", new JsonObject(), _ => { AppModel.Shared.Flash(L("正在重新连接")); Reload(); }));
        var bottom = Ui.H(10, openGuide, openAgents, new Spacer(), reconnect);
        page.Children.Add(message.Margin(4, 10, 4, 0));
        page.Children.Add(bottom.Margin(0, 12, 0, 0));
        return page;
    });

    /// 移除 Kiteline 电脑：两台互相看不到对方的会话，经这台登记到对方的手机也失效
    void RemovePeer(string peerId, string name, Action reload)
    {
        _ = Ask();
        async Task Ask()
        {
            if (await Dialogs.Confirm(L("移除后两台电脑互相看不到对方的会话；经这台电脑登记到「%@」上的手机也会失效。之后可以重新添加。", name), L("移除"),
                                      destructive: true, title: L("移除电脑「%@」？", name)))
                Post("/api/desktop/sources/peer/remove", new JsonObject { ["id"] = peerId }, _ => reload());
        }
    }

    /// 开关「会话都在后台运行后，自动关闭项目的 VS Code 窗口」，下面列出没有会话在运行的窗口、一次关掉（电脑端 editor_windows.py）
    static async Task<Control?> EditorWindowsCard(Action reload)
    {
        JsonNode? reply;
        try { reply = await Api.Get("/api/editor/windows"); }
        catch { return null; }
        var idle = reply.Arr("idle").Items().Select(n => n.ToString()).ToList();
        var box = new StackPanel { Spacing = 10 };
        var toggle = new MacSwitch(reply.Bool("auto") ?? true, on => _ = AppModel.Shared.SetHosted(closeEditor: on));
        box.Children.Add(Ui.H(10, new StackPanel { Spacing = 3, Children = {
            Ui.Text(L("会话都在后台运行后，自动关闭项目的 VS Code 窗口"), 12.5).Wrap(),
            Ui.Text(L("窗口中没有其他会话在运行、没有未保存的改动时才会关闭，可减少 VS Code 的内存占用。需要查看代码时，可随时在会话中选择「在 VS Code 中打开」。"), 11, color: "Text2", lines: 0).Wrap() } }.Grow(),
            toggle));
        if (idle.Count > 0)
        {
            box.Children.Add(Ui.Rule("Separator", 0.5));
            var note = Ui.Text(string.Join("、", idle), 11, color: "Text2", lines: 3).Wrap();
            Tap? button = null;
            button = Form.Button(L("关闭这些窗口"), async () =>
            {
                button!.IsEnabled = false;
                note.Text = L("正在关闭…");
                try
                {
                    var done = await Api.Post("/api/editor/windows/close", new JsonObject());
                    var left = done.Arr("left").Items().Count();
                    if (left == 0) { reload(); return; }
                    note.Text = L("%lld 个窗口未能关闭，VS Code 可能正在等待确认，请在 VS Code 中查看", left);
                }
                catch (Exception e) { note.Text = e.Message; }
                button.IsEnabled = true;
            });
            box.Children.Add(Ui.H(10, new StackPanel { Spacing = 3, Children = {
                Ui.Text(L("%lld 个 VS Code 窗口中没有会话在运行", idle.Count), 12.5).Wrap(), note } }.Grow(), button));
        }
        return Card.Make(box, 12, 12);
    }

    /// 一个来源：图标、名字（双击改名）、主机、状态；右边「⋯」菜单
    Control SourceRow(JsonNode source, Action reload)
    {
        var id = source.Str("id") ?? "";
        var ssh = source.Str("kind") == "ssh";
        var peerSource = source.Str("kind") == "kiteline";
        var enabled = source.Truthy("enabled") || source["enabled"] is null;
        var online = source.Truthy("online");
        var name = Lang.Machine(source.Str("name") ?? "");
        var host = source.Str("host");
        var title = Ui.Text(name, 13, FontWeight.SemiBold).Trim();
        var nameHost = new ContentControl { Content = Ui.H(6, title, host is { Length: > 0 } && host != name ? Ui.Text(host, 11, color: "Text3").Trim() : null) };
        void Rename()
        {
            var box = Form.Field(source.Str("name") == host ? "" : name, ssh ? host : L("本机"), 220);
            void Commit(bool save)
            {
                if (save) Post("/api/desktop/sources/update", new JsonObject { ["id"] = id, ["name"] = (box.Text ?? "").Trim() }, _ => reload());
                else reload();
            }
            box.KeyDown += (_, e) => { if (e.Key == Key.Enter) Commit(true); else if (e.Key == Key.Escape) { e.Handled = true; Commit(false); } };
            box.LostFocus += (_, _) => Commit(true);
            nameHost.Content = box;
            box.Focus();
            box.SelectAll();
        }
        title.DoubleTapped += (_, _) => Rename();
        title.Tip(L("双击改名"));
        var status = Ui.H(5, Ui.Dot(6, online ? "Green" : enabled ? "Red" : "Text3"), Ui.Text(enabled ? source.Str("status") ?? "" : L("已停用"), 11, color: "Text2").Trim().Shrink());
        var more = new Tap(Ui.Sym("ellipsis.circle", 15, "Text2").Pad(4), null, 6).Keys("Transparent", "Fill08");
        more.Click = () =>
        {
            var menu = new MenuFlyout { Placement = PlacementMode.BottomEdgeAlignedRight };
            menu.Items.Add(Ui.Item(L("设备详情…"), () => AgentDetails.OpenMachine(id, name)));
            menu.Items.Add(Ui.Item(L("改名…"), Rename));
            menu.Items.Add(Ui.Item(L("重新连接"), () => Post("/api/desktop/sources/reconnect", new JsonObject { ["id"] = id }, _ => reload())));
            if (ssh) menu.Items.Add(Ui.Item(L("重新部署观察器"), () => Post("/api/desktop/sources/reconnect", new JsonObject { ["id"] = id }, _ => reload())));
            menu.Items.Add(Ui.Item(enabled ? L("停用") : L("启用"), () => Post("/api/desktop/sources/update", new JsonObject { ["id"] = id, ["enabled"] = !enabled }, _ => reload())));
            if (peerSource)
            {
                menu.Items.Add(new Separator());
                menu.Items.Add(Ui.Item(L("移除这台电脑…"), () => RemovePeer(source.Str("peerId") ?? "", name, reload)));
            }
            else if (id != "local")
            {
                menu.Items.Add(new Separator());
                menu.Items.Add(Ui.Item(L("移除"), () => Post("/api/desktop/sources/remove", new JsonObject { ["id"] = id }, _ => reload())));
            }
            menu.ShowAt(more);
        };
        var icon = new Border { Width = 28, Height = 28, CornerRadius = new CornerRadius(8), Child = Ui.Sym(ssh ? "server.rack" : peerSource ? "desktopcomputer" : "laptopcomputer", 16, "Text").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center) }
            .Res(Border.BackgroundProperty, "Fill06");
        // ⓘ：设备详情（IP、系统、处理器、内存、装了哪些 agent）
        var details = new Tap(Ui.Sym("info.circle", 15, "Text2").Pad(4), () => AgentDetails.OpenMachine(id, name), 6).Keys("Transparent", "Fill08").Tip(L("设备详情"));
        // 能后台运行 Claude Code 的电脑（本机、远端）：开没开、点开检测出口和开关（见 HostedSetup）
        Control? hosted = null;
        if (source.Str("hosted") is { } state)
        {
            if (state == "on") status.Children.Add(Ui.Text(L("· 后台运行 Claude Code"), 11, color: "Text2").Trim().Shrink());
            hosted = new Tap(Ui.Text(state == "on" ? L("后台运行：已开启") : L("后台运行…"), 11.5, color: state == "on" ? "Text2" : "Accent").Pad(6, 3),
                             () => HostedSetup.Open(id, changed: reload), 6).Keys("Transparent", "Fill08").Tip(L("在这台电脑上后台运行 Claude Code：检测出口 IP、开启或关闭"));
        }
        return Ui.H(12, icon, Ui.VFill(2, nameHost, status).Grow(), hosted, details, more).Pad(8, 8);
    }

    // MARK: 权限（Windows / Linux：就绪检查）

    Control Permissions() => Loading(async () =>
    {
        var reply = await Api.Get("/api/readiness");
        var page = Form.Page();
        page.Children.Add(Ui.Text(L("以下各项完成后即可使用全部功能。"), 12, color: "Text2").Margin(0, 12, 0, 6));
        foreach (var card in ReadinessCards(reply)) page.Children.Add(card);
        if (OperatingSystem.IsWindows()) page.Children.Add(SecuritySoftwareCard());
        return page;
    });

    /// 安全软件提示（Windows：设置 → 权限、新手引导第三步共用）：说明 Kiteline 怎么代你操作 agent、要哪些权限，
    /// 火绒 / 360 这类把「往别的程序的终端送字」当可疑行为拦下时，怎么放行、加信任区（12-08）
    internal static Control SecuritySoftwareCard()
    {
        var install = System.IO.Path.GetDirectoryName(Environment.ProcessPath ?? "") ?? "";
        var watcher = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".ccpulse");
        Control PathRow(string path) => Ui.H(8,
            Ui.Text(path, 11.5, color: "Text2").Trim().Shrink(),
            new Spacer(),
            Form.Button(L("复制"), () => SessionMenu.Copy(path)),
            Form.Button(L("打开"), () => OpenPath(path)));
        var body = new StackPanel { Spacing = 6, Children =
        {
            Ui.H(8, Ui.Text(L("安全软件提示"), 13, FontWeight.SemiBold)),
            Ui.Text(L("Kiteline 代你操作电脑上的 Agent，需要以下权限：读取 Agent 保存在本机的会话记录；把你在手机上发送的消息和确认操作送进 Agent 所在的终端或 VS Code；在本机开放一个仅供已配对设备连接的端口。"), 12, color: "Text2", lines: 0).Wrap(),
            Ui.Text(L("Kiteline 不会重新启动或接管你的 Agent，也不改动它的登录状态和配置文件，你原来的使用方式不受影响。"), 12, color: "Text2", lines: 0).Wrap(),
            Ui.Text(L("部分安全软件（如火绒、360）会把「向其他程序的终端输入文字」判定为可疑行为，进而拦截或隔离文件。遇到提示时请选择「允许」，或把以下两个文件夹加入安全软件的信任区："), 12, color: "Text2", lines: 0).Wrap(),
            PathRow(install),
            PathRow(watcher),
            Ui.Text(L("被隔离后，手机上的消息可能无法送达会话。在安全软件的隔离区恢复文件并加入信任后，重新打开 Kiteline 即可。"), 11.5, color: "Text3", lines: 0).Wrap(),
        } };
        return Card.Make(Ui.HTop(12, Ui.Sym("checkmark.shield", 16, "Text2").Margin(0, 1, 0, 0), body.Grow()), 12, 12).Margin(0, 8, 0, 0);
    }

    /// 就绪检查的一项一张卡片（设置 → 权限、新手引导第二步共用）：没就绪的带原因、修法和「一键安装」这类按钮
    internal static IEnumerable<Control> ReadinessCards(JsonNode? reply)
    {
        foreach (var item in reply.Arr("items").Items())
        {
            var level = item.Str("level") ?? "ok";
            var (color, label, fill) = level switch { "ok" => ("Green", L("已就绪"), "GreenFill13"), "warn" => ("Orange", L("需要处理"), "OrangeFill13"), _ => ("Red", L("不可用"), "OrangeFill13") };
            var badge = new Border { Padding = new Thickness(5, 1), CornerRadius = new CornerRadius(8), Child = Ui.Text(label, 10.5, FontWeight.Medium, color) }.Res(Border.BackgroundProperty, fill);
            var body = new StackPanel { Spacing = 3, Children = { Ui.H(8, Ui.Text(item.Str("title") ?? "", 13, FontWeight.SemiBold), badge), Ui.Text(item.Str("detail") ?? "", 12, color: "Text2", lines: 0).Wrap() } };
            if (level != "ok" && item.Str("fix") is { Length: > 0 } fix) body.Children.Add(Ui.Text(fix, 11.5, color: "Text3", lines: 0).Wrap());
            Control? action = null;
            if (level != "ok" && item.Obj("action") is JsonNode a && a.Str("id") is string actionId)
                action = Form.Button(a.Str("label") ?? L("一键安装"), () => Post("/api/readiness/fix", new JsonObject { ["action"] = actionId }, r => AppModel.Shared.Flash(r.Str("message") ?? "")));
            var icon = Ui.Sym(level == "ok" ? "checkmark.circle" : "exclamationmark.triangle", 16, color);
            yield return Card.Make(Ui.HTop(12, icon.Margin(0, 1, 0, 0), body.Grow(), action), 12, 12).Margin(0, 8, 0, 0);
        }
    }

    // MARK: 操作记录

    Control Audit() => Loading(async () =>
    {
        var reply = await Api.Get("/api/audit", new Dictionary<string, string> { ["limit"] = "300" });
        var page = Form.Page();
        page.Children.Add(Ui.HTop(10, Ui.Text(L("记录手机与对话页的所有操作：发送消息、确认、新建任务、恢复会话、修改设置、配对。失败的操作以红色标示。"), 12, color: "Text2", lines: 0).Wrap().Shrink(), new Spacer(),
            PageBar.Button("arrow.clockwise", L("刷新"), () => Select("audit"))).Margin(0, 12, 0, 10));
        var list = new StackPanel();
        var entries = reply.Arr("entries").Items().ToList();
        if (entries.Count == 0) list.Children.Add(Ui.Text(L("暂无记录"), 13, color: "Text2").Margin(10, 10, 0, 10));
        for (var i = 0; i < entries.Count; i++)
        {
            var entry = entries[i];
            var ok = entry.Bool("ok") != false;
            var title = string.Join(" · ", new[] { entry.Str("action"), entry.Str("target") }.Where(s => !string.IsNullOrEmpty(s)));
            var body = new StackPanel { Spacing = 2, Children = { Ui.Text(title, 12.5, FontWeight.SemiBold).Trim() } };
            if (entry.Str("detail") is { Length: > 0 } detail) body.Children.Add(Ui.Text(detail, 11.5, lines: 2).Wrap());
            if (!ok && entry.Str("message") is { Length: > 0 } message) body.Children.Add(Ui.Text(message, 11.5, color: "Red", lines: 2).Wrap());
            body.Children.Add(Ui.Text(entry.Str("client") ?? "", 10.5, color: "Text3"));
            var row = Ui.HTop(10, Ui.Text(Format.Short(entry.Num("ts")), 11, color: "Text2").Width(52), body.Grow(), Ui.Sym(ok ? "checkmark.circle.fill" : "xmark.circle.fill", 14, ok ? "Green" : "Red")).Pad(10, 6);
            row.Background = i % 2 == 1 ? Palette.Get("Fill03") : Brushes.Transparent;
            list.Children.Add(row);
        }
        page.Children.Add(new Border { CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(0.5), Child = list, MinHeight = 380, ClipToBounds = true }
            .Res(Border.BackgroundProperty, "Surface").Res(Border.BorderBrushProperty, "Separator"));
        return page;
    });

    // MARK: 关于

    Control About() => Loading(async () =>
    {
        var status = await Api.Get("/api/desktop/status");
        var client = typeof(SettingsWindow).Assembly.GetName().Version?.ToString(3) ?? "";
        var version = L("版本 %@", status.Str("version") ?? "") + (client.Length > 0 ? " · " + L("客户端 %@", client) : "");
        var dataDir = status.Str("dataDir") ?? "";
        Tap Link(string title, Action action) => (Tap)new Tap(Ui.Text(title, 13, FontWeight.Medium, "Text2").Pad(6, 3), action, 6).Keys("Transparent", "Fill08");
        Control Pill(string title, string url) => Form.Button(title, () => OpenPath(url + (Lang.Current == "en" ? "#en" : "")));
        var links = Ui.H(18,
            // 在客户端里看（时间轴，同 Mac 版「更新记录」）
            Link(L("更新记录"), ChangelogWindow.Open),
            Link(L("新手引导"), () => OnboardingWindow.Open()),
            Link(L("多 Agent 协作"), () => TeamGuideWindow.Open()),
            Link(L("检查更新"), () => { _ = UpdateState.Shared.Check(); UpdateDialog.Open(); }),
            Link(L("打开数据目录"), () => OpenPath(dataDir)),
            Link(L("打开配置文件"), () => OpenPath(System.IO.Path.Combine(dataDir, "config.json"))),
            Link(L("复制诊断信息"), () =>
            {
                var text = $"Kiteline {status.Str("version")} · client {client} · {status.Str("platform")} · {Environment.OSVersion}\nHTTPS: {status.Str("https")}\n" +
                           $"remote: {status.Obj("remote").Str("state")}\nsources: {string.Join("; ", status.Arr("sources").Items().Select(s => s.Str("status")))}";
                _ = Clipboard?.SetTextAsync(text);
                AppModel.Shared.Flash(L("已复制诊断信息"));
            }));
        var stack = Ui.Stack(Orientation.Vertical, 14, Align.Center, [
            new KiteIcon(128),
            Ui.Text("Kiteline", 34, FontWeight.Bold),
            Ui.Text(L("随时随地与 Claude Code 协作"), 15, color: "Text2"),
            Ui.Text(version, 13, color: "Text3"),
            links.Margin(0, 8, 0, 0),
            Ui.H(16, Pill(L("隐私政策"), "https://tars.betac.cn/privacy"), Pill(L("使用条款"), "https://tars.betac.cn/terms"), Pill(L("支持与反馈"), "https://tars.betac.cn/support"), Pill(L("在 GitHub 点星"), "https://github.com/hon6/kiteline"),
                Form.Button(L("开源许可"), LicensesWindow.Open)),
        ]);
        return stack.HAlign(HorizontalAlignment.Center).Margin(0, 70, 0, 40);
    });

    internal static void OpenPath(string target)
    {
        try { Process.Start(new ProcessStartInfo(target) { UseShellExecute = true }); }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); }
    }
}

/// 外观：跟随系统 / 浅色 / 深色（只改这个客户端，存偏好）
public static class Appearance
{
    public static void Apply()
    {
        if (Application.Current is not { } app) return;
        app.RequestedThemeVariant = (Prefs.String("appearance") ?? "system") switch
        {
            "light" => Avalonia.Styling.ThemeVariant.Light,
            "dark" => Avalonia.Styling.ThemeVariant.Dark,
            _ => Avalonia.Styling.ThemeVariant.Default,
        };
    }

    public static void Set(string value)
    {
        Prefs.Set("appearance", value);
        Apply();
    }
}
