using System.Text.Json;
using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Controls.Shapes;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 工单窗口的「客服设置」（同 Mac 的 DeskSettingsView）：接入渠道、客服用哪个 agent、数据查询、工作时间、接待话术、自动指派、推送。
/// 设置存在值守电脑上（GET / POST /api/desk/config）；渠道密钥、查询的请求头只经 secrets / querySecrets 交给值守电脑保存串 / 凭据管理器，不回传
public sealed class DeskSettingsPage : DockPanel
{
    JsonObject config = new();
    string saved = "";
    Dictionary<string, bool> secretsSet = [];
    readonly Dictionary<string, string> secrets = [];
    readonly Dictionary<string, string> querySecrets = [];
    readonly ContentControl bodyHost = new(), barHost = new(), navHost = new();
    /// 左边导航选中的那一项（记住，下次打开还在这一项）
    string section = Prefs.String("deskSettingsSection") ?? "channels";
    readonly ScrollViewer scroll;
    bool loaded, saving, moving;
    string? error;
    /// 能做值守的电脑（/api/desk/hosts）：本机 + Remote-SSH 来源
    JsonArray hosts = new();
    /// 值守那台电脑上 Claude Code 能选的模型（/api/groups/agents 里它那一行的 models，带版本号）
    List<string> hostModels = [];
    /// 能绑给机器人的项目（/api/projects：各台电脑上的项目）：{name, cwd, sourceId, machine}
    List<JsonObject> projectChoices = [];

    async Task<List<JsonObject>> ProjectChoices()
    {
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/projects");
            var seen = new HashSet<string>();
            return ((reply.Get("projects") as JsonArray)?.OfType<JsonObject>() ?? [])
                .Where(p => (p.Str("cwd") ?? "").Length > 0 && p.Bool("exists") != false && seen.Add((p.Str("sourceId") ?? "") + "#" + p.Str("cwd")))
                .Select(p => new JsonObject { ["name"] = p.Str("name") ?? System.IO.Path.GetFileName((p.Str("cwd") ?? "").TrimEnd('/', '\\')),
                                              ["cwd"] = p.Str("cwd"), ["sourceId"] = p.Str("sourceId") ?? "", ["machine"] = p.Str("sourceName") ?? "" })
                .OrderBy(p => p.Str("machine")).ThenBy(p => p.Str("name"), StringComparer.OrdinalIgnoreCase).ToList();
        }
        catch (Exception) { return []; }
    }

    static bool SameProject(JsonObject a, JsonObject b) => a.Str("cwd") == b.Str("cwd") && (a.Str("sourceId") ?? "") == (b.Str("sourceId") ?? "");

    async Task<List<string>> HostModels()
    {
        var source = hosts.OfType<JsonObject>().FirstOrDefault(h => h.Bool("current") == true)?.Str("sourceId") ?? "";
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/groups/agents");
            var claude = (reply.Get("agents") as JsonArray)?.OfType<JsonObject>().FirstOrDefault(a => a.Str("id") == "claude-code");
            var device = (claude?["devices"] as JsonArray)?.OfType<JsonObject>().FirstOrDefault(d => d.Str("sourceId") == source);
            return (device?["models"] as JsonArray)?.Select(m => m?.GetValue<string>() ?? "").Where(m => m.Length > 0).ToList() ?? [];
        }
        catch (Exception) { return []; }
    }

    /// 模型那一格显示的：默认 / Opus 5.5（认不出的原样，如旧版填的 opus）
    static string ModelText(string id) => id.Length == 0 ? L("默认") : id.StartsWith("claude-") ? Tools.ModelName(id) : id;

    public DeskSettingsPage()
    {
        scroll = new ScrollViewer { Content = bodyHost, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        // 左边导航（同 Mac 的 DeskSettingsView：总开关、八项、底部值守电脑），右边这一项的设置；「有改动还没保存」浮在底部
        var nav = new Border { Child = navHost, Width = 224, BorderThickness = new Thickness(0, 0, 1, 0) }
            .Res(Border.BackgroundProperty, DeskUi.Panel).Res(Border.BorderBrushProperty, DeskUi.Hair);
        SetDock(nav, Dock.Left);
        Children.Add(nav);
        barHost.VerticalAlignment = VerticalAlignment.Bottom;
        Children.Add(new Panel { Children = { scroll, barHost } }.Res(Panel.BackgroundProperty, DeskUi.Content));
        bodyHost.Content = Ui.Text(L("正在读取设置…"), 13, color: "Text2").HAlign(HorizontalAlignment.Center).Margin(0, 60, 0, 0);
        _ = Load();
    }

    bool Dirty => loaded && (config.ToJsonString() != saved || secrets.Count > 0 || querySecrets.Count > 0);

    async Task Load()
    {
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/desk/config");
            if (reply.Bool("ok") == false || reply.Get("config") is not JsonObject c)
            {
                error = reply.Str("error") ?? L("读取设置失败");
            }
            else
            {
                config = (JsonObject)c.DeepClone();
                saved = config.ToJsonString();
                secretsSet = reply.Get("secretsSet") is JsonObject s ? s.ToDictionary(kv => kv.Key, kv => kv.Value?.GetValue<bool>() == true) : [];
                error = null;
            }
        }
        catch (Exception e) { error = e.Message; }
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/desk/hosts");
            if (reply.Get("hosts") is JsonArray list) hosts = (JsonArray)list.DeepClone();
        }
        catch (Exception) { }
        hostModels = await HostModels();
        projectChoices = await ProjectChoices();
        loaded = true;
        if (testSet is var (tk, tv)) { testSet = null; config[tk] = tv; }
        Build();
    }

    async Task Save()
    {
        if (saving) return;
        saving = true;
        UpdateBar();
        try
        {
            var cleaned = (JsonObject)config.DeepClone();
            if (cleaned["queries"] is JsonArray qs)
                foreach (var q in qs.ToList()) if ((q.Str("name") ?? "").Trim().Length == 0) qs.Remove(q);
            if (cleaned["assign"] is JsonArray rs)
                foreach (var r in rs.ToList()) if ((r.Str("cwd") ?? "").Trim().Length == 0) rs.Remove(r);
            var body = new JsonObject
            {
                ["config"] = cleaned,
                ["secrets"] = new JsonObject(secrets.Select(kv => KeyValuePair.Create(kv.Key, (JsonNode?)kv.Value))),
                ["querySecrets"] = new JsonObject(querySecrets.Select(kv => KeyValuePair.Create(kv.Key, (JsonNode?)kv.Value))),
            };
            var reply = await AppModel.Shared.Api.Post("/api/desk/config", body);
            if (reply.Bool("ok") == false) { AppModel.Shared.Flash(reply.Str("error") ?? L("保存失败")); return; }
            secrets.Clear();
            querySecrets.Clear();
            await Load();
            await DeskState.Shared.Refresh();
            AppModel.Shared.Flash(L("已保存，客服按新设置运行"));
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); }
        finally { saving = false; UpdateBar(); }
    }

    // MARK: 取值、改值

    string S(string key) => config.Str(key) ?? "";
    JsonObject Obj(string key) => config[key] as JsonObject ?? (JsonObject)(config[key] = new JsonObject());
    JsonArray Arr(string key) => config[key] as JsonArray ?? (JsonArray)(config[key] = new JsonArray());
    void Set(JsonObject o, string key, JsonNode? value) { o[key] = value; UpdateBar(); }

    static List<string> List(JsonNode? n) => n is JsonArray a ? a.Select(x => x?.ToString() ?? "").Where(x => x.Length > 0).ToList() : [];
    static JsonArray ToArray(string text) =>
        new(text.Split([',', '，', '、'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).Select(x => (JsonNode?)JsonValue.Create(x)).ToArray());

    /// 设计稿的输入：没有框、右对齐（放在 DeskBox 的一行里）；width = NaN 撑满
    static TextBox PlainBox(string? text, string watermark, double width = double.NaN, bool right = true, double size = 12.5) => new()
    {
        Text = text ?? "", Watermark = watermark, Width = width, FontSize = Look.Pt(size), Padding = new Thickness(0), MinHeight = 0,
        Background = Brushes.Transparent, BorderThickness = new Thickness(0), Classes = { "plain" },
        TextAlignment = right ? TextAlignment.Right : TextAlignment.Left, VerticalContentAlignment = VerticalAlignment.Center,
    };

    TextBox Field(JsonObject o, string key, string watermark, double width = double.NaN, Func<string, JsonNode?>? convert = null, string? text = null, bool right = true)
    {
        var box = PlainBox(text ?? o.Str(key) ?? "", watermark, width, right);
        var last = box.Text ?? "";
        // 只在真改了字时写回（建控件时的 TextChanged 不算，不然一打开就显示「有改动还没保存」）
        box.TextChanged += (_, _) =>
        {
            if ((box.Text ?? "") == last) return;
            last = box.Text ?? "";
            Set(o, key, convert is null ? JsonValue.Create(last) : convert(last));
        };
        return box;
    }

    /// 多行文字（同 Mac 的 DeskTextArea）：上面一行小标题，下面一格输入（输入框底色、细边、圆角 8）
    Control Area(string title, string key, string watermark)
    {
        var box = new TextBox
        {
            Text = S(key), Watermark = watermark, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 40, MaxHeight = 180,
            FontSize = Look.Pt(12.5), Padding = new Thickness(0), Background = Brushes.Transparent, BorderThickness = new Thickness(0), Classes = { "plain" },
        };
        var last = box.Text ?? "";
        box.TextChanged += (_, _) => { if ((box.Text ?? "") == last) return; last = box.Text ?? ""; Set(config, key, JsonValue.Create(last)); };
        return Ui.VFill(6, Ui.Text(title, 12, FontWeight.Medium, "Text2"), DeskUi.Frame(box, 8, "Field", DeskUi.Hair, new Thickness(12, 10)));
    }

    /// 一组设置（同 Mac 的 DeskGroup）：抬头一行（小标题 + 右边补一句）、细线，里面一行一项；淡一层底、细边、圆角 8
    static Control Group(string? title, string? trailing, params Control?[] rows)
    {
        var stack = Ui.VFill(0);
        if (title is not null)
            stack.Children.Add(DeskUi.BottomRule(Ui.H(8, Ui.Text(title, 12, FontWeight.SemiBold, "Text2").Trim().Shrink(), new Spacer(),
                trailing is null ? null : Ui.Text(trailing, 11.5, color: "Text3").Trim()).Pad(14, 0).Height(34)));
        var list = rows.OfType<Control>().ToList();
        var body = Ui.VFill(0);
        for (var i = 0; i < list.Count; i++) body.Children.Add(i < list.Count - 1 ? DeskUi.BottomRule(list[i]) : list[i]);
        stack.Children.Add(body.Pad(14, 0));
        return DeskUi.Frame(stack, 8, "Fill03", DeskUi.Hair);
    }

    /// 组里的一行（同 Mac 的 DeskField）：左边标题，右边控件，至少 40 高
    static Control Row(string title, Control content)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("Auto,*"), ColumnSpacing = 12, MinHeight = 40 };
        var label = Ui.Text(title, 12.5).Trim();
        label.VerticalAlignment = VerticalAlignment.Center;
        grid.Children.Add(label);
        if (content is not TextBox && content.HorizontalAlignment == HorizontalAlignment.Stretch) content.HorizontalAlignment = HorizontalAlignment.Right;
        content.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(content, 1);
        grid.Children.Add(content);
        return grid.Pad(0, 4);
    }

    /// 下拉选择的显示（同 Mac 的 DeskPickLabel）：当前值 + 小箭头，Kite 按钮样式（点开是菜单）
    static Tap Pick(string text, Func<IEnumerable<Control>> items, string? tip = null)
    {
        var face = Ui.H(6, Ui.Text(text, 12.5).Trim().MaxW(320), Ui.Sym("chevron.down", 8.5, "Text3"));
        face.VerticalAlignment = VerticalAlignment.Center;
        return Kite.Style(new Tap(face, () => { }, DeskUi.Radius) { Padding = new Thickness(10, 0) }, false, 26).Tip(tip).WithMenu(items);
    }

    /// 数字加减（同主程序的按钮样式）：「−  3  ＋」，到头的一边变灰
    static Control Counter(int value, int min, int max, Action<int> changed)
    {
        var number = Ui.Text("", 13, FontWeight.Medium).HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center);
        number.MinWidth = 28;
        number.TextAlignment = TextAlignment.Center;
        Tap? less = null, more = null;
        void Draw()
        {
            number.Text = value.ToString();
            less!.Opacity = value > min ? 1 : 0.4;
            more!.Opacity = value < max ? 1 : 0.4;
        }
        void Step(int d)
        {
            var next = Math.Clamp(value + d, min, max);
            if (next == value) return;
            value = next;
            Draw();
            changed(value);
        }
        less = Kite.Style(new Tap(Ui.Sym("minus", 11, "Text2").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), () => Step(-1), DeskUi.Radius) { Width = 26 }, false, 26);
        more = Kite.Style(new Tap(Ui.Sym("plus", 11, "Text2").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), () => Step(1), DeskUi.Radius) { Width = 26 }, false, 26);
        Draw();
        return Ui.H(4, less, number, more);
    }

    /// 「＋ 添加查询」这类：组里最后一行
    static Control AddRow(string text, Action add) =>
        new Tap(Ui.H(6, Ui.Sym("plus", 11, "Text2"), Ui.Text(text, 12.5, color: "Text2")).Pad(0, 11), add, 4).Keys("Transparent", "Fill05");

    // MARK: 页面

    static readonly string[] Sections = ["channels", "agent", "knowledge", "queries", "hours", "replies", "assign", "push"];

    static string SectionTitle(string id) => id switch
    {
        "agent" => L("客服与模型"), "knowledge" => L("知识与口径"), "queries" => L("数据查询"), "hours" => L("工作时间"),
        "replies" => L("接待话术"), "assign" => L("自动指派"), "push" => L("推送"), _ => L("渠道与项目"),
    };

    static string SectionNote(string id) => id switch
    {
        "agent" => L("客服用值守电脑上的 Claude Code，锁成只读：只看知识库、不改文件、不执行命令、不联网。"),
        "knowledge" => L("客服按知识库和口径回答；超出范围的转给你插话，回复前过一遍安全检查。"),
        "queries" => L("只用于内部核实是否有问题：客服只能用提问人在对话里给出的订单号、设备码、账号去查，值不在对话里的一律拒绝；查到的数据不发给提问人，只告诉他「是 / 不是我们这边的问题」；每次查询和结论记在那条对话里，团队可见。"),
        "hours" => L("工作时间外自动回复休息话术，不受理；工作时间、AI 客服说的日期和时间都按这里的时区。"),
        "replies" => L("欢迎语、兜底话术、完成告知。客服接待时的其他回答由 AI 按知识库和口径生成。"),
        "assign" => L("建单后按规则自动开会话处理。机器人绑了项目时直接开在那个项目里；从上往下第一条类型、影响端都对得上的规则优先。"),
        "push" => L("只推要你介入的。新对话、有人打开窗口、自动发出的进展通知都不推送，只在工单窗口里显示。"),
        _ => L("接入企业微信智能机器人或飞书自建应用，直连、免费。每个机器人选它服务的项目：工单带上项目，在对应项目里开会话处理。"),
    };

    void ShowSection(string id)
    {
        if (section == id) return;
        section = id;
        Prefs.Set("deskSettingsSection", id);
        Build();
        scroll.Offset = default;
    }

    void Build()
    {
        BuildNav();
        if (error is not null)
        {
            bodyHost.Content = Ui.VFill(10, Ui.Text(error, 13, color: "Text2").Wrap().HAlign(HorizontalAlignment.Center),
                DeskUi.Button(L("重试"), () => { loaded = false; _ = Load(); }).HAlign(HorizontalAlignment.Center)).Margin(0, 60, 0, 0);
            UpdateBar();
            return;
        }
        if (!Sections.Contains(section)) section = "channels";
        var page = Ui.VFill(16,
            Ui.VFill(6, Ui.Text(SectionTitle(section), 20, FontWeight.SemiBold), Ui.Text(SectionNote(section), 12.5, color: "Text2").Wrap()),
            section switch
            {
                "agent" => AgentSection(), "knowledge" => KnowledgeSection(), "queries" => QuerySection(), "hours" => HoursSection(),
                "replies" => RepliesSection(), "assign" => AssignSection(), "push" => PushSection(), _ => ChannelSection(),
            });
        page.MaxWidth = 760;
        page.HorizontalAlignment = HorizontalAlignment.Left;
        page.Margin = new Thickness(32, 24, 32, 96);
        bodyHost.Content = page;
        UpdateBar();
    }

    /// 左边导航：总开关、八项（图标、名字、右边个数 / 时间、没绑项目的渠道有个小点）、底部值守电脑
    void BuildNav()
    {
        var stack = Ui.VFill(2);
        var enabled = new DeskSwitch(config.Bool("enabled") == true, v => { Set(config, "enabled", v); BuildNav(); });
        var master = Ui.H(10, Ui.VFill(2, Ui.Text(L("工单模式"), 12.5, FontWeight.SemiBold),
            Ui.Text(config.Bool("enabled") == true ? L("已启用") : L("未启用：配好渠道后打开"), 11, color: "Text2").Trim()).Grow(), enabled);
        stack.Children.Add(new Border { Child = master, Padding = new Thickness(10, 9), CornerRadius = new CornerRadius(8), Margin = new Thickness(0, 0, 0, 10) }
            .Res(Border.BackgroundProperty, DeskUi.Field));
        var channels = Arr("channels").OfType<JsonObject>().ToList();
        var hours = config["hours"] as JsonObject;
        var hoursOn = hours?.Bool("enabled") != false;
        Control Item(string id, string symbol, string? trailing = null, bool alert = false)
        {
            var on = section == id;
            var face = Ui.H(8, Ui.Sym(symbol, 12, on ? "Accent" : "Text2").Width(16), Ui.Text(SectionTitle(id), 12.5, on ? FontWeight.SemiBold : FontWeight.Normal).Trim().Shrink(),
                new Spacer(4), alert ? Ui.Dot(6, "Accent") : null, trailing is null ? null : Ui.Text(trailing, 11, color: "Text3").Trim());
            face.VerticalAlignment = VerticalAlignment.Center;
            return DeskUi.Row(face.Pad(8, 0).Height(30), () => ShowSection(id), on);
        }
        stack.Children.Add(Item("channels", "bubble.left.and.bubble.right", channels.Count == 0 ? null : channels.Count.ToString(),
            channels.Any(c => (c["projects"] as JsonArray)?.Count is null or 0)));
        stack.Children.Add(Item("agent", "cpu"));
        stack.Children.Add(Item("knowledge", "book"));
        stack.Children.Add(Item("queries", "list.bullet", Arr("queries").Count == 0 ? null : Arr("queries").Count.ToString()));
        stack.Children.Add(new Border { Height = 10 });
        stack.Children.Add(Item("hours", "clock", hoursOn ? $"{hours?.Str("start") ?? "09:00"}–{hours?.Str("end") ?? "18:00"}" : L("全天")));
        stack.Children.Add(Item("replies", "text.bubble"));
        stack.Children.Add(Item("assign", "arrow.triangle.branch", Arr("assign").Count == 0 ? null : Arr("assign").Count.ToString()));
        stack.Children.Add(Item("push", "bell"));
        // 底部：值守电脑（换一台 = 菜单）
        var current = hosts.OfType<JsonObject>().FirstOrDefault(h => h.Bool("current") == true);
        Control change = moving ? Ui.H(6, new Spinner(10), Ui.Text(L("正在搬到新电脑…"), 11, color: "Text2"))
            : new Tap(Ui.Text(L("机器人从这台电脑直连 · 换一台"), 11, color: "Text2").Wrap(), () => { }, 4).Keys("Transparent", "Fill05").WithMenu(HostItems);
        var host = new Border
        {
            Child = Ui.VFill(6, Ui.Text(L("值守电脑"), 11, color: "Text3"),
                Ui.H(7, Ui.Dot(7, DeskState.Shared.Online ? "Green" : "Text3"), Ui.Text(current is null ? L("这台电脑") : L(current.Str("name") ?? ""), 12.5, FontWeight.SemiBold).Trim()),
                change),
            Padding = new Thickness(10), CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1),
        }.Res(Border.BackgroundProperty, DeskUi.Content).Res(Border.BorderBrushProperty, DeskUi.Hair);
        var dock = new DockPanel { Margin = new Thickness(8) };
        DockPanel.SetDock(host, Dock.Bottom);
        dock.Children.Add(host);
        dock.Children.Add(stack);
        navHost.Content = dock;
    }

    /// 换值守电脑的菜单
    IEnumerable<Control> HostItems() =>
        hosts.OfType<JsonObject>().Select(h =>
        {
            var name = L(h.Str("name") ?? "");
            var on = h.Bool("online") == true;
            var mine = h.Bool("current") == true;
            return (Control)Ui.Item(name + (on ? "" : L("（不在线）")), () => _ = Move(h.Str("id") ?? "", name), enabled: on && !mine, check: mine ? "" : null);
        }).Concat([Ui.Divider(), DeskUi.Note(L("值守电脑连着机器人、跑 AI 客服；换电脑时对话、工单、设置和知识库一起搬过去"))]);

    static string Mask(string? value) => value is null || value.Length == 0 ? "—" : value.Length <= 6 ? value : value[..3] + "••••" + value[^3..];

    // MARK: 渠道与项目

    /// 一行一个机器人（同 Mac 的 channelRow）：渠道方块、名字、状态 · 渠道 · ID · 密钥、服务的项目标签，右边开关和「编辑」；最后一行「添加渠道」
    Control ChannelSection()
    {
        var channels = Arr("channels").OfType<JsonObject>().ToList();
        var live = DeskState.Shared.Channels.ToDictionary(c => c.Id);
        var rows = new List<Control?>();
        foreach (var node in channels)
        {
            var id = node.Str("id") ?? "";
            var kind = node.Str("kind") ?? "wecom";
            var name = node.Str("name") is { Length: > 0 } n ? n : Desk.KindName(kind) + (kind == "feishu" ? L(" · 自建应用机器人") : L(" · 智能机器人"));
            var ch = live.GetValueOrDefault(id);
            var status = ch?.Status ?? "";
            var off = node.Bool("enabled") == false;
            var statusText = off ? L("已停用") : status switch
            {
                "online" => L("已连接"), "connecting" => (ch?.Error ?? "").Length > 0 ? L("正在重连") : L("正在连接"), "error" => L("连接出错"),
                _ => id.StartsWith("new-") ? L("保存后连接") : L("未连接"),
            };
            var color = !off && status == "online" ? "Added" : !off && status == "error" ? "Accent" : "Text2";
            var idLine = " · " + Desk.KindName(kind) + " · " + (kind == "feishu" ? "App ID " + Mask(node.Str("appId")) : "Bot ID " + Mask(node.Str("botId")))
                         + " · " + (secretsSet.GetValueOrDefault(id) || secrets.ContainsKey(id) ? L("密钥已保存") : L("还没填密钥"));
            var statusRow = Ui.H(5, Ui.Dot(6, color == "Text2" ? "Text3" : color), Ui.Text(statusText, 11.5, color: color), Ui.Text(idLine, 11.5, color: "Text3").Trim().Shrink());
            var bound = (node["projects"] as JsonArray)?.OfType<JsonObject>().Select(p => p.Str("name") ?? "").Where(x => x.Length > 0).ToList() ?? [];
            var tags = Ui.H(5);
            if (bound.Count == 0) tags.Children.Add(DeskUi.Tag(L("还没绑定项目"), "Accent", "folder"));
            foreach (var b in bound.Take(4)) tags.Children.Add(DeskUi.Tag(b, "Text2", "folder"));
            if (bound.Count > 4) tags.Children.Add(DeskUi.Tag($"+{bound.Count - 4}", "Text2"));
            var info = Ui.VFill(5, Ui.Text(name, 13, FontWeight.SemiBold).Trim(), statusRow,
                ch is { Error.Length: > 0 } && !off ? Ui.Text(ch.Error, 11.5, color: "Accent", lines: 2).Wrap() : null, tags.Margin(0, 2, 0, 0));
            var enabled = new DeskSwitch(!off, v => { Set(node, "enabled", v); Build(); }).Tip(L("停用后这个机器人不再接待"));
            var row = Ui.HTop(12, DeskUi.ChannelTile(kind, 36), info.Grow(), enabled.Margin(0, 9, 0, 0), DeskUi.Button(L("编辑"), () => EditChannel(node), tight: true).Margin(0, 5, 0, 0));
            rows.Add(row.Pad(0, 12));
        }
        var dashed = new Rectangle { Width = 36, Height = 36, RadiusX = 9, RadiusY = 9, StrokeThickness = 1, StrokeDashArray = new Avalonia.Collections.AvaloniaList<double> { 4, 3 } }.Res(Shape.StrokeProperty, DeskUi.Hair2);
        var addFace = Ui.H(12, new Panel { Children = { dashed, Ui.Sym("plus", 14, "Text2").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center) } },
            Ui.Text(L("添加渠道"), 13), new Spacer(), Ui.Text(L("企业微信智能机器人 · 飞书自建应用"), 11.5, color: "Text3").Trim());
        rows.Add(new Tap(addFace.Pad(0, 12), () => EditChannel(null), 4).Keys("Transparent", "Fill03"));
        return Group(channels.Count == 0 ? L("还没接入渠道") : L("已接入 · %lld", channels.Count), L("密钥只保存在值守电脑上"), [.. rows]);
    }

    // MARK: 客服与模型 / 知识与口径 / 数据查询 / 工作时间 / 接待话术 / 自动指派 / 推送

    Control AgentSection()
    {
        var parallel = Counter((int)(config.Num("maxParallel") ?? 3), 1, 10, v => Set(config, "maxParallel", v));
        var locks = new WrapPanel();
        foreach (var text in new[] { L("只读知识库"), L("不改文件"), L("不执行命令"), L("不联网"), L("数据只读、只内部核实、不返回"), L("只能以提问人名义提交工单") })
            locks.Children.Add(DeskUi.Tag(text, "Text2", "lock").Margin(0, 0, 6, 6));
        return Ui.VFill(16,
            Group(L("客服"), null, [.. AgentRows(), Row(L("同时最多几位客服在回复"), parallel)]),
            Group(L("权限（锁定）"), null, locks.Pad(0, 12, 0, 6)));
    }

    Control KnowledgeSection() => Ui.VFill(16,
        Group(L("知识库"), null, Row(L("知识库文件夹"), Field(config, "kbDir", L("默认：数据目录里的 kiteline-desk/kb")))),
        Area(L("口径补充（团队自己写的回答规矩）"), "rules", L("例：退款、账号、订单类一律回复「需要同事协助处理，已为您转接」；不评价其他产品……")),
        Group(L("安全检查"), null, Row(L("回复里不许出现的词（逗号分隔）"),
            Field(config, "bannedWords", L("如 保证、绝对"), convert: ToArray, text: string.Join("、", List(config["bannedWords"]))))));

    Control QuerySection()
    {
        var rows = Arr("queries").OfType<JsonObject>().Select(q => (Control?)QueryRow(q)).ToList();
        rows.Add(AddRow(L("添加查询"), () =>
        {
            Arr("queries").Add(new JsonObject { ["name"] = "", ["desc"] = "", ["kind"] = "http", ["url"] = "", ["params"] = new JsonArray() });
            Build();
        }));
        return Group(Arr("queries").Count == 0 ? L("还没有查询") : L("只读查询 · %lld", Arr("queries").Count), null, [.. rows]);
    }

    Control HoursSection() => Ui.VFill(16, HoursBox(), Area(L("休息时间自动回复"), "restReply", L("您好，现在是休息时间……")));

    Control RepliesSection() => Ui.VFill(16,
        Area(L("有人打开窗口时的欢迎语（空 = 不发）"), "welcome", L("您好，我是在线客服，请问有什么可以帮您？")),
        Area(L("回复被拦下、客服出错时发的兜底话术"), "fallback", L("收到，稍后由同事回复您。")),
        Area(L("处理完成的告知"), "doneText", L("您之前反馈的「{问题}」，我们已经处理好了{处理}。{更新}请您再留意，有问题随时反馈。")),
        // 12-05 反馈：工单只在内部流转，提问人看不到，告知里不提工单
        Ui.Text(L("对方看不到工单，告知里不提工单：「{问题}」会换成对方反馈的问题，「{处理}」换成处理会话写的处理结果，「{更新}」换成下面那句更新提示。同一位提问人一起完成的几张合成一条。"), 11.5, color: "Text3").Wrap().Margin(0, -10, 0, 0),
        Group(L("完成告知"), null,
            Row(L("告知里默认加「更新到最新版本」"), new DeskSwitch(config.Bool("doneUpdateHint") != false, v => Set(config, "doneUpdateHint", v))),
            Row(L("那句话"), Field(config, "updateHint", L("更新到最新版本即可。")))));

    Control AssignSection()
    {
        var rows = Arr("assign").OfType<JsonObject>().Select(r => (Control?)RuleRow(r)).ToList();
        rows.Add(AddRow(L("添加规则"), () =>
        {
            Arr("assign").Add(new JsonObject { ["kind"] = "", ["platform"] = "", ["machine"] = "", ["cwd"] = "", ["agent"] = "claude-code" });
            Build();
        }));
        return Group(Arr("assign").Count == 0 ? L("还没有规则") : L("指派规则 · %lld", Arr("assign").Count), L("从上往下第一条对得上的生效"), [.. rows]);
    }

    Control PushSection()
    {
        var push = Obj("push");
        Control Push(string title, string key) => Row(title, new DeskSwitch(push.Bool(key) != false, v => Set(push, key, v)));
        return Group(L("推送到手机"), null, Push(L("工单处理完成，待你发版"), "review"), Push(L("处理会话等你确认、出错或停滞"), "attention"),
            Push(L("超出客服范围，需要你插话"), "handoff"), Push(L("回复被安全检查拦下"), "blocked"));
    }


    /// 添加 / 编辑渠道：小窗（名称、Bot ID / App ID、密钥、飞书的版本），密钥只在保存时交给值守电脑
    void EditChannel(JsonObject? original)
    {
        var channel = original is null ? new JsonObject { ["id"] = "new-" + Guid.NewGuid().ToString("N")[..6], ["kind"] = "wecom", ["name"] = "", ["enabled"] = true }
                                       : (JsonObject)original.DeepClone();
        var id = channel.Str("id") ?? "";
        var secretSet = secretsSet.GetValueOrDefault(id) || secrets.ContainsKey(id);
        var secret = "";
        Window? window = null;
        var formHost = new ContentControl();
        var okHost = new ContentControl();
        bool Valid() => channel.Str("kind") == "feishu" ? (channel.Str("appId") ?? "").Length > 0 && (secretSet || secret.Length > 0)
                                                       : (channel.Str("botId") ?? "").Length > 0 && (secretSet || secret.Length > 0);
        Tap ok = null!;
        void Draw()
        {
            var feishu = channel.Str("kind") == "feishu";
            var nameBox = Form.Field(channel.Str("name"), L("如 Kiteline 客服"), 240);
            nameBox.TextChanged += (_, _) => channel["name"] = nameBox.Text ?? "";
            var idBox = Form.Field(channel.Str(feishu ? "appId" : "botId"), feishu ? "cli_…" : L("必填"), 240);
            idBox.TextChanged += (_, _) => { channel[feishu ? "appId" : "botId"] = (idBox.Text ?? "").Trim(); ok.IsEnabled = Valid(); };
            var secretBox = Form.Field(secret, secretSet ? L("已保存，不改留空") : L("必填"), 240);
            secretBox.PasswordChar = '•';
            secretBox.TextChanged += (_, _) => { secret = secretBox.Text ?? ""; ok.IsEnabled = Valid(); };
            var rows = new List<Control?> { Form.Row(L("名称"), nameBox), Form.Row(feishu ? "App ID" : "Bot ID", idBox), Form.Row(feishu ? "App Secret" : "Secret", secretBox) };
            if (feishu)
            {
                var lark = (channel.Str("domain") ?? "").Length > 0;
                rows.Add(Form.Row(L("版本"), new LookSegmented([("feishu", L("飞书")), ("lark", "Lark")], lark ? "lark" : "feishu",
                    v => channel["domain"] = v == "lark" ? "https://open.larksuite.com" : null).Width(160)));
            }
            // 服务的项目（多选）：已绑但列表里没有的（那台电脑不在线）也照样列出来、能取消
            var picked = (channel["projects"] as JsonArray)?.OfType<JsonObject>().ToList() ?? [];
            var choices = projectChoices.Concat(picked.Where(p => !projectChoices.Any(c => SameProject(c, p)))).ToList();
            var projectRows = new List<Control?>();
            if (choices.Count == 0) projectRows.Add(Form.Block(Ui.Text(L("还没有项目：先在电脑上用 Claude Code 打开一个项目。"), 12, color: "Text3").Wrap()));
            foreach (var p in choices)
            {
                var item = p;
                var on = picked.Any(x => SameProject(x, item));
                var face = Ui.H(10, DeskUi.Check(on),
                    Ui.VFill(1, Ui.Text(item.Str("name") ?? "", 13).Trim(),
                        Ui.Text((item.Str("machine") ?? "") + " · " + item.Str("cwd"), 11.5, color: "Text3").Trim()).Grow());
                projectRows.Add(new Tap(face.Pad(12, 7), () =>
                {
                    var list = (channel["projects"] as JsonArray)?.OfType<JsonObject>().Select(x => (JsonObject)x.DeepClone()).ToList() ?? [];
                    var at = list.FindIndex(x => SameProject(x, item));
                    if (at >= 0) list.RemoveAt(at); else list.Add((JsonObject)item.DeepClone());
                    if (list.Count == 0) channel.Remove("projects"); else channel["projects"] = new JsonArray(list.ToArray<JsonNode?>());
                    Draw();
                }, 0).Keys("Transparent", "Fill05"));
            }
            var projectBox = new ScrollViewer { Content = Ui.VFill(0, projectRows.ToArray()), MaxHeight = 220, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
            formHost.Content = Ui.VFill(0,
                Ui.Text(feishu ? L("飞书开放平台 → 创建企业自建应用 → 添加「机器人」能力；事件订阅选「使用长连接接收事件」，订阅「接收消息」「用户进入与机器人的会话」；权限开通读取与发送单聊、群聊消息，获取用户基本信息。")
                               : L("企业微信管理后台 → 应用管理 → 智能机器人 → 创建，连接方式选「长连接」，复制 Bot ID 和 Secret。"), 12, color: "Text2").Wrap().Margin(10, 12, 10, 0),
                Form.Section(null, rows, L("密钥只保存在这台电脑上；保存后机器人从这台电脑直连，不经 Kiteline 服务器。")),
                Form.Section(picked.Count == 0 ? L("服务的项目") : L("服务的项目（已选 %lld 个）", picked.Count), [projectBox],
                    L("可多选。工单会带上项目、按项目指派处理；服务多个项目时，客服会先问清是哪个项目再建单。")));
            ok.IsEnabled = Valid();
        }
        ok = Form.Button(L("好"), () =>
        {
            if (!Valid()) return;
            var list = Arr("channels");
            if (original is null) list.Add(channel);
            else list[list.IndexOf(original)] = channel;
            if (secret.Length > 0) secrets[id] = secret;
            window?.Close();
            Build();
        }, prominent: true);
        var kind = new LookSegmented([("wecom", L("企业微信")), ("feishu", L("飞书"))], channel.Str("kind") ?? "wecom", v => { channel["kind"] = v; Draw(); }).Width(220);
        var remove = original is null ? null : Form.Button(L("删除渠道"), async () =>
        {
            if (!await Dialogs.Confirm(L("删除这个渠道？保存后机器人断开，已有的对话和工单保留。"), L("删除渠道"), destructive: true)) return;
            Arr("channels").Remove(original);
            window?.Close();
            Build();
        });
        var footer = Ui.H(10, remove, new Spacer(), Form.Button(L("取消"), () => window?.Close()), ok).Pad(20, 14, 20, 16);
        Draw();
        window = Dialog.Make(Ui.VFill(0, kind.HAlign(HorizontalAlignment.Left).Margin(20, 4, 20, 0), formHost.Margin(10, 0, 10, 0), footer), 520,
            original is null ? L("添加渠道") : L("编辑渠道"));
        window.KeyDown += (_, e) => { if (e.Key == Key.Escape) window.Close(); };
        Dialog.Show(window);
    }

    /// 客服一组的前几行：Agent、电脑（值守）、模型、对外名称
    List<Control> AgentRows()
    {
        var agent = Obj("agent");
        // 模型：值守那台电脑上能用的（带版本号，Claude Code 出了新版本、那台用过就列得出）；默认 = 跟随那台电脑上 Claude Code 自己的设置
        var currentModel = agent.Str("model") ?? "";
        var modelPick = Pick(ModelText(currentModel), () =>
        {
            var items = new List<Control> { Ui.Item(L("默认"), () => SetModel(""), check: currentModel.Length == 0 ? "" : null), Ui.Divider() };
            items.AddRange(ChatSheets.ModelChoices(currentModel, hostModels).Select(m => (Control)Ui.Item(m.Name, () => SetModel(m.Id), check: m.Id == currentModel ? "" : null)));
            if (currentModel.Length > 0 && !currentModel.StartsWith("claude-")) items.Insert(1, Ui.Item(currentModel, () => { }, check: ""));
            items.Add(Ui.Divider());
            items.Add(DeskUi.Note(L("列的是值守电脑上能用的模型；默认跟随那台电脑上 Claude Code 的设置")));
            return items;
        });
        void SetModel(string id) { agent["model"] = id; Build(); }
        // Agent：目前只有 Claude Code（客服要能锁成只读）；电脑：选值守电脑，换了就把对话、工单、设置、知识库搬过去
        var agentPick = Pick("Claude Code", () => new Control[]
        {
            Ui.Item("Claude Code", () => { }, check: ""), Ui.Divider(),
            DeskUi.Note(L("目前只支持 Claude Code：客服要能锁成只读（不改文件、不执行命令、不联网）")),
        });
        var current = hosts.OfType<JsonObject>().FirstOrDefault(h => h.Bool("current") == true);
        var hostName = current is null ? L("这台电脑") : L(current.Str("name") ?? "");
        Control hostPick = moving
            ? Ui.H(6, new Spinner(11), Ui.Text(L("正在搬到新电脑…"), 13, color: "Text2"))
            : Pick(hostName + L("（值守）"), HostItems, L("换值守电脑"));
        return [Row(L("Agent"), agentPick), Row(L("电脑"), hostPick), Row(L("模型"), modelPick),
            Row(L("对外名称"), Field(config, "brand", L("如 Kiteline（客服自称「Kiteline 客服」）")))];
    }
    /// 换值守电脑：确认后由电脑端把对话、工单、设置、知识库搬过去，旧的停下、新的开工
    async Task Move(string id, string name)
    {
        if (Dirty) { AppModel.Shared.Flash(L("先保存或还原改动，再换电脑")); return; }
        if (!await Dialogs.Confirm(L("客服换到「%@」，对话和工单一起搬过去。", name), L("换过去"), title: L("换值守电脑？"))) return;
        moving = true;
        Build();
        try
        {
            var reply = await AppModel.Shared.Api.Post("/api/desk/host", new JsonObject { ["id"] = id });
            if (reply.Bool("ok") != true) AppModel.Shared.Flash(L(reply.Str("error") ?? "换电脑失败"));
            else AppModel.Shared.Flash(L("客服已换到「%@」", name));
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); }
        moving = false;
        await Load();
        await DeskState.Shared.Refresh();
    }

    /// 一条数据查询：名称、方式（只读接口 / 本机命令）、说明、地址或命令、参数名、请求头（存在电脑上）
    Control QueryRow(JsonObject q)
    {
        var name = Field(q, "name", L("名称，如「订阅状态」"), right: false);
        name.FontWeight = FontWeight.SemiBold;
        var kindValue = q.Str("kind") ?? "http";
        var kind = Pick(kindValue == "command" ? L("本机命令") : L("只读接口"), () => new Control[]
        {
            Ui.Item(L("只读接口"), () => { Set(q, "kind", "http"); Build(); }, check: kindValue == "http" ? "" : null),
            Ui.Item(L("本机命令"), () => { Set(q, "kind", "command"); Build(); }, check: kindValue == "command" ? "" : null),
        });
        var remove = new Tap(Ui.Sym("minus.circle", 13, "Text2"), () => { Arr("queries").Remove(q); Build(); }, 4) { Width = 22, Height = 22 }.Keys("Transparent", "Fill06").Tip(L("删除"));
        var desc = Field(q, "desc", L("说明：什么时候用，如「提问人说付了钱没生效时，按订单号查」"), right: false);
        desc.FontSize = Look.Pt(12);
        Control target;
        if (kindValue == "command")
        {
            var argv = PlainBox(string.Join(" ", List(q["argv"])), L("命令，各段用空格分开，参数写成 {订单号}"), right: false, size: 12);
            argv.FontFamily = Look.Mono;
            argv.TextChanged += (_, _) => Set(q, "argv", new JsonArray((argv.Text ?? "").Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(x => (JsonNode?)JsonValue.Create(x)).ToArray()));
            target = argv;
        }
        else
        {
            var url = Field(q, "url", L("地址（GET），参数写成 {订单号}"), right: false);
            url.FontFamily = Look.Mono;
            url.FontSize = Look.Pt(12);
            var header = PlainBox("", L("请求头，如 Authorization: Bearer …；不改留空"), right: false, size: 12);
            header.PasswordChar = '•';
            header.TextChanged += (_, _) =>
            {
                var key = (q.Str("name") ?? "").Trim();
                if (key.Length == 0) return;
                if ((header.Text ?? "").Length > 0) querySecrets[key] = header.Text!; else querySecrets.Remove(key);
                UpdateBar();
            };
            target = Ui.VFill(6, url, header);
        }
        var parameters = Field(q, "params", L("参数名（逗号分隔），只能用提问人亲口给出的值"), convert: ToArray, text: string.Join(", ", List(q["params"])), right: false);
        parameters.FontSize = Look.Pt(12);
        return Ui.VFill(6, Ui.H(8, name.Grow(), kind, remove), desc, target, parameters).Pad(0, 8);
    }

    /// 工作时间（设计稿右栏第一框）：按工作时间受理、受理日（一 ~ 日小圆钮）、受理时间、休息日、调休上班日
    Control HoursBox()
    {
        var hours = Obj("hours");
        var on = hours.Bool("enabled") != false;
        var days = List(hours["days"]).Select(d => int.TryParse(d, out var x) ? x : 0).ToHashSet();
        if (hours["days"] is null) days = [1, 2, 3, 4, 5];
        var dayRow = Ui.H(4);
        string[] names = [L("一"), L("二"), L("三"), L("四"), L("五"), L("六"), L("日")];
        for (var i = 1; i <= 7; i++)
        {
            var day = i;
            var picked = days.Contains(day);
            var chip = new Tap(Ui.Text(names[day - 1], 12, color: picked ? "Text" : "Text3").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), () =>
            {
                if (!days.Remove(day)) days.Add(day);
                Set(hours, "days", new JsonArray(days.Order().Select(x => (JsonNode?)JsonValue.Create(x)).ToArray()));
                Build();
            }, 14) { Width = 28, Height = 28, BorderThickness = new Thickness(1) };
            if (picked) chip.Keys("AccentFill14", "AccentFill20").Res(Border.BorderBrushProperty, "AccentEdge32");
            else chip.Keys("Transparent", "Fill06").Res(Border.BorderBrushProperty, DeskUi.Hair2);
            dayRow.Children.Add(chip);
        }
        var start = Field(hours, "start", "09:00", 46);
        var end = Field(hours, "end", "18:00", 46, right: false);
        var rows = new[]
        {
            Row(L("受理日"), dayRow),
            Row(L("受理时间"), Ui.H(4, start, Ui.Text("–", 13, color: "Text3"), end)),
            Row(L("休息日（逗号分隔）"), Field(hours, "holidays", L("如 2026-10-01, 2026-10-02"), convert: ToArray, text: string.Join(", ", List(hours["holidays"])))),
            Row(L("调休上班日（逗号分隔）"), Field(hours, "workdays", L("如 2026-10-11"), convert: ToArray, text: string.Join(", ", List(hours["workdays"])))),
        };
        // 时区：工作时间、AI 客服说的「今天」「几点」都按它；默认跟随这台电脑（值守电脑的系统时区可能不一样）
        var zone = hours.Str("tz") ?? "";
        var follow = L("跟随这台电脑（%@）", Desk.ZoneLabel(Desk.LocalZoneId()));
        var zonePick = Pick(zone.Length == 0 ? follow : Desk.ZoneLabel(zone), () =>
        {
            var items = new List<Control> { Ui.Item(follow, () => { hours.Remove("tz"); hours.Remove("utcOffset"); Build(); }, check: zone.Length == 0 ? "" : null), Ui.Divider() };
            items.AddRange(Desk.CommonZones.Select(id => (Control)Ui.Item(Desk.ZoneLabel(id), () =>
            {
                hours["tz"] = id;
                try { hours["utcOffset"] = (int)TimeZoneInfo.FindSystemTimeZoneById(id).GetUtcOffset(DateTime.UtcNow).TotalMinutes; } catch (Exception) { hours.Remove("utcOffset"); }
                Build();
            }, check: zone == id ? "" : null)));
            items.Add(Ui.Divider());
            items.Add(DeskUi.Note(L("工作时间、AI 客服说的日期和时间都按这个时区")));
            return items;
        });
        foreach (var row in rows) { row.IsEnabled = on; row.Opacity = on ? 1 : 0.45; }
        return Group(L("受理时间"), null, [Row(L("按工作时间受理"), new DeskSwitch(on, v => { Set(hours, "enabled", v); Build(); })), .. rows, Row(L("时区"), zonePick)]);
    }

    /// 一条自动指派规则：类型 · 影响端 → 哪台电脑、哪个项目、哪个 agent 开会话处理
    Control RuleRow(JsonObject rule)
    {
        var kind = Field(rule, "kind", L("类型，如 缺陷"), 90, right: false);
        kind.FontWeight = FontWeight.SemiBold;
        // 影响端是补充说明：常规字重、次要色（类型才是这一条的标题）
        var platform = Field(rule, "platform", L("影响端，如 iPhone、iPad（空 = 不限）"), right: false);
        platform.Res(TextBox.ForegroundProperty, "Text2");
        var remove = new Tap(Ui.Sym("minus.circle", 13, "Text2"), () => { Arr("assign").Remove(rule); Build(); }, 4) { Width = 22, Height = 22 }.Keys("Transparent", "Fill06").Tip(L("删除"));
        var machines = AppModel.Shared.Sources.Select(s => s.Name).Where(n => n.Length > 0).Distinct().ToList();
        var machineName = rule.Str("machine") ?? "";
        var machine = Pick(machineName.Length == 0 ? L("本机") : machineName,
            () => new[] { "" }.Concat(machines).Select(m => (Control)Ui.Item(m.Length == 0 ? L("本机") : m, () => { Set(rule, "machine", m); Build(); }, check: m == machineName ? "" : null)),
            L("在哪台电脑上开处理会话"));
        var cwd = Field(rule, "cwd", L("项目文件夹（那台电脑上的路径）"), right: false);
        cwd.FontFamily = Look.Mono;
        cwd.FontSize = Look.Pt(12);
        var agentId = rule.Str("agent") is { Length: > 0 } a ? a : "claude-code";
        var agent = Pick(Agents.Info(agentId).Name, () => new[] { "claude-code", "codex" }
            .Select(id => (Control)Ui.Item(Agents.Info(id).Name, () => { Set(rule, "agent", id); Build(); }, check: id == agentId ? "" : null)));
        // 路径放进带底色的小输入框，看得出能改；右边的文件夹按钮：那台电脑上最近的项目，或浏览选别的文件夹（同 Mac）
        var cwdBox = new Border { Child = cwd, Height = 26, Padding = new Thickness(8, 0), CornerRadius = new CornerRadius(DeskUi.Radius) }.Res(Border.BackgroundProperty, DeskUi.Field);
        var folder = Kite.Style(new Tap(Ui.Sym("folder", 13, "Text2").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), null, DeskUi.Radius) { Width = 30 }, false, 26)
            .Tip(L("选择项目文件夹"));
        folder.WithMenu(() => FolderItems(rule, machineName));
        if (!projectsLoaded) LoadProjects();
        return Ui.VFill(6, Ui.H(8, kind, Ui.Text("·", 13, color: "Text3"), platform.Grow(), remove), Ui.H(8, machine, cwdBox.Grow(), folder, agent)).Pad(0, 8);
    }

    /// 那台电脑上有过会话的项目（/api/projects），给指派规则选项目文件夹
    static List<(string SourceId, string Cwd, string Name)> projects = [];
    static bool projectsLoaded;

    async void LoadProjects()
    {
        projectsLoaded = true;
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/projects");
            projects = reply.Arr("projects").Items().Where(p => p.Str("cwd") is not null)
                .Select(p => (p.Str("sourceId") ?? "", p.Str("cwd")!, p.Str("name") ?? System.IO.Path.GetFileName(p.Str("cwd")!.TrimEnd('/', '\\')))).ToList();
        }
        catch (Exception) { projectsLoaded = false; }
    }

    /// 规则选的电脑（空 / 本机 = 本机那个来源）
    static SourceInfo? RuleSource(string machine) =>
        AppModel.Shared.Sources.FirstOrDefault(s => machine.Length == 0 || machine == "本机" || machine == L("本机") ? s.Kind == "local" : s.Id == machine || s.Name == machine);

    IEnumerable<Control> FolderItems(JsonObject rule, string machineName)
    {
        var source = RuleSource(machineName);
        if (source is null) { yield return DeskUi.Note(L("那台电脑不在线，先在左边选一台在线的电脑")); yield break; }
        var current = rule.Str("cwd") ?? "";
        var mine = projects.Where(p => p.SourceId == source.Id).Take(10).ToList();
        foreach (var p in mine)
        {
            var path = p.Cwd;
            yield return Ui.Item(p.Name, () => { Set(rule, "cwd", path); Build(); }, check: path == current ? "" : null).Tip(path);
        }
        if (mine.Count > 0) yield return Ui.Divider();
        yield return Ui.Item(L("其他文件夹…"), async () =>
        {
            var start = current.Length > 0 ? current : FolderPicker.UsualStart(mine.Select(p => p.Cwd));
            if (await FolderPicker.Pick(source.Id, Lang.Machine(source.Name), start) is string picked) { Set(rule, "cwd", picked); Build(); }
        });
    }

    (string Key, string Value)? testSet;
    /// 自测：改一项（设置还没读回来就等读回来再改）
    public void SelfTestSection(string id) { if (Sections.Contains(id)) ShowSection(id); }

    public void SelfTestSet(string key, string value) { if (!loaded) { testSet = (key, value); return; } config[key] = value; Build(); }

    // MARK: 底部「有改动还没保存」

    void UpdateBar()
    {
        if (!Dirty && !saving) { barHost.Content = null; return; }
        var revert = DeskUi.Button(L("还原"), () => { config = (JsonObject)JsonNode.Parse(saved)!; secrets.Clear(); querySecrets.Clear(); Build(); }, ghost: true);
        var save = DeskUi.Button(saving ? L("正在保存…") : L("保存并应用"), () => _ = Save(), primary: true, enabled: !saving);
        var bar = Ui.H(10, Ui.Text(L("有改动还没保存"), 13), new Spacer(), revert, save).Pad(14, 10);
        var shadow = new Border { CornerRadius = new CornerRadius(12), IsHitTestVisible = false,
                                  BoxShadow = new BoxShadows(new BoxShadow { OffsetY = 8, Blur = 36, Spread = -4, Color = Palette.Color(0, 0.25) }) }
            .Res(Border.BackgroundProperty, "Sheet");
        barHost.Content = new Panel { Children = { shadow, DeskUi.Frame(bar, 10, "Sheet", DeskUi.Hair2) }, Margin = new Thickness(32, 0, 32, 16), MaxWidth = 760, HorizontalAlignment = HorizontalAlignment.Left };
    }
}
