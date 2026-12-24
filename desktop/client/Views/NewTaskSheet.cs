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
using Kiteline.Net;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 「新任务」（同 Mac 版 NewTaskSheet）：选项目 + 写要求（可附截图），在这个项目的 VS Code 窗口里新建一个 Claude Code 会话；
/// 也可以定成每天 / 工作日 / 某一次的定时任务，或在独立分支（git worktree）里做
public sealed class NewTaskSheet
{
    sealed record Project(string SourceId, string SourceName, string Kind, string Cwd, string Name, string? Title, int Live, bool Open, double LastActive)
    {
        public string Id => $"{SourceId}\n{Cwd}";

        public static Project? Parse(JsonNode? n) =>
            n.Str("sourceId") is string sourceId && n.Str("cwd") is string cwd && n.Bool("exists") != false
                ? new Project(sourceId, Lang.Machine(n.Str("sourceName") ?? ""), n.Str("kind") ?? "local", cwd, n.Str("name") ?? System.IO.Path.GetFileName(cwd.TrimEnd('/', '\\')),
                              n.Str("title"), n.Int("live") ?? 0, n.Truthy("open"), n.Num("lastActive") ?? 0)
                : null;
    }

    const int MaxImages = 6;
    static NewTaskSheet? shown;

    readonly Window window;
    readonly TextBox search;
    readonly StackPanel rows = new();
    /// 选中的那一行（列表长时，从链接、会话带进来的选中项要滚到眼前）
    Control? selectedRow;
    /// 设备、项目两排胶囊（同侧栏会话列表）
    readonly StackPanel scopes = new() { Spacing = 8 };
    readonly ContentControl listOverlay = new() { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    readonly TextBox input;
    readonly WrapPanel images = new();
    readonly LookSegmented timing;
    readonly DatePicker datePicker = new() { VerticalAlignment = VerticalAlignment.Center };
    readonly TimePicker timePicker = new() { VerticalAlignment = VerticalAlignment.Center, ClockIdentifier = "24HourClock", MinuteIncrement = 5, MinWidth = 0, Width = 140 };   // 默认最小宽 242，和「至」「每 2 小时」放一行放不下
    // 「每隔几小时」：从 timePicker 的时间起每隔 everyBox 这么久一次，到 untilPicker 的时间为止，天天如此
    readonly TimePicker untilPicker = new() { VerticalAlignment = VerticalAlignment.Center, ClockIdentifier = "24HourClock", MinuteIncrement = 5, SelectedTime = new TimeSpan(23, 0, 0), MinWidth = 0, Width = 140 };
    static readonly int[] EveryHours = [1, 2, 3, 4, 6, 8, 12];
    readonly ComboBox everyBox = new() { VerticalAlignment = VerticalAlignment.Center, ItemsSource = EveryHours.Select(h => L("每 %lld 小时", h)).ToList(), SelectedIndex = 1 };
    readonly TextBlock untilLabel = Ui.Text(L("至"), 12, color: "Text2");
    Control whenRow = new Panel();
    readonly CheckBox isolated;
    /// 使用 Git 控制版本（12-05）：项目已是 Git 仓库 → 勾着、灰掉；不是 → 默认勾上、可以取消。电脑端没有这功能（repo-info 没回 gitDefault）时不显示
    readonly CheckBox useGit = new() { Content = Ui.Text(L("使用 Git 控制版本"), 12), VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left, IsVisible = false, IsChecked = true };
    string? gitFor;
    bool gitRepo;
    /// 用哪个 agent：除了 Claude Code，还能选这台电脑上装着、可以在后台运行的（GET /api/launchable，按电脑记）。没有可选的就不显示
    // 宽度固定：名字长的（「Antigravity（无法新建）」）在框里省略显示，不把下拉框撑出面板；展开的列表和下面那行说明里是全的
    readonly ComboBox agentBox = new()
    {
        Width = 150, FontSize = Look.Pt(12), VerticalAlignment = VerticalAlignment.Center, IsVisible = false,
        SelectionBoxItemTemplate = new Avalonia.Controls.Templates.FuncDataTemplate<string>((text, _) =>
            new TextBlock { Text = text, TextTrimming = TextTrimming.CharacterEllipsis }),
    };
    /// 每台电脑的 Agent 列表（含 Claude Code，没装的不列；12-08 用户）；Reason 不为空 = 装了却新建不了，列出来注明、选中时说明原因
    readonly Dictionary<string, List<(string Id, string Name, bool ViaUI, string? Reason)>> launchable = [];
    string? agentsFor;
    HashSet<string> viaUI = [];
    Dictionary<string, (string Name, string? Reason)> agentInfo = [];
    /// 新建时能选模型、强度、模式的那几家（Codex：launchable 那一行的 options），按「电脑|agent」记
    readonly Dictionary<string, AgentOptions> agentChoices = [];
    /// 选了 Codex 这类时那一行：权限模式、模型、思考强度（不选 = 照电脑上的默认设置）
    readonly ComboBox modeBox = TuneBox(150), modelBox = TuneBox(180), effortBox = TuneBox(130);
    Control? tuneRow;
    string? tuneFor;
    readonly TextBlock status = Ui.Text("", 11.5, color: "Text2", lines: 2).Wrap();
    readonly Icon warning = Ui.Sym("exclamationmark.triangle", 11.5, "Orange");
    readonly Tap startButton;
    readonly TextBlock startLabel = Ui.Text("", 13, FontWeight.SemiBold, "White").HAlign(HorizontalAlignment.Center);

    List<Project> projects = [];
    string? selection;
    /// 设备（来源 id）、项目（项目名 = 目录最后一级）筛选，空 = 全部：打开时带入侧栏会话列表正筛着的，在这里改不影响侧栏
    string sourceFilter = "", projectFilter = "";
    bool loading = true, sending, capConfirmed;
    readonly List<ComposeAttachment> attached = [];

    /// text：任务内容先填好（待办「创建会话」带进来的，用户看过、改好再开始）
    /// hint：提示词链接里写的项目（目录名、路径或 owner/repo）：只对上一个就选中，几台电脑上都有就筛出来让你挑
    /// 离屏自测（pickagent:<id>）：必须确认实际选中了目标，避免截到上一个 Agent。
    public static bool PickAgentForTest(string id)
    {
        if (shown?.agentBox is not { } box || box.ItemsSource is not IEnumerable<ComboBoxItem> items) return false;
        var index = items.ToList().FindIndex(x => x.Tag as string == id);
        if (index < 0) return false;
        box.SelectedIndex = index;
        return box.SelectedItem is ComboBoxItem item && item.Tag as string == id;
    }

    public static void Open((string SourceId, string Cwd)? preset = null, string? text = null, string? hint = null)
    {
        if (shown is not null)
        {
            if (!string.IsNullOrEmpty(text) && string.IsNullOrWhiteSpace(shown.input.Text)) shown.input.Text = text;
            shown.window.Activate();
            return;
        }
        shown = new NewTaskSheet(preset, hint);
        if (!string.IsNullOrEmpty(text)) shown.input.Text = text;
    }

    readonly string? hint;

    NewTaskSheet((string SourceId, string Cwd)? preset, string? hint = null)
    {
        this.hint = hint;
        search = new TextBox { Watermark = L("搜索项目"), Width = 200, FontSize = Look.Pt(13), Padding = new Thickness(10, 5) };
        search.Classes.Add("search");
        search.TextChanged += (_, _) => DrawRows();
        // 「新任务」在弹窗的标题栏里（同别的弹窗）；这一行是说明和搜索
        var intro = Ui.Text(L("选择项目并填写任务内容，可附截图。"), 12, color: "Text2", lines: 0).Wrap();
        var header = Ui.H(12, intro.Shrink(), search);

        var listBox = new Border
        {
            Height = 220, CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(0.5), ClipToBounds = true,
            Child = new Panel { Children = { new ScrollViewer { Content = rows.Pad(4), HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled }, listOverlay } },
        }.Res(Border.BackgroundProperty, "Surface").Res(Border.BorderBrushProperty, "Separator");

        input = new TextBox
        {
            AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 96, MaxHeight = 200, FontSize = Look.Pt(14),
            Padding = new Thickness(10, 8), Background = Brushes.Transparent, BorderThickness = new Thickness(0),
        };
        input.Classes.Add("plain");
        input.AddHandler(InputElement.KeyDownEvent, OnKey, Avalonia.Interactivity.RoutingStrategies.Tunnel);
        input.PasteImages(MaxImages, Attach);
        input.TextChanged += (_, _) => Update();
        var addImage = new Tap(Ui.H(4, Ui.Sym("photo.badge.plus", 12, "Accent"), Ui.Text(L("添加图片"), 12, color: "Accent")).Pad(4, 2), Pick, 4).Keys("Transparent", "Fill05");
        var field = new Border
        {
            CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(0.5),
            Child = new StackPanel
            {
                Children =
                {
                    input, images,
                    Ui.H(8, new DictateButton(said => { input.Text = DictateButton.Append(said, input.Text); input.Focus(); input.CaretIndex = input.Text?.Length ?? 0; }), addImage,
                        new Spacer(), Ui.Text(L("Ctrl+V 粘贴截图 · Ctrl+Enter 开始"), 11.5, color: "Text3")).Pad(8, 0, 8, 8),
                },
            },
        }.Res(Border.BackgroundProperty, "Surface").Res(Border.BorderBrushProperty, "Separator");
        DragDrop.SetAllowDrop(field, true);
        field.AddHandler(DragDrop.DropEvent, (_, e) => OnDrop(e));

        timing = new LookSegmented([("now", L("现在开始")), ("daily", L("每天")), ("weekdays", L("工作日")), ("hourly", L("按小时")), ("once", L("仅一次"))], "now", _ => Update())
        {
            Width = Lang.Current == "en" ? 400 : 380,   // 五段（「按小时」= 每隔几小时）
        };
        untilLabel.VerticalAlignment = VerticalAlignment.Center;
        var tomorrow = DateTime.Today.AddDays(1);
        datePicker.SelectedDate = tomorrow;
        timePicker.SelectedTime = new TimeSpan(9, 0, 0);
        isolated = new CheckBox { Content = Ui.Text(L("在独立分支中进行（git worktree）"), 12), VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left }
            .Tip(L("在仓库旁新建 worktree 及以 tars/ 开头的分支，Claude 仅在其中修改，不影响主目录中正在进行的改动"));
        agentBox.SelectionChanged += (_, _) => Update();
        modelBox.SelectionChanged += (_, _) => FillEfforts();
        var options = Ui.H(10, timing, new Spacer(), agentBox);
        // 不另加标签（窄窗口放不下）：各框没选时写着「默认模式 / 默认模型 / 默认强度」，悬停有说明
        modeBox.Tip(L("权限模式"));
        modelBox.Tip(L("模型"));
        effortBox.Tip(L("思考强度"));
        tuneRow = Ui.H(8, modeBox, modelBox, effortBox, new Spacer());
        tuneRow.IsVisible = false;
        // 定时任务的时间单独一行（和五段的时机选择挤在一行时窄窗口放不下）
        whenRow = Ui.H(8, datePicker, timePicker, untilLabel, untilPicker, everyBox, new Spacer());   // 独立分支单独一行，挤在一起窄窗口放不下

        // 按钮样式规范（同 Mac）：主按钮主题色、取消淡底描边，高 32、圆角 6
        startButton = Kite.Style(new Tap(startLabel.Pad(16, 0), Start) { MinWidth = 88 }, true);
        var cancel = Kite.Style(new Tap(Ui.Text(L("取消"), 13).HAlign(HorizontalAlignment.Center).Pad(16, 0), () => window!.Close()) { MinWidth = 72 }, false);
        var footer = Ui.H(10, warning, status.Shrink(), new Spacer(), cancel, startButton);

        useGit.Tip(L("在项目文件夹里建立本地 Git 仓库，并先提交一次当前文件作为初始快照，Agent 改坏了可以回滚"));
        var stack = new StackPanel { Spacing = 12, Children = { header, scopes, listBox, field, options, tuneRow, whenRow, useGit, isolated, footer } };
        window = Dialog.Make(stack.Pad(20), 600, L("新任务"));
        window.KeyDown += (_, e) => { if (e.Key == Key.Escape) window.Close(); };
        window.Closed += (_, _) => { shown = null; MainModel.Shared.NewTaskPreset = null; };
        window.Opened += (_, _) => input.Focus();
        Update();
        DrawRows();
        Dialog.Show(window);
        Load(preset);
    }

    async void Load((string SourceId, string Cwd)? preset)
    {
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/projects");
            projects = reply.Arr("projects").Items().Select(Project.Parse).OfType<Project>().ToList();
            // 带入侧栏正筛着的设备、项目（侧栏当没筛的——机器不在了、项目里已没有运行中的会话——这里也不筛）
            var model = AppModel.Shared;
            var main = MainModel.Shared;
            if (model.Sources.Any(s => s.Id == main.SourceFilter) && projects.Any(x => x.SourceId == main.SourceFilter)) sourceFilter = main.SourceFilter;
            if (model.Sessions.Any(s => s.Folder == main.ProjectFilter) && projects.Any(x => x.Name == main.ProjectFilter)) projectFilter = main.ProjectFilter;
            if (preset is { } p && projects.FirstOrDefault(x => x.SourceId == p.SourceId && x.Cwd == p.Cwd) is { } found)
            {
                // 指定了项目（从某个会话、项目页来的）：筛选和它对不上的那一项放开，免得选中的看不见
                if (sourceFilter.Length > 0 && sourceFilter != found.SourceId) sourceFilter = "";
                if (projectFilter.Length > 0 && projectFilter != found.Name) projectFilter = "";
                selection = found.Id;
            }
            else if (hint is { Length: > 0 } && projects.Where(x => PromptLinks.Matches(hint, x.Cwd, x.Name)).ToList() is { Count: > 0 } matched)
            {
                sourceFilter = "";
                if (matched.Count == 1) { projectFilter = ""; selection = matched[0].Id; }
                else projectFilter = matched[0].Name;
            }
        }
        catch (Exception e) { status.Text = e.Message; }
        loading = false;
        DrawRows();
        Update();
        // 带进来的项目排在下面时滚到眼前（不然看着像没选中）
        if (selectedRow is { } row) Dispatcher.UIThread.Post(() => row.BringIntoView(), DispatcherPriority.Background);
    }

    Project? Selected => projects.FirstOrDefault(p => p.Id == selection);

    /// 搜索词筛过的（设备、项目两排的个数按它算）
    List<Project> Searched
    {
        get
        {
            var q = (search.Text ?? "").Trim().ToLowerInvariant();
            return q.Length == 0 ? projects : projects.Where(p => $"{p.Name} {p.Cwd} {p.SourceName} {p.Title}".ToLowerInvariant().Contains(q)).ToList();
        }
    }

    List<Project> Shown => Searched.Where(p => (sourceFilter.Length == 0 || p.SourceId == sourceFilter) && (projectFilter.Length == 0 || p.Name == projectFilter)).ToList();

    /// 设备、项目两排胶囊（同侧栏会话列表）：不止一台设备、不止一个项目时才有。
    /// 设备按侧栏的先后、个数跟着项目筛选走；项目按列表里的先后（最近用过的在前）、个数跟着设备筛选走，筛着的那个这台设备上没有也列着
    void DrawScopes()
    {
        // 重画后胶囊条会滚回开头：记下原来滚到哪，排好版再滚回去（点了靠右的胶囊不至于跑没影）
        var offsets = scopes.Children.OfType<FilterBar>().Select(b => b.Offset).ToList();
        scopes.Children.Clear();
        var searched = Searched;
        var rank = AppModel.Shared.Sources.Select((s, i) => (s.Id, i)).GroupBy(x => x.Id).ToDictionary(g => g.Key, g => g.First().i);
        var inProject = searched.Where(p => projectFilter.Length == 0 || p.Name == projectFilter).ToList();
        var sources = projects.GroupBy(p => p.SourceId).Select(g => (Id: g.Key, Title: g.First().SourceName))
            .OrderBy(s => rank.TryGetValue(s.Id, out var i) ? i : int.MaxValue).ThenBy(s => s.Title, StringComparer.Ordinal)
            .Select(s => (s.Id, s.Title, inProject.Count(p => p.SourceId == s.Id))).ToList();
        var names = searched.Where(p => sourceFilter.Length == 0 || p.SourceId == sourceFilter)
            .GroupBy(p => p.Name).Select(g => (g.Key, g.Key, g.Count())).ToList();
        if (projectFilter.Length > 0 && names.All(n => n.Item1 != projectFilter)) names.Insert(0, (projectFilter, projectFilter, 0));
        if (sources.Count > 1 || sourceFilter.Length > 0)
            scopes.Children.Add(ScopeBar.Build("desktopcomputer", L("全部设备"), sources, sourceFilter, id => { sourceFilter = id; DrawRows(); }));
        if (names.Count > 1 || projectFilter.Length > 0)
            scopes.Children.Add(ScopeBar.Build("folder", L("全部项目"), names, projectFilter, name => { projectFilter = name; DrawRows(); }));
        scopes.IsVisible = scopes.Children.Count > 0;
        var bars = scopes.Children.OfType<FilterBar>().ToList();
        if (bars.Count == offsets.Count && offsets.Any(o => o.X > 0))
            Avalonia.Threading.Dispatcher.UIThread.Post(() => { for (var i = 0; i < bars.Count; i++) bars[i].Offset = offsets[i]; }, Avalonia.Threading.DispatcherPriority.Loaded);
    }

    void DrawRows()
    {
        DrawScopes();
        var shownList = Shown;
        // 选中的被筛掉了就不选；筛得只剩一个时直接选上
        var before = selection;
        if (selection is not null && shownList.All(p => p.Id != selection)) selection = null;
        if (selection is null && shownList.Count == 1) selection = shownList[0].Id;
        if (selection != before) Update();
        rows.Children.Clear();
        selectedRow = null;
        foreach (var project in shownList)
        {
            var on = project.Id == selection;
            Control? tag = project.Live > 0 ? Tag(L("%lld 个会话", project.Live), "Accent", "IconTile") : project.Open ? Tag(L("已打开"), "Green", "GreenFill13") : null;
            // 机器名 + 路径：路径放不下时截掉前头、留住结尾的项目目录（整句用前缀截断时，中文路径会被截成只剩「虚拟机…」）
            var path = Ui.Text(project.Cwd, 11, color: "Text2");
            path.TextTrimming = TextTrimming.LeadingCharacterEllipsis;
            var sub = Ui.H(0, Ui.Text($"{project.SourceName} · ", 11, color: "Text2"), path.Shrink());
            var line = Ui.H(10, new SessionAvatar(project.Name, "idle", 28),
                Ui.VFill(1, Ui.Text(project.Name, 13, FontWeight.SemiBold).Trim(), sub).Shrink(), new Spacer(6), tag,
                project.LastActive > 0 ? Ui.Text(Format.Short(project.LastActive), 10.5, color: "Text3") : null);
            var id = project.Id;
            var row = new Tap(line.Pad(8, 5), () => { selection = id; DrawRows(); Update(); input.Focus(); }, 6) { BorderThickness = new Thickness(1) };
            // 选中：淡色底 + 一道细边（不用整块饱和色）
            if (on) row.Keys("AccentFill14", "AccentFill14").Res(Border.BorderBrushProperty, "AccentEdge32"); else { row.Keys("Transparent", "Fill05"); row.BorderBrush = Brushes.Transparent; }
            row.Cursor = Cursor.Default;
            if (on) selectedRow = row;
            rows.Children.Add(row);
        }
        listOverlay.Content = loading ? new SkeletonView(SkeletonKind.Rows, 4).Margin(12, 10, 12, 0).VAlign(VerticalAlignment.Top) : null;
        if (loading) return;
        if (projects.Count == 0 || shownList.Count == 0)
            rows.Children.Add(Ui.Text(projects.Count == 0 ? L("暂无项目。") : L("没有匹配的项目"), 13, color: "Text2").Pad(10, 8));
        rows.Children.Add(OtherFolderRow());
    }

    /// 列表最后一行「打开其他文件夹…」：没在列表里的目录（还没用过 Claude Code、新建的项目）。
    /// 筛着某台设备就在它上面选；没筛、在线的不止一台时先挑电脑
    Control OtherFolderRow()
    {
        var online = AppModel.Shared.Sources.Where(s => s.Online).ToList();
        var targets = online.Any(s => s.Id == sourceFilter) ? online.Where(s => s.Id == sourceFilter).ToList() : online;
        var plus = new Border
        {
            Width = 28, Height = 28, CornerRadius = new CornerRadius(7), BorderThickness = new Thickness(1),
            Child = Ui.Sym("plus", 13, "Accent").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center),
        }.Res(Border.BorderBrushProperty, "AccentEdge32");
        var sub = targets.Count == 1 ? L("在「%@」上选择任意文件夹，在其中新建会话", Lang.Machine(targets[0].Name)) : L("选择任意电脑上的任意文件夹，在其中新建会话");
        var line = Ui.H(10, plus, Ui.VFill(1, Ui.Text(L("打开其他文件夹…"), 13, FontWeight.SemiBold, "Accent").Trim(), Ui.Text(sub, 11, color: "Text2").Trim()).Shrink(), new Spacer());
        Tap? row = null;
        row = new Tap(line.Pad(8, 5), () =>
        {
            if (targets.Count == 1) Browse(targets[0]);
            else if (targets.Count > 1)
            {
                var menu = new MenuFlyout { Placement = Avalonia.Controls.PlacementMode.BottomEdgeAlignedLeft };
                foreach (var source in targets) menu.Items.Add(Ui.Item(Lang.Machine(source.Name), () => Browse(source)));
                menu.ShowAt(row!);
            }
        }, 6) { BorderThickness = new Thickness(1) }.Keys("Transparent", "Fill05");
        row.BorderBrush = Brushes.Transparent;
        row.Cursor = Cursor.Default;
        if (targets.Count == 0) row.Opacity = 0.45;
        return row;
    }

    /// 本机：系统的选文件夹框；别的电脑：Kiteline 自己的浏览窗口。都从常用项目所在的文件夹开始
    async void Browse(SourceInfo source)
    {
        var start = FolderPicker.UsualStart(projects.Where(p => p.SourceId == source.Id).Select(p => p.Cwd));
        string? picked;
        // 离屏自测没有系统的选文件夹框：本机也用自己的浏览窗口
        if (source.Kind == "local" && !Program.Headless)
        {
            var from = start.Length > 0 ? await window.StorageProvider.TryGetFolderFromPathAsync(start) : null;
            var folders = await window.StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions
            {
                Title = L("选择要在其中新建会话的文件夹"), AllowMultiple = false, SuggestedStartLocation = from,
            });
            picked = folders.FirstOrDefault()?.TryGetLocalPath();
        }
        else picked = await FolderPicker.Pick(source.Id, Lang.Machine(source.Name), start);
        if (picked is not { Length: > 0 }) return;
        if (picked.Length > 3) picked = picked.TrimEnd('/', '\\');
        Adopt(picked, source);
    }

    /// 选好的文件夹放进列表最前面并选中（已经在列表里的直接选中）；筛选和它对不上的放开，免得看不见
    void Adopt(string path, SourceInfo source)
    {
        var id = $"{source.Id}\n{path}";
        if (projects.All(p => p.Id != id))
            projects.Insert(0, new Project(source.Id, Lang.Machine(source.Name), source.Kind ?? "local", path, System.IO.Path.GetFileName(path.TrimEnd('/', '\\')) is { Length: > 0 } name ? name : path,
                null, 0, false, 0));
        var project = projects.First(p => p.Id == id);
        search.Text = "";
        if (sourceFilter.Length > 0 && sourceFilter != project.SourceId) sourceFilter = "";
        if (projectFilter.Length > 0 && projectFilter != project.Name) projectFilter = "";
        selection = id;
        ClearMessage();
        DrawRows();
        Update();
        input.Focus();
        if (selectedRow is { } row) Dispatcher.UIThread.Post(() => row.BringIntoView(), DispatcherPriority.Background);
    }

    static Control Tag(string text, string color, string fill) =>
        new Border { Padding = new Thickness(6, 2), CornerRadius = new CornerRadius(9), Child = Ui.Text(text, 10.5, FontWeight.Medium, color) }.Res(Border.BackgroundProperty, fill);

    /// 选了项目、写了字或附了图（只附图时 Claude 收到「请查看我发来的图片」）
    bool CanStart => !sending && Selected is not null && BlockedReason is null && ((input.Text ?? "").Trim().Length > 0 || attached.Count > 0);
    /// 选中的这家新建不了：原因
    string? BlockedReason => OtherAgent is { } a && agentInfo.TryGetValue(a.Id, out var info) ? info.Reason : null;
    string Timing => timing.Selected;

    /// 选了别家 agent（定时任务只做 Claude Code）
    (string Id, string Name)? OtherAgent =>
        Timing == "now" && agentBox.IsVisible && agentBox.SelectedItem is ComboBoxItem { Tag: string id } item && id != "claude-code"
            ? (id, agentInfo.TryGetValue(id, out var info) ? info.Name : item.Content as string ?? id) : null;

    /// 这个项目是不是 Git 仓库、开关默认开不开（设置开着、这个文件夹没被关掉）
    async void LoadGit(string sourceId, string cwd, string key)
    {
        try
        {
            var info = await AppModel.Shared.Api.Get("/api/repo-info", new Dictionary<string, string> { ["sourceId"] = sourceId, ["cwd"] = cwd });
            if (gitFor != key) return;
            gitRepo = info.Truthy("repo");   // 老版本回仓库根（字符串），新版回 true；Str 会把 false 读成 "false"，别用
            if (!gitRepo && info["gitDefault"] is null) return;   // 老版本电脑端
            useGit.IsChecked = gitRepo || info.Truthy("gitDefault");
            useGit.IsEnabled = !gitRepo;
            useGit.Tip(gitRepo ? L("此项目已在使用 Git") : L("在项目文件夹里建立本地 Git 仓库，并先提交一次当前文件作为初始快照，Agent 改坏了可以回滚"));
            useGit.IsVisible = true;
        }
        catch { }
    }

    async void LoadAgents(string sourceId)
    {
        if (!launchable.ContainsKey(sourceId))
        {
            List<(string Id, string Name, bool ViaUI, string? Reason)> list = [];
            try
            {
                var reply = await AppModel.Shared.Api.Get("/api/launchable", new Dictionary<string, string> { ["sourceId"] = sourceId });
                // 老版本电脑端不说有没有 Claude Code：当有
                if (reply.Bool("claude") != false) list.Add(("claude-code", "Claude Code", false, null));
                foreach (var n in reply.Arr("agents") ?? [])
                    if (n.Str("id") is string id && id.Length > 0 && id != "claude-code")
                    {
                        list.Add((id, n.Str("name") ?? id, n.Str("via") == "ui", null));
                        if (AgentOptions.Parse(n.Get("options")) is { } choices) agentChoices[sourceId + "|" + id] = choices;
                    }
                foreach (var n in reply.Arr("unavailable") ?? [])
                    if (n.Str("id") is string id && id.Length > 0 && !list.Any(a => a.Id == id))
                    {
                        var why = (Lang.IsEnglish ? n.Str("reasonEn") : null) is { Length: > 0 } en ? en : n.Str("reason");
                        list.Add((id, n.Str("name") ?? id, false, string.IsNullOrEmpty(why) ? L("无法从 Kiteline 新建") : why));
                    }
                launchable[sourceId] = list;
            }
            catch (ApiError e) when ((int)e.Status == 404) { launchable[sourceId] = [("claude-code", "Claude Code", false, null)]; }   // 老版本电脑端没有这个接口：只有 Claude Code
            catch { return; }   // 网络一时不通：不记，换个项目再选回来时再问（不在每次刷新时重问，免得一直发请求）
        }
        if (agentsFor != sourceId) return;
        var rows = launchable[sourceId];
        var items = rows.Select(a => new ComboBoxItem { Content = a.Reason is null ? a.Name : L("%@（无法新建）", a.Name), Tag = a.Id }).ToList();
        viaUI = rows.Where(a => a.ViaUI).Select(a => a.Id).ToHashSet();
        agentInfo = rows.ToDictionary(a => a.Id, a => (a.Name, a.Reason));
        agentBox.ItemsSource = items;
        // 默认第一个能新建的（没装 Claude Code 的电脑就不是它）
        agentBox.SelectedIndex = Math.Max(0, rows.FindIndex(a => a.Reason is null));
        Update();
    }

    void Update()
    {
        var project = Selected;
        if (project is not null && agentsFor != project.SourceId)
        {
            agentsFor = project.SourceId;
            agentBox.ItemsSource = null;
            LoadAgents(project.SourceId);
        }
        var gitKey = project is null ? null : project.SourceId + "|" + project.Cwd;
        if (gitKey != gitFor)
        {
            gitFor = gitKey;
            useGit.IsVisible = false;
            if (project is not null) LoadGit(project.SourceId, project.Cwd, gitKey!);
        }
        agentBox.IsVisible = Timing == "now" && project is not null && launchable.TryGetValue(project.SourceId, out var choices) && choices.Any(a => a.Id != "claude-code");
        var other = OtherAgent;
        FillTune(project is not null && other is { } picked && agentChoices.TryGetValue(project.SourceId + "|" + picked.Id, out var tune) ? (project.SourceId + "|" + picked.Id, tune) : null);
        input.Watermark = project is null ? L("请先在上方选择项目")
            : other is { } chosen ? L("请描述需要 %@ 在「%@」中完成的任务", chosen.Name, project.Name) : L("请描述需要 Claude 在「%@」中完成的任务", project.Name);
        datePicker.IsVisible = Timing == "once";
        timePicker.IsVisible = Timing != "now";
        untilLabel.IsVisible = untilPicker.IsVisible = everyBox.IsVisible = Timing == "hourly";
        whenRow.IsVisible = Timing != "now";
        isolated.IsEnabled = Timing == "now";
        startLabel.Text = sending ? L("正在新建…") : Timing == "now" ? L("开始") : L("创建定时任务");
        startButton.Opacity = CanStart ? 1 : 0.45;
        startButton.IsHitTestVisible = CanStart;
        var hasMessage = warning.IsVisible && status.Text is { Length: > 0 };
        if (!hasMessage)
        {
            warning.IsVisible = false;
            status.Res(TextBlock.ForegroundProperty, "Text2");
            status.Text = project is null ? "" : BlockedReason is { } blocked ? blocked : other is { } running ? (viaUI.Contains(running.Id) ? L("将在电脑上的 %@ 中新建任务并发送（会短暂切到 %@）", running.Name, running.Name)
                    : L("将在电脑后台运行 %@，可在手机上查看和操作", running.Name))
                : project.Open || project.Live > 0 ? L("在已打开的 VS Code 窗口里新建会话")
                : L("将先打开此项目的 VS Code 窗口") + (project.Kind == "ssh" ? L("（Remote-SSH，要十几秒）") : "");
        }
    }

    static ComboBox TuneBox(double width) => new()
    {
        Width = width, FontSize = Look.Pt(12), VerticalAlignment = VerticalAlignment.Center,
        SelectionBoxItemTemplate = new Avalonia.Controls.Templates.FuncDataTemplate<string>((text, _) =>
            new TextBlock { Text = text, TextTrimming = TextTrimming.CharacterEllipsis }),
    };

    static ComboBoxItem TuneItem(string? id, string name) => new() { Content = name, Tag = id };

    static string? Picked(ComboBox box) => box.SelectedItem is ComboBoxItem { Tag: string id } ? id : null;

    /// 选了能带启动设置的 agent：按它的模型列表、模式填那一行；换了 agent / 电脑才重填（不把用户选过的冲掉）
    void FillTune((string Key, AgentOptions Options)? tune)
    {
        if (tuneRow is null) return;
        tuneRow.IsVisible = tune is not null;
        if (tune is not { } t || tuneFor == t.Key) return;
        tuneFor = t.Key;
        modeBox.ItemsSource = new[] { TuneItem(null, L("默认模式")) }.Concat(t.Options.Modes.Select(m => TuneItem(m, CodexMode.Title(m)))).ToList();
        modeBox.SelectedIndex = 0;
        modelBox.ItemsSource = new[] { TuneItem(null, L("默认模型")) }.Concat(t.Options.Models.Select(m => TuneItem(m.Id, m.Name))).ToList();
        modelBox.SelectedIndex = 0;
        FillEfforts();
    }

    /// 思考强度按所选模型支持的列（没选模型按列表第一个）；原来选的它也支持就留着
    void FillEfforts()
    {
        if (tuneFor is null || !agentChoices.TryGetValue(tuneFor, out var options)) return;
        var keep = Picked(effortBox);
        var levels = options.EffortsOf(Picked(modelBox) ?? options.Models.FirstOrDefault().Id);
        effortBox.ItemsSource = new[] { TuneItem(null, L("默认强度")) }.Concat(levels.Select(l => TuneItem(l, Effort.Name(l)))).ToList();
        effortBox.SelectedIndex = keep is not null && levels.Contains(keep) ? levels.ToList().IndexOf(keep) + 1 : 0;
    }

    void ShowMessage(string text)
    {
        warning.IsVisible = true;
        status.Res(TextBlock.ForegroundProperty, "Orange");
        status.Text = text;
    }

    void ClearMessage()
    {
        warning.IsVisible = false;
        status.Text = "";
    }

    // MARK: 图片

    void OnKey(object? sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter && e.KeyModifiers.HasFlag(KeyModifiers.Control)) { e.Handled = true; Start(); }
    }

    void OnDrop(DragEventArgs e)
    {
        if (e.Data.GetFiles() is not { } files) return;
        Attach(files.OfType<IStorageFile>().Select(f => f.TryGetLocalPath()).Where(p => p is not null && IsImage(p)).Select(p => File.ReadAllBytes(p!)).ToList());
    }

    static bool IsImage(string? path) => path is not null && new[] { ".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".heic" }.Contains(System.IO.Path.GetExtension(path).ToLowerInvariant());

    async void Pick()
    {
        var files = await window.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions { AllowMultiple = true, Title = L("添加图片"), FileTypeFilter = [FilePickerFileTypes.ImageAll] });
        Attach(files.Select(f => f.TryGetLocalPath()).Where(p => p is not null).Select(p => File.ReadAllBytes(p!)).ToList());
    }

    void Attach(IReadOnlyList<byte[]> list)
    {
        foreach (var data in list)
        {
            if (attached.Count >= MaxImages) break;
            if (ImagePrep.Prepare(data) is { } prepared)
                attached.Add(new ComposeAttachment(Guid.NewGuid().ToString(), $"image-{attached.Count + 1}.jpg", prepared.Jpeg, prepared.Preview));
        }
        DrawImages();
        Update();
    }

    void DrawImages()
    {
        images.Children.Clear();
        images.Margin = attached.Count > 0 ? new Thickness(8, 0, 8, 8) : default;
        foreach (var item in attached.ToList())
        {
            using var stream = new MemoryStream(item.Preview);
            var tile = new Border
            {
                Width = 56, Height = 56, CornerRadius = new CornerRadius(8), ClipToBounds = true,
                Child = new Image { Source = new Bitmap(stream), Stretch = Stretch.UniformToFill }
                    .ZoomOnClick(() => attached.Select(a => a.Data).ToList(), () => Math.Max(0, attached.IndexOf(item))),
            };
            var remove = new Tap(Ui.Sym("xmark", 8, "White").HAlign(HorizontalAlignment.Center), () => { attached.Remove(item); DrawImages(); Update(); }, 8)
            {
                Width = 16, Height = 16, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 3, 3, 0),
            }.Keys("Transparent", "Transparent").Tip(L("移除图片"));
            remove.Background = new SolidColorBrush(Colors.Black, 0.6);
            images.Children.Add(new Panel { Margin = new Thickness(0, 0, 8, 0), Children = { tile, remove } });
        }
    }

    // MARK: 开始

    async void Start()
    {
        if (!CanStart || Selected is not { } project) return;
        sending = true;
        ClearMessage();
        Update();
        var api = AppModel.Shared.Api;
        var text = (input.Text ?? "").Trim();
        try
        {
            // 使用 Git 控制版本：还不是仓库时，勾着先建本地仓库并提交初始快照；取消了记下这个文件夹不自动建
            if (useGit.IsVisible && !gitRepo)
            {
                try { await api.Post("/api/git-enable", new JsonObject { ["sourceId"] = project.SourceId, ["cwd"] = project.Cwd, ["on"] = useGit.IsChecked == true }); }
                catch (Exception e) { if (useGit.IsChecked == true) AppModel.Shared.Flash(L("未能启用 Git：%@", e.Message)); }
            }
            if (Timing != "now")
            {
                var time = timePicker.SelectedTime ?? new TimeSpan(9, 0, 0);
                var date = datePicker.SelectedDate?.Date ?? DateTime.Today.AddDays(1);
                var schedule = new JsonObject
                {
                    ["sourceId"] = project.SourceId, ["cwd"] = project.Cwd, ["prompt"] = text, ["repeat"] = Timing,
                    ["time"] = $"{time.Hours:00}:{time.Minutes:00}", ["date"] = date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
                };
                if (Timing == "hourly")
                {
                    var last = untilPicker.SelectedTime ?? new TimeSpan(23, 0, 0);
                    schedule["every"] = EveryHours[Math.Max(0, everyBox.SelectedIndex)];
                    schedule["until"] = $"{last.Hours:00}:{last.Minutes:00}";
                }
                var reply = await api.Post("/api/schedules", schedule);
                AppModel.Shared.Flash(L("已创建：%@", reply.Obj("schedule").Str("label") ?? L("定时任务")));
                window.Close();
                return;
            }
            var body = new JsonObject
            {
                ["sourceId"] = project.SourceId, ["cwd"] = project.Cwd, ["text"] = text,
                ["images"] = new JsonArray(attached.Select(a => (JsonNode)new JsonObject { ["name"] = a.Name, ["data"] = Convert.ToBase64String(a.Data) }).ToArray()),
                ["override"] = capConfirmed, ["worktree"] = isolated.IsChecked == true,
            };
            if (OtherAgent is { } agent) body["agent"] = agent.Id;
            if (OtherAgent is not null && tuneRow?.IsVisible == true)
            {
                // Codex：当它的启动参数带上（-m、-c model_reasoning_effort、-s / -a），会话出来就是选好的
                var launch = new JsonObject();
                if (Picked(modeBox) is { } mode) launch["mode"] = mode;
                if (Picked(modelBox) is { } picked) launch["model"] = picked;
                if (Picked(effortBox) is { } level) launch["effort"] = level;
                if (launch.Count > 0) body["launch"] = launch;
            }
            var known = AppModel.Shared.SessionKeys();
            var sentUtc = DateTime.UtcNow;
            var started = await api.Post("/api/new-session", body);
            AppModel.Shared.AwaitNewSession(project.SourceId, started.Str("cwd") ?? project.Cwd, known, sentUtc, started.Str("sessionId"));
            AppModel.Shared.Flash(started.Str("branch") is string branch ? L("已在独立分支 %@ 开始", branch)
                : started.Truthy("submitted") ? L("已开始，等待新会话出现…") : started.Str("message") ?? L("已新建会话"));
            window.Close();
        }
        catch (ApiError e) when (e.Body.Truthy("capExceeded"))
        {
            // 超过每日花费上限：再点一次「开始」才真的开
            capConfirmed = true;
            ShowMessage(L("%@。再次点击「开始」仍将新建。", e.Message));
        }
        catch (Exception e) { ShowMessage(e.Message); }
        finally
        {
            sending = false;
            if (window.IsVisible) Update();
        }
    }
}
