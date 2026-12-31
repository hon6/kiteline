using System.ComponentModel;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 一个会话的对话页（同 Mac 版 ChatView）：内容最宽 880 居中，消息少时贴底；上面「查看更早的消息」；
/// 贴着底部时新消息跟着滚下去，往上翻着看时底部冒「新消息 ↓」；底下是任务进展条、确认卡片和输入区
public sealed class ChatView : Grid
{
    public string Key { get; }
    public Guid Pane { get; set; }
    readonly AppModel model = AppModel.Shared;
    readonly ChatStore chat;
    readonly ScrollViewer scroll;
    readonly StackPanel list = new();
    bool skeletonShown;
    readonly Border header = new() { HorizontalAlignment = HorizontalAlignment.Stretch };
    readonly Panel working = new();
    readonly Border content;
    readonly StackPanel deck = new() { Spacing = 8 };
    readonly Composer composer;
    readonly Border newPill;
    /// 输入框上方的任务进展条（见 StageStrip）、它上面的目标条（见 GoalStrip）
    readonly StageStrip stageStrip = new();
    readonly GoalStrip goalStrip = new();
    /// 额度用完停下：几点恢复后自动继续 / 现在继续 / 交给别家 agent（见 LimitStrip）
    readonly LimitStrip limitStrip = new();
    /// 排队的消息（见 QueueStrip）：在任务进展条上面
    readonly QueueStrip queueStrip = new();
    /// 会话浏览器的小窗 / 放大画面（见 BrowserViews.cs）
    readonly BrowserDock browserDock;
    /// 顶上浮着的提示「当前会话支持后台托管 Claude」（见 HostedSetup.Tip）
    readonly Border hostedTip = new() { VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(14, 8, 14, 0) };
    string? hostedSignature;
    readonly Dictionary<string, (ChatRow Row, Control View)> views = new();
    readonly List<Control> order = [];
    Control? promptCard;
    string? promptSignature;
    double lastWidth;
    bool stick = true;
    bool pending;
    double lastExtent;
    string? lastRowId;
    /// 最多显示最后多少行（int.MaxValue = 全显示）。会话开着一直往下聊，行只增不减，几百上千行每来一点内容都要整列重排，
    /// 越聊越卡（11-10 反馈，同 Mac 版）。更早的点「查看更早的消息」先在本地展开；回到底部来了新消息时收回
    const int ShownRows = 100;
    int limit = ShownRows;
    /// 最近一次「人在滚对话」的时间（滚轮 / 触控板、按住拖动、翻页键）：位置变了但没人在滚，是系统挪的（见 Scrolled）
    long lastInput;

    public ChatView(string key)
    {
        Key = key;
        chat = model.Chat(key);
        browserDock = new BrowserDock(key);
        RowDefinitions = new RowDefinitions("*,Auto");
        this.Res(BackgroundProperty, "ChatBackground");
        var column = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom };
        column.Children.Add(header);
        column.Children.Add(list);
        column.Children.Add(working);
        column.Children.Add(new Border { Height = 6 });
        content = new Border { Child = column, MaxWidth = 880, Padding = new Thickness(0, 0, 0, 4) };
        scroll = new ScrollViewer
        {
            Content = content,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        };
        scroll.ScrollChanged += Scrolled;
        // 记下真人的滚动操作（事件先经过这里再交给滚动条、内容，已处理的也要）
        scroll.AddHandler(PointerWheelChangedEvent, (_, _) => NoteInput(), RoutingStrategies.Tunnel, true);
        scroll.AddHandler(PointerPressedEvent, (_, _) => NoteInput(), RoutingStrategies.Tunnel, true);
        scroll.AddHandler(PointerMovedEvent, (_, e) => { if (e.GetCurrentPoint(null).Properties.IsLeftButtonPressed) NoteInput(); }, RoutingStrategies.Tunnel, true);
        scroll.AddHandler(KeyDownEvent, (_, e) =>
        {
            if (e.Key is Avalonia.Input.Key.PageUp or Avalonia.Input.Key.PageDown or Avalonia.Input.Key.Home or Avalonia.Input.Key.End or Avalonia.Input.Key.Up or Avalonia.Input.Key.Down or Avalonia.Input.Key.Space) NoteInput();
        }, RoutingStrategies.Tunnel, true);
        scroll.SizeChanged += (_, _) => { content.MinHeight = scroll.Viewport.Height; if (stick) ScrollToEnd(); };
        var area = new Panel { Children = { scroll } };
        newPill = new Border
        {
            IsVisible = false, VerticalAlignment = VerticalAlignment.Bottom, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, 10),
            Child = new Tap(Ui.H(6, Ui.Sym("arrow.down", 12, "Action"), Ui.Text(L("新消息"), 12, FontWeight.SemiBold, "Action")).Pad(14, 8), () => { stick = true; ScrollToEnd(); newPill!.IsVisible = false; }, 16)
                .Keys("GlassSolid", "Fill12"),
            CornerRadius = new CornerRadius(16), BoxShadow = BoxShadows.Parse("0 2 8 0 #1A000000"),
        };
        area.Children.Add(newPill);
        area.Children.Add(hostedTip);
        SetRow(area, 0);
        Children.Add(area);
        composer = new Composer(key)
        {
            OnStop = ConfirmStop, OnCompact = ConfirmCompact,
            OnMode = () => Perform(SessionAction.Mode), OnModel = () => Perform(SessionAction.Model),
            OnTodos = () => Sheets.Show(L("任务清单"), TodoCard.Make(chat.Todos), 420, 480), OnAgents = () => Perform(SessionAction.Agents),
        };
        deck.Children.Add(goalStrip);
        deck.Children.Add(queueStrip);
        deck.Children.Add(stageStrip);
        deck.Children.Add(limitStrip);
        deck.Children.Add(composer);
        var deckBox = new Border { Child = deck, Padding = new Thickness(0, 8, 0, 0) };
        deckBox.Res(Border.BackgroundProperty, "ChatBackground");
        SetRow(deckBox, 1);
        Children.Add(deckBox);
        // agent 在用 Kiteline 的浏览器：右上角浮出实时画面小窗，放大到半个 / 整个会话时盖在对话和输入区上面
        SetRowSpan(browserDock, 2);
        Children.Add(browserDock);

        chat.PropertyChanged += ChatChanged;
        model.PropertyChanged += ModelChanged;
        ChatActions.Requested += External;
        model.Open(key, focus: ChatPanes.Shared.Focused == key);
        _ = model.LoadPastMeta(key);
        if (model.JumpRequests.Remove(key, out var jump)) Dispatcher.UIThread.Post(() => JumpTo(jump), DispatcherPriority.Background);
        Rebuild();
        UpdateSession();
    }

    /// 关掉这个标签（会话不再显示）
    public void Closed()
    {
        chat.PropertyChanged -= ChatChanged;
        model.PropertyChanged -= ModelChanged;
        ChatActions.Requested -= External;
        if (!parked) model.Close(Key);
    }

    /// 所在的那套分屏被切走了（切项目）：这一页留着但不在界面上，按「关了」算（不算在看），来了新内容先不排
    bool parked, stale;
    internal bool Parked => parked;
    public void Park()
    {
        if (parked) return;
        parked = true;
        model.Close(Key);
    }

    /// 切回来了：按「又打开」算（看过的时间、新消息分隔线照旧），藏着期间来过新内容就排一次
    public void Resume()
    {
        if (!parked) return;
        parked = false;
        model.Open(Key, focus: ChatPanes.Shared.Focused == Key);
        if (model.JumpRequests.Remove(Key, out var jump)) Dispatcher.UIThread.Post(() => JumpTo(jump), DispatcherPriority.Background);
        if (stale) { stale = false; Schedule(); }
        UpdateWorking(Session);
        UpdateSession();
    }

    void ChatChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(ChatStore.Loading) && chat.Quiet) return;   // 静默刷新：页面不用跟着排
        if (e.PropertyName is nameof(ChatStore.Revision) or nameof(ChatStore.Loading) or nameof(ChatStore.HasMore) or nameof(ChatStore.Loaded) or nameof(ChatStore.Retrying) or nameof(ChatStore.Failed)) Schedule();
        if (e.PropertyName == nameof(ChatStore.Revision)) UpdateQueue();
        if (e.PropertyName == nameof(ChatStore.TerminalOpen)) UpdateTerminal();
    }

    /// 终端开着时输入框换成终端面板（确认卡片照常在上面）；收起时面板留着不扔，再打开还是那几个标签
    Terminal.TerminalPanel? terminalPanel;
    void UpdateTerminal()
    {
        var open = chat.TerminalOpen && Session?.Can("term") == true;
        composer.IsVisible = !open;
        if (open && terminalPanel is null) deck.Children.Add(terminalPanel = new Terminal.TerminalPanel(Key, chat));
        if (terminalPanel is not null) terminalPanel.IsVisible = open;
    }

    void ModelChanged(object? sender, PropertyChangedEventArgs e)
    {
        // 会话列表一有动静这里就会被叫到（别的会话的状态变了也算）：这一页用到的东西没变就不重排，只换「工作中」那一行
        // （12-02：切项目、切会话组后紧跟着一次列表更新，三列长对话各重排一遍又卡几百毫秒）
        if (e.PropertyName == nameof(AppModel.PastMeta) && Session is null) composer.Update(null);
        if (e.PropertyName == nameof(AppModel.Sessions) && Session is var now && SameAsLaid(now)) { if (!parked) UpdateWorking(now); UpdateSession(); }
        else if (e.PropertyName is nameof(AppModel.Sessions) or nameof(AppModel.Connected) or nameof(AppModel.QuickReplies)) { Schedule(); UpdateSession(); }
        if (e.PropertyName is nameof(AppModel.Sources) or nameof(AppModel.HostedTipOff)) UpdateHostedTip();
    }

    /// 「当前会话支持后台托管」的提示：会话、所在设备的开关、不再提示变了才重画
    void UpdateHostedTip()
    {
        var session = Session;
        var signature = session is null ? "" : $"{session.Hostable}|{model.Sources.FirstOrDefault(s => s.Id == session.SourceId)?.Hosted}|{model.HostedTipOff}|{model.Connected}|{session.HostedIssue?.At}";
        if (signature == hostedSignature) return;
        hostedSignature = signature;
        // 没开后台运行：提示能开；开着却没起来：说原因和办法（两种不会同时出现）
        hostedTip.Child = session is not null && model.Connected
            ? HostedSetup.Tip(session) ?? HostedSetup.IssueTip(session, () => { hostedSignature = null; hostedTip.Child = null; })
            : null;
    }

    void Schedule()
    {
        if (parked) { stale = true; return; }
        if (pending) return;
        pending = true;
        Dispatcher.UIThread.Post(() => { pending = false; Rebuild(); }, DispatcherPriority.Background);
    }

    SessionInfo? Session => model.Session(Key);

    protected override Size ArrangeOverride(Size finalSize)
    {
        var width = Math.Min(finalSize.Width, 880);
        if (Math.Abs(width - lastWidth) > 40 && lastWidth > 0) { lastWidth = width; views.Clear(); Schedule(); }
        else if (lastWidth == 0) lastWidth = width;
        return base.ArrangeOverride(finalSize);
    }

    /// 上一次排的时候，行是按这些算出来的（见 ModelChanged）
    (string? Activity, string Agent, int Revision, int Expanded, double? NewSince)? laid;
    bool SameAsLaid(SessionInfo? session) => laid is { } was && chat.Pending.Count == 0
        && was == (session?.Activity, session?.Agent ?? Agents.DefaultId, chat.Revision, chat.Expanded.Count, chat.NewSince);

    void Rebuild()
    {
        var session = Session;
        var activity = session?.Activity;
        laid = (activity, session?.Agent ?? Agents.DefaultId, chat.Revision, chat.Expanded.Count, chat.NewSince);
        var all = chat.Rows(activity);
        // 只显示最后 limit 行（见 limit）
        var rows = all.Count > limit ? all.GetRange(all.Count - limit, limit) : all;
        // 上面：（本地还有没显示的）查看更早的消息 / 加载中 / 查看更早的消息 / 已是最早的消息
        header.Child = rows.Count < all.Count ? new Tap(Ui.Text(L("查看更早的消息"), 12, color: "Accent").Pad(10), ShowEarlier, 6).HAlign(HorizontalAlignment.Center)
            // 头一回打开（尤其是已结束的会话要从电脑上读记录）：先画几条消息的骨架，别一片空白
            // 没读到、隔一会儿再读的那段时间（Retrying）也画着
            : (chat.Loading || chat.Retrying) && chat.Items.Count == 0 && !chat.Loaded ? Skeleton.Page(SkeletonKind.Messages, L("正在读取对话…"), 4).Margin(16, 6, 16, 0)
            // 试了几次都没读到（会话所在的电脑一直没连上）：写明，给个重试
            : chat.Failed && chat.Items.Count == 0 && !chat.Loaded ? new StackPanel { Spacing = 10, Margin = new Thickness(24), HorizontalAlignment = HorizontalAlignment.Center, Children =
              {
                  Ui.Text(L("对话没有读取到，可能是这个会话所在的电脑还没有连上。"), 12, color: "Text2").HAlign(HorizontalAlignment.Center),
                  new Tap(Ui.Text(L("重试"), 12, color: "Accent").Pad(10), () => model.ReloadHistory(Key), 6).HAlign(HorizontalAlignment.Center),
              } }
            : chat.Loading && !chat.Quiet ? new Spinner(16).Pad(10).HAlign(HorizontalAlignment.Center)
            : chat.HasMore && chat.Loaded ? new Tap(Ui.Text(L("查看更早的消息"), 12, color: "Accent").Pad(10), LoadOlder, 6).HAlign(HorizontalAlignment.Center)
            : chat.Loaded && chat.Items.Count > 0 ? Ui.Text(L("— 已是最早的消息 —"), 11.5, color: "Text2").Pad(10).HAlign(HorizontalAlignment.Center)
            : null;
        // 骨架换成消息时淡入（只在头一回读回来那一下）
        if (header.Child is StackPanel { Children: [_, SkeletonView] }) skeletonShown = true;
        else if (skeletonShown && rows.Count > 0) { skeletonShown = false; list.FadeIn(); }
        var next = new List<Control>(rows.Count);
        var used = new HashSet<string>();
        var agent = session?.Agent ?? Agents.DefaultId;
        foreach (var row in rows)
        {
            used.Add(row.Id);
            if (views.TryGetValue(row.Id, out var cached) && cached.Row.Equals(row)) { next.Add(cached.View); continue; }
            var view = Build(row, agent);
            views[row.Id] = (row, view);
            next.Add(view);
        }
        foreach (var gone in views.Keys.Where(k => !used.Contains(k)).ToList()) views.Remove(gone);
        if (!next.SequenceEqual(order))
        {
            Patch(next);
            order.Clear();
            order.AddRange(next);
        }
        UpdateWorking(session);
        // 对话记录变了（刚加载完、Claude 换了个要确认的工具）：确认卡片跟着换
        UpdateSession();
        // 新消息来了：本来就在底部（或是我刚发的）就跟着滚下去；往上翻着看就只冒「新消息 ↓」
        var last = rows.LastOrDefault()?.Id;
        if (last != lastRowId)
        {
            var mine = rows.LastOrDefault() is PendingRow;
            if (stick || mine)
            {
                stick = true; newPill.IsVisible = false; ScrollToEnd();
                // 看过更早的消息又回到底部了：收回只显示最后 ShownRows 行
                if (limit > ShownRows) { limit = ShownRows; Schedule(); }
            }
            else if (lastRowId is not null) newPill.IsVisible = true;
            lastRowId = last;
        }
    }

    /// 对话列表分成一小组一小组（每组 Chunk 行）挂在 list 下面，只动变了的那几行。
    /// 两层原因（12-14 kl-ubuntu 真窗口 6 列取样）：
    /// 1. 以前一有变化就整列清空再全部挂回去，上百行每行都要脱离、重新挂进界面树再整列重排：占界面线程 52%，50 秒里卡了 32 秒；
    /// 2. 只动变了的行也不够：Avalonia 的合成层在一个容器的子项有任何增删时，会把这个容器的合成子项全部清空再挂回
    ///    （Visual.SynchronizeCompositionChildVisuals 里 compositionChildren.Clear()），并递归遍历每个子树两遍。
    ///    行都直接挂在一个容器下，来一行就要把整列几千个界面元素走两遍；分组后只牵动新行所在那一组。
    /// 外层（组的列表）一变也是整列走一遍，所以组用完时一次补好几个空组，前面空了的组攒多了才清
    const int Chunk = 12, Spares = 8;

    void Patch(List<Control> next)
    {
        var chunks = list.Children.Cast<StackPanel>().ToList();
        var keep = new HashSet<Control>(next);
        int total = 0, drop = 0;
        foreach (var c in chunks) foreach (var kid in c.Children) { total++; if (!keep.Contains(kid)) drop++; }
        // 刚打开、窗口宽度变了整列重画（大半都换了）：整列重新分组
        if (total == 0 || drop > total / 2) { Fill(next); return; }
        foreach (var c in chunks)
            for (var i = c.Children.Count - 1; i >= 0; i--)
                if (!keep.Contains(c.Children[i])) c.Children.RemoveAt(i);
        // 留下的行顺序要和 next 一致（行只会增、删、原地换），对不上就整列重来
        var existing = chunks.SelectMany(c => c.Children).ToList();
        var have = new HashSet<Control>(existing);
        if (!existing.SequenceEqual(next.Where(have.Contains))) { Fill(next); return; }
        // 新行插在它前面那行的后面（同一组）；排到最后一组满了，用下一个空组
        var cur = 0; var at = 0;
        foreach (var c in next)
        {
            if (have.Contains(c)) { cur = chunks.IndexOf((StackPanel)c.Parent!); at = chunks[cur].Children.IndexOf(c) + 1; continue; }
            if (at >= Chunk && at == chunks[cur].Children.Count && chunks.Skip(cur + 1).All(x => x.Children.Count == 0))
            {
                if (cur + 1 >= chunks.Count) { var more = Enumerable.Range(0, Spares).Select(_ => new StackPanel()).ToList(); list.Children.AddRange(more); chunks.AddRange(more); }
                cur++; at = 0;
            }
            chunks[cur].Children.Insert(at++, c);
        }
        // 最前面空了的组（只显示最后 100 行时前面的行陆续挤掉）：攒多了一次清掉
        var empty = chunks.TakeWhile(c => c.Children.Count == 0).Count();
        if (empty > 2 * Spares) list.Children.RemoveRange(0, empty);
    }

    void Fill(List<Control> next)
    {
        foreach (var c in list.Children.Cast<StackPanel>()) c.Children.Clear();
        list.Children.Clear();
        for (var i = 0; i < next.Count; i += Chunk)
        {
            var chunk = new StackPanel();
            chunk.Children.AddRange(next.GetRange(i, Math.Min(Chunk, next.Count - i)));
            list.Children.Add(chunk);
        }
        for (var i = 0; i < Spares; i++) list.Children.Add(new StackPanel());
    }

    /// 自测：界面上的行和该显示的行是不是一一对上（分组挂的，见 Patch）
    internal string SelfTestOrder()
    {
        var shown = list.Children.SelectMany(c => ((Panel)c).Children).ToList();
        var want = chat.Rows(Session?.Activity);
        var expect = want.Count > limit ? want.GetRange(want.Count - limit, limit) : want;
        var ids = expect.Select(r => views.TryGetValue(r.Id, out var v) ? v.View : null).ToList();
        return $"{Key[..Math.Min(8, Key.Length)]}：显示 {shown.Count} 行、应显示 {expect.Count} 行，{(shown.SequenceEqual(ids!) ? "顺序一致" : "不一致")}，分 {list.Children.Count} 组";
    }

    /// 显示了几行（自测用）
    int ShownCount => list.Children.Sum(c => ((Panel)c).Children.Count);

    Control Build(ChatRow row, string agent) => RowView(Key, row, agent, lastWidth > 0 ? lastWidth : 880, OpenLink);

    /// 一行记录画成什么（对话页、子 agent 的完整记录共用）
    public static Control RowView(string key, ChatRow row, string agent, double width, Action<string> openLink)
    {
        switch (row)
        {
            case SeparatorRow s:
                // 同微信：时间居中、浅灰小字（上面多空一点，和上一段对话分开）
                return Ui.Text(s.Text, 12, color: "Text2").HAlign(HorizontalAlignment.Center).Margin(0, 16, 0, 0);
            case NewMarkerRow:
                var marker = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto,*"), Margin = new Thickness(40, 20, 40, 4) };
                var left = Ui.Rule(); var right = Ui.Rule();
                var label = Ui.Text(L("以下是新消息"), 11.5, color: "Accent").Margin(8, 0, 8, 0);
                Grid.SetColumn(left, 0); Grid.SetColumn(label, 1); Grid.SetColumn(right, 2);
                left.VerticalAlignment = VerticalAlignment.Center; right.VerticalAlignment = VerticalAlignment.Center;
                marker.Children.Add(left); marker.Children.Add(label); marker.Children.Add(right);
                return marker;
            case UserRow u:
                // Kiteline 送进来的会话群消息：画成一张群消息卡片（不显示给 agent 看的群说明、回复方法）
                if (GroupText.Parse(u.Item.Text) is { } inbound) return GroupCards.Inbound(key, u.Item, inbound);
                return new MessageRow(true, u.First, u.Item.Ts, UserMessage.Make(key, u.Item, u.First), agent, width,
                    translate: FileLinks.SplitAttached(u.Item.Text ?? "").Item1 is { } said && !string.IsNullOrWhiteSpace(said) ? (said, u.Item.Id) : null);
            case BotRow b:
                Control body = b.Item.Peer is not null ? PeerCard.Make(key, b.Item) : b.Item.T switch
                {
                    "agent_image" => AgentImageMessage.Make(key, b.Item, b.First, openLink),
                    "agent_page" => AgentPageMessage.Make(key, b.Item, b.First, openLink),
                    "agent_todo" => AgentTodoMessage.Make(key, b.Item, b.First),
                    "agent_key" => AgentKeyMessage.Make(key, b.Item, b.First),
                    "group_say" => GroupCards.Say(key, b.Item, b.First),
                    "tool" => TodoCard.Make(b.Item.Input.Arr("todos").Items().ToList()),
                    _ => BotText.Make(key, b.Item, b.First, openLink),
                };
                return new MessageRow(false, b.First, b.Item.Ts, body, agent, width, b.Item.T == "text" ? (b.Item.Text ?? "", b.Item.Id) : null, key,
                    translate: b.Item.Peer is null && b.Item.T == "text" && !Translator.Skips(b.Item.Id) && !string.IsNullOrWhiteSpace(b.Item.Text) ? (b.Item.Text!, b.Item.Id) : null);
            case StepsRow st:
                return new MessageRow(false, st.First, st.Steps.LastOrDefault()?.Item.Ts, StepsCard.Make(key, st), agent, width, key: key);
            case Kiteline.Model.EventRow e:
                return Views.EventRow.Make(key, e.Item);
            case PendingRow p:
                return new MessageRow(true, p.First, null, PendingMessage.Make(key, p.Pending, p.First), agent, width);
        }
        return new Panel();
    }

    /// 正在工作：小纸鸢 + 状态词 + 用时 · 在做什么（同 Mac 版 WorkingView）；很久没动静变红
    void UpdateWorking(SessionInfo? session)
    {
        if (session is not { IsBusy: true } || !model.Connected) { working.Children.Clear(); return; }
        var since = (chat.TurnStart ?? session.UpdatedAt ?? Format.NowMs) / 1000;
        // 还是这一轮：原来那行接着用，只换会话（「在做什么」）。以前每次会话状态一来就扔掉重建（一次更新要来两三回），小纸鸢动画也跟着重起
        if (working.Children is [WorkingView shown] && shown.Reuse(since, session)) return;
        working.Children.Clear();
        working.Children.Add(new WorkingView(since, session));
    }

    void UpdateQueue()
    {
        if (model.Connected) queueStrip.Update(Key, chat, Session);
        else queueStrip.IsVisible = false;
    }

    /// 会话状态变了：确认卡片、输入区
    void UpdateSession()
    {
        var session = Session;
        composer.Update(session);
        goalStrip.Update(Key, model.Connected ? session?.Goal : null);
        // 只知道在调哪个工具的（任务阶段技能关着）不放进展条：对话里本来就看得到，只在会话列表上标（12-11 反馈：多余、占高度）
        stageStrip.Update(model.Connected && session?.LiveStage is { Doing: false } live ? live : null, Bounds.Height);
        limitStrip.Update(model.Connected ? session : null);
        UpdateQueue();
        UpdateHostedTip();
        browserDock.Update(session);
        var prompt = session is null ? "" : PromptCard.Current(Key, chat);
        var signature = prompt + "|" + chat.AnsweredPrompt;
        if (signature == promptSignature && (promptCard is not null) == (prompt.Length > 0 && chat.AnsweredPrompt != prompt)) { UpdateWorking(session); return; }
        promptSignature = signature;
        if (promptCard is not null) deck.Children.Remove(promptCard);
        var cap = ChatPanes.Shared.Count > 1 && Bounds.Height > 0 ? Math.Max(48, Bounds.Height * 0.7 - 210) : double.PositiveInfinity;
        promptCard = session is null ? null : PromptCard.Make(session, chat, cap);
        if (promptCard is not null) deck.Children.Insert(deck.Children.IndexOf(stageStrip) + 1, promptCard);   // 进展条在最上面
        UpdateWorking(session);
    }

    void Scrolled(object? sender, ScrollChangedEventArgs e)
    {
        var distance = scroll.Extent.Height - scroll.Offset.Y - scroll.Viewport.Height;
        if (Math.Abs(scroll.Extent.Height - lastExtent) > 0.5)
        {
            // 内容高度变了 = 来了新内容：贴底的跟着滚到底
            lastExtent = scroll.Extent.Height;
            if (stick && distance > 1) ScrollToEnd();
        }
        else if (Environment.TickCount64 - lastInput < 800)
        {
            // 位置变了、刚有人在滚 = 你在翻：离底部 160 以内算贴底
            stick = distance < 160;
            if (stick) newPill.IsVisible = false;
        }
        else if (stick && distance > 1)
        {
            // 位置变了但没人在滚：显示器关了再开、窗口被系统挪屏改了大小。以前一律当成你往上翻了，
            // 从此不再贴底、停在半截甚至最上面（11-10 在 Mac 上遇到，同一套写法）。贴着底的拉回底部
            ScrollToEnd();
        }
    }

    void NoteInput() => lastInput = Environment.TickCount64;

    /// 自测：对话区离顶 / 离底多远、显示了几行
    internal string SelfTestScroll() =>
        $"离顶 {(int)scroll.Offset.Y}，离底 {(int)(scroll.Extent.Height - scroll.Offset.Y - scroll.Viewport.Height)}，内容高 {(int)scroll.Extent.Height}，可视高 {(int)scroll.Viewport.Height}，显示 {ShownCount} 行";

    /// 自测：把对话区滚到某处（top / bottom / 离顶多少）；user = 当成人在滚，不带 = 系统挪的位置
    internal void SelfTestScrollTo(string where, bool user)
    {
        if (user) NoteInput();
        var max = Math.Max(0, scroll.Extent.Height - scroll.Viewport.Height);
        scroll.Offset = new Vector(0, where == "top" ? 0 : where == "bottom" ? max : Math.Min(max, double.Parse(where)));
    }

    /// 本地展开更早的一截（见 limit）：展开完停在原来看的那条上，不跳走
    void ShowEarlier()
    {
        stick = false;
        var before = scroll.Extent.Height - scroll.Offset.Y;
        limit = limit > int.MaxValue - ShownRows ? int.MaxValue : limit + ShownRows;
        Rebuild();
        Dispatcher.UIThread.Post(() => scroll.Offset = new Vector(0, Math.Max(0, scroll.Extent.Height - before)), DispatcherPriority.Background);
    }

    void ScrollToEnd() => Dispatcher.UIThread.Post(() => scroll.Offset = new Vector(0, Math.Max(0, scroll.Extent.Height - scroll.Viewport.Height)), DispatcherPriority.Background);

    async void LoadOlder()
    {
        // 加载更早的消息：加载完停在原来看的那条上，不跳走
        stick = false;
        limit = int.MaxValue;
        var before = scroll.Extent.Height - scroll.Offset.Y;
        await model.LoadHistory(Key, older: true);
        Dispatcher.UIThread.Post(() => scroll.Offset = new Vector(0, Math.Max(0, scroll.Extent.Height - before)), DispatcherPriority.Background);
    }

    /// 搜索结果、待办出处：滚到那条（还没加载到就往前翻页找）
    async void JumpTo(string target)
    {
        stick = false;
        if (limit != int.MaxValue) { limit = int.MaxValue; Rebuild(); }   // 要找的那条可能在只显示的最后 limit 行之前
        for (var i = 0; i < 12; i++)
        {
            var row = chat.Rows(Session?.Activity).FirstOrDefault(r => r.Contains(target));
            if (row is not null && views.TryGetValue(row.Id, out var v))
            {
                Dispatcher.UIThread.Post(() => v.View.BringIntoView(), DispatcherPriority.Background);
                return;
            }
            if (!chat.HasMore) break;
            await model.LoadHistory(Key, older: true);
            Rebuild();
        }
        model.Flash(L("未找到此消息（可能尚未加载）"));
    }

    /// 消息里的链接：网址照常用浏览器开；文件（Claude 常写成 [README.md](README.md)、`~/Desktop/报价单.xlsx`）：
    /// 项目目录里的代码、文本打开文件页；目录外的（Claude 常放桌面）和办公文档、图片用默认的程序打开（见 FileOpen）
    void OpenLink(string url)
    {
        if (url.StartsWith("http://") || url.StartsWith("https://")) { Links.Open(url); return; }
        var raw = FileLinks.PathOf(url) ?? Uri.UnescapeDataString(url.Split('#')[0]);
        var path = FileLinks.StripLine(raw);
        if (path.Length == 0) return;
        var cwd = Session?.Cwd ?? (model.PastMeta.TryGetValue(Key, out var past) ? past.Cwd : null);
        string? inProject = null;
        if (!FileLinks.IsAbsolute(path)) inProject = path.StartsWith("./") ? path[2..] : path;
        else if (cwd is { Length: > 0 } && path.StartsWith(cwd.TrimEnd('/', '\\') + (path.Contains('\\') ? "\\" : "/"))) inProject = path[(cwd.TrimEnd('/', '\\').Length + 1)..];
        if (inProject is { Length: > 0 } && !inProject.StartsWith("../") && !FileLinks.DocumentExtensions.Contains(FileLinks.Ext(path)))
            ChatSheets.File(Key, inProject);
        else
            FileOpen.Open(Key, path);
    }

    void External(string key, SessionAction action)
    {
        if (key == Key) Perform(action);
    }

    public void Perform(SessionAction action)
    {
        switch (action)
        {
            case SessionAction.Stop: ConfirmStop(); break;
            case SessionAction.Compact: ConfirmCompact(); break;
            case SessionAction.Bottom: stick = true; ScrollToEnd(); break;
            case SessionAction.Files: ChatSheets.Files(Key); break;
            case SessionAction.Changes: ChatSheets.Changes(Key); break;
            case SessionAction.Tests: ChatSheets.Tests(Key); break;
            case SessionAction.Agents: ChatSheets.Agents(Key); break;
            case SessionAction.Search: ChatSheets.Search(Key, JumpTo); break;
            case SessionAction.Info: ChatSheets.Info(Key); break;
            case SessionAction.Terminal: chat.TerminalOpen = !chat.TerminalOpen; break;
            case SessionAction.Mode: ChatSheets.Mode(Key); break;
            case SessionAction.Model: ChatSheets.Model(Key); break;
            case SessionAction.Goal: GoalSheet.Open(Key); break;
            case SessionAction.NewTask:
                if (model.Session(Key) is { } s) MainModel.Shared.NewTask(s);
                break;
        }
    }

    async void ConfirmStop()
    {
        var s = Session;
        var message = s?.IsClaude ?? true
            ? L("中断 Claude 等同于在 Claude Code 中按 Esc：Claude 将停在当前步骤（正在执行的命令也会终止），之后可继续对话")
            : L("中断 %@：将停在当前步骤（正在执行的命令也会终止），之后可继续对话", s!.Speaker);
        if (await Dialogs.Confirm(message, L("中断"), destructive: true))
            await model.Press(Key, "esc", L("已中断（等同于按 Esc）"));
    }

    async void ConfirmCompact()
    {
        if (await Dialogs.Confirm(L("压缩上下文等同于在 Claude Code 中输入 /compact：将此前的对话总结为摘要以释放空间，部分细节可能丢失"), L("压缩上下文")))
            model.Send(Key, "/compact", []);
    }
}

/// 正在工作那一行（同 Mac 版 WorkingView）：随风晃的小纸鸢 + 状态词（每 5 秒换一个）+ (用时 · 正在做什么)；20 分钟没动静变红
public sealed class WorkingView : Panel
{
    static readonly string[] Verbs = ["Accomplishing", "Actualizing", "Baking", "Booping", "Brewing", "Calculating", "Cerebrating", "Churning",
        "Clauding", "Coalescing", "Cogitating", "Combobulating", "Concocting", "Considering", "Contemplating", "Cooking", "Crafting", "Crunching",
        "Deciphering", "Deliberating", "Discombobulating", "Doing", "Elucidating", "Enchanting", "Envisioning", "Finagling", "Flibbertigibbeting",
        "Forging", "Frolicking", "Generating", "Germinating", "Hatching", "Herding", "Honking", "Ideating", "Imagining", "Incubating", "Inferring",
        "Manifesting", "Marinating", "Meandering", "Moseying", "Mulling", "Mustering", "Noodling", "Percolating", "Perusing", "Philosophizing",
        "Pondering", "Processing", "Puttering", "Puzzling", "Reticulating", "Ruminating", "Schlepping", "Shimmying", "Simmering", "Smooshing",
        "Spelunking", "Spinning", "Stewing", "Sussing", "Synthesizing", "Thinking", "Tinkering", "Transmuting", "Unfurling", "Unraveling", "Vibing",
        "Wandering", "Whirring", "Wibbling", "Working", "Wrangling"];

    readonly double since;
    SessionInfo session;
    readonly bool stuck;
    readonly TextBlock verb, detail;
    DispatcherTimer? timer;

    public WorkingView(double since, SessionInfo session)
    {
        this.since = since;
        this.session = session;
        MinHeight = ChatType.Size * 1.85;
        // 和气泡左边对齐（24 边距 + 30 头像 + 10 间隔）
        Margin = new Thickness(64, 4, 24, 8);
        var stuck = Stuck(session);
        this.stuck = stuck >= 20;
        if (stuck >= 20)
        {
            var quiet = stuck >= 120 ? L("%@ 小时", stuck / 60) : L("%@ 分钟", stuck);
            var text = new RichText([new MdSpan(L("可能停滞：")), new MdSpan(quiet, Bold: true),
                new MdSpan(L("无新进展") + (session.ActivityText is string a ? L("（正在 %@）", a) : ""))], ChatType.Size, color: "Removed");
            Children.Add(Ui.H(6, Ui.Sym("exclamationmark.triangle.fill", ChatType.Size, "Removed"), text.Shrink()));
            verb = detail = new TextBlock();
            return;
        }
        verb = Ui.Text("", ChatType.Size, color: "Accent");
        detail = Ui.Text("", ChatType.Size, color: "Text2").Shrink();
        Children.Add(Ui.H(6, new KiteSpinner(ChatType.Size * 1.25).Width(18), verb, detail));
        Tick();
    }

    static int Stuck(SessionInfo session) => session.UpdatedAt is double u ? (int)((Format.NowMs - u) / 60000) : 0;

    /// 同一轮、也都没停滞：换上新的会话状态接着用（见 ChatView.UpdateWorking）
    public bool Reuse(double since, SessionInfo now)
    {
        if (since != this.since || stuck || Stuck(now) >= 20) return false;
        session = now;
        Tick();
        return true;
    }

    void Tick()
    {
        var elapsed = Math.Max(0, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0 - since);
        // 状态词每 5 秒换一个；同一轮里顺序固定（按开始时间取种子）
        var seed = unchecked((long)since * 2654435761L);
        var index = (int)(Math.Abs(unchecked(seed + (long)(elapsed / 5) * 40503L)) % Verbs.Length);
        verb.Text = Verbs[index] + "…";
        detail.Text = $"({Format.Duration((int)elapsed)}{(session.ActivityText is string a ? " · " + a : "")})";
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        timer = new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Background, (_, _) => Tick());
        timer.Start();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e) { base.OnDetachedFromVisualTree(e); timer?.Stop(); }
}

/// 确认框（同 Mac 的 confirmationDialog）
public static class Dialogs
{
    /// title 给了就是加粗的一行标题，message 是下面的说明（同 Mac 的 NSAlert）
    public static Task<bool> Confirm(string message, string confirm, bool destructive = false, string? title = null)
    {
        var done = new TaskCompletionSource<bool>();
        // 标题（有的话）在统一的标题栏里（同别的弹窗）
        Control text = Ui.Text(message, 13, lines: 0).Wrap();
        Window? window = null;
        var ok = PromptCard.CardButton(confirm, !destructive, () => { done.TrySetResult(true); window?.Close(); }, destructive ? "Removed" : null);
        var cancel = PromptCard.CardButton(L("取消"), false, () => { done.TrySetResult(false); window?.Close(); });
        var stack = new StackPanel { Spacing = 16, Children = { text, new ButtonPair(cancel, ok) } };
        window = new Window
        {
            Width = 420, SizeToContent = SizeToContent.Height, CanResize = true, MinWidth = 320, MinHeight = 120, ShowInTaskbar = false, Title = title ?? "",
            WindowStartupLocation = WindowStartupLocation.CenterOwner, FontFamily = Look.Family,
        };
        window.Content = Dialog.WithTitleBar(window, stack.Pad(20, 4, 20, 20));
        window.Res(Window.BackgroundProperty, "Sheet");
        Dialog.Chromeless(window, titleBar: true);
        window.Closed += (_, _) => done.TrySetResult(false);
        // 对着发起它的那一块会话正中（同别的弹窗）；按住空白处能拖走、拖边能改大小；记成最近的弹窗（自测能截）
        Dialog.Show(window, modal: true);
        return done.Task;
    }

    /// 三选一（同 Mac 关有改动的文件时的 NSAlert）：→ 1 = primary（保存）、2 = secondary（不保存，红字）、0 = 取消
    public static Task<int> Choose(string message, string primary, string secondary)
    {
        var done = new TaskCompletionSource<int>();
        Window? window = null;
        void Pick(int n) { done.TrySetResult(n); window?.Close(); }
        var buttons = new Grid { ColumnDefinitions = new ColumnDefinitions("*,10,*,10,*") };
        var no = PromptCard.CardButton(secondary, false, () => Pick(2), "Removed");
        var cancel = PromptCard.CardButton(L("取消"), false, () => Pick(0));
        var ok = PromptCard.CardButton(primary, true, () => Pick(1));
        Grid.SetColumn(no, 0); Grid.SetColumn(cancel, 2); Grid.SetColumn(ok, 4);
        buttons.Children.Add(no); buttons.Children.Add(cancel); buttons.Children.Add(ok);
        var stack = new StackPanel { Spacing = 16, Children = { Ui.Text(message, 13, lines: 0).Wrap(), buttons } };
        window = new Window
        {
            Width = 460, SizeToContent = SizeToContent.Height, CanResize = true, MinWidth = 360, MinHeight = 120, ShowInTaskbar = false, Title = "",
            WindowStartupLocation = WindowStartupLocation.CenterOwner, FontFamily = Look.Family,
        };
        window.Content = Dialog.WithTitleBar(window, stack.Pad(20, 4, 20, 20));
        window.Res(Window.BackgroundProperty, "Sheet");
        Dialog.Chromeless(window, titleBar: true);
        window.Closed += (_, _) => done.TrySetResult(0);
        Dialog.Show(window, modal: true);
        return done.Task;
    }
}
