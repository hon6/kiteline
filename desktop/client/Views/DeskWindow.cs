using System.ComponentModel;
using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Controls.Shapes;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Threading;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 工单窗口（12-03 v2，同 Mac 的工单窗口 / iPad 横屏，设计稿 docs/design/ticket-mode-ui-v2.html；颜色、按钮、标签一律用主程序的框架，见 DeskUi）：
/// 顶栏（就是窗口标题栏）：左「工单」、正中「对话 / 工单 / 客服设置」、右边工作状态胶囊（点开看渠道、时间、值守电脑）和各渠道的小方块。
/// 对话：左栏搜索 + 筛选（全部 / 要你处理 / 群聊 / 私聊），分组「要你处理 / 正在接待 / 刚打开窗口 / 今天 / 更早」；中间对话（客服在想、在查时显示和提问人看到的同一句）；
/// 右栏页签「工单 / 提问人」。可以并排看最多 4 位。
/// 工单：一张表（状态、问题、项目、提问人、处理进度、测试、更新），按状态、项目筛选；待发版的能勾选批量「已发版，标记完成」；点一行右边出详情（这时表格收起提问人、更新两列）
public sealed class DeskWindow : Window
{
    static DeskWindow? shown;
    public static DeskWindow? Current => shown;

    static string tab = "convs";
    string? convId, ticketId;
    internal bool sideBySide;
    readonly ContentControl headerHost = new(), offlineHost = new(), bodyHost = new(), completeHost = new();
    // 对话页：三栏都留着同一个对象（换内容不换控件，滚动位置、输入框里打了一半的字都在）
    readonly StackPanel listStack = new() { Margin = new Thickness(0, 0, 0, 12) };
    readonly ScrollViewer listScroll;
    readonly ContentControl convFiltersHost = new();
    internal readonly Dictionary<string, DeskConvPane> panes = [];
    readonly ContentControl sideHost = new();
    string query = "", convFilter = "all", sideTab = "ticket";
    /// 右栏工单页签里点开的那张；null = 列表（12-05 反馈：工单列表在工单页签下，点了看详情）
    string? sideTicket;
    // 工单页
    string filter = "all", ticketQuery = "", projectFilter = "";
    readonly HashSet<string> picked = [];
    readonly StackPanel rowsStack = new();
    readonly ContentControl chipsHost = new(), projectHost = new(), headRowHost = new(), actionHost = new(), detailHost = new();
    DeskSettingsPage? settings;
    /// 标记已完成：浮在右下（操作栏上方）
    DeskCompletePanel? completing;

    public static void Open(string? conv = null, string? ticket = null)
    {
        if (shown is null)
        {
            shown = new DeskWindow();
            shown.Closed += (_, _) => shown = null;
            WindowChrome.FitToScreen(shown);
            shown.Show();
        }
        if (conv is not null) { tab = "convs"; shown.convId = conv; shown.sideBySide = false; }
        if (ticket is not null) { tab = "tickets"; shown.ticketId = ticket; }
        shown.Build();
        shown.Activate();
    }

    /// 打开工单窗口的「客服设置」某一节（使用说明最后一页「去配置」用）
    public static void OpenSettings(string section = "channels")
    {
        tab = "settings";
        Open();
        shown?.settings?.SelfTestSection(section);
    }

    public static void SelfTest(string action)
    {
        if (shown is null) return;
        var parts = action.Split(':', 2);
        switch (parts[0])
        {
            case "tab": tab = parts[1]; shown.CloseComplete(false); shown.Build(); break;
            case "conv": shown.convId = shown.FindConv(parts[1]); shown.sideBySide = false; tab = "convs"; shown.Build(); break;
            case "ticket": shown.ticketId = parts[1]; tab = "tickets"; shown.Build(); break;
            case "pick": shown.picked.Add(parts[1]); shown.BuildTable(); break;
            case "complete": shown.Complete(shown.picked.Count > 0 ? shown.picked.ToList() : [parts.Length > 1 ? parts[1] : ""]); break;
            case "side": shown.sideBySide = true; tab = "convs"; shown.Build(); break;
            case "back": shown.sideBySide = false; shown.Build(); break;
            case "sidetab": shown.sideTab = parts[1]; shown.sideTicket = null; shown.BuildSide(); break;
            case "sideticket": shown.sideTab = "ticket"; shown.sideTicket = parts[1]; shown.BuildSide(); break;   // 右栏工单页签里点开某张
            case "create" when shown.CurrentConv is string id: DeskCreateTicket.Open(id, shown); break;          // 同右栏「创建工单」
            case "assign" when shown.CurrentConv is string id: DeskCreateTicket.Open(id, shown, parts.Length > 1 ? parts[1] : ""); break;   // 同「一键创建工单」（先开创建窗口确认）
            case "filter": shown.convFilter = parts[1]; shown.BuildList(); break;
            case "set" when parts[1].Split('=', 2) is [var key, var value]:   // desk:set:brand=xx（改一项设置，之后 tap:保存并应用）
                tab = "settings"; shown.Build(); shown.settings?.SelfTestSet(key, value); break;
            case "section": tab = "settings"; shown.Build(); shown.settings?.SelfTestSection(parts[1]); break;
            case "say" when shown.CurrentConv is string id && shown.panes.TryGetValue(id, out var pane): pane.SelfTestSay(parts[1]); break;
            case "pin": shown.Topmost = !shown.Topmost; shown.BuildHeader(); break;   // 同点右上角的图钉（不记偏好）
            case "upload" when shown.CurrentConv is string id && shown.panes.TryGetValue(id, out var pane): pane.SelfTestUpload(parts[1]); break;   // 同选了这个文件
        }
    }

    string? FindConv(string nameOrId) => DeskState.Shared.Convs.FirstOrDefault(c => c.Id == nameOrId || c.User == nameOrId || c.DisplayName == nameOrId)?.Id;

    DeskWindow()
    {
        Width = 1280;
        Height = 800;
        MinWidth = 960;
        MinHeight = 580;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        FontFamily = Look.Family;
        Title = L("工单");
        Topmost = Prefs.Bool("deskPinned");   // 上次点了右上角的图钉就照旧置顶
        this.Res(BackgroundProperty, DeskUi.Content);
        // 顶栏就是标题栏：Windows 让系统在这一条里画最小化 / 最大化 / 关闭，Linux 自己画（同代码窗口）
        Dialog.Chromeless(this, titleBar: true);
        listScroll = new ScrollViewer { Content = listStack, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        var root = new DockPanel();
        DockPanel.SetDock(headerHost, Dock.Top);
        DockPanel.SetDock(offlineHost, Dock.Top);
        root.Children.Add(headerHost);
        root.Children.Add(offlineHost);
        root.Children.Add(bodyHost);
        completeHost.HorizontalAlignment = HorizontalAlignment.Right;
        completeHost.VerticalAlignment = VerticalAlignment.Bottom;
        completeHost.Margin = new Thickness(0, 0, 26, 76);
        Content = new Panel { Children = { root, completeHost, new ToastLayer(24) } };
        AddHandler(KeyDownEvent, (_, e) =>
        {
            // 标记已完成：Ctrl+Enter 确认（告知原文里回车是换行）；焦点在对话的插话框里时留给插话
            if (completing is not null && e.Key == Key.Enter && e.KeyModifiers.HasFlag(KeyModifiers.Control)
                && (completing.IsKeyboardFocusWithin || FocusManager?.GetFocusedElement() is not TextBox))
            {
                e.Handled = true;
                completing.Submit();
            }
        }, Avalonia.Interactivity.RoutingStrategies.Tunnel);
        KeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape) return;
            // Esc：先关浮着的「标记已完成」，再清掉勾选，再关右边的详情，再退出并排接待，再从右栏工单详情回列表，最后关窗口（客服设置页不关，免得丢改动）
            if (completing is not null) CloseComplete(false);
            else if (tab == "tickets" && picked.Count > 0) { picked.Clear(); BuildTable(); }
            else if (tab == "tickets" && ticketId is not null) CloseDetail();
            else if (tab == "convs" && sideBySide) { sideBySide = false; Build(); }
            else if (tab == "convs" && sideTab == "ticket" && sideTicket is not null) { sideTicket = null; BuildSide(); }   // 同右栏「全部工单」按钮
            else if (tab != "settings") Close();
        };
        var state = DeskState.Shared;
        var pending = false;
        void Changed(object? s, PropertyChangedEventArgs e)
        {
            if (e.PropertyName is not (nameof(DeskState.Revision) or nameof(DeskState.Online) or nameof(DeskState.Badge))) return;
            if (pending) return;
            pending = true;
            Dispatcher.UIThread.Post(() => { pending = false; Refresh(); }, DispatcherPriority.Background);
        }
        state.PropertyChanged += Changed;
        state.Watchers++;
        // 状态点按工作时间变、「已用 N 分钟」：一分钟对一次
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(60) };
        timer.Tick += (_, _) => Refresh();
        timer.Start();
        Closed += (_, _) => { state.PropertyChanged -= Changed; state.Watchers = Math.Max(0, state.Watchers - 1); timer.Stop(); };
        void Relabel() { Title = L("工单"); FontFamily = Look.Family; settings = null; headKey = ""; Build(); }
        Lang.Changed += Relabel;
        Closed += (_, _) => Lang.Changed -= Relabel;
        Build();
        _ = state.Refresh();
    }

    // MARK: 整体

    void Build()
    {
        headKey = "";
        BuildHeader();
        BuildOffline();
        bodyHost.Content = tab switch { "tickets" => TicketsBody(), "settings" => SettingsBody(), _ => ConvsBody() };
        Refresh();
    }

    /// 数据变了：只换各栏内容
    void Refresh()
    {
        BuildHeader();
        BuildOffline();
        switch (tab)
        {
            case "tickets": BuildTable(); BuildDetail(); break;
            case "settings": break;
            default:
                if (sideBySide) { if (bodyHost.Content is not SideBySideHost) bodyHost.Content = ConvsBody(); ((SideBySideHost)bodyHost.Content!).Update(); }
                else
                {
                    var current = CurrentConv;
                    if (bodyHost.Content is not Grid grid || grid.Tag as string != (current ?? "")) bodyHost.Content = ConvsBody();
                    BuildList();
                    if (current is not null && panes.TryGetValue(current, out var pane)) pane.Update();
                    BuildSide();
                }
                break;
        }
        completing?.Update();
    }

    /// 页签上的数：要你处理的工单（待发版 + 要你介入）
    static int TicketBadge => DeskState.Shared.Tickets.Count(t => t.Status == "review" || t.NeedsYou);

    void Switch(string id)
    {
        if (id == tab) return;
        tab = id;
        CloseComplete(false);
        Build();
    }

    string headKey = "";

    /// 顶栏（44 高）：左「工单」，正中三个页签，右边工作状态胶囊 + 渠道小方块。并排接待时左边是「工单 · 并排接待」，右边多接待人数和「返回列表」。
    /// 空白处按住拖动窗口、双击最大化。内容没变不重搭（别把点开着的状态菜单关掉）
    void BuildHeader()
    {
        var state = DeskState.Shared;
        var side = tab == "convs" && sideBySide;
        var key = string.Join("|", tab, side, TicketBadge, StatusText(false), DisplayPhase, HostText, state.Receiving.Count(), state.JustOpened.Count(),
            string.Join(",", state.Channels.Select(c => c.Id + c.Status + c.Name)), Lang.Current);
        if (key == headKey && headerHost.Content is not null) return;
        headKey = key;
        var title = Ui.Text(side ? L("工单 · 并排接待") : L("工单"), 13, FontWeight.SemiBold).Trim();
        title.IsHitTestVisible = false;
        var left = Ui.H(10, title.Shrink());
        var right = Ui.H(8);
        if (side)
        {
            var receiving = state.Receiving.Count();
            var opened = state.JustOpened.Count();
            var count = Ui.Text(opened > 0 ? L("正在接待 %lld · 刚打开窗口 %lld", receiving, opened) : L("正在接待 %lld", receiving), 12, color: "Text3").Trim();
            count.IsHitTestVisible = false;
            right.Children.Add(count);
            right.Children.Add(DeskUi.Button(L("返回列表"), () => { sideBySide = false; Build(); }, tight: true).Tip("Esc"));
        }
        right.Children.Add(StatusCapsule());
        foreach (var ch in state.Channels)
        {
            var dot = ch.Status == "online" ? "Green" : ch.Status == "error" ? "Red" : "Text3";
            var name = ch.Name.Length > 0 ? ch.Name : Desk.KindName(ch.Kind);
            var tile = new Tap(DeskUi.ChannelTile(ch.Kind, 24, dot), () => Switch("settings"), 6).Keys("Transparent", "Fill06");
            right.Children.Add(tile.Tip(name + " · " + ChannelStatus(ch)));
        }
        right.Children.Add(HelpButton());
        right.Children.Add(PinButton());
        var segment = new DeskSegment(tab, TicketBadge, Switch) { Width = 300 };
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto,*"), ColumnSpacing = 12 };
        left.HorizontalAlignment = HorizontalAlignment.Left;
        right.HorizontalAlignment = HorizontalAlignment.Right;
        Grid.SetColumn(segment, 1);
        Grid.SetColumn(right, 2);
        grid.Children.Add(left);
        grid.Children.Add(segment);
        grid.Children.Add(right);
        double leftPad = 14, rightPad = 12 + (OperatingSystem.IsWindows() ? WindowChrome.CaptionWidth : 0);
        if (WindowChrome.Custom)
        {
            var buttons = new CaptionButtons(this, WindowChrome.Buttons);
            if (WindowChrome.ButtonsLeft) { left.Children.Insert(0, buttons); leftPad = 0; }
            else { right.Children.Add(buttons); rightPad = 0; }
        }
        var bar = new Border { Child = grid, Height = 44, Padding = new Thickness(leftPad, 0, rightPad, 0), BorderThickness = new Thickness(0, 0, 0, 1) }
            .Res(Border.BackgroundProperty, DeskUi.Panel).Res(Border.BorderBrushProperty, DeskUi.Hair);
        // 按住拖动、双击最大化；处理掉，别让窗口自己的拖动再来一次
        bar.PointerPressed += (sender, e) => { WindowChrome.DragWindow(sender, e); if (ReferenceEquals(e.Source, sender) || e.Source is Grid) e.Handled = true; };
        headerHost.Content = bar;
    }

    /// 图钉左边的「?」：随时再打开工单使用说明（12-06 反馈：「引导教程在窗口上面放个问号，方便用户查看」）
    Control HelpButton()
    {
        var icon = Ui.Sym("questionmark.circle", 14, "Text2").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center);
        var tap = new Tap(icon, () => DeskGuideWindow.Open(0, this), 7) { Width = 28, Height = 28 }.Keys("Transparent", "Fill06");
        return tap.Tip(L("工单使用说明"));
    }

    /// 右上角的图钉：置顶后浮在其他窗口上面（12-03 反馈：方便放在我们窗口上面）；记在 deskPinned，下次打开照旧
    Control PinButton()
    {
        var pinned = Topmost;
        var icon = Ui.Sym(pinned ? "pin.fill" : "pin", 13, pinned ? "Accent" : "Text2").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center);
        var tap = new Tap(icon, () =>
        {
            Topmost = !Topmost;
            Prefs.Set("deskPinned", Topmost);
            BuildHeader();
        }, 7) { Width = 28, Height = 28 };
        if (pinned) tap.Keys("AccentFill14", "AccentFill14"); else tap.Keys("Transparent", "Fill06");
        return tap.Tip(pinned ? L("取消置顶") : L("置顶：浮在其他窗口上面"));
    }

    /// 右上角的工作状态胶囊（同 Mac 的 DeskStatusCapsule）：「● 工作中 | 值守 这台电脑 ⌄」，点开是渠道、工作时间、值守电脑和「客服设置」
    Control StatusCapsule()
    {
        var state = DeskState.Shared;
        var status = StatusText(true);
        var host = HostText;
        var face = Ui.H(7, PhaseDot(DisplayPhase, 7), Ui.Text(status.Length > 0 ? status : L("正在连接"), 12, FontWeight.SemiBold),
            host is null || !state.Online ? null : Ui.VRule(DeskUi.Hair2, 1).Height(12),
            host is null || !state.Online ? null : Ui.Text(L("值守 %@", host), 12, color: "Text2").Trim().MaxW(180),
            Ui.Sym("chevron.down", 8.5, "Text3"));
        face.VerticalAlignment = VerticalAlignment.Center;
        var tap = Kite.Style(new Tap(face, null, DeskUi.Radius) { Padding = new Thickness(10, 0) }, false, 28);
        tap.WithMenu(() =>
        {
            var items = new List<Control>();
            var hours = state.Hours;
            var span = hours is null || hours.Bool("enabled") == false ? L("全天受理") : L("工作时间") + $" {hours.Str("start") ?? "09:00"}–{hours.Str("end") ?? "18:00"}";
            items.Add(DeskUi.Note(StatusText(false) is { Length: > 0 } s ? s : L("客服不在线")));
            items.Add(DeskUi.Note(span));
            if (host is not null) items.Add(DeskUi.Note(L("值守：%@", host)));
            if (state.Channels.Count > 0) items.Add(Ui.Divider());
            foreach (var ch in state.Channels)
                items.Add(DeskUi.Note((ch.Name.Length > 0 ? ch.Name : Desk.KindName(ch.Kind)) + " · " + ChannelStatus(ch)));
            items.Add(Ui.Divider());
            items.Add(Ui.Item(L("客服设置"), () => Switch("settings")));
            return items;
        });
        return tap.Tip(L("工作状态"));
    }

    static string ChannelStatus(DeskChannel ch) => ch.Status switch
    {
        "online" => L("已连接"), "connecting" => ch.Error.Length > 0 ? L("正在重连") : L("正在连接"), "error" => L("连接出错"), _ => L("未连接"),
    };

    /// 状态点：值守电脑离线 = 空心灰；没启用 / 没在跑 / 下班 = 灰；工作中 = 绿
    static string DisplayPhase
    {
        get
        {
            var state = DeskState.Shared;
            if (!state.Online) return "offline";
            if (state.Loaded && (!state.Enabled || !state.Running)) return "rest";
            return state.Phase(DateTime.Now);
        }
    }

    /// 「工作中 · 09:00–18:00」；brief = 不带工作时间（顶栏胶囊只写「工作中」）
    static string StatusText(bool brief)
    {
        var state = DeskState.Shared;
        if (!state.Loaded) return "";
        if (!state.Online) return L("客服不在线");
        if (!state.Enabled) return L("未启用");
        if (!state.Running) return L("未运行");
        if (state.Phase(DateTime.Now) != "working") return L("休息中");
        var hours = state.Hours;
        var span = hours is null || hours.Bool("enabled") == false ? "" : $"{hours.Str("start") ?? "09:00"}–{hours.Str("end") ?? "18:00"}";
        return span.Length == 0 || brief ? L("工作中") : L("工作中 · %@", span);
    }

    /// 值守电脑：本机是「这台电脑」，Remote-SSH 值守是那台的名字
    static string? HostText
    {
        get
        {
            var state = DeskState.Shared;
            if (state.HostLocal) return L("这台电脑");
            return state.HostName.Length > 0 ? L(state.HostName) : null;
        }
    }

    public static Control PhaseDot(string phase, double size)
    {
        var dot = new Border { Width = size, Height = size, CornerRadius = new CornerRadius(size / 2), VerticalAlignment = VerticalAlignment.Center };
        if (phase == "working") dot.Res(Border.BackgroundProperty, "Green");
        else if (phase == "rest") dot.Res(Border.BackgroundProperty, "Text3");
        else { dot.BorderThickness = new Thickness(1.2); dot.Res(Border.BorderBrushProperty, "Text3"); }
        return dot;
    }

    void BuildOffline()
    {
        var state = DeskState.Shared;
        if (state.Online || !state.Loaded) { offlineHost.Content = null; return; }
        if (offlineHost.Content is not null) return;
        var ring = new Border { Width = 9, Height = 9, CornerRadius = new CornerRadius(4.5), BorderThickness = new Thickness(1.5) }.Res(Border.BorderBrushProperty, "Text3");
        offlineHost.Content = DeskUi.Frame(Ui.H(8, ring, Ui.Text(L("客服不在线：值守电脑离线，新消息暂不受理。下面是上次的记录。"), 12, color: "Text2").Trim().Shrink()),
            8, "Fill03", DeskUi.Hair2, new Thickness(12, 8)).Margin(12, 8, 12, 8);
    }

    // MARK: 对话页

    string? CurrentConv => convId is string id && DeskState.Shared.Conv(id) is not null ? id : DeskState.Shared.Convs.FirstOrDefault()?.Id;

    Control ConvsBody()
    {
        if (sideBySide) return new SideBySideHost(this);
        var current = CurrentConv;
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("300,Auto,*,Auto,336"), Tag = current ?? "" };
        // 左栏顶上：搜索 + 筛选，不跟列表一起滚
        var lhead = Ui.VFill(10, DeskUi.Search(L("搜索提问人、群名、内容"), query, v => { query = v; BuildList(); }), Detach(convFiltersHost)).Pad(12, 12, 12, 4);
        var left = new DockPanel();
        DockPanel.SetDock(lhead, Dock.Top);
        left.Children.Add(lhead);
        left.Children.Add(Detach(listScroll));
        grid.Children.Add(new Border { Child = left }.Res(Border.BackgroundProperty, DeskUi.Panel));
        AddRule(grid, 1);
        if (current is null)
        {
            var empty = EmptyHint.Make("tray", L("还没有人联系客服"), L("有人在企业微信、飞书里找机器人时，对话会出现在这里。"));
            empty.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(empty, 2);
            Grid.SetColumnSpan(empty, 3);
            grid.Children.Add(empty);
            return grid;
        }
        var pane = Pane(current);
        Grid.SetColumn(pane, 2);
        grid.Children.Add(pane);
        AddRule(grid, 3);
        var sideBox = new Border { Child = Detach(sideHost) }.Res(Border.BackgroundProperty, DeskUi.Panel);
        Grid.SetColumn(sideBox, 4);
        grid.Children.Add(sideBox);
        return grid;
    }

    static void AddRule(Grid grid, int column)
    {
        var rule = Ui.VRule(DeskUi.Hair, 1);
        Grid.SetColumn(rule, column);
        grid.Children.Add(rule);
    }

    internal DeskConvPane Pane(string id)
    {
        if (!panes.TryGetValue(id, out var pane)) panes[id] = pane = new DeskConvPane(id, this);
        return Detach(pane);
    }

    bool KeepConv(DeskConv c) => convFilter switch { "attention" => c.Attention.Length > 0, "group" => c.Group, "private" => !c.Group, _ => true };

    void BuildList()
    {
        var state = DeskState.Shared;
        var words = query.Trim().ToLowerInvariant();
        bool Matches(DeskConv c) => KeepConv(c) && (words.Length == 0 || c.DisplayName.ToLowerInvariant().Contains(words) || c.LastText.ToLowerInvariant().Contains(words)
                                    || c.ChannelName.ToLowerInvariant().Contains(words) || c.Tickets.Any(t => t.ToLowerInvariant().Contains(words)));
        // 筛选：全部 / 要你处理 / 群聊 / 私聊（同 Mac 的 DeskFilterButton）
        var attentionCount = state.Convs.Count(c => c.Attention.Length > 0);
        convFiltersHost.Content = DeskUi.HScroll(Ui.H(6,
            DeskUi.Filter(L("全部"), 0, convFilter == "all", () => { convFilter = "all"; BuildList(); }),
            DeskUi.Filter(L("要你处理"), attentionCount, convFilter == "attention", () => { convFilter = convFilter == "attention" ? "all" : "attention"; BuildList(); }),
            DeskUi.Filter(L("群聊"), 0, convFilter == "group", () => { convFilter = convFilter == "group" ? "all" : "group"; BuildList(); }),
            DeskUi.Filter(L("私聊"), 0, convFilter == "private", () => { convFilter = convFilter == "private" ? "all" : "private"; BuildList(); })));
        listStack.Children.Clear();
        var current = CurrentConv;
        void Section(string title, IEnumerable<DeskConv> list, (string, Action)? action = null)
        {
            var items = list.Where(Matches).ToList();
            if (items.Count == 0) return;
            var head = Ui.H(6, Ui.Text(title, 11.5, FontWeight.Medium, "Text3"), new Spacer(),
                action is var (label, act) ? new Tap(Ui.Text(label, 11.5, color: "Text2").Pad(5, 1), act, 4).Keys("Transparent", "Fill06") : null).Pad(16, 10, 10, 4);
            listStack.Children.Add(head);
            foreach (var conv in items) listStack.Children.Add(ConvRow(conv, conv.Id == current, () => { convId = conv.Id; sideBySide = false; Build(); }));
        }
        var attention = state.Convs.Where(c => c.Attention.Length > 0).ToList();
        Section($"{L("要你处理")} · {attention.Count}", attention);
        var receiving = state.Receiving.Where(c => c.Attention.Length == 0).ToList();
        Section(L("正在接待 · %lld", receiving.Count), receiving, (L("并排查看 ›"), () => { sideBySide = true; Build(); }));
        Section(L("刚打开窗口 · %lld", state.JustOpened.Count()), state.JustOpened);
        Section(L("今天"), state.Today);
        Section(L("更早"), state.Earlier);
        if (state.Convs.Count == 0 && state.Loaded)
            listStack.Children.Add(Ui.VFill(4, Ui.Text(L("还没有人联系客服"), 13, color: "Text2"),
                Ui.Text(L("有人在企业微信、飞书里找机器人时，对话会出现在这里。"), 12, color: "Text3").Wrap()).Pad(16, 20));
        else if (listStack.Children.Count == 0 && state.Loaded)
            listStack.Children.Add(Ui.Text(L("没有符合条件的对话"), 12.5, color: "Text3").HAlign(HorizontalAlignment.Center).Margin(0, 30, 0, 0));
    }

    /// AI 客服此刻在做什么：去掉结尾的省略号（后面跟着跳动的三个点）
    internal static string WorkingText(string text) => text.Trim().TrimEnd('…', '.', '。');

    /// 一位提问人一行（同 Mac 的 DeskConvRow）：头像（右上状态点、右下渠道）、名字 + 私聊 / 群聊 + 时间；客服正在回复时是主题色的那句状态 + 跳动的点，
    /// 平时是最后一句；下面项目、工单标签；未读数；要你处理的左边一道主题色
    internal static Control ConvRow(DeskConv conv, bool on, Action pick)
    {
        var ticket = DeskState.Shared.LatestTicket(conv);
        var top = Ui.H(6, Ui.Text(conv.DisplayName, 13, FontWeight.SemiBold).Trim().Shrink(), Ui.Text(conv.Group ? L("群聊") : L("私聊"), 11, color: "Text3"),
            new Spacer(4), Ui.Text(Format.Clock(conv.Latest), 11, color: "Text3").Digits());
        Control line;
        if (conv.Working.Length > 0 || conv.Busy)
            line = Ui.H(5, Ui.Text(conv.Working.Length > 0 ? WorkingText(conv.Working) : L("客服回复中"), 12, FontWeight.Medium, "Accent").Trim().Shrink(), new DeskTypingDots());
        else
            line = Ui.Text(conv.OnlyOpened ? L("打开了对话窗口，还未发言") : (conv.LastRole == "user" || conv.LastText.Length == 0 ? "" : L("客服：")) + conv.LastText, 12, color: "Text2").Trim();
        var second = Ui.H(6, line.Shrink(), new Spacer(4), conv.Unread > 0 ? DeskUi.Badge(conv.Unread) : null);
        // 列表行不列工单（12-06 反馈：工单越来越多会展示不下）：只留要你处理、项目；工单在右栏「工单」页签里看
        var tags = new WrapPanel();
        void Tag(Control c) => tags.Children.Add(c.Margin(0, 0, 5, 4));
        if (conv.Attention.Length > 0) Tag(DeskUi.Tag(conv.AttentionShown.Title, "Accent", strong: true));
        if (ticket is not null && ticket.ProjectName.Length > 0) Tag(DeskUi.Tag(ticket.ProjectName, "Text2", "folder"));
        var text = Ui.VFill(3, top, second, tags.Children.Count > 0 ? tags.Margin(0, 3, 0, -4) : null);
        var row = DeskUi.Row(Ui.HTop(10, Avatar(conv), text.Grow()).Pad(10, 9, 10, 9), pick, on);
        // 要你处理只靠标签说明，左边不加竖条（12-03 反馈：选中的左侧不要单边加粗）
        return row.Margin(8, 1, 8, 1);
    }

    public static string AttentionTitle(string attention) => attention switch
    {
        "blocked" => L("回复被拦下"), "error" => L("客服出错"), "handoff" => L("需要你插话"), _ => L("要你介入"),
    };

    /// 头像（同 Mac 的 DeskAvatar）：IconTile 底、主题色首字；右上状态点（绿 = 对话中，主题色 = 要你介入，灰 = 打开了窗口未发言），右下渠道
    internal static Control Avatar(DeskConv conv, double size = 34, bool dot = true, bool badge = true)
    {
        var initial = conv.DisplayName.Length > 0 ? conv.DisplayName[..1].ToUpperInvariant() : "?";
        var face = new Border
        {
            Width = size, Height = size, CornerRadius = new CornerRadius(size / 2),
            Child = Ui.Text(initial, size * 0.4, FontWeight.SemiBold, "Accent").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center),
        }.Res(Border.BackgroundProperty, "IconTile");
        var panel = new Panel { Width = size, Height = size, Children = { face } };
        string? dotColor = conv.Attention.Length > 0 ? "Accent" : conv.OnlyOpened && conv.Online ? "Text3" : conv.Online || conv.Busy ? "Green" : null;
        if (dot && dotColor is not null)
            panel.Children.Add(new Border
            {
                Width = 10, Height = 10, CornerRadius = new CornerRadius(5), BorderThickness = new Thickness(2), Margin = new Thickness(0, -1, -1, 0),
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
            }.Res(Border.BackgroundProperty, dotColor).Res(Border.BorderBrushProperty, DeskUi.Panel));
        if (badge && size >= 30)
            panel.Children.Add(new Border
            {
                Width = 14, Height = 14, CornerRadius = new CornerRadius(7), BorderThickness = new Thickness(1.5), Margin = new Thickness(0, 0, -2, -2),
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom,
                Child = Ui.Text(Desk.Initial(conv.Kind), 7.5, FontWeight.SemiBold, "Text2")
                    .HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center),
            }.Res(Border.BackgroundProperty, "Sheet").Res(Border.BorderBrushProperty, DeskUi.Panel));
        return panel;
    }

    /// 处理会话的进度「2/4 开发中」（会话在忙、等确认时电脑才给）
    internal static string? Stage(DeskTicket t) =>
        t.Session is { } s && AppModel.Shared.Session(s.Key)?.Stage is { Total: > 0 } st ? $"{st.Step}/{st.Total} {L(st.Label)}" : null;

    /// 0~1 的处理进度：待发版、已完成算满；处理中按会话的阶段
    internal static double? Fraction(DeskTicket t)
    {
        if (t.Status is "review" or "done") return 1;
        if (t.Status != "doing" || t.Session is not { } s || AppModel.Shared.Session(s.Key)?.Stage is not { Total: > 0 } st) return null;
        return Math.Clamp((double)st.Step / st.Total, 0, 1);
    }

    /// 工单的标签颜色：已完成绿、不处理灰，其余主题色
    internal static string TicketColor(DeskTicket t) => t.Status == "done" ? "Green" : t.Status == "dropped" ? "Text2" : "Accent";

    /// 工单状态标签：「T-0001 处理完成 · 待发版」「T-0002 处理中 2/4 开发中」；headline = 只写状态
    internal static Control TicketTag(DeskTicket t, bool withId, bool headline = false)
    {
        if (headline) return DeskUi.Tag(t.StatusLabel, TicketColor(t), strong: true);
        var stage = t.Status == "doing" && !t.NeedsYou && !t.Paused ? Stage(t) : null;
        var label = t.Status == "review" ? L("处理完成 · 待发版") : stage is not null ? (withId ? L("处理中 %@", stage) : stage) : t.StatusLabel;
        return DeskUi.Tag(withId ? t.Id + " " + label : label, TicketColor(t), strong: t.Status == "review" || t.NeedsYou);
    }

    /// 右栏（同 Mac 的 DeskConvSide）：页签「工单 · N / 提问人」。工单页签是这位提问人的全部工单（没完的在前），点一张在右栏里看详情、
    /// 顶上「全部工单」按钮回列表；底下「创建工单」勾选聊天记录建单（12-05）。提问人页签只放提问人的信息
    internal void BuildSide()
    {
        if (CurrentConv is not string id || DeskState.Shared.Conv(id) is not DeskConv conv) { sideHost.Content = null; return; }
        var tickets = DeskState.Shared.TicketsOf(conv);
        if (sideTicket is not null && (sideTab != "ticket" || !conv.Tickets.Contains(sideTicket))) sideTicket = null;
        var key = $"{conv.Id}|{sideTab}|{sideTicket}|{string.Join(",", conv.Tickets)}";
        if (sideHost.Content is DockPanel dock && dock.Tag as string == key)
        {
            if (dock.Children.OfType<DeskTicketDetail>().FirstOrDefault() is { } detail) detail.Update();
            else if (dock.Children.OfType<ContentControl>().FirstOrDefault() is { } body) body.Content = sideTab == "ticket" ? TicketList(conv, tickets) : AskerView(conv);
            return;
        }
        var root = new DockPanel { Tag = key };
        var tabs = DeskUi.BottomRule(new DeskTabs([("ticket", tickets.Count > 0 ? L("工单 · %lld", tickets.Count) : L("工单"), 0), ("asker", L("提问人"), 0)], sideTab,
            t => { sideTab = t; sideTicket = null; BuildSide(); }).Pad(12, 10));
        DockPanel.SetDock(tabs, Dock.Top);
        root.Children.Add(tabs);
        if (sideTab == "ticket" && sideTicket is string open)
        {
            // 返回：普通按钮大小、带返回图标，这一行只放它（12-06 反馈：原来的小字链接「太小了」）
            var back = DeskUi.BottomRule(Ui.H(0, DeskUi.Button(L("全部工单"), () => { sideTicket = null; BuildSide(); }, symbol: "chevron.left").Tip("Esc"),
                new Spacer()).Pad(12, 10));
            DockPanel.SetDock(back, Dock.Top);
            root.Children.Add(back);
            root.Children.Add(new DeskTicketDetail(open, this, closable: false));
        }
        else root.Children.Add(new ContentControl { Content = sideTab == "ticket" ? TicketList(conv, tickets) : AskerView(conv) });
        sideHost.Content = root;
    }

    /// 右栏工单页签：这位提问人的全部工单（提问人看不到），点了在右栏看详情；底下「创建工单」
    Control TicketList(DeskConv conv, List<DeskTicket> tickets)
    {
        var list = Ui.VFill(8);
        if (tickets.Count == 0)
            list.Children.Add(Ui.Text(L("还没有工单。客服排查确认是系统问题时会自动建单；需求类的会提醒你，可以一键创建，也可以自己回复提问人。"), 12, color: "Text2").Wrap());
        foreach (var t in tickets) list.Children.Add(TicketCard(t, this, () => { sideTicket = t.Id; BuildSide(); }));
        list.Children.Add(DeskUi.Button(L("创建工单"), () => DeskCreateTicket.Open(conv.Id, this), block: true, symbol: "plus").Margin(0, 4, 0, 0));
        return new ScrollViewer { HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, Content = list.Pad(14, 12) };
    }

    Control AskerView(DeskConv conv)
    {
        var head = Ui.H(12, Avatar(conv, 44), Ui.VFill(3, Ui.Text(conv.DisplayName, 15, FontWeight.SemiBold).Trim(), Ui.Text(conv.PlaceLine, 12, color: "Text2").Trim()).Grow()).Pad(16, 16);
        return new ScrollViewer
        {
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = Ui.VFill(0, head,
                DeskUi.Section(L("提问人"), DeskUi.KV([new(L("渠道"), conv.ChannelName.Length > 0 ? conv.ChannelName : Desk.KindName(conv.Kind)),
                    new(L("场合"), conv.Group ? L("群聊") : L("私聊")), new(L("首次联系"), Format.Clock(conv.CreatedAt)), new(L("最近"), Format.Clock(conv.Latest)),
                    new(L("工单"), conv.Tickets.Count == 0 ? "—" : string.Join("、", Enumerable.Reverse(conv.Tickets)))]), last: true)),
        };
    }

    /// 对话里、右栏里的工单小卡（同 Mac 的 DeskTicketCard）：图标、「工单 T-0001 · 缺陷 · iPhone · 项目」、问题、状态；点了看工单
    internal static Control TicketCard(DeskTicket t, DeskWindow owner, Action? open = null)
    {
        var tile = new Border { Width = 32, Height = 32, CornerRadius = new CornerRadius(8), Child = Ui.Sym("doc.text", 13, "Accent").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center) }
            .Res(Border.BackgroundProperty, "IconTile");
        var meta = string.Join(" · ", new[] { L("工单 %@", t.Id), t.Kind, t.Platform, t.ProjectName }.Where(x => x.Length > 0));
        var body = Ui.H(12, tile, Ui.VFill(2, Ui.Text(meta, 11.5, color: "Text3").Trim(), Ui.Text(t.Title, 13, FontWeight.SemiBold).Trim()).Grow(), TicketTag(t, false, headline: true));
        var tap = new Tap(body.Pad(12, 10), open ?? (() => owner.ShowTicket(t.Id)), 10) { BorderThickness = new Thickness(1) }.Keys("Fill03", "Fill06", "Fill08");
        tap.Res(Border.BorderBrushProperty, DeskUi.Hair);
        return tap;
    }

    /// 并排接待：正在接待 + 刚打开窗口的，最多 4 列，多了横着滚；顶上一排头像点了滚到那一列
    sealed class SideBySideHost : DockPanel
    {
        readonly DeskWindow owner;
        readonly StackPanel columns = new() { Orientation = Orientation.Horizontal };
        readonly ScrollViewer scroll;
        readonly ContentControl strip = new();
        readonly Dictionary<string, Border> marks = [];
        string built = "", focus = "";
        double width = 300;

        public SideBySideHost(DeskWindow owner)
        {
            this.owner = owner;
            var legend = Ui.Text(L("绿：对话中　主题色：要你介入　灰：打开了窗口未发言"), 12, color: "Text3").Trim();
            var top = new Border { Child = Ui.H(8, strip.Grow(), legend).Pad(0, 0, 14, 0), BorderThickness = new Thickness(0, 0, 0, 1) }
                .Res(Border.BackgroundProperty, DeskUi.Panel).Res(Border.BorderBrushProperty, DeskUi.Hair);
            SetDock(top, Dock.Top);
            Children.Add(top);
            scroll = new ScrollViewer { Content = columns, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled };
            Children.Add(scroll);
            SizeChanged += (_, _) => { built = ""; Update(); };
        }

        static string State(DeskConv c)
        {
            if (c.Attention.Length > 0) return c.AttentionShown.Title;
            if (c.Working.Length > 0) return WorkingText(c.Working);
            if (c.Busy) return L("客服回复中");
            if (c.OnlyOpened) return L("刚打开");
            if (DeskState.Shared.LatestTicket(c) is { } t) return t.Status == "doing" ? L("处理中") : t.StatusLabel;
            return L("对话中");
        }

        public void Update()
        {
            var state = DeskState.Shared;
            var convs = state.Receiving.Concat(state.JustOpened).ToList();
            var chips = Ui.H(10);
            foreach (var c in convs)
            {
                var face = Ui.V(5, Avatar(c, 30, badge: false).HAlign(HorizontalAlignment.Center),
                    Ui.Text(c.DisplayName, 11.5, FontWeight.Medium).Trim().HAlign(HorizontalAlignment.Center),
                    Ui.Text(State(c), 9.5, color: c.Attention.Length > 0 || c.Working.Length > 0 ? "Accent" : "Text3").Trim().HAlign(HorizontalAlignment.Center));
                face.Width = 60;
                chips.Children.Add(DeskUi.Row(face.Pad(2, 6), () => Focus(c.Id), c.Id == focus));
            }
            strip.Content = DeskUi.HScroll(chips.Pad(12, 6));
            var key = string.Join("|", convs.Select(c => c.Id)) + "@" + (int)Bounds.Width;
            if (key != built)
            {
                built = key;
                columns.Children.Clear();
                marks.Clear();
                if (convs.Count == 0)
                {
                    columns.Children.Add(EmptyHint.Make("person.2", L("现在没有正在接待的对话"), L("有人联系客服时，每人一列并排显示，最多 4 列。")).Width(Math.Max(400, Bounds.Width)));
                    return;
                }
                width = Math.Max(300, (Bounds.Width > 0 ? Bounds.Width : 1200) / Math.Min(4, convs.Count));
                foreach (var c in convs)
                {
                    var mark = new Border { Height = 2, VerticalAlignment = VerticalAlignment.Top, IsVisible = c.Id == focus }.Res(Border.BackgroundProperty, "Accent");
                    marks[c.Id] = mark;
                    var box = new Border { Child = new Panel { Children = { owner.Pane(c.Id), mark } }, Width = width, BorderThickness = new Thickness(0, 0, 1, 0) }
                        .Res(Border.BorderBrushProperty, DeskUi.Hair);
                    columns.Children.Add(box);
                }
            }
            foreach (var c in convs) if (owner.panes.TryGetValue(c.Id, out var p)) p.Update();
        }

        void Focus(string id)
        {
            focus = id;
            foreach (var (k, m) in marks) m.IsVisible = k == id;
            var index = DeskState.Shared.Receiving.Concat(DeskState.Shared.JustOpened).ToList().FindIndex(c => c.Id == id);
            if (index >= 0) scroll.Offset = new Vector(Math.Min(index * width, Math.Max(0, scroll.Extent.Width - scroll.Viewport.Width)), 0);
            Update();
        }
    }

    // MARK: 工单页

    Control TicketsBody()
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto,Auto") };
        // 顶行：状态筛选 + 项目 + 右边搜索
        var top = DeskUi.BottomRule(Ui.H(10, Detach(chipsHost).Shrink(), Detach(projectHost), new Spacer(),
            DeskUi.Search(L("搜索编号、问题、提问人"), ticketQuery, v => { ticketQuery = v; BuildTable(); }, 220)).Pad(16, 10));
        var table = new DockPanel();
        DockPanel.SetDock(top, Dock.Top);
        table.Children.Add(top);
        DockPanel.SetDock(headRowHost, Dock.Top);
        table.Children.Add(Detach(headRowHost));
        table.Children.Add(new ScrollViewer { Content = Detach(rowsStack), HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled });
        var left = new Panel { Children = { table, Detach(actionHost) } };
        grid.Children.Add(left);
        var rule = Ui.VRule(DeskUi.Hair, 1);
        Grid.SetColumn(rule, 1);
        grid.Children.Add(rule);
        var detail = new Border { Child = Detach(detailHost), Width = 360 }.Res(Border.BackgroundProperty, DeskUi.Panel);
        Grid.SetColumn(detail, 2);
        grid.Children.Add(detail);
        foreach (var c in new Control[] { detail, rule })
            c.Bind(IsVisibleProperty, new Avalonia.Data.Binding(nameof(ContentControl.Content)) { Source = detailHost, Converter = Avalonia.Data.Converters.ObjectConverters.IsNotNull });
        return grid;
    }

    /// 表格的列（同 Mac 的 DeskTicketTable.Col）：右边开着详情时收起「提问人」「更新」两列（详情里都有），让「问题」列显示得下
    static (string Title, double Width)[] Columns(bool compact) => compact
        ? [("", 30), ("状态", 96), ("问题", 0), ("项目", 128), ("处理进度", 196), ("测试", 52)]
        : [("", 30), ("状态", 96), ("问题", 0), ("项目", 128), ("提问人", 136), ("处理进度", 196), ("测试", 52), ("更新", 76)];

    bool Compact => ticketId is not null && DeskState.Shared.Ticket(ticketId) is not null;

    static Grid ColumnsGrid(bool compact)
    {
        var grid = new Grid { ColumnSpacing = 10 };
        foreach (var (_, w) in Columns(compact)) grid.ColumnDefinitions.Add(w == 0 ? new ColumnDefinition(1, GridUnitType.Star) : new ColumnDefinition(w, GridUnitType.Pixel));
        return grid;
    }

    static Control HeaderRow(bool compact)
    {
        var grid = ColumnsGrid(compact);
        var columns = Columns(compact);
        for (var i = 1; i < columns.Length; i++)
        {
            var cell = Ui.Text(L(columns[i].Title), 11.5, FontWeight.Medium, "Text3").Trim();
            Grid.SetColumn(cell, i);
            grid.Children.Add(cell);
        }
        grid.VerticalAlignment = VerticalAlignment.Center;
        return new Border { Child = grid, Height = 32, Padding = new Thickness(18, 0), BorderThickness = new Thickness(0, 0, 0, 1) }.Res(Border.BorderBrushProperty, DeskUi.Hair);
    }

    /// 状态筛选（同 Mac 的 DeskFilterChips）：全部 + 待发版 / 要你介入 / 处理中 / 已完成 / 不处理，选中的主题色实底，带个数
    Control Chips()
    {
        var state = DeskState.Shared;
        var row = Ui.H(6);
        void Chip(string id, string title, int count)
        {
            var on = filter == id;
            row.Children.Add(DeskUi.Filter(title, count, on, () => { filter = on && id != "all" ? "all" : id; BuildTable(); }));
        }
        Chip("all", L("全部"), 0);
        Chip("review", L("待发版"), state.Filter("review").Count());
        Chip("attention", L("要你介入"), state.Filter("attention").Count());
        Chip("doing", L("处理中"), 0);
        Chip("done", L("已完成"), 0);
        Chip("dropped", L("不处理"), 0);
        return DeskUi.HScroll(row);
    }

    /// 按项目筛（Kite 按钮 + 菜单）
    Control ProjectMenu()
    {
        var names = DeskState.Shared.Tickets.Select(t => t.ProjectName).Where(n => n.Length > 0).Distinct().Order(StringComparer.OrdinalIgnoreCase).ToList();
        if (projectFilter.Length > 0 && !names.Contains(projectFilter)) projectFilter = "";
        var on = projectFilter.Length > 0;
        var face = Ui.H(6, Ui.Sym("folder", 11, on ? "White" : "Text2"), Ui.Text(on ? projectFilter : L("全部项目"), 12, FontWeight.Medium, on ? "White" : "Text").Trim().MaxW(160),
            Ui.Sym("chevron.down", 8, on ? "White" : "Text3"));
        face.VerticalAlignment = VerticalAlignment.Center;
        var tap = Kite.Style(new Tap(face, null, DeskUi.Radius) { Padding = new Thickness(10, 0) }, on, 26);
        return tap.WithMenu(() =>
        {
            var items = new List<Control> { Ui.Item(L("全部项目"), () => { projectFilter = ""; BuildTable(); }, check: on ? null : "") };
            if (names.Count > 0) items.Add(Ui.Divider());
            items.AddRange(names.Select(n => (Control)Ui.Item(n, () => { projectFilter = n; BuildTable(); }, check: n == projectFilter ? "" : null)));
            return items;
        });
    }

    /// 待发版、要你介入的排最前
    static int Rank(DeskTicket t) => t.Status == "review" ? 0 : t.NeedsYou ? 1 : t.Status == "doing" ? 2 : 3;

    void BuildTable()
    {
        var state = DeskState.Shared;
        chipsHost.Content = Chips();
        projectHost.Content = ProjectMenu();
        var compact = Compact;
        headRowHost.Content = HeaderRow(compact);
        var q = ticketQuery.Trim().ToLowerInvariant();
        var list = (filter == "all" ? state.Tickets : state.Filter(filter))
            .Where(t => projectFilter.Length == 0 || t.ProjectName == projectFilter)
            .Where(t => q.Length == 0 || t.Title.ToLowerInvariant().Contains(q) || t.Id.ToLowerInvariant().Contains(q) || t.Askers.Any(a => a.Name.ToLowerInvariant().Contains(q)))
            .OrderBy(Rank).ThenByDescending(t => t.UpdatedAt).ToList();
        // 工单换了状态（别处点了已完成、会话回到处理中）：选中的里面不能再选的去掉
        picked.RemoveWhere(id => state.Ticket(id)?.Status != "review");
        rowsStack.Children.Clear();
        foreach (var t in list) rowsStack.Children.Add(TicketRow(t, compact));
        if (list.Count == 0 && state.Loaded)
            rowsStack.Children.Add(EmptyHint.Make("tray", L("没有工单"), L("客服排查确认是系统问题时，会以提问人的名义提交工单。")).Margin(0, 60, 0, 0));
        rowsStack.Margin = new Thickness(0, 4, 0, picked.Count > 0 ? 84 : 12);
        actionHost.Content = picked.Count > 0 ? ActionBar() : null;
    }

    /// 处理进度那一格的字（同 Mac 的 DeskTicketRowText.progress）：待发版「已交付 · 改了什么」、处理中「2/4 开发中 · 已用 6 分钟」、要你介入写原因
    internal static string ProgressText(DeskTicket t)
    {
        switch (t.Status)
        {
            case "review": return t.Feedback?.Change is { Length: > 0 } change ? L("已交付 · %@", change) : L("已交付，待发版");
            case "done": return t.DoneAt > 0 ? L("已完成 · %@", Format.Clock(t.DoneAt)) : L("已完成");
            case "dropped": return L("不处理");
        }
        if (t.Paused) return L("已暂停");
        if (t.NeedsYou) return t.AttentionNote.Length == 0 ? t.AttentionLabel : t.AttentionLabel + L("：") + L(t.AttentionNote);
        if (t.Session is null) return t.Attention == "assigning" ? L("正在指派…") : L("等指派");
        var parts = new List<string> { Stage(t) ?? L("处理中") };
        if (t.Session.At > 0)
        {
            var minutes = Math.Max(1, (long)((DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - t.Session.At) / 60_000));
            parts.Add(minutes < 60 ? L("已用 %lld 分钟", minutes) : L("已用 %lld 小时 %lld 分钟", minutes / 60, minutes % 60));
        }
        return string.Join(" · ", parts);
    }

    Control TicketRow(DeskTicket t, bool compact)
    {
        var grid = ColumnsGrid(compact);
        var titles = Columns(compact).Select(c => c.Title).ToList();
        var reviewable = t.Status == "review";
        var on = picked.Contains(t.Id);
        void Put(Control c, string title)
        {
            var index = titles.IndexOf(title);
            if (index < 0) return;
            c.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(c, index);
            grid.Children.Add(c);
        }
        var check = new Tap(DeskUi.Check(on, reviewable).HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), () =>
        {
            if (!reviewable) return;
            if (!picked.Remove(t.Id)) picked.Add(t.Id);
            BuildTable();
        }, 4) { Width = 26, Height = 26, HorizontalAlignment = HorizontalAlignment.Left }.Keys("Transparent", reviewable ? "Fill06" : "Transparent")
            .Tip(reviewable ? L("选择 %@", t.Id) : L("处理完成、待发版的才能标记完成"));
        Put(check, "");
        var statusColor = t.NeedsYou ? "Accent" : t.Status is "review" or "done" ? "Added" : "Text3";
        Put(Ui.H(6, Ui.Dot(7, statusColor), Ui.Text(t.StatusLabel, 12.5, t.NeedsYou || reviewable ? FontWeight.SemiBold : FontWeight.Normal, t.NeedsYou ? "Accent" : "Text").Trim().Shrink()), "状态");
        Put(Ui.VFill(3, Ui.Text(t.Title, 13, FontWeight.Medium).Trim(),
            Ui.Text(string.Join(" · ", new[] { t.Id, t.Kind, t.Platform }.Where(x => x.Length > 0)), 11.5, color: "Text3").Trim()).Tip(t.Title), "问题");
        Put(t.ProjectName.Length > 0 ? DeskUi.Tag(t.ProjectName, "Text2", "folder").HAlign(HorizontalAlignment.Left) : Ui.Text("—", 12, color: "Text3"), "项目");
        var faces = new StackPanel { Orientation = Orientation.Horizontal, Spacing = -6 };
        foreach (var a in t.Askers.Take(2))
            faces.Children.Add(new Border
            {
                Width = 20, Height = 20, CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1.5),
                Child = Ui.Text(a.Name.Length > 0 ? a.Name[..1].ToUpperInvariant() : "?", 9, FontWeight.SemiBold, "Accent").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center),
            }.Res(Border.BackgroundProperty, "IconTile").Res(Border.BorderBrushProperty, DeskUi.Content));
        Put(Ui.H(6, faces, Ui.Text(t.Askers.Count > 1 ? L("%@ 等 %lld 人", t.Creator, t.Askers.Count) : t.Creator, 12, color: "Text2").Trim().Shrink()), "提问人");
        var progressText = ProgressText(t);
        var fraction = Fraction(t);
        Put(Ui.VFill(6, Ui.Text(progressText, 11.5, color: t.NeedsYou ? "Accent" : "Text2").Trim().Tip(progressText),
            fraction is double f && t.Status != "done" ? DeskUi.Progress(f, reviewable) : null), "处理进度");
        Put(t.Feedback is { Tests.Count: > 0 } fb
            ? Ui.Text($"{fb.Passed}/{fb.Tests.Count}", 12, FontWeight.Medium, fb.Passed == fb.Tests.Count ? "Added" : "Accent").Digits()
            : Ui.Text("—", 12, color: "Text3"), "测试");
        Put(Ui.Text(Format.Clock(t.UpdatedAt), 11.5, color: "Text3").Digits(), "更新");
        var current = ticketId == t.Id;
        var row = DeskUi.Row(grid.Pad(10, 10), () => { ticketId = current ? null : t.Id; BuildTable(); BuildDetail(); }, on || current);
        return row.Margin(8, 1, 8, 1);
    }

    internal static string SessionLine(DeskSession s) =>
        string.Join(" · ", new[] { Agents.Info(s.Agent.Length > 0 ? s.Agent : Agents.DefaultId).Name, s.Project, s.Machine }.Where(x => x.Length > 0));

    /// 选了待发版的工单：底部浮一条「已选 N 张待发版工单 · 涉及 M 位提问人」+ 打开会话 / 查看改动 / 取消 / 已发版，标记完成；Esc 清掉选择
    Control ActionBar()
    {
        var state = DeskState.Shared;
        var tickets = picked.Select(state.Ticket).OfType<DeskTicket>().ToList();
        var askers = tickets.SelectMany(t => t.Askers.Select(a => a.Conv)).Distinct().Count();
        var keys = tickets.Select(t => t.Session?.Key ?? "").Where(k => k.Length > 0).ToList();
        var bar = Ui.H(8, Ui.VFill(2, Ui.Text(L("已选 %lld 张待发版工单", picked.Count), 13, FontWeight.SemiBold),
                Ui.Text(L("涉及 %lld 位提问人 · 点「已完成」后客服逐一告知", askers), 11.5, color: "Text3").Trim()).Shrink(), new Spacer(8),
            SessionsButton(L("打开会话"), keys, OpenSession),
            SessionsButton(L("查看改动"), keys, OpenChanges),
            DeskUi.Button(L("取消"), () => { picked.Clear(); BuildTable(); }, ghost: true).Tip("Esc"),
            DeskUi.Button(L("已发版，标记完成"), () => Complete(picked.Order().ToList()), primary: true)).Pad(16, 10, 10, 10);
        var face = DeskUi.Frame(bar, 12, "Sheet", DeskUi.Hair2);
        var shadow = new Border { CornerRadius = new CornerRadius(12), IsHitTestVisible = false }.Res(Border.BackgroundProperty, "Sheet");
        shadow.BoxShadow = new BoxShadows(new BoxShadow { OffsetY = 8, Blur = 36, Spread = -4, Color = Palette.Color(0, 0.25) });
        return new Panel { Children = { shadow, face }, Margin = new Thickness(18, 0, 18, 16), VerticalAlignment = VerticalAlignment.Bottom, MaxWidth = 860 };
    }

    /// 一张：直接打开；几张：菜单里挑
    static Tap SessionsButton(string title, List<string> keys, Action<string> go)
    {
        var button = DeskUi.Button(title, () => { if (keys.Count == 1) go(keys[0]); }, enabled: keys.Count > 0);
        if (keys.Count > 1)
            button.WithMenu(() => keys.Select(k =>
            {
                var t = DeskState.Shared.Tickets.FirstOrDefault(x => x.Session?.Key == k);
                return (Control)Ui.Item(t is null ? k : $"{t.Id} {t.Title}", () => go(k));
            }));
        return button;
    }

    void BuildDetail()
    {
        if (ticketId is not string id || DeskState.Shared.Ticket(id) is null) { detailHost.Content = null; return; }
        if (detailHost.Content is DeskTicketDetail d && d.Id == id) d.Update();
        else detailHost.Content = new DeskTicketDetail(id, this, closable: true);
    }

    internal void ShowTicket(string id)
    {
        tab = "tickets";
        ticketId = id;
        Build();
    }

    internal void ShowConv(string id)
    {
        tab = "convs";
        convId = id;
        sideBySide = false;
        Build();
    }

    internal void ShowSideBySide()
    {
        tab = "convs";
        sideBySide = true;
        Build();
    }

    internal void CloseDetail() { ticketId = null; BuildTable(); BuildDetail(); }

    /// 处理会话在主窗口里打开（工单窗口留着）
    internal static void OpenSession(string key)
    {
        MainModel.Shared.Selection = key;
        MainWindow.Current?.Activate();
    }

    /// 查看改动：主窗口打开处理会话，再打开它的 Git 改动
    internal static void OpenChanges(string key)
    {
        OpenSession(key);
        DispatcherTimer.RunOnce(() => ChatActions.Perform(key, SessionAction.Changes), TimeSpan.FromMilliseconds(400));
    }

    /// 标记已完成：浮在右下，同时只开一个
    internal void Complete(List<string> ids)
    {
        ids = ids.Where(i => i.Length > 0 && DeskState.Shared.Ticket(i) is not null).ToList();
        if (ids.Count == 0) return;
        completing = new DeskCompletePanel(ids, CloseComplete);
        completeHost.Content = completing;
    }

    void CloseComplete(bool done)
    {
        completing = null;
        completeHost.Content = null;
        if (done) { picked.Clear(); if (tab == "tickets") BuildTable(); }
    }

    // MARK: 客服设置

    Control SettingsBody() => Detach(settings ??= new DeskSettingsPage());

    /// 留着反复用的控件（列表、右栏、表格）重建版面时先从旧版面上摘下来（一个控件只能有一个父级）
    internal static T Detach<T>(T c) where T : Control
    {
        switch (c.Parent)
        {
            case Panel p: p.Children.Remove(c); break;
            case ContentControl cc: cc.Content = null; break;
            case Decorator d: d.Child = null; break;
        }
        return c;
    }
}

/// 一位提问人的对话（同 Mac 的 DeskConvView）：抬头（名字、渠道 · 场合 · 项目 · 工单号、在线 / 客服此刻在做什么，右边「标记已处理」「···」）、
/// 要你介入的提示条、消息（提问人在左、客服和插话在右，用主程序的气泡色）、客服正在回复的虚线气泡（和提问人看到的同一句）、
/// 插话：常用话术一排、输入框、语音、发送。并排接待里是窄的一列：抬头小一点、没有话术和说明
public sealed class DeskConvPane : DockPanel
{
    readonly string id;
    readonly DeskWindow owner;
    readonly ContentControl headerHost = new(), attentionHost = new();
    readonly StackPanel messages = new() { Spacing = 14, VerticalAlignment = VerticalAlignment.Bottom };
    readonly ScrollViewer scroll;
    readonly TextBox input;
    readonly TextBlock hint;
    readonly Control hintRow, phrasesRow;
    readonly Border composerBox, field;
    /// 输入栏就是会话页的 Composer（12-06 反馈：工单窗口的输入栏要和全局一致）；上面那套自己的输入框、话术、「发送」留着不显示
    Composer? composer;
    readonly Tap send;
    readonly TextBlock sendText;
    readonly ContentControl voiceHost = new();
    readonly Tap attach;
    readonly Border dropHint;
    readonly Recorder recorder = new();
    readonly HashSet<string> expanded = [];
    DispatcherTimer? voiceTimer;
    bool transcribing;
    int shownCount = -1;
    string shownHead = "";

    bool Compact => owner.sideBySide;

    public DeskConvPane(string id, DeskWindow owner)
    {
        this.id = id;
        this.owner = owner;
        SetDock(headerHost, Dock.Top);
        SetDock(attentionHost, Dock.Top);
        Children.Add(headerHost);
        Children.Add(attentionHost);
        input = new TextBox
        {
            AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MaxHeight = 160, FontSize = Look.Pt(13), MinHeight = 22,
            Padding = new Thickness(0, 2), Background = Brushes.Transparent, BorderThickness = new Thickness(0), Classes = { "plain" }, VerticalContentAlignment = VerticalAlignment.Center,
        };
        input.AddHandler(KeyDownEvent, (_, e) =>
        {
            // Ctrl+Enter 发送，回车换行
            if (e.Key == Key.Enter && (e.KeyModifiers.HasFlag(KeyModifiers.Control) || e.KeyModifiers.HasFlag(KeyModifiers.Meta))) { e.Handled = true; Send(); }
        }, Avalonia.Interactivity.RoutingStrategies.Tunnel);
        input.TextChanged += (_, _) => UpdateSend();
        // 发送：Action 色（同主程序的发送键）；不能发时灰
        sendText = Ui.Text(L("发送"), 13, FontWeight.SemiBold, "White");
        send = new Tap(sendText.HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), Send, 12) { Height = 40, MinWidth = 72, Padding = new Thickness(16, 0) }.Tip("Ctrl+Enter");
        DrawVoice();
        // 常用话术：一排小按钮，点了接在输入框里（还能再改）
        var chips = Ui.H(6);
        foreach (var p in PhraseList)
        {
            var text = p;
            chips.Children.Add(Kite.Style(new Tap(Ui.Text(text, 12).Trim().MaxW(280).VAlign(VerticalAlignment.Center), () => Append(text, newline: true), DeskUi.Radius) { Padding = new Thickness(10, 0) }, false, 26).Tip(text));
        }
        // 底下留出悬停滚动条的位置，免得滚动条盖住话术、点不着
        chips.Margin = new Thickness(0, 0, 0, 10);
        phrasesRow = DeskUi.HScroll(chips);
        phrasesRow.Margin = new Thickness(0, 0, 0, -6);
        field = new Border { Child = input, Padding = new Thickness(14, 9), CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1), MinHeight = 40 }
            .Res(Border.BackgroundProperty, "Field").Res(Border.BorderBrushProperty, DeskUi.Hair);
        input.GotFocus += (_, _) => field.Res(Border.BorderBrushProperty, "AccentEdge40");
        input.LostFocus += (_, _) => field.Res(Border.BorderBrushProperty, DeskUi.Hair);
        hint = Ui.Text("", 11.5, color: "Text3").Trim();
        hintRow = Ui.H(8, hint.Shrink(), new Spacer(8), Ui.Text(L("客服照常接待，会接着你的话说 · Ctrl+Enter 发送"), 11.5, color: "Text3").Trim());
        // 「📎」发图片、文件（以客服身份）；和麦克风、「发送」、输入框一样的 12 圆角（12-05 反馈：圆的和方的放一排不统一）；输入框里 Ctrl+V 粘贴截图、把文件拖进对话区也是发出去
        var clip = Ui.Sym("paperclip", 15, "Text2");
        clip.HorizontalAlignment = HorizontalAlignment.Center;
        clip.VerticalAlignment = VerticalAlignment.Center;
        attach = new Tap(clip, PickFiles, 12) { Width = 40, Height = 40 }.Tip(L("发送图片或文件"));
        attach.Keys("Fill06", "Fill10", "Fill15");
        input.PasteImages(9, images => { foreach (var image in images) Upload(L("截图") + ".png", image); });
        var inputRow = Ui.Stack(Orientation.Horizontal, 8, Align.End, [field.Grow(), attach, voiceHost, send]);
        composer = new Composer("desk:" + id, deskConv: id) { DeskChips = DeskChips };
        composerBox = new Border { Child = composer };
        SetDock(composerBox, Dock.Bottom);
        Children.Add(composerBox);
        // 消息贴着底部（少的时候也从下往上排，同聊天软件）
        var holder = new Border { Child = messages };
        scroll = new ScrollViewer { Content = holder, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        scroll.SizeChanged += (_, e) => holder.MinHeight = e.NewSize.Height;
        dropHint = new Border
        {
            Child = Ui.Text(L("松开发给提问人"), 13, FontWeight.Medium, "Action").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center),
            CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1.5), Margin = new Thickness(10), IsVisible = false, IsHitTestVisible = false,
        }.Res(Border.BorderBrushProperty, "Action").Res(Border.BackgroundProperty, "Fill05");
        var area = new Panel { Children = { scroll, dropHint } };
        DragDrop.SetAllowDrop(area, true);
        area.AddHandler(DragDrop.DragOverEvent, (_, e) => { e.DragEffects = e.Data.GetFiles() is null ? DragDropEffects.None : DragDropEffects.Copy; dropHint.IsVisible = e.DragEffects != DragDropEffects.None; });
        area.AddHandler(DragDrop.DragLeaveEvent, (_, _) => dropHint.IsVisible = false);
        area.AddHandler(DragDrop.DropEvent, (_, e) =>
        {
            dropHint.IsVisible = false;
            if (e.Data.GetFiles() is not { } files) return;
            foreach (var path in files.Select(f => f.TryGetLocalPath()).Where(p => p is not null).Take(9)) UploadPath(path!);
        });
        Children.Add(area);
        this.Res(BackgroundProperty, DeskUi.Content);
        AttachedToVisualTree += (_, _) => { DeskState.Shared.OpenConvs.Add(id); _ = DeskState.Shared.LoadConv(id); Update(); };
        DetachedFromVisualTree += (_, _) =>
        {
            DeskState.Shared.OpenConvs.Remove(id);
            if (recorder.Recording) { recorder.Stop(cancel: true); voiceTimer?.Stop(); DrawVoice(); }
        };
        Update();
    }

    public static string[] PhraseList =>
    [
        L("收到，我们正在处理，请稍候。"), L("麻烦提供一下截图或录屏，方便我们定位问题。"), L("请问您用的是哪个版本、在什么设备上？"),
        L("这个问题需要同事协助处理，已为您转接。"), L("感谢您的反馈！"),
    ];

    public void SelfTestSay(string text) { if (composer is not null) composer.Submit(text); else { input.Text = text; Send(); } }

    /// 输入框下面那排（同会话页权限模式那排的小胶囊）：发图片或文件、语音输入、发给谁
    IEnumerable<Control> DeskChips()
    {
        Tap Chip(Control icon, string? title, Action action, bool on = false)
        {
            var content = Ui.H(4, icon, title is null ? null : Ui.Text(title, 11.5, color: on ? "Accent" : "Text"));
            content.VerticalAlignment = VerticalAlignment.Center;
            if (!on) content.Opacity = 0.75;
            var chip = new Tap(content, action, 14) { Height = 28, Padding = new Thickness(9, 0) };
            chip.Keys("Field", "Fill12");
            return chip;
        }
        var compact = Compact;
        var clip = Ui.Sym("paperclip", 11, "Text");
        yield return Chip(clip, compact ? null : L("图片或文件"), PickFiles).Tip(L("发送图片或文件"));
        Control mic = transcribing ? new Spinner(10) : Ui.Sym(recorder.Recording ? "stop.fill" : "mic", 11, recorder.Recording ? "Accent" : "Text");
        yield return Chip(mic, compact ? null : recorder.Recording ? L("结束并转成文字") : L("语音输入"), ToggleVoice, recorder.Recording)
            .Tip(recorder.Recording ? L("结束并转成文字") : L("语音输入"));
        if (!compact && DeskState.Shared.Conv(id) is DeskConv conv)
            yield return Ui.Text(conv.Group ? L("以客服身份插话 · 发到群里并 @%@", conv.DisplayName) : L("以客服身份插话 · 私聊发给 %@", conv.DisplayName), 11.5, color: "Text3")
                .Trim().VAlign(VerticalAlignment.Center);
    }

    bool CanSend => (input.Text ?? "").Trim().Length > 0 && DeskState.Shared.Online;

    async void PickFiles()
    {
        if (!DeskState.Shared.Online || TopLevel.GetTopLevel(this) is not { } top) return;
        var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions { AllowMultiple = true, Title = L("发送图片或文件") });
        foreach (var path in files.Select(f => f.TryGetLocalPath()).Where(p => p is not null).Take(9)) UploadPath(path!);
    }

    void UploadPath(string path)
    {
        try { Upload(System.IO.Path.GetFileName(path), System.IO.File.ReadAllBytes(path)); }
        catch (Exception e) { AppModel.Shared.Flash(L("无法读取「%@」：%@", System.IO.Path.GetFileName(path), e.Message)); }
    }

    void Upload(string name, byte[] data)
    {
        if (!DeskState.Shared.Online) { AppModel.Shared.Flash(L("值守电脑不在线")); return; }
        DeskState.Shared.SendFile(id, name, data);
    }

    public void SelfTestUpload(string path) => UploadPath(path);

    void UpdateSend()
    {
        send.Keys(CanSend ? "Action" : "Fill06", CanSend ? "GreenHover" : "Fill06", CanSend ? "GreenPressed" : "Fill06");
        sendText.Res(TextBlock.ForegroundProperty, CanSend ? "White" : "Text3");
        send.Cursor = CanSend ? new Cursor(StandardCursorType.Hand) : Cursor.Default;
    }

    void Send()
    {
        if (!CanSend) return;
        var text = (input.Text ?? "").Trim();
        input.Text = "";
        DeskState.Shared.Say(id, text);
    }

    /// 话术、语音识别出的字接在输入框里（还能再改）
    void Append(string text, bool newline)
    {
        if (composer is not null && !newline) { composer.AppendText(text); return; }
        var current = input.Text ?? "";
        input.Text = current.Length == 0 ? text : current + (newline && !current.EndsWith('\n') ? "\n" : "") + text;
        input.CaretIndex = input.Text.Length;
        input.Focus();
    }

    // MARK: 语音（按一下开始说话，再按一下转成文字接在输入框里，同主窗口的听写）

    void DrawVoice()
    {
        Control icon = transcribing ? new Spinner(12)
            : recorder.Recording ? new Border { Width = 10, Height = 10, CornerRadius = new CornerRadius(2), Background = Brushes.White }
            : Ui.Sym("mic", 15, "Text2");
        icon.HorizontalAlignment = HorizontalAlignment.Center;
        icon.VerticalAlignment = VerticalAlignment.Center;
        var box = new Tap(icon, ToggleVoice, 12) { Width = 40, Height = 40 }.Tip(recorder.Recording ? L("结束并转成文字") : L("语音输入"));
        if (recorder.Recording) box.Keys("Accent", "Accent"); else box.Keys("Fill06", "Fill10", "Fill15");
        voiceHost.Content = box;
        composer?.Update(null);   // 下面那排的「语音输入」跟着变
    }

    async void ToggleVoice()
    {
        if (transcribing) return;
        if (!recorder.Recording)
        {
            if (!recorder.Start())
            {
                AppModel.Shared.Flash(OperatingSystem.IsWindows() && Recorder.HasMicrophone()
                    ? L("录音未能开始：请在「设置 → 隐私和安全性 → 麦克风」中允许桌面应用使用麦克风") : L("录音未能开始：请确认已连接麦克风"));
                return;
            }
            // 最长 60 秒，到点自动结束
            voiceTimer = new DispatcherTimer(TimeSpan.FromMilliseconds(250), DispatcherPriority.Normal, (_, _) => { if (recorder.Elapsed >= 60) ToggleVoice(); });
            voiceTimer.Start();
            DrawVoice();
            return;
        }
        voiceTimer?.Stop();
        var elapsed = recorder.Elapsed;
        var audio = recorder.Stop(cancel: false);
        if (audio is null) { DrawVoice(); AppModel.Shared.Flash(L("录音未能完成，请重试")); return; }
        if (elapsed < 0.8) { DrawVoice(); AppModel.Shared.Flash(L("太短了，没听清")); return; }
        transcribing = true;
        DrawVoice();
        var words = await AppModel.Shared.Transcribe(audio);
        transcribing = false;
        DrawVoice();
        if (string.IsNullOrWhiteSpace(words)) { if (words is not null) AppModel.Shared.Flash(L("没听清，请再说一遍")); return; }
        Append(words.Trim(), newline: false);
    }

    // MARK: 内容

    public void Update()
    {
        var state = DeskState.Shared;
        if (state.Conv(id) is not DeskConv conv) return;
        var compact = Compact;
        // 抬头没变就不重搭（别把打开着的「···」菜单关掉）
        var ticket = state.LatestTicket(conv);
        var headKey = string.Join("|", compact, conv.DisplayName, conv.ChannelName, conv.Group, conv.Busy, conv.Working, conv.Online, conv.Attention, conv.OnlyOpened,
            string.Join(",", conv.Tickets), ticket?.ProjectName, Lang.Current);
        if (headKey != shownHead) { shownHead = headKey; headerHost.Content = Head(conv, compact); }
        attentionHost.Content = conv.Attention.Length > 0 ? AttentionBar(conv, compact) : null;
        hint.Text = conv.Group ? L("以客服身份插话 · 发到群里并 @%@", conv.DisplayName) : L("以客服身份插话 · 私聊发给 %@", conv.DisplayName);
        hintRow.IsVisible = !compact;
        phrasesRow.IsVisible = !compact;
        input.Watermark = compact ? L("以客服身份插话……") : L("以客服身份回复%@……", conv.DisplayName);
        if (composer is not null)
        {
            composer.Margin = compact ? new Thickness(10, 8, 10, 10) : new Thickness(24, 8, 24, 12);
            composer.Update(null);   // 在线与否、提示语、下面那排跟着变
        }
        else composerBox.Padding = compact ? new Thickness(10, 8, 10, 10) : new Thickness(20, 10, 20, 12);
        messages.Margin = compact ? new Thickness(12, 14) : new Thickness(24, 16);
        UpdateSend();
        var items = state.Items(id);
        var sending = state.Sending.TryGetValue(id, out var s) ? s : [];
        var atEnd = scroll.Offset.Y >= scroll.Extent.Height - scroll.Viewport.Height - 40;
        messages.Children.Clear();
        foreach (var item in items) messages.Children.Add(Message(conv, item));
        foreach (var text in sending) messages.Children.Add(TeamBubble(text, AppModel.Shared.Me?.Name ?? "", L("发送中"), false, compact));
        var uploading = state.Uploading.TryGetValue(id, out var u) ? u : [];
        foreach (var name in uploading)
        {
            var chip = FileOpen.DeskChip(id, new DeskMedia("", name, 0, "file", "", ""), true);
            chip.Opacity = 0.7;
            chip.IsHitTestVisible = false;
            messages.Children.Add(TeamBubble("", AppModel.Shared.Me?.Name ?? "", L("发送中"), false, compact, chip));
        }
        if (conv.Busy || conv.Working.Length > 0) messages.Children.Add(AiTyping(conv.Working, compact));
        var count = items.Count + sending.Count + uploading.Count + (conv.Busy || conv.Working.Length > 0 ? 1 : 0);
        if (count != shownCount && (atEnd || shownCount < 0)) Dispatcher.UIThread.Post(() => scroll.ScrollToEnd(), DispatcherPriority.Background);
        shownCount = count;
    }

    /// 抬头：头像、名字、「企业微信客服 · 私聊 · 项目 · T-0157  在线」，右边「标记已处理」「···」（查看工单、并排查看、标记已处理、复制称呼）
    Control Head(DeskConv conv, bool compact)
    {
        var ticket = DeskState.Shared.LatestTicket(conv);
        var parts = new List<string> { compact ? Desk.ShortName(conv.Kind) : conv.ChannelName.Length > 0 ? conv.ChannelName : Desk.KindName(conv.Kind), conv.Group ? L("群聊") : L("私聊") };
        if (!compact && ticket is not null && ticket.ProjectName.Length > 0) parts.Add(ticket.ProjectName);
        if (conv.Tickets.Count > 0) parts.Add(compact ? conv.Tickets[^1] : string.Join("、", conv.Tickets));
        TextBlock? status = conv.Working.Length > 0 ? Ui.Text(DeskWindow.WorkingText(conv.Working), 12, FontWeight.Medium, "Accent")
            : conv.Busy ? Ui.Text(L("客服回复中"), 12, FontWeight.Medium, "Accent")
            : conv.Online ? Ui.Text(L("在线"), 12, FontWeight.Medium, "Green") : null;
        var line = Ui.H(6, Ui.Text(string.Join(" · ", parts), 12, color: "Text3").Trim().Shrink(), status);
        var text = Ui.VFill(3, Ui.Text(conv.DisplayName, compact ? 13 : 14.5, FontWeight.SemiBold).Trim(), line);
        var row = Ui.H(12, DeskWindow.Avatar(conv, compact ? 30 : 38, badge: !compact), text.Grow());
        if (!compact)
        {
            if (conv.Attention.Length > 0)
                row.Children.Add(DeskUi.Button(L("标记已处理"), () => _ = DeskState.Shared.Post("/api/desk/resolve", new JsonObject { ["conv"] = conv.Id }), symbol: "checkmark"));
            var more = Kite.Style(new Tap(Ui.Sym("ellipsis", 13, "Text2").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), null, DeskUi.Radius) { Width = 34 }, false, 28)
                .Tip(L("更多"));
            more.WithMenu(() => MoreItems(conv));
            row.Children.Add(more);
        }
        var head = new Border { Child = row, Height = compact ? 52 : 60, Padding = new Thickness(compact ? 12 : 20, 0), BorderThickness = new Thickness(0, 0, 0, 1) }
            .Res(Border.BorderBrushProperty, DeskUi.Hair);
        row.VerticalAlignment = VerticalAlignment.Center;
        return head;
    }

    IEnumerable<Control> MoreItems(DeskConv conv)
    {
        yield return Ui.Item(L("创建工单…"), () => DeskCreateTicket.Open(conv.Id, owner));
        foreach (var t in Enumerable.Reverse(conv.Tickets)) yield return Ui.Item(L("查看工单 %@", t), () => owner.ShowTicket(t));
        yield return Ui.Item(L("并排查看正在接待的对话"), owner.ShowSideBySide);
        if (conv.Attention.Length > 0)
            yield return Ui.Item(L("标记已处理"), () => _ = DeskState.Shared.Post("/api/desk/resolve", new JsonObject { ["conv"] = conv.Id }));
        yield return Ui.Divider();
        yield return Ui.Item(L("复制称呼"), () => _ = TopLevel.GetTopLevel(this)?.Clipboard?.SetTextAsync(conv.DisplayName));
    }

    /// 要你介入的提示条：淡主题色底；并排接待里没有抬头按钮，「已处理」放这里
    Control AttentionBar(DeskConv conv, bool compact)
    {
        var (title, note) = conv.AttentionShown;
        var text = Ui.VFill(2, Ui.Text(title, 12, FontWeight.SemiBold),
            note.Length > 0 ? Ui.Text(L(note), 12, color: "Text2", lines: 2).Wrap() : null);
        // 转给同事 / 客服建议建单：一键创建工单（12-05 反馈：「我需要一键指派」）；不建就点「已处理」自己回复提问人
        // 12-05 反馈：点了不要直接建，先弹窗确认——勾聊天记录、改标题和说明，再提交
        var assign = conv.Attention == "handoff" ? DeskUi.Button(DeskCreateTicket.AssignLabel(conv, null), () => DeskCreateTicket.Open(conv.Id, owner, ""), primary: true, tight: true) : null;
        var resolve = compact ? DeskUi.Button(L("已处理"), () => _ = DeskState.Shared.Post("/api/desk/resolve", new JsonObject { ["conv"] = conv.Id }), tight: true) : null;
        return DeskUi.Frame(Ui.H(10, Ui.Sym("exclamationmark.circle", 15, "Accent"), text.Grow(), assign, resolve), 8, "AccentFill10", "AccentEdge25", new Thickness(12, 8))
            .Margin(compact ? 10 : 20, 10, compact ? 10 : 20, 0);
    }

    Control Message(DeskConv conv, DeskItem item)
    {
        var time = item.Ts > 0 ? Format.Clock(item.Ts) : "";
        var compact = Compact;
        switch (item.Role)
        {
            case "user":
                {
                    var body = Ui.V(4, Ui.Text($"{conv.DisplayName} · {time}", 11.5, color: "Text3"),
                        item.Text.Length > 0 || !item.HasMedia ? Bubble(item.Text, false) : null, item.HasMedia ? Media(conv.Id, item, false) : null);
                    body.MaxWidth = 560;
                    return Ui.HTop(9, DeskWindow.Avatar(conv, 28, dot: false, badge: false), body.Shrink()).Margin(0, 0, compact ? 24 : 60, 0);
                }
            case "ai":
                {
                    var head = Ui.H(6, DeskUi.Tag(L("客服"), "Text2"));
                    if (item.Welcome) head.Children.Add(DeskUi.Tag(L("欢迎语"), "Text2"));
                    if (item.Rest) head.Children.Add(DeskUi.Tag(L("休息时间"), "Text2"));
                    if (item.Notice) head.Children.Add(DeskUi.Tag(L("完成告知"), "Green"));
                    if (item.Failed) head.Children.Add(DeskUi.Tag(L("没发出去"), "Accent", strong: true));
                    head.Children.Add(Ui.Text(time, 11.5, color: "Text3"));
                    var body = Ui.Stack(Orientation.Vertical, 4, Align.End, [head, Bubble(item.Text, true)]);
                    if (item.Blocked)
                    {
                        var blocked = new Border
                        {
                            Child = Ui.VFill(3, Ui.H(6, Ui.Text(L("回复被拦下，已改发兜底话术"), 12, FontWeight.Medium, "Accent"), new Spacer(), Ui.Text(L(item.Reason), 11.5, color: "Text2")),
                                Ui.Text(L("原回复（仅团队可见）：%@", item.Original), 12, color: "Text2").Wrap()),
                            Padding = new Thickness(10, 7), CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1), MaxWidth = 560,
                        }.Res(Border.BackgroundProperty, "AccentFill10").Res(Border.BorderBrushProperty, "AccentEdge32");
                        body.Children.Add(blocked);
                    }
                    if (item.Failed && !item.Blocked) body.Children.Add(ResendButton(conv.Id, item.Id));
                    body.MaxWidth = 560;
                    return Ui.HTop(9, body.Shrink(), AiAvatar()).HAlign(HorizontalAlignment.Right).Margin(compact ? 24 : 60, 0, 0, 0);
                }
            case "team":
                return TeamBubble(item.Text, item.By, time, item.Failed, compact, item.HasMedia ? Media(conv.Id, item, true) : null,
                    item.Failed ? ResendButton(conv.Id, item.Id) : null);
            case "query":
                {
                    // 内部核实：一条居中的小胶囊「✓ 已内部核实 订单 · 结果不返回提问人 ⌄」，点开看范围
                    var open = expanded.Contains(item.Id);
                    var face = Ui.H(5, Ui.Sym("checkmark.shield", 11, item.Ok ? "Text2" : "Accent"),
                        Ui.Text(item.Ok ? L("已内部核实 ") : L("内部核实出错 "), 12, color: "Text2"), Ui.Text(item.Name, 12, FontWeight.SemiBold),
                        Ui.Text(L(" · 结果不返回提问人"), 12, color: "Text2"), Ui.Sym(open ? "chevron.up" : "chevron.down", 8, "Text3"));
                    var capsule = new Tap(face.Pad(12, 4), () => { if (!expanded.Remove(item.Id)) expanded.Add(item.Id); Update(); }, 13).Keys("Fill05", "Fill08");
                    var scope = string.Join("，", item.Params.Select(kv => $"{kv.Key}={kv.Value}"));
                    return Ui.Stack(Orientation.Vertical, 4, Align.Center,
                        [capsule, open ? Ui.Text(L("范围：%@（提问人给出）· %@", scope.Length == 0 ? "—" : scope, time), 11.5, color: "Text3").Wrap() : null]);
                }
            default:
                {
                    // 提交工单：下面那张卡片已经写着编号和标题，就不再重复一行「已提交工单 …」；合并到已有工单的照常说一句
                    var card = item.Event == "ticket" && item.Ticket.Length > 0 ? DeskState.Shared.Ticket(item.Ticket) : null;
                    var pill = card is not null && !item.Text.StartsWith("合并") && !item.Text.StartsWith("已补充给") ? null
                        : new Border { Child = Ui.Text(item.Text, 11.5, color: "Text3").Wrap(), Padding = new Thickness(12, 3), CornerRadius = new CornerRadius(10), HorizontalAlignment = HorizontalAlignment.Center }
                            .Res(Border.BackgroundProperty, "Fill05");
                    if (item.Event == "handoff" && card is null) return Ui.Stack(Orientation.Vertical, 6, Align.Center, [pill, HandoffAction(conv, item)]);
                    if (card is null) return pill!;
                    var cardView = DeskWindow.TicketCard(card, owner);
                    cardView.MaxWidth = 560;
                    cardView.HorizontalAlignment = HorizontalAlignment.Center;
                    return Ui.Stack(Orientation.Vertical, 8, Align.Stretch, [pill, cardView]);
                }
        }
    }

    /// 转给同事 / 客服建议建单的那条下面（同 iPhone）：建了显示「已创建工单 T-0005，正在处理 ›」，忽略了显示「已忽略」，
    /// 否则「一键创建工单 / 忽略」（12-05 反馈：我可以创建工单，或者不予理会、自己回复用户）
    Control HandoffAction(DeskConv conv, DeskItem item)
    {
        if (conv.HandoffTickets.TryGetValue(item.Id, out var linked))
            return linked.Length > 0
                // 那张工单比这条建议早建：是补充给了已有的工单，不是新建的
                ? new Tap(Ui.Text((DeskState.Shared.Ticket(linked)?.CreatedAt ?? double.MaxValue) < item.Ts ? L("已补充给工单 %@ ›", linked) : L("已创建工单 %@，正在处理 ›", linked), 12, color: "Accent").Pad(6, 2),
                    () => owner.ShowTicket(linked), 6).Keys("Transparent", "Fill05")
                : Ui.Text(L("已忽略"), 12, color: "Text3");
        return Ui.H(8,
            DeskUi.Button(DeskCreateTicket.AssignLabel(conv, item), () => DeskCreateTicket.Open(conv.Id, owner, item.Id), primary: true, tight: true),
            DeskUi.Button(L("忽略"), () => _ = DeskState.Shared.Post("/api/desk/ignore_handoff", new JsonObject { ["conv"] = conv.Id, ["event"] = item.Id }), tight: true));
    }

    /// 气泡：提问人用主程序的 Claude 气泡色（左），客服和插话用「我」的气泡色（右）
    static Control Bubble(string text, bool mine)
    {
        var body = new SelectableTextBlock { Text = text, TextWrapping = TextWrapping.Wrap, FontSize = Look.Pt(13), LineSpacing = 2 };
        body.Res(TextBlock.ForegroundProperty, mine ? "BubbleText" : "Text");
        return new Border
        {
            Child = body, Padding = new Thickness(12, 8), CornerRadius = new CornerRadius(12), MaxWidth = 560,
            HorizontalAlignment = mine ? HorizontalAlignment.Right : HorizontalAlignment.Left,
        }.Res(Border.BackgroundProperty, mine ? "Bubble" : "BotBubble");
    }

    static Control AiAvatar() =>
        new Border { Width = 28, Height = 28, CornerRadius = new CornerRadius(14), Child = Ui.Text("AI", 10.5, FontWeight.Bold, "Accent").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center) }
            .Res(Border.BackgroundProperty, "IconTile");

    /// 消息里的图（缩略图，点开看大图）、文件（小卡，点了取回打开）、没收到的（说明原因：链接过期、飞书没开下载权限……）
    static Control Media(string conv, DeskItem item, bool mine)
    {
        var stack = Ui.Stack(Orientation.Vertical, 6, mine ? Align.End : Align.Start, []);
        if (item.Images.Count > 0)
        {
            var grid = new MessageImages(conv, item.Images.Select(i => new ChatImage(i.Ref, null, i.Name)).ToList(), path: DeskMedia.Path);
            grid.HorizontalAlignment = mine ? HorizontalAlignment.Right : HorizontalAlignment.Left;
            stack.Children.Add(grid);
        }
        foreach (var file in item.Files) stack.Children.Add(FileOpen.DeskChip(conv, file, mine));
        foreach (var miss in item.Missing)
        {
            var title = miss.Kind == "image" ? L("图片没收到") : L("文件「%@」没收到", miss.Name.Length > 0 ? miss.Name : L("文件"));
            var box = new Border
            {
                Child = Ui.VFill(3, Ui.H(6, Ui.Sym("exclamationmark.triangle", 12, "Text2"), Ui.Text(title, 12.5, color: "Text2")),
                    miss.Error.Length > 0 ? Ui.Text(L(miss.Error), 11.5, color: "Text3", lines: 3).Wrap() : null),
                Padding = new Thickness(12, 8), CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1), MaxWidth = 360,
                HorizontalAlignment = mine ? HorizontalAlignment.Right : HorizontalAlignment.Left,
            }.Res(Border.BorderBrushProperty, DeskUi.Hair2);
            stack.Children.Add(box);
        }
        return stack;
    }

    /// 没发出去的那条下面「重发」（同 Mac 的 DeskResendButton）
    static Control ResendButton(string conv, string id)
    {
        var busy = DeskState.Shared.Resending.Contains(id);
        return DeskUi.Button(busy ? L("重发中…") : L("重发"), () => DeskState.Shared.Resend(conv, id), tight: true, enabled: !busy, symbol: "arrow.clockwise");
    }

    /// 插话（同 Mac 的 DeskMessage.team）：「张三插话」标签 +「10:26 · 对方看到的是客服」，右边气泡和首字头像；media：发的图片、文件
    static Control TeamBubble(string text, string by, string time, bool failed, bool compact, Control? media = null, Control? resend = null)
    {
        var head = Ui.H(6, DeskUi.Tag(by.Length == 0 ? L("插话") : L("%@插话", by), "Accent"), failed ? DeskUi.Tag(L("没发出去"), "Accent", strong: true) : null,
            Ui.Text(failed ? time : L("%@ · 对方看到的是客服", time), 11.5, color: "Text3"));
        var body = Ui.Stack(Orientation.Vertical, 4, Align.End, [head, text.Length > 0 ? Bubble(text, true) : null, media, resend]);
        body.MaxWidth = 560;
        var face = new Border
        {
            Width = 28, Height = 28, CornerRadius = new CornerRadius(14),
            Child = Ui.Text((by.Length > 0 ? by : L("我"))[..1].ToUpperInvariant(), 11, FontWeight.SemiBold, "Accent").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center),
        }.Res(Border.BackgroundProperty, "IconTile");
        return Ui.HTop(9, body.Shrink(), face).HAlign(HorizontalAlignment.Right).Margin(compact ? 24 : 60, 0, 0, 0);
    }

    /// 客服正在回复：右边一个虚线气泡「正在核实信息 ···」，和提问人在企业微信 / 飞书里看到的是同一句
    static Control AiTyping(string working, bool compact)
    {
        var face = Ui.H(7, Ui.Text(working.Length > 0 ? DeskWindow.WorkingText(working) : L("客服回复中"), 12.5, color: "Text2").Trim(), new DeskTypingDots()).Pad(12, 8);
        var dashed = new Rectangle { RadiusX = 12, RadiusY = 12, StrokeThickness = 1, StrokeDashArray = new Avalonia.Collections.AvaloniaList<double> { 4, 3 } }.Res(Shape.StrokeProperty, DeskUi.Hair2);
        var bubble = new Panel { Children = { dashed, face } };
        return Ui.H(9, working.Length > 0 && !compact ? Ui.Text(L("提问人看到同一句"), 11, color: "Text3") : null, bubble, AiAvatar()).HAlign(HorizontalAlignment.Right);
    }
}

/// 工单详情（右栏，同 Mac 的 DeskTicketDetail）：编号 · 类型 + 状态、问题、四步进度（已创建 → 处理中 → 待发版 → 已完成）、
/// 项目卡、处理会话卡（带进度条，点了打开）、一张表（创建人 / 同样反馈 / 项目 / 影响端 / 指派 / 在哪处理 / 告诉提问人）、
/// 排查结论（仅团队可见）、会话反馈、测试报告、进度记录；操作固定在底部（大按钮 + 暂停 / 改指派 / 不处理）
public sealed class DeskTicketDetail : DockPanel
{
    public readonly string Id;
    readonly DeskWindow owner;
    readonly bool closable;
    readonly ScrollViewer scroll = new() { HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
    readonly ContentControl actionsHost = new();
    /// 改指派：客服设置里的指派规则（index 是在 config.assign 里的位置）
    List<(int Index, JsonObject Rule)> rules = [];
    bool busy;

    public DeskTicketDetail(string id, DeskWindow owner, bool closable)
    {
        Id = id;
        this.owner = owner;
        this.closable = closable;
        SetDock(actionsHost, Dock.Bottom);
        Children.Add(actionsHost);
        Children.Add(scroll);
        Update();
        _ = LoadRules();
    }

    string shown = "";

    /// 数据变了才重搭（对话页每来一条消息都会刷新：别把打开着的「改指派」菜单关掉）
    public void Update()
    {
        if (DeskState.Shared.Ticket(Id) is not DeskTicket t) { scroll.Content = null; actionsHost.Content = null; shown = ""; return; }
        var live = t.Session is { } ss ? AppModel.Shared.Session(ss.Key) : null;
        var key = string.Join("|", t.Status, t.Attention, t.AttentionNote, t.UpdatedAt, t.Session?.Key, t.Session?.At, t.Feedback?.At, t.Feedback?.Passed, t.DoneAt,
            t.History.Count, t.Askers.Count, busy, rules.Count, live?.Title, DeskWindow.Stage(t), DateTime.Now.ToString("HH:mm"), Lang.Current);
        if (key == shown) return;
        shown = key;
        var stack = Ui.VFill(0, Head(t));
        if (Cards(t) is { } cards) stack.Children.Add(cards.Margin(16, 0, 16, 4));
        stack.Children.Add(DeskUi.Section(null, DeskUi.KV(InfoRows(t))));
        if (t.Detail.Length > 0)
            stack.Children.Add(DeskUi.Section(L("排查结论 · 仅团队可见"),
                new Border
                {
                    Child = new SelectableTextBlock { Text = t.Detail, TextWrapping = TextWrapping.Wrap, FontSize = Look.Pt(12.3), LineSpacing = 3 }.Res(TextBlock.ForegroundProperty, "Text2"),
                    Padding = new Thickness(10, 8), CornerRadius = new CornerRadius(8),
                }.Res(Border.BackgroundProperty, "Fill05")));
        if (t.Images.Count > 0)
        {
            // 提问人发的截图：建单时自动带上，指派时也交给处理会话
            var shots = Ui.VFill(6);
            foreach (var group in t.Images.GroupBy(i => i.Conv))
                shots.Children.Add(new MessageImages(group.Key, group.Select(i => new ChatImage(i.Ref, null, i.Name)).ToList(), path: DeskMedia.Path));
            stack.Children.Add(DeskUi.Section(L("提问人的截图"), shots));
        }
        if (t.Feedback is { } f)
        {
            stack.Children.Add(DeskUi.Section(L("会话反馈"), Ui.VFill(6,
                f.Cause.Length > 0 ? Ui.Text(L("原因：%@", f.Cause), 12.5, color: "Text2").Wrap() : null,
                f.Change.Length > 0 ? Ui.Text(L("改了什么：%@", f.Change), 12.5, color: "Text2").Wrap() : null,
                f.Tell.Length > 0 ? Ui.Text(L("告知提问人：%@", f.Tell), 12.5, color: "Text2").Wrap() : null)));
            var tests = Ui.VFill(7);
            foreach (var test in f.Tests)
                tests.Children.Add(Ui.HTop(8, Ui.Sym(test.Ok ? "checkmark.circle.fill" : "xmark.circle.fill", 13, test.Ok ? "Added" : "Accent"),
                    Ui.VFill(1, Ui.Text(test.Name, 12.5).Wrap(), test.Result.Length > 0 && test.Result != "通过" ? Ui.Text(test.Result, 11.5, color: "Text3").Wrap() : null).Shrink()));
            if (f.HasReport && t.Session is { } rs)
                tests.Children.Add(new Tap(Ui.Text(L("完整报告 ›"), 12, color: "Accent").Pad(2, 2), () => DeskWindow.OpenSession(rs.Key), 4).Keys("Transparent", "Fill05").HAlign(HorizontalAlignment.Right));
            stack.Children.Add(DeskUi.Section(L("测试报告"), tests, L("%lld / %lld 通过", f.Passed, f.Tests.Count), f.Passed == f.Tests.Count ? "Added" : "Accent"));
        }
        stack.Children.Add(DeskUi.Section(L("进度记录"), History(t), last: true));
        scroll.Content = stack;
        actionsHost.Content = Actions(t);
    }

    Control Head(DeskTicket t)
    {
        var top = Ui.H(6, Ui.Text(string.Join(" · ", new[] { t.Id, t.Kind }.Where(x => x.Length > 0)), 11.5, color: "Text3").Trim().Shrink(), new Spacer(),
            DeskWindow.TicketTag(t, false, headline: true),
            closable ? new Tap(Ui.Sym("xmark", 10, "Text2").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), owner.CloseDetail, 4) { Width = 22, Height = 22 }.Keys("Transparent", "Fill06").Tip(L("关闭")) : null);
        var title = new SelectableTextBlock { Text = t.Title, TextWrapping = TextWrapping.Wrap, FontSize = Look.Pt(16), FontWeight = FontWeight.SemiBold, LineSpacing = 2 };
        var body = Ui.VFill(8, top, title,
            t.NeedsYou && t.AttentionNote.Length > 0 ? Ui.Text(t.AttentionLabel + L("：") + L(t.AttentionNote), 12, color: "Accent").Wrap() : null,
            t.Status == "dropped" ? null : Stepper(t).Margin(0, 8, 0, 0));
        return body.Pad(16, 14, 16, 12);
    }

    /// 四步进度（横排）：已创建 → 处理中 → 待发版 → 已完成；走过的主题色实心勾、当前一圈 + 中间一点、没到的灰圈
    static Control Stepper(DeskTicket t)
    {
        var step = t.Status == "done" ? 4 : t.Status == "review" ? 3 : 2;
        string[] titles = [L("已创建"), L("处理中"), L("待发版"), L("已完成")];
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*,*,*") };
        for (var i = 0; i < 4; i++)
        {
            var done = i + 1 < step || step == 4;
            var current = i + 1 == step && step < 4;
            var lines = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*"), Height = 2, VerticalAlignment = VerticalAlignment.Center };
            var leftLine = new Border();
            var rightLine = new Border();
            if (i > 0) leftLine.Res(Border.BackgroundProperty, i < step ? "Accent" : DeskUi.Hair2);
            if (i < 3) rightLine.Res(Border.BackgroundProperty, i + 1 < step ? "Accent" : DeskUi.Hair2);
            Grid.SetColumn(rightLine, 1);
            lines.Children.Add(leftLine);
            lines.Children.Add(rightLine);
            Control mark;
            if (done)
                mark = new Border { Width = 16, Height = 16, CornerRadius = new CornerRadius(8), Child = Ui.Sym("checkmark", 8, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center) }
                    .Res(Border.BackgroundProperty, "Accent");
            else if (current)
                mark = new Border
                {
                    Width = 16, Height = 16, CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(2),
                    Child = new Border { Width = 6, Height = 6, CornerRadius = new CornerRadius(3), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }.Res(Border.BackgroundProperty, "Accent"),
                }.Res(Border.BackgroundProperty, DeskUi.Panel).Res(Border.BorderBrushProperty, "Accent");
            else
                mark = new Border { Width = 16, Height = 16, CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(2) }
                    .Res(Border.BackgroundProperty, DeskUi.Panel).Res(Border.BorderBrushProperty, DeskUi.Hair2);
            mark.HorizontalAlignment = HorizontalAlignment.Center;
            var top = new Panel { Height = 16, Children = { lines, mark } };
            var label = Ui.Text(titles[i], 11, done || current ? FontWeight.SemiBold : FontWeight.Normal, done || current ? "Text" : "Text2").Trim().HAlign(HorizontalAlignment.Center);
            var cell = Ui.VFill(6, top, label);
            Grid.SetColumn(cell, i);
            grid.Children.Add(cell);
        }
        return grid;
    }

    /// 项目卡、处理会话卡（点了打开；带进度条）；还没开会话时一张说明卡
    Control? Cards(DeskTicket t)
    {
        var stack = Ui.VFill(8);
        if (t.ProjectName.Length > 0)
            stack.Children.Add(Card("folder", t.ProjectName, string.Join(" · ", new[] { t.ProjectMachine, ShortPath(t.ProjectCwd) }.Where(x => x.Length > 0)), null));
        if (t.Session is { Key.Length: > 0 } s)
        {
            var live = AppModel.Shared.Session(s.Key);
            var title = live?.Title is { Length: > 0 } lt ? lt : s.Title.Length > 0 ? s.Title : L("处理会话");
            var detail = string.Join(" · ", new[] { Agents.Info(s.Agent.Length > 0 ? s.Agent : Agents.DefaultId).Name, Progress(t, s) }.Where(x => x.Length > 0));
            stack.Children.Add(Card("terminal", title, detail, () => DeskWindow.OpenSession(s.Key), DeskWindow.Fraction(t), t.Status is "review" or "done").Tip(L("打开处理会话")));
        }
        else if (t.Status == "doing")
            stack.Children.Add(Card("arrow.triangle.branch", t.Attention == "assigning" ? L("正在指派…") : L("还没开处理会话"),
                t.Attention == "assigning" ? L("正在按规则指派、开会话……") : L("自动指派没成：%@", L(t.AttentionNote)), null));
        return stack.Children.Count == 0 ? null : stack;
    }

    static Control Card(string symbol, string title, string detail, Action? open, double? fraction = null, bool done = false)
    {
        var tile = new Border { Width = 28, Height = 28, CornerRadius = new CornerRadius(7), Child = Ui.Sym(symbol, 12, "Accent").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center) }
            .Res(Border.BackgroundProperty, "IconTile");
        var row = Ui.H(10, tile, Ui.VFill(2, Ui.Text(title, 12.5, FontWeight.SemiBold).Trim(), detail.Length > 0 ? Ui.Text(detail, 11, color: "Text2").Trim() : null).Grow(),
            open is null ? null : Ui.Sym("chevron.right", 10, "Text3"));
        var body = Ui.VFill(10, row, fraction is double f ? DeskUi.Progress(f, done) : null).Pad(10, 10);
        var tap = new Tap(body, open, 8) { BorderThickness = new Thickness(1) }.Keys(DeskUi.Content, open is null ? DeskUi.Content : "Fill06");
        if (open is null) tap.Cursor = Cursor.Default;
        tap.Res(Border.BorderBrushProperty, DeskUi.Hair);
        return tap;
    }

    static string ShortPath(string path)
    {
        var parts = path.Split('/', '\\', StringSplitOptions.RemoveEmptyEntries);
        return parts.Length > 2 ? "…/" + string.Join("/", parts[^2..]) : path;
    }

    /// 创建人（客服代为提交 · 10:26）、同样反馈、项目、影响端、指派、在哪处理、告诉提问人
    List<DeskUi.Row2> InfoRows(DeskTicket t)
    {
        var rows = new List<DeskUi.Row2> { new(L("创建人"), L("%@（客服代为提交 · %@）", t.Creator, Format.Clock(t.CreatedAt))) };
        var others = t.Askers.Skip(1).ToList();
        if (others.Count > 0) rows.Add(new(L("同样反馈"), string.Join("、", others.Select(a => a.Name)), Link: true, Action: () => owner.ShowConv(others[0].Conv)));
        if (t.ProjectName.Length > 0) rows.Add(new(L("项目"), string.Join(" · ", new[] { t.ProjectName, t.ProjectMachine }.Where(x => x.Length > 0))));
        if (t.Platform.Length > 0) rows.Add(new(L("影响端"), t.Platform));
        if (t.Session is { Key.Length: > 0 } s)
        {
            // 项目里没有对得上的规则、直接开在项目里的：rule 是项目名
            rows.Add(new(L("指派"), s.Rule.Length > 0 && s.Rule == t.ProjectName ? L("直接开在项目里") : s.Rule.Length == 0 ? L("按规则自动指派") : L("按规则「%@」", L(s.Rule))));
            var place = string.Join(" · ", new[] { s.Project, s.Machine }.Where(x => x.Length > 0));
            if (place.Length > 0) rows.Add(new(L("在哪处理"), place, Dim: true));
        }
        if (t.Plain.Length > 0) rows.Add(new(L("告诉提问人"), t.Plain));
        return rows;
    }

    /// 「处理完成，待发版 · 已用 6 分钟」
    static string Progress(DeskTicket t, DeskSession s)
    {
        var parts = new List<string>
        {
            t.Status switch
            {
                "review" => L("处理完成，待发版"), "done" => L("已完成"), "dropped" => L("不处理"),
                _ => t.Paused ? L("已暂停") : t.NeedsYou ? t.AttentionLabel : DeskWindow.Stage(t) ?? L("处理中"),
            },
        };
        var end = t.Status == "doing" ? DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() : (t.Feedback?.At is > 0 ? t.Feedback.At : t.DoneAt);
        if (s.At > 0 && end > s.At)
        {
            var minutes = Math.Max(1, (long)((end - s.At) / 60_000));
            parts.Add(minutes < 60 ? L("已用 %lld 分钟", minutes) : L("已用 %lld 小时 %lld 分钟", minutes / 60, minutes % 60));
        }
        return string.Join(" · ", parts);
    }

    /// 进度记录：最新的在上，主题色点；没有记录时按状态补几条
    static Control History(DeskTicket t)
    {
        var events = t.History.TakeLast(8).Select(e => (e.Ts, e.Text)).ToList();
        if (events.Count == 0)
        {
            events.Add((t.CreatedAt, L("已创建，已告知%@", t.Creator)));
            if (t.Feedback is { At: > 0 } fb) events.Add((fb.At, L("处理完成，待发版")));
            if (t.DoneAt > 0) events.Add((t.DoneAt, L("已完成")));
        }
        var stack = Ui.VFill(8);
        if (t.Status == "dropped") stack.Children.Add(Ui.Text(L("已标为不处理"), 12.5, color: "Text2"));
        events.Reverse();
        for (var i = 0; i < events.Count; i++)
            stack.Children.Add(Ui.HTop(10, Ui.Dot(6, i == 0 ? "Accent" : DeskUi.Hair2).Margin(0, 5, 0, 0),
                Ui.VFill(1, Ui.Text(events[i].Text, 12.5, color: i == 0 ? "Text" : "Text2").Wrap(), Ui.Text(Format.Clock(events[i].Ts), 11, color: "Text3")).Shrink()));
        if (t.Status == "review" && t.DoneAt == 0)
            stack.Children.Add(Ui.Text(L("发版上线后点「已完成」，客服告诉%@「您之前反馈的问题已经处理好了」", t.Creator), 11, color: "Text3").Wrap());
        return stack;
    }

    /// 操作（固定在底部）：待发版「已发版，标记完成」/ 处理中「打开处理会话 | 标记完成」，下面三格「暂停（或打开会话）/ 改指派 / 不处理」
    Control? Actions(DeskTicket t)
    {
        var key = t.Session?.Key ?? "";
        if (t.Status is not ("doing" or "review") && key.Length == 0) return null;
        var stack = Ui.VFill(6);
        if (t.Status == "review") stack.Children.Add(DeskUi.Button(L("已发版，标记完成"), () => owner.Complete([t.Id]), primary: true, block: true));
        else if (t.Status == "doing")
        {
            // 处理中也能直接标记完成（会话做完了、没再交付时；12-05 反馈：还显示处理中，只能改指派，走不通）
            var row = new Grid { ColumnDefinitions = new ColumnDefinitions(key.Length > 0 ? "*,*" : "*"), ColumnSpacing = 6 };
            var done = DeskUi.Button(L("标记完成"), () => owner.Complete([t.Id]), primary: true, block: true);
            if (key.Length > 0)
            {
                row.Children.Add(DeskUi.Button(L("打开处理会话"), () => DeskWindow.OpenSession(key), block: true));
                Grid.SetColumn(done, 1);
            }
            row.Children.Add(done);
            stack.Children.Add(row);
        }
        else if (key.Length > 0) stack.Children.Add(DeskUi.Button(L("打开处理会话"), () => DeskWindow.OpenSession(key), block: true));
        if (t.Status is "doing" or "review")
        {
            var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*,*"), ColumnSpacing = 6 };
            var first = t.Status == "review"
                ? DeskUi.Button(L("打开会话"), () => DeskWindow.OpenSession(key), block: true, enabled: key.Length > 0)
                : DeskUi.Button(t.Paused ? L("继续") : L("暂停"), () => Pause(t, !t.Paused), block: true, enabled: key.Length > 0 && !busy);
            // 还没开处理会话（自动指派没成功）时叫「开会话处理」（12-03 反馈：要能自动带着问题开新会话）
            var reassign = DeskUi.Button(t.Session is null ? L("开会话处理") : L("改指派"), () => { }, block: true, enabled: !busy).WithMenu(() => ReassignItems(t));
            var drop = DeskUi.Button(L("不处理"), () => Drop(t), block: true);
            Grid.SetColumn(reassign, 1);
            Grid.SetColumn(drop, 2);
            grid.Children.Add(first);
            grid.Children.Add(reassign);
            grid.Children.Add(drop);
            stack.Children.Add(grid);
        }
        return new Border { Child = stack, Padding = new Thickness(16, 12), BorderThickness = new Thickness(0, 1, 0, 0) }
            .Res(Border.BorderBrushProperty, DeskUi.Hair).Res(Border.BackgroundProperty, DeskUi.Panel);
    }

    IEnumerable<Control> ReassignItems(DeskTicket t)
    {
        yield return DeskUi.Note(L("带着工单内容开一个新的处理会话"));
        yield return Ui.Item(L("按指派规则重新开"), () => Reassign(t, null));
        yield return Ui.Item(L("在 VS Code 里打开"), () => Reassign(t, null, true));
        if (rules.Count == 0) { yield return DeskUi.Note(L("客服设置里还没有指派规则")); yield break; }
        yield return DeskUi.Note(L("按这条规则重新开处理会话"));
        foreach (var (index, rule) in rules) yield return Ui.Item(RuleTitle(rule), () => Reassign(t, index));
    }

    /// 「缺陷 · 手机端 → Claude Code · ccpulse · Mac Studio」
    static string RuleTitle(JsonObject rule)
    {
        var when = string.Join(" · ", new[] { rule.Str("kind") ?? "", rule.Str("platform") ?? "" }.Where(x => x.Length > 0));
        var agent = rule.Str("agent") is { Length: > 0 } a ? Agents.Info(a).Name : "Claude Code";
        var project = System.IO.Path.GetFileName((rule.Str("cwd") ?? "").TrimEnd('/', '\\'));
        var machine = rule.Str("machine") ?? "";
        var target = string.Join(" · ", new[] { agent, project, machine.Length == 0 ? L("本机") : L(machine) }.Where(x => x.Length > 0));
        return (when.Length == 0 ? L("其他") : when) + " → " + target;
    }

    async Task LoadRules()
    {
        try
        {
            var config = (await AppModel.Shared.Api.Get("/api/desk/config")).Get("config");
            if (config.Get("assign") is JsonArray list)
                rules = list.Select((r, i) => (i, r as JsonObject)).Where(x => x.Item2 is not null && (x.Item2.Str("cwd") ?? "").Trim().Length > 0)
                    .Select(x => (x.i, x.Item2!)).ToList();
        }
        catch (Exception) { }
        Update();
    }

    async void Reassign(DeskTicket t, int? rule, bool editor = false)
    {
        busy = true;
        Update();
        var body = new JsonObject { ["ticket"] = t.Id };
        if (rule is int r) body["rule"] = r;
        if (editor) body["editor"] = true;
        if (await DeskState.Shared.Post("/api/desk/assign", body))
            AppModel.Shared.Flash(editor ? L("正在 VS Code 里打开处理会话") : rule is null ? L("正在开处理会话") : L("正在按新规则开处理会话"));
        busy = false;
        Update();
    }

    /// 暂停 = 中断处理会话（同会话页的停止）并记成「已暂停」；继续 = 清掉暂停、让会话接着做
    async void Pause(DeskTicket t, bool paused)
    {
        if (t.Session?.Key is not { Length: > 0 } key || busy) return;
        busy = true;
        Update();
        try
        {
            if (paused)
                try { await AppModel.Shared.Api.Post("/api/key", new JsonObject { ["key"] = "esc" }, new Dictionary<string, string> { ["key"] = key }); }
                catch (Exception) { }
            if (!await DeskState.Shared.Post("/api/desk/pause", new JsonObject { ["ticket"] = t.Id, ["paused"] = paused })) return;
            if (paused) AppModel.Shared.Flash(L("已暂停处理会话"));
            else
            {
                AppModel.Shared.Send(key, L("继续处理这张工单。"), []);
                AppModel.Shared.Flash(L("已让处理会话继续"));
            }
        }
        finally { busy = false; Update(); }
    }

    static async void Drop(DeskTicket t)
    {
        if (!await Dialogs.Confirm(L("工单会移到「不处理」，不会告知提问人；处理会话不会被关闭。"), L("不处理"), destructive: true, title: L("不处理这张工单？"))) return;
        await DeskState.Shared.Post("/api/desk/drop", new JsonObject { ["ticket"] = t.Id });
    }
}

/// 标记已完成（设计稿 .panel：浮在右下、400 宽、圆角 14、深阴影）：测试报告一行（「查看 ›」）→ 告知原文（可改）→ 附带版本号 →
/// 告知里加「更新到最新版本」开关 → 取消 / 已完成并告知（Ctrl+Enter）
public sealed class DeskCompletePanel : Panel
{
    readonly List<string> ids;
    readonly Action<bool> done;
    readonly TextBox text, version;
    readonly DeskSwitch hintSwitch;
    readonly TextBlock title, tests, askersLine;
    readonly ContentControl reportHost = new();
    readonly Tap confirm;
    string doneText = "", updateHint = "";
    bool withHint = true, edited, busy, composing;

    public DeskCompletePanel(List<string> ids, Action<bool> done)
    {
        this.ids = ids;
        this.done = done;
        Width = 400;
        title = Ui.Text("", 14, FontWeight.SemiBold);
        tests = Ui.Text("", 12, color: "Text3", lines: 2).Wrap();
        askersLine = Ui.Text("", 12, color: "Text3").Wrap();
        text = new TextBox
        {
            AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 76, FontSize = Look.Pt(12), Padding = new Thickness(0), Background = Brushes.Transparent,
            BorderThickness = new Thickness(0), Classes = { "plain" }, VerticalContentAlignment = VerticalAlignment.Top,
        };
        text.Res(TextBox.ForegroundProperty, "Text2");
        text.TextChanged += (_, _) => { if (!composing) edited = (text.Text ?? "") != Composed; };
        version = new TextBox
        {
            Watermark = L("不附带"), FontSize = Look.Pt(12.5), Padding = new Thickness(0), Background = Brushes.Transparent, BorderThickness = new Thickness(0), Classes = { "plain" },
            TextAlignment = TextAlignment.Right, MinWidth = 120, MaxWidth = 200, HorizontalAlignment = HorizontalAlignment.Right,
            MinHeight = 0, Height = 20, VerticalContentAlignment = VerticalAlignment.Center,
        };
        version.TextChanged += (_, _) => Recompose();
        hintSwitch = new DeskSwitch(true, v => { withHint = v; Recompose(); });
        var cancel = DeskUi.Button(L("取消"), () => done(false), ghost: true).Tip("Esc");
        confirm = DeskUi.Button(L("已完成并告知"), Submit, primary: true).Tip("Ctrl+Enter");
        static Control Field(string label, Control content, bool last = false)
        {
            var row = Ui.H(10, Ui.Text(label, 13, color: "Text3").Trim().Shrink(), new Spacer(8), content).Pad(0, 8);
            return last ? row : DeskUi.BottomRule(row);
        }
        var body = Ui.VFill(0,
            title.Margin(0, 0, 0, 4),
            Ui.VFill(2, Ui.H(4, tests.Shrink(), reportHost), askersLine).Margin(0, 0, 0, 12),
            DeskUi.Frame(text, 8, DeskUi.Field, DeskUi.Hair, new Thickness(8, 6)).Margin(0, 0, 0, 10),
            Field(L("附带版本号"), version),
            Field(L("告知里加「更新到最新版本」"), hintSwitch, last: true),
            Ui.H(8, new Spacer(), cancel, confirm).Margin(0, 12, 0, 0));
        var shadow = new Border { CornerRadius = new CornerRadius(14), IsHitTestVisible = false }.Res(Border.BackgroundProperty, "Surface2");
        void Shade() => shadow.BoxShadow = new BoxShadows(new BoxShadow
        {
            OffsetY = 24, Blur = 60, Spread = -6, Color = Palette.Color(0, shadow.ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark ? 0.55 : 0.22),
        });
        shadow.ActualThemeVariantChanged += (_, _) => Shade();
        Shade();
        Children.Add(shadow);
        // 浅色白底、深色亮一档（深色的卡片色和窗口底色几乎一样，浮在上面看不出边）
        Children.Add(DeskUi.Frame(body, 14, "Surface2", DeskUi.Hair2, new Thickness(16)));
        Update();
        Recompose();
        _ = LoadTexts();
    }

    public void Update()
    {
        var state = DeskState.Shared;
        var tickets = ids.Select(state.Ticket).OfType<DeskTicket>().ToList();
        var askers = tickets.SelectMany(t => t.Askers.Select(a => a.Conv)).Distinct().Count();
        title.Text = L("标记已完成 · %lld 项工单", tickets.Count);
        tests.Text = L("测试报告：%@", string.Join(" · ", tickets.Select(t => t.Feedback is { } f ? L("%@ %lld/%lld 通过", t.Id, f.Passed, f.Tests.Count) : t.Id)));
        askersLine.Text = L("确认已发版上线。客服会经原渠道告诉这 %lld 位提问人：", askers);
        // 「查看 ›」：完整报告在处理会话里（几张就挑一张）
        var reports = tickets.Where(t => t.Feedback is { HasReport: true } && t.Session is not null).ToList();
        if (reports.Count == 0) reportHost.Content = null;
        else
        {
            var link = new Tap(Ui.Text(L("查看 ›"), 12, color: "Accent"), () => { if (reports.Count == 1) DeskWindow.OpenSession(reports[0].Session!.Key); }, 4).Keys("Transparent", "Fill05");
            if (reports.Count > 1) link.WithMenu(() => reports.Select(t => (Control)Ui.Item(L("工单 %@ 测试报告", t.Id), () => DeskWindow.OpenSession(t.Session!.Key))));
            reportHost.Content = link;
        }
        confirm.Opacity = busy || tickets.Count == 0 ? 0.45 : 1;
    }

    /// 按设置里的告知原文 +「更新到最新版本即可。」+ 版本号拼出来（团队可以再改）
    string Composed
    {
        get
        {
            // 12-05 反馈：工单只在内部流转，告诉对方「您之前反馈的「具体问题」，我们已经处理好了……」，不提工单。
            // {问题} 换成这张工单对方的说法（选了几张时留着，值守电脑按每张换）；{更新} 换成更新提示 + 版本号（同 iPhone）
            var hint = withHint ? (updateHint.Length > 0 ? updateHint : L("更新到最新版本即可。")) : "";
            var tail = (version.Text ?? "").Trim() is { Length: > 0 } v ? L("最新版本：%@。", v) : "";
            // 中文句子直接接；英文句子之间空一格
            static string Join(string a, string b) => a.Length == 0 ? b : b.Length == 0 ? a : a + ("。！？；.!?".Contains(a[^1]) ? "" : " ") + b;
            var update = Join(hint, tail);
            var tickets = ids.Select(DeskState.Shared.Ticket).OfType<DeskTicket>().ToList();
            var text = Template(doneText);
            // {处理}：处理会话交付时写的给提问人看的处理结果（12-06 反馈：「可以吧怎么处理的，结果跟用户同步下」）
            if (tickets.Count == 1) text = text.Replace("{问题}", tickets[0].AskText).Replace("{处理}", tickets[0].TellText);
            if (text.Contains("{更新}")) return text.Replace("{更新}", update.Length == 0 ? "" : update + ("。！？".Contains(update[^1]) ? "" : " "));
            return Join(text, update);
        }
    }

    /// 设置里的告知原文；没写或还是老默认（「您反馈的问题已处理。」、12-05 那版没有 {处理} 的）的用新默认
    internal static string Template(string saved) =>
        saved.Length == 0 || OldDefaults.Contains(saved) ? L("您之前反馈的「{问题}」，我们已经处理好了{处理}。{更新}请您再留意，有问题随时反馈。") : saved;
    static readonly string[] OldDefaults = ["您反馈的问题已处理。", "您之前反馈的「{问题}」，我们已经处理好了。{更新}请您再留意，有问题随时反馈。"];

    void Recompose()
    {
        if (edited) return;
        composing = true;
        text.Text = Composed;
        composing = false;
    }

    async Task LoadTexts()
    {
        try
        {
            var config = (await AppModel.Shared.Api.Get("/api/desk/config")).Get("config");
            doneText = config.Str("doneText") ?? "";
            updateHint = config.Str("updateHint") ?? "";
            if (config.Bool("doneUpdateHint") is bool h) { withHint = h; hintSwitch.IsOn = h; }
        }
        catch (Exception) { }
        Recompose();
    }

    public async void Submit()
    {
        if (busy || ids.Count == 0) return;
        busy = true;
        Update();
        var body = new JsonObject
        {
            ["tickets"] = new JsonArray(ids.Select(i => (JsonNode)JsonValue.Create(i)!).ToArray()), ["notify"] = true, ["updateHint"] = withHint,
        };
        if ((text.Text ?? "").Trim() is { Length: > 0 } message) body["text"] = message;
        var ok = await DeskState.Shared.Post("/api/desk/complete", body);
        busy = false;
        Update();
        if (!ok) return;
        AppModel.Shared.Flash(L("已完成，客服正在告知提问人"));
        done(true);
    }
}

/// 创建工单（12-05 反馈：「点击创建工单后，勾选相关聊天记录，自动开新会话创建工单」；同 Mac / iPhone 的 DeskCreateTicketSheet）：
/// 标题（不填用勾选的第一句）、类型（需求 / 缺陷 / 数据 / 体验）、这条对话最近 80 条提问人 / 客服 / 同事的话（默认勾上提问人最近三条）；
/// 「创建并开会话处理」→ /api/desk/to_ticket，值守电脑把勾选的记录（连同截图）整理进工单、按自动指派规则开会话；提问人看不到工单
/// 创建工单（12-05 反馈：点创建工单后勾选相关聊天记录，自动开新会话处理；同 Mac / iPhone DeskCreateTicketSheet）。
/// 12-05 第二版（用户：「太难看了，用苹果的液态玻璃重新设计」）：顶上一块玻璃卡片（半透明底 + 细亮边 + 柔和阴影）放提问人、标题、类型胶囊；
/// 聊天记录排成左右气泡、整条点选（主题色淡底 + 细边 + 圆勾）；底下浮一条玻璃胶囊操作条，记录从它底下滚过去
public static class DeskCreateTicket
{
    static readonly (string Kind, string Symbol)[] Kinds = [("需求", "lightbulb"), ("缺陷", "exclamationmark.triangle"), ("数据", "chart.bar"), ("体验", "hand.raised")];

    /// 玻璃面：Glass 半透明底、GlassEdge 细边、深浅色各一套柔和阴影。阴影单独一层垫在底下（同 SidebarGlass.FloatShadow：
    /// 阴影和内容放在同一个元素上，后画的内容会被吞掉、离屏渲染时还会错位放大）
    static Panel Glass(Control child, double radius, Thickness padding)
    {
        var shadow = new Border { CornerRadius = new CornerRadius(radius), Background = Brushes.Transparent, IsHitTestVisible = false };
        void Shade() => shadow.BoxShadow = shadow.ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark
            ? new BoxShadows(new BoxShadow { OffsetY = 8, Blur = 26, Spread = -6, Color = Palette.Color(0, 0.45) })
            : new BoxShadows(new BoxShadow { OffsetY = 6, Blur = 22, Spread = -6, Color = Palette.Color(0, 0.14) });
        shadow.ActualThemeVariantChanged += (_, _) => Shade();
        Shade();
        var face = new Border { Child = child, CornerRadius = new CornerRadius(radius), BorderThickness = new Thickness(1), Padding = padding }
            .Res(Border.BackgroundProperty, "Glass").Res(Border.BorderBrushProperty, "GlassEdge");
        return new Panel { Children = { shadow, face } };
    }

    /// 建议卡片上的按钮字：客服标了是同一件事、那张还在处理（开着处理会话）就写「补充给 T-xxxx」，否则「一键创建工单」（同 Mac DeskAssignButton）
    public static string AssignLabel(DeskConv conv, DeskItem? item)
    {
        var handoff = item ?? DeskState.Shared.Items(conv.Id).LastOrDefault(i => i.Role == "event" && i.Event == "handoff");
        var same = handoff?.SuggestSame ?? "";
        return same.Length > 0 && DeskState.Shared.OpenTickets(conv).Any(t => t.Id == same && t.Session is not null) ? L("补充给 %@", same) : L("一键创建工单");
    }

    /// fromEvent：从「建议创建工单 / 转同事」点进来的（"" = 最近一条）：先取客服的草稿（标题、类型、说明、相关记录）填好，建成后记到那一条上
    public static async void Open(string convId, DeskWindow owner, string? fromEvent = null)
    {
        if (DeskState.Shared.Conv(convId) is not DeskConv conv) return;
        await DeskState.Shared.LoadConv(convId, false);
        List<DeskItem> Items() => DeskState.Shared.Items(convId)
            .Where(i => i.Role is "user" or "ai" or "team" && (i.Text.Trim().Length > 0 || i.HasMedia)).TakeLast(80).ToList();
        var items = Items();
        var userIds = items.Where(i => i.Role == "user").Select(i => i.Id).ToList();
        var picked = userIds.TakeLast(3).ToHashSet();
        var kind = "需求";
        string draftTitle = "", draftNote = "", draftEvent = "";
        // 交给谁：""= 新建工单；工单号 = 补充给这张还没关闭的工单，发进它原来的处理会话接着做
        // （12-06 反馈：「派单的时候应该显示刚派的单，我让他去处理，这样上下文刚好接住，你这一键派单给我又派个新的」）
        var open = DeskState.Shared.OpenTickets(conv);
        var target = "";
        if (fromEvent is not null)
        {
            try
            {
                var draft = await AppModel.Shared.Api.Get("/api/desk/ticket_draft?conv=" + Uri.EscapeDataString(convId) + "&event=" + Uri.EscapeDataString(fromEvent));
                draftEvent = draft.Str("from") ?? "";
                draftTitle = draft.Str("title") ?? "";
                draftNote = draft.Str("note") ?? "";
                if (draft.Str("kind") is string k && Kinds.Any(x => x.Kind == k)) kind = k;
                // 客服标了是同一件事 / 建议里点名的那张（还开着处理会话）：默认补充给它
                if (draft.Str("target") is { Length: > 0 } t && open.Any(o => o.Id == t && o.Session is not null)) target = t;
                var ids = draft.Arr("picked").Items().Select(n => n?.GetValue<string>() ?? "").Where(id => items.Any(i => i.Id == id)).ToHashSet();
                if (ids.Count > 0) picked = ids;
            }
            catch (Exception) { /* 取不到草稿：照常空着让团队填 */ }
        }
        var busy = false;
        Window? window = null;

        // 顶上的玻璃卡片：提问人、标题输入（胶囊）、类型（四个胶囊）
        var title = new TextBox
        {
            Watermark = L("标题（不填就用勾选的第一句）"), FontSize = Look.Pt(13), Background = Brushes.Transparent, BorderThickness = new Thickness(0),
            Padding = new Thickness(0), Classes = { "plain" }, VerticalContentAlignment = VerticalAlignment.Center, Text = draftTitle,
        };
        var field = Ui.H(8, Ui.Sym("pencil.line", 13, "Text3"), title.Grow()).Pad(14, 0);
        // 说明：交给处理会话的要求，可改（12-05 反馈：提示词我要优化一下）
        var note = new TextBox
        {
            Watermark = L("说明（交给处理会话，可补充要求；不填只带勾选的聊天记录）"), FontSize = Look.Pt(13), Background = Brushes.Transparent,
            BorderThickness = new Thickness(0), Padding = new Thickness(0), Classes = { "plain" }, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap,
            MinHeight = 40, MaxHeight = 120, Text = draftNote,
        };
        var noteField = Ui.HTop(8, Ui.Sym("text.alignleft", 13, "Text3").Margin(0, 2, 0, 0), note.Grow()).Pad(14, 9);
        noteField.CornerRadius = new CornerRadius(14); noteField.BorderThickness = new Thickness(1);
        noteField.Res(Border.BackgroundProperty, "Fill06").Res(Border.BorderBrushProperty, "Fill08");
        field.Height = 38; field.CornerRadius = new CornerRadius(19); field.BorderThickness = new Thickness(1);
        field.Res(Border.BackgroundProperty, "Fill06").Res(Border.BorderBrushProperty, "Fill08");
        title.GotFocus += (_, _) => field.Res(Border.BorderBrushProperty, "AccentEdge40");
        title.LostFocus += (_, _) => field.Res(Border.BorderBrushProperty, "Fill08");
        var kinds = new UniformGrid { Rows = 1, Columns = Kinds.Length };
        void DrawKinds()
        {
            kinds.Children.Clear();
            foreach (var (k, symbol) in Kinds)
            {
                var on = kind == k;
                var face = Ui.H(5, Ui.Sym(symbol, 11.5, on ? "Accent" : "Text2"), Ui.Text(L(k), 12.5, on ? FontWeight.SemiBold : FontWeight.Normal, on ? "Accent" : "Text2").Trim());
                face.HorizontalAlignment = HorizontalAlignment.Center;
                face.VerticalAlignment = VerticalAlignment.Center;
                var chip = new Tap(face, () => { kind = k; DrawKinds(); }, 16) { Height = 32, Margin = new Thickness(3, 0), BorderThickness = new Thickness(1) };
                if (on) { chip.Keys("AccentFill16", "AccentFill20"); chip.Res(Border.BorderBrushProperty, "AccentEdge40"); }
                else { chip.Keys("Fill05", "Fill08", "Fill12"); chip.Res(Border.BorderBrushProperty, "GlassEdge"); }
                kinds.Children.Add(chip);
            }
        }
        DrawKinds();
        var whoSub = Ui.Text("", 11.5, color: "Text2").Trim();
        var who = Ui.V(2, Ui.Text(conv.DisplayName, 14, FontWeight.SemiBold).Trim(), whoSub);
        // 交给：这位提问人还在处理的工单（补充给它）+ 新建工单；选中的染主题色、带勾（同聊天记录的勾）
        var targets = new StackPanel { Spacing = 6, IsVisible = open.Count > 0 };
        Action? retarget = null;
        Control Check(bool on)
        {
            var check = new Border { Width = 20, Height = 20, CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(on ? 0 : 1.3), VerticalAlignment = VerticalAlignment.Center };
            if (on) { check.Res(Border.BackgroundProperty, "Accent"); check.Child = Ui.Sym("checkmark", 10, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center); }
            else check.Res(Border.BorderBrushProperty, "Text3");
            return check;
        }
        void DrawTargets()
        {
            targets.Children.Clear();
            targets.Children.Add(Ui.Text(L("交给"), 11.5, FontWeight.SemiBold, "Text2").Margin(4, 0, 0, 0));
            Control Row(string id, string symbol, string head, string detail, string? badge, bool enabled)
            {
                var on = target == id;
                var line = Ui.H(6, Ui.Sym(symbol, 11, on ? "Accent" : "Text2"), Ui.Text(head, 13, on ? FontWeight.SemiBold : FontWeight.Normal).Trim().Shrink());
                var body = Ui.V(2, line, Ui.Text(detail, 11.5, color: "Text2").Trim());
                var tag = badge is null ? null : Ui.Box(Ui.Text(badge, 11, FontWeight.Medium, "Text2"), new Thickness(7, 2), "Fill08", 9);
                var row = new Tap(Ui.H(11, Check(on), body.Grow().Shrink(), tag).Pad(12, 8), enabled ? () => { target = id; retarget?.Invoke(); } : null, 14) { BorderThickness = new Thickness(1) };
                if (on) { row.Keys("AccentFill10", "AccentFill14"); row.Res(Border.BorderBrushProperty, "AccentEdge40"); }
                else { row.Keys("Fill05", "Fill08"); row.Res(Border.BorderBrushProperty, "Fill08"); }
                row.Opacity = enabled ? 1 : 0.5;
                return row;
            }
            foreach (var t in open)
                targets.Children.Add(Row(t.Id, "arrow.right", L("补充给 %@ · %@", t.Id, t.Title),
                    t.Session is null ? L("还没有处理会话，先在工单详情里开会话处理") : L("发进它原来的处理会话，接着之前的上下文处理"), t.StatusLabel, t.Session is not null));
            targets.Children.Add(Row("", "plus", L("新建工单"), L("按自动指派规则另开一个会话处理"), null, true));
        }
        var card = Glass(Ui.VFill(12, Ui.H(11, DeskWindow.Avatar(conv, 36, dot: false), who.Grow().Shrink()), targets, field, kinds.Margin(-3, 0, -3, 0), noteField), 20, new Thickness(16, 14));

        // 「相关聊天记录」+ 只选提问人的 / 清空
        Tap Link(string text, Action click) { var t = new Tap(Ui.Text(text, 12, FontWeight.Medium, "Accent"), click, 4) { Padding = new Thickness(4, 2) }; t.Keys("Transparent", "Fill06"); return t; }
        Action? redraw = null;
        var onlyUser = Link(L("只选提问人的"), () => { picked = userIds.ToHashSet(); redraw?.Invoke(); });
        var clear = Link(L("清空"), () => { picked.Clear(); redraw?.Invoke(); });
        var head = Ui.H(6, Ui.Text(L("相关聊天记录"), 12, FontWeight.SemiBold, "Text2"), new Spacer(), onlyUser, clear).Pad(8, 14, 4, 6);

        // 聊天记录：提问人在左、客服 / 同事在右；整条可点
        var rows = new StackPanel { Spacing = 8, Margin = new Thickness(0, 0, 10, 84) };
        var scroll = new ScrollViewer { HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, Content = rows, Height = 360 };

        // 底下浮着的玻璃操作条
        var countText = Ui.Text("", 13.5, FontWeight.SemiBold);
        var subText = Ui.Text("", 11, color: "Text2").Trim();
        var go = new Tap(null, null, 19) { Height = 38 };
        go.Keys("Accent", "Accent");
        var bar = Glass(Ui.H(12, Ui.V(1, countText, subText).Grow().Shrink(), go), 26, new Thickness(18, 6, 6, 6));
        bar.VerticalAlignment = VerticalAlignment.Bottom;
        bar.Margin = new Thickness(6, 0, 6, 10);

        void Draw()
        {
            rows.Children.Clear();
            foreach (var item in items)
            {
                var on = picked.Contains(item.Id);
                var mine = item.Role != "user";
                var name = item.Role == "user" ? conv.DisplayName : item.Role == "ai" ? L("客服") : item.By.Length > 0 ? item.By : L("同事");
                var media = string.Join(" · ", new[] { item.Images.Count > 0 ? L("%lld 张图片", item.Images.Count) : "", item.Files.Count > 0 ? L("%lld 个文件", item.Files.Count) : "" }.Where(x => x.Length > 0));
                var bubbleBody = Ui.V(4,
                    item.Text.Trim().Length > 0 ? Ui.Text(item.Text.Trim(), 13, color: mine ? "Text2" : "Text", lines: 5).Wrap() : null,
                    media.Length > 0 ? Ui.H(4, Ui.Sym(item.Images.Count > 0 ? "photo" : "doc.text", 11, "Text2"), Ui.Text(media, 11.5, color: "Text2")) : null);
                var bubble = Ui.Box(bubbleBody, new Thickness(12, 8), mine ? "Fill05" : "Fill08", 14);
                bubble.HorizontalAlignment = mine ? HorizontalAlignment.Right : HorizontalAlignment.Left;
                var meta = Ui.H(5, Ui.Text(name, 11, FontWeight.Medium, "Text2"), Ui.Text(Format.Clock(item.Ts), 11, color: "Text3"));
                meta.HorizontalAlignment = mine ? HorizontalAlignment.Right : HorizontalAlignment.Left;
                var check = new Border { Width = 20, Height = 20, CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(on ? 0 : 1.3), VerticalAlignment = VerticalAlignment.Center };
                if (on) { check.Res(Border.BackgroundProperty, "Accent"); check.Child = Ui.Sym("checkmark", 10, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center); }
                else check.Res(Border.BorderBrushProperty, "Text3");
                var body = new StackPanel { Spacing = 4, Children = { meta, bubble } };
                var row = new Tap(Ui.H(12, check, body.Grow()).Pad(10, 8), () => { if (!picked.Remove(item.Id)) picked.Add(item.Id); Draw(); }, 16) { BorderThickness = new Thickness(1) };
                if (on) { row.Keys("AccentFill10", "AccentFill14"); row.Res(Border.BorderBrushProperty, "AccentEdge40"); }
                else { row.Keys("Transparent", "Fill05"); row.BorderBrush = Brushes.Transparent; }
                rows.Children.Add(row);
            }
            if (items.Count == 0) rows.Children.Add(Ui.Text(L("这条对话还没有可勾选的聊天记录"), 12.5, color: "Text3").HAlign(HorizontalAlignment.Center).Margin(0, 30, 0, 0));
            var chosen = items.Where(i => picked.Contains(i.Id)).ToList();
            var shots = chosen.Sum(i => i.Images.Count);
            var follow = target.Length > 0;
            countText.Text = chosen.Count == 0 ? L("先勾选相关聊天记录") : L("已选 %lld 条", chosen.Count);
            subText.Text = shots > 0 ? L("含 %lld 张截图，一并交给处理会话", shots) : follow ? L("连同说明发进原来的处理会话") : L("整理进工单，交给处理会话");
            var enabled = (chosen.Count > 0 || (follow && (note.Text ?? "").Trim().Length > 0)) && !busy && DeskState.Shared.Online;
            go.Opacity = enabled ? 1 : 0.42; go.IsHitTestVisible = enabled;
            var allUsers = userIds.Count > 0 && picked.SetEquals(userIds);
            onlyUser.Opacity = allUsers || userIds.Count == 0 ? 0.4 : 1; onlyUser.IsHitTestVisible = !allUsers && userIds.Count > 0;
            clear.Opacity = picked.Count == 0 ? 0.4 : 1; clear.IsHitTestVisible = picked.Count > 0;
        }
        go.Click = async () =>
        {
            if (busy || go.Opacity < 1) return;
            busy = true; Draw();
            var ids = items.Select(i => i.Id).Where(picked.Contains).ToList();
            var ok = target.Length > 0
                ? await DeskState.Shared.FollowUp(convId, target, draftEvent.Length > 0 ? draftEvent : null, ids, (note.Text ?? "").Trim())
                : await DeskState.Shared.ToTicket(convId, draftEvent.Length > 0 ? draftEvent : null, ids, (title.Text ?? "").Trim(), kind, (note.Text ?? "").Trim());
            busy = false; Draw();
            if (ok) window?.Close();
        };
        // 选了补充给哪张：标题、类型收起来（沿用那张工单的），说明、按钮、窗口标题跟着换
        void Retarget()
        {
            var follow = target.Length > 0;
            field.IsVisible = kinds.IsVisible = !follow;
            whoSub.Text = follow ? L("补充给原来的处理会话 · 提问人看不到工单") : L("建成后按自动指派规则开会话处理 · 提问人看不到工单");
            go.Child = Ui.H(6, Ui.Sym(follow ? "arrow.right" : "paperplane", 12.5, "White"),
                Ui.Text(follow ? L("补充给 %@", target) : L("创建并开会话处理"), 13, FontWeight.SemiBold, "White")).Pad(18, 0);
            if (window is not null) window.Title = follow ? L("补充给工单") : L("创建工单");
            DrawTargets();
            Draw();
        }
        retarget = Retarget;
        note.TextChanged += (_, _) => Draw();
        redraw = Draw;
        Retarget();
        var list = new Panel { Children = { scroll, bar } };
        var stack = Ui.VFill(0, card, head, list);
        window = Dialog.Make(stack.Pad(14, 6, 14, 4), 600, target.Length > 0 ? L("补充给工单") : L("创建工单"));
        window.Res(Window.BackgroundProperty, DeskUi.Content);
        window.KeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) window.Close();
            else if (e.Key == Key.Enter && e.KeyModifiers.HasFlag(KeyModifiers.Control)) go.Click?.Invoke();
        };
        Dialog.Show(window);
        Dispatcher.UIThread.Post(() => scroll.ScrollToEnd(), DispatcherPriority.Background);
    }
}
