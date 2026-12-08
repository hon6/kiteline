using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Kiteline.Model;
using Kiteline.Terminal;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 「添加设备 / Agent」引导（同 Mac 版 Sources/AddSourceWizard.swift、KitelineKit/Views/AgentSetup.swift；12-05 反馈：新用户上手门槛要低，添加都走引导）：
/// 第一步选类型 —— 在电脑上安装 Agent / Linux、Mac 服务器（SSH：用户名、IP、密码 → 一键免密）/ 另一台 Kiteline 电脑。
/// 会话列表空着时的「添加设备 / Agent」按钮、来源页的按钮都打开它
public static class AddSourceGuide
{
    static AppModel Model => AppModel.Shared;

    /// step：choose（选类型）/ agents / ssh / peer；changed：加好了（来源页跟着刷新）
    public static void Open(string step = "choose", Action? changed = null)
    {
        NavSheet.Open(L("添加设备 / Agent"), sheet =>
        {
            if (step == "agents") return Agents(sheet, changed);
            if (step == "ssh") return Ssh(sheet, changed);
            if (step == "peer") return Peer(sheet, changed);
            return Choose(sheet, changed);
        }, 620, 640);
    }

    static Control Choose(NavSheet sheet, Action? changed)
    {
        var box = new StackPanel { Spacing = 10, Margin = new Thickness(20, 6, 20, 20) };
        box.Children.Add(Ui.Text(L("Kiteline 会自动发现这些设备上的 Agent 会话，让你在手机和电脑上随时查看、回复和审批。请选择要添加的类型："), 12.5, color: "Text2", lines: 0).Wrap().Margin(0, 0, 0, 6));
        box.Children.Add(Option("sparkles", L("在电脑上安装 Agent"), L("还没有 Agent？一键安装 Claude Code、Codex 等，并引导登录。"), true,
            () => sheet.Push(L("一键安装 Agent"), s => Agents(s, changed))));
        box.Children.Add(Option("server.rack", L("Linux / Mac 服务器（SSH）"), L("在服务器上运行 Agent？填写用户名、IP 和密码即可连接，可一键配置免密登录。"), false,
            () => sheet.Push(L("添加 Linux / Mac 服务器"), s => Ssh(s, changed))));
        box.Children.Add(Option("desktopcomputer", L("另一台 Kiteline 电脑"), L("用对方电脑「手机访问」页上的 6 位验证码互联，合并查看两台电脑的会话。"), false,
            () => sheet.Push(L("添加另一台 Kiteline 电脑"), s => Peer(s, changed))));
        return NavSheet.Scroll(box);
    }

    static Control Option(string symbol, string title, string text, bool recommended, Action action)
    {
        var icon = Ui.Box(Ui.Sym(symbol, 18, recommended ? "Accent" : "Text").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), new Thickness(0), "Fill06", 10).Size(40, 40);
        var head = Ui.H(6, Ui.Text(title, 13.5, FontWeight.SemiBold),
            recommended ? Ui.Box(Ui.Text(L("新用户推荐"), 10.5, FontWeight.Medium, "Accent"), new Thickness(6, 1), "AccentFill14", 8) : null);
        var row = Ui.H(14, icon, Ui.VFill(3, head, Ui.Text(text, 12, color: "Text2", lines: 0).Wrap()).Grow().Shrink(), Ui.Sym("chevron.right", 12, "Text3"));
        return new Tap(row.Pad(12), action, 14).Keys("Fill035", "Fill08");
    }

    // MARK: 一键安装 Agent

    sealed record Row(string Id, string Name, string Kind, bool Installed, string Summary, string? Install, string? Login, string? LoginNote, string? AppUrl, bool Recommended, bool CanInstall, bool? LoggedIn = null, bool Outdated = false)
    {
        public static Row? Parse(JsonNode? n)
        {
            if (n.Str("id") is not string id) return null;
            var en = Lang.IsEnglish;
            string? Pick(string zh, string enKey) => en && n.Str(enKey) is { Length: > 0 } e ? e : n.Str(zh) is { Length: > 0 } z ? z : null;
            return new Row(id, n.Str("name") ?? id, n.Str("kind") ?? "cli", n.Bool("installed") ?? false, Pick("summary", "summaryEn") ?? "",
                n.Str("install") is { Length: > 0 } i ? i : null, n.Str("login") is { Length: > 0 } l ? l : null, Pick("loginNote", "loginNoteEn"),
                n.Str("appUrl") is { Length: > 0 } u ? u : null, n.Bool("recommended") ?? false, n.Bool("canInstall") ?? false, n.Bool("loggedIn"),
                n.Bool("outdated") ?? false);   // 装了但版本低于实测过的最低版本（12-08）：summary 是要升级到多少的说明
        }
    }

    static Control Agents(NavSheet sheet, Action? changed)
    {
        var devices = Model.Sources.Where(s => s.Online && s.Kind != "kiteline").ToList();
        var source = devices.FirstOrDefault(s => (s.Kind ?? "local") == "local")?.Id ?? devices.FirstOrDefault()?.Id;
        var box = new StackPanel { Spacing = 12, Margin = new Thickness(20, 6, 20, 20) };
        var list = new StackPanel { Spacing = 12 };
        var note = Ui.Text("", 12, color: "Text2", lines: 0).Wrap();
        note.IsVisible = false;
        note.PropertyChanged += (_, e) => { if (e.Property == TextBlock.TextProperty) note.IsVisible = !string.IsNullOrEmpty(note.Text); };   // 空着时不占一行
        Action<string, int>? handler = null;
        box.DetachedFromVisualTree += (_, _) => { if (handler is not null) TerminalStore.Shared.Exited -= handler; };
        string Device() => devices.FirstOrDefault(d => d.Id == source)?.Name ?? L("本机");
        // 下载源（12-08 反馈：下载要可以选镜像，最好能测速）：官方 / 国内 npm 镜像，每个写上在那台电脑上测出的速度
        var mirrorBox = new StackPanel { Spacing = 6, IsVisible = false };
        var mirrors = new List<(string Id, string Name, bool? Ok, double? Speed)>();
        var mirror = "official";
        string? fastest = null;
        var testing = false;
        var tested = new HashSet<string>();
        var mirrorable = new List<string>();

        void ApplyMirrors(System.Text.Json.Nodes.JsonNode? reply)
        {
            var found = reply.Arr("mirrors").Items().Select(n => n.Str("id") is string id
                ? (id, (Lang.IsEnglish ? n.Str("nameEn") : null) ?? n.Str("name") ?? id, n.Bool("ok"), n.Num("speed")) : default)
                .Where(m => m.Item1 is not null).ToList();
            if (found.Count > 0) { mirrors.Clear(); mirrors.AddRange(found!); }
            mirror = reply.Str("mirror") ?? mirror;
            fastest = reply.Str("fastest") ?? fastest;
            RenderMirrors();
        }

        static string? SpeedText(bool? ok, double? speed) => ok is null ? null : ok == false || speed is null ? L("连不上")
            : speed >= 1_000_000 ? $"{speed / 1_000_000:0.0} MB/s" : $"{Math.Max(1, (int)(speed / 1000))} KB/s";

        void RenderMirrors()
        {
            mirrorBox.Children.Clear();
            mirrorBox.IsVisible = mirrors.Count > 1;
            if (mirrors.Count <= 1) return;
            var action = testing
                ? (Control)Ui.Text(L("正在测速…"), 12, color: "Text2")
                : new Tap(Ui.Text(tested.Contains(source ?? "") ? L("重新测速") : L("测速"), 12, FontWeight.Medium, "Accent"), () => _ = TestSpeed(true));
            var head = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto") };
            head.Children.Add(Ui.Text(L("下载源"), 12, FontWeight.SemiBold, "Text2"));
            Grid.SetColumn(action, 1);
            head.Children.Add(action);
            mirrorBox.Children.Add(head);
            var chips = mirrors.Select(m =>
            {
                var speed = SpeedText(m.Ok, m.Speed);
                return (Control)new ScopeChip(speed is null ? m.Name : m.Name + " · " + speed, null, m.Id == fastest ? "bolt.fill" : null, m.Id == mirror,
                    () => _ = Choose(m.Id));
            }).ToList();
            mirrorBox.Children.Add(new FilterBar(chips, "agent-setup-mirror"));
            string text;
            if (mirror == "official")
            {
                var official = mirrors.FirstOrDefault(m => m.Id == "official");
                var best = mirrors.FirstOrDefault(m => m.Id == fastest);
                text = fastest is not null && fastest != "official" && (official.Speed ?? 0) < 1_000_000
                    ? L("官方源在这台电脑上较慢，建议改用「%@」。", best.Name) : L("按各 Agent 官方推荐的方式下载安装。");
            }
            else
            {
                var names = string.Join(L("、"), mirrorable.Take(3));
                text = names.Length == 0 ? L("有 npm 安装包的 Agent 会从所选镜像下载；其余仍按官方方式安装。")
                    : L("%@ 等有 npm 安装包的 Agent 会从所选镜像下载；其余仍按官方方式安装。", names);
            }
            mirrorBox.Children.Add(Ui.Text(text, 12, color: "Text2", lines: 0).Wrap());
        }

        // 选下载源：存到那台电脑上（watcher 的 setup-mirror.json），之后在那台上点「一键安装」都用它
        async Task Choose(string id)
        {
            if (source is null || id == mirror) return;
            var asked = source;
            var previous = mirror;
            mirror = id;
            RenderMirrors();
            try
            {
                var reply = await Model.Api.GetSlow("/api/agent-setup", new Dictionary<string, string> { ["source"] = asked, ["mirror"] = id, ["speed"] = "1" });
                if (asked == source) ApplyMirrors(reply);
            }
            catch (Exception e) { mirror = previous; RenderMirrors(); note.Text = e.Message; }
        }

        // 在那台电脑上测各下载源的速度（约 10 秒；watcher 记 10 分钟，force 时重测）
        async Task TestSpeed(bool force)
        {
            if (source is null || testing) return;
            var asked = source;
            testing = true;
            tested.Add(asked);
            RenderMirrors();
            try
            {
                var reply = await Model.Api.GetSlow("/api/agent-setup", new Dictionary<string, string> { ["source"] = asked, ["speed"] = force ? "force" : "1" });
                if (asked == source) { testing = false; ApplyMirrors(reply); }
            }
            catch (Exception e) { if (asked == source) note.Text = L("测速失败：%@", e.Message); }
            finally { testing = false; RenderMirrors(); }
        }

        async Task Load()
        {
            list.Children.Clear();
            if (source is null) { note.Text = L("没有在线的电脑"); return; }
            note.Text = L("正在读取…");
            try
            {
                var asked = source;
                var reply = await Model.Api.Get("/api/agent-setup", new Dictionary<string, string> { ["source"] = asked, ["auth"] = "1" });
                if (asked != source) return;   // 等回复期间已切到别的设备
                list.Children.Clear();
                var rows = reply.Arr("agents").Items().Select(Row.Parse).OfType<Row>().ToList();
                note.Text = rows.Count == 0 ? L("这台电脑上的 Kiteline 组件版本较旧，请先更新后再试") : "";
                mirrorable.Clear();
                mirrorable.AddRange(reply.Arr("agents").Items().Where(n => n.Bool("mirrorable") == true).Select(n => n.Str("name") ?? ""));
                ApplyMirrors(reply);
                // 老版本 watcher 不给下载源：不显示这一节；新的每台电脑第一次打开时自动测一次速
                if (mirrors.Count > 1 && !tested.Contains(asked)) _ = TestSpeed(false);
                var installed = rows.Where(r => r.Installed).ToList();
                var missing = rows.Where(r => !r.Installed).ToList();
                if (installed.Count > 0) list.Children.Add(Section(L("已安装"), installed));
                if (missing.Count > 0) list.Children.Add(Section(installed.Count == 0 ? L("选择要安装的 Agent") : L("还可以安装"), missing));
            }
            catch (Exception e) { note.Text = e.Message; }
        }

        Control Section(string title, List<Row> rows)
        {
            var card = new StackPanel();
            for (var i = 0; i < rows.Count; i++)
            {
                card.Children.Add(RowView(rows[i]));
                if (i < rows.Count - 1) card.Children.Add(Ui.Rule("Separator", 0.5).Margin(44, 0, 0, 0));
            }
            return Ui.VFill(6, Ui.Text(title, 11.5, FontWeight.Medium, "Text2"), Card.Make(card, 4, 12));
        }

        Control RowView(Row row)
        {
            Control? action = null;
            if (row.Installed && row.Outdated && row.CanInstall)
                // 版本太旧：重新安装就是装最新版
                action = Form.Button(L("升级"), () => Start(row, "install"), true).Tip(L("重新安装最新版"));
            else if (row.Installed && row.LoggedIn == true)
                // 已登录：不再给「登录」按钮（12-06），换账号从右键菜单「重新登录」
                action = Ui.H(5, Ui.Sym("checkmark.circle.fill", 15, "Green"), Ui.Text(L("已登录"), 12, FontWeight.Medium, "Text2")).Tip(L("已安装并已登录"));
            else if (row.Installed)
                // 只有确定没登录才给「登录」按钮；判断不了登录状态的不显示（12-08），要登录从右键菜单进。对号只表示已登录，不和「登录」按钮并排
                action = row.Login is not null && row.LoggedIn == false ? Form.Button(L("登录"), () => Start(row, "login"))
                    : Ui.H(5, Ui.Sym("checkmark.circle.fill", 15, "Green"), Ui.Text(L("已安装"), 12, FontWeight.Medium, "Text2"));
            else if (row.CanInstall)
                action = Form.Button(L("一键安装"), () => Start(row, "install"), row.Recommended);
            else if (row.AppUrl is string url)
                action = Form.Button(L("前往下载"), () => OpenUrl(url));
            var head = Ui.H(6, Ui.Text(row.Name, 13, FontWeight.SemiBold),
                row.Recommended && !row.Installed ? Ui.Box(Ui.Text(L("推荐"), 10.5, FontWeight.Medium, "Accent"), new Thickness(5, 1), "AccentFill14", 8) : null);
            var line = Ui.H(10, Ui.Box(new AgentGlyph(row.Id, 18, "Text").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), new Thickness(0), "Fill06", 7).Size(28, 28),
                Ui.VFill(2, head, row.Summary.Length > 0 ? Ui.Text(row.Summary, 11.5, color: row.Outdated ? "Orange" : "Text2", lines: row.Outdated ? 0 : 2).Wrap() : null).Grow().Shrink(), action).Pad(10, 8);
            var menu = row.Installed && row.LoggedIn != false && row.Login is not null;
            if (menu)
                line.Background = Avalonia.Media.Brushes.Transparent;   // 整行都能右键
            return menu
                ? line.Menu(() => [Ui.Item(row.LoggedIn == true ? L("重新登录") : L("登录"), () => Start(row, "login"))])
                : line;
        }

        async void Start(Row row, string phase)
        {
            if (source is null) return;
            var key = $"{source}#kl-setup-{Guid.NewGuid().ToString("N")[..8]}";
            TermInfo? term;
            try { term = await TerminalStore.Shared.OpenSetup(key, row.Id, phase, 96, 22); }
            catch (Exception e) { note.Text = e.Message; return; }
            if (term is null) return;
            ShowRun(row, phase, key, term.Id);
        }

        void ShowRun(Row row, string phase, string key, string termId)
        {
            var installing = phase == "install";
            box.Children.Clear();
            box.Children.Add(Ui.H(10, new AgentGlyph(row.Id, 20, "Text"), Ui.VFill(2,
                Ui.Text(installing ? L("安装 %@", row.Name) : L("登录 %@", row.Name), 15, FontWeight.SemiBold),
                Ui.Text(L("在「%@」上", Device()), 11.5, color: "Text2"))));
            box.Children.Add(Steps(installing ? 1 : 2));
            var view = new TermView(key, termId, 12) { Height = 300 };
            box.Children.Add(new Border { Child = view, Padding = new Thickness(6), CornerRadius = new CornerRadius(10), ClipToBounds = true,
                Background = TermColors.For(Application.Current?.ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark).Background });
            box.Children.Add(Ui.Text(installing ? L("安装过程中如需输入电脑的登录密码或确认，请直接在上方终端中输入。")
                : row.LoginNote ?? L("请按终端中的提示完成登录。如需在浏览器中打开链接，可在终端中点击或复制链接。完成后退出即可。"), 12, color: "Text2", lines: 0).Wrap());
            var stop = Form.Button(installing ? L("停止安装") : L("结束登录"), async () =>
            {
                await TerminalStore.Shared.Close(key, termId);
                if (installing) Back(); else Done(await Fresh(row));
            });
            box.Children.Add(Ui.H(10, new Spacer(), stop));
            Dispatcher.UIThread.Post(view.FocusInput, DispatcherPriority.Background);
            if (handler is not null) TerminalStore.Shared.Exited -= handler;
            handler = (id, code) =>
            {
                if (id != termId) return;
                Dispatcher.UIThread.Post(async () => await Finished(row, phase, code));
            };
            TerminalStore.Shared.Exited += handler;
        }

        async Task Finished(Row row, string phase, int code)
        {
            if (handler is not null) { TerminalStore.Shared.Exited -= handler; handler = null; }
            if (phase == "login") { Done(await Fresh(row)); return; }
            var fresh = await Fresh(row);
            Row? now = ReferenceEquals(fresh, row) ? null : fresh;
            box.Children.Clear();
            box.Children.Add(Ui.H(10, new AgentGlyph(row.Id, 20, "Text"), Ui.Text(L("安装 %@", row.Name), 15, FontWeight.SemiBold)));
            if (code == 0 || now?.Installed == true)
            {
                row = now ?? row;
                if (row.Login is null) { Done(row); return; }
                box.Children.Add(Steps(2));
                box.Children.Add(Ui.H(6, Ui.Sym("checkmark.circle.fill", 15, "Green"), Ui.Text(L("%@ 已安装完成。", row.Name), 13)));
                box.Children.Add(Ui.Text(row.LoginNote ?? L("下一步登录你的账号，登录后即可开始使用。"), 12, color: "Text2", lines: 0).Wrap());
                box.Children.Add(Ui.H(10, new Spacer(), Form.Button(L("稍后登录"), () => Done(row, skipped: true)), Form.Button(L("登录 %@", row.Name), () => Start(row, "login"), true)));
            }
            else
            {
                box.Children.Add(Ui.H(6, Ui.Sym("xmark.circle", 15, "Red"), Ui.Text(L("%@未完成（退出码 %@）。可以查看上面的输出后重试，或换一种安装方式。", L("安装"), code.ToString()), 13, color: "Red", lines: 0).Wrap().Shrink()));
                box.Children.Add(Ui.H(10, new Spacer(), Form.Button(L("返回"), Back), Form.Button(L("重试"), () => Start(row, "install"), true)));
            }
        }

        /// 重新查这一家（带登录状态）；查不到就原样返回
        async Task<Row> Fresh(Row row)
        {
            try
            {
                var reply = await Model.Api.Get("/api/agent-setup", new Dictionary<string, string> { ["source"] = source!, ["auth"] = "1" });
                return reply.Arr("agents").Items().Select(Row.Parse).OfType<Row>().FirstOrDefault(r => r.Id == row.Id) ?? row;
            }
            catch { return row; }
        }

        void Done(Row row, bool skipped = false)
        {
            box.Children.Clear();
            box.Children.Add(Steps(3));
            // 确定没登录就别报「已就绪」（12-08 实测直接点「结束登录」也显示已就绪）
            var notIn = row.LoggedIn == false && row.Login is not null;
            if (notIn)
                box.Children.Add(Ui.H(8, Ui.Sym(skipped ? "checkmark.circle" : "exclamationmark.circle", 18, skipped ? "Text2" : "Orange"),
                    Ui.Text(skipped ? L("%@ 已安装，登录后即可使用；可以现在登录，也可以稍后再登录。", row.Name)
                                    : L("还没有检测到 %@ 已登录。可以重新登录，也可以稍后再登录。", row.Name), 13, lines: 0).Wrap().Shrink()));
            else
                box.Children.Add(Ui.H(8, Ui.Sym("checkmark.seal.fill", 18, "Green"),
                    Ui.Text(L("%@ 已就绪。之后在这台电脑上用它工作，会话会自动出现在 Kiteline 中。", row.Name), 13, lines: 0).Wrap().Shrink()));
            box.Children.Add(Ui.H(10, new Spacer(),
                notIn ? Form.Button(skipped ? L("登录") : L("重新登录"), () => Start(row, "login")) : Form.Button(L("再装一个"), Back),
                Form.Button(L("完成"), () => { changed?.Invoke(); sheet.Close(); }, true)));
        }

        void Back()
        {
            box.Children.Clear();
            Header();
            _ = Load();
        }

        void Header()
        {
            box.Children.Add(Ui.Text(L("选择要安装的编程 Agent。安装使用各家官方推荐的方式，在终端中进行，过程清晰可见；安装完成后会引导你登录。"), 12.5, color: "Text2", lines: 0).Wrap());
            if (devices.Count > 1)
            {
                // 设备一般就几台：平铺成一排胶囊（同项目页设备筛选），点一下切换（12-06 反馈：不要下拉，像 Tab 切换）
                var chips = devices.Select(d => (Control)new ScopeChip(d.Name, null, d.Kind == "ssh" ? "server.rack" : "desktopcomputer", d.Id == source, () =>
                {
                    if (d.Id == source) return;
                    source = d.Id;
                    mirrors.Clear();
                    fastest = null;
                    box.Children.Clear();
                    Header();
                    _ = Load();
                })).ToList();
                box.Children.Add(Ui.V(6, Ui.Text(L("安装到"), 12, FontWeight.SemiBold, "Text2"), new FilterBar(chips, "agent-setup-device")));
            }
            RenderMirrors();
            box.Children.Add(mirrorBox);
            box.Children.Add(note);
            box.Children.Add(list);
        }

        Header();
        _ = Load();
        return NavSheet.Scroll(box);
    }

    /// 1 安装 → 2 登录 → 3 完成
    static Control Steps(int current)
    {
        var names = new[] { L("安装"), L("登录"), L("完成") };
        var row = new List<Control?>();
        for (var i = 0; i < 3; i++)
        {
            var state = i + 1 < current ? 2 : i + 1 == current ? 1 : 0;
            row.Add(Ui.H(4, Ui.Sym(state == 2 ? "checkmark.circle.fill" : "circle.fill", 11, state == 0 ? "Text3" : "Accent"),
                Ui.Text(names[i], 12, state == 1 ? FontWeight.SemiBold : FontWeight.Normal, state == 0 ? "Text2" : "Text")));
            if (i < 2) row.Add(Ui.Rule("Separator", 1).Size(18, 1));
        }
        return Ui.H(6, row.ToArray());
    }

    // MARK: SSH 服务器

    static Control Ssh(NavSheet sheet, Action? changed)
    {
        var box = new StackPanel { Spacing = 12, Margin = new Thickness(20, 6, 20, 20) };
        var user = Form.Field("", L("如 root、ubuntu"), 300);
        var host = Form.Field("", L("如 192.168.1.20"), 220);
        var port = Form.Field("", "22", 70);
        var password = Form.Field("", L("服务器的登录密码（已配置免密时可不填）"), 300);
        password.PasswordChar = '•';
        var name = Form.Field("", L("可选，如「公司服务器」"), 300);
        var message = Ui.Text("", 12, color: "Text2", lines: 0).Wrap();
        var stepsHost = new ContentControl { Content = SshSteps(0) };
        Control Field(string label, Control input) => Ui.H(10, Ui.Text(label, 12.5).Size(80, double.NaN), input);

        var form = Ui.VFill(10,
            Field(L("用户名"), user),
            Field(L("IP 或域名"), Ui.H(8, host, Ui.Text(L("端口"), 12.5, color: "Text2"), port)),
            Field(L("密码"), password),
            Field(L("显示名"), name),
            Ui.Text(L("服务器需已开启 SSH 并安装 python3（大多数 Linux 发行版和 macOS 自带）。"), 11.5, color: "Text3", lines: 0).Wrap());
        Tap? connect = null;
        Flex? bottom = null;
        var connected = Card.Make(new Border(), 14);
        connected.IsVisible = false;
        JsonObject Body() => new()
        {
            ["user"] = user.Text ?? "", ["host"] = host.Text ?? "", ["port"] = port.Text ?? "",
            ["password"] = password.Text ?? "", ["name"] = (name.Text ?? "").Trim(),
        };
        void Added(string dest)
        {
            password.Text = "";
            Model.Flash(L("已添加「%@」，首次连接会自动部署观察器", (name.Text ?? "").Trim() is { Length: > 0 } n ? n : dest));
            changed?.Invoke();
            sheet.Close();
        }
        connect = Form.Button(L("连接"), async () =>
        {
            if ((host.Text ?? "").Trim().Length == 0) return;
            connect!.IsEnabled = false;
            stepsHost.Content = SshSteps(1);
            message.Classes.Clear();
            message.Text = L("正在通过 ssh 连接…");
            try
            {
                var reply = await Model.Api.Post("/api/desktop/sources/ssh/check", Body());
                if (reply.Str("mode") == "added") { Added(reply.Str("destination") ?? ""); return; }
                // 密码对了：下一步一键免密
                var dest = reply.Str("destination") ?? "";
                stepsHost.Content = SshSteps(2);
                form.IsVisible = false;
                bottom!.IsVisible = false;
                message.Text = "";
                Tap? trust = null;
                trust = Form.Button(L("一键免密并添加"), async () =>
                {
                    trust!.IsEnabled = false;
                    message.Text = L("正在配置免密登录…");
                    try
                    {
                        var done = await Model.Api.Post("/api/desktop/sources/ssh/trust", Body());
                        Added(done.Str("destination") ?? dest);
                    }
                    catch (Exception e) { message.Text = e.Message; trust.IsEnabled = true; }
                }, true);
                var back = Form.Button(L("返回修改"), () => { connected.IsVisible = false; form.IsVisible = true; bottom!.IsVisible = true; stepsHost.Content = SshSteps(0); connect.IsEnabled = true; });
                connected.Child = Ui.VFill(10,
                    Ui.H(10, Ui.Sym("checkmark.circle.fill", 18, "Green"), Ui.VFill(2, Ui.Text(L("已连接 %@", dest), 13, FontWeight.SemiBold), Ui.Text(L("密码正确，服务器环境满足要求。"), 11.5, color: "Text2"))),
                    Ui.Text(L("Kiteline 需要免密登录才能持续连接这台服务器。点「一键免密并添加」会把本机的 SSH 公钥（~/.ssh/id_ed25519.pub，没有时自动生成）加入服务器的 ~/.ssh/authorized_keys，之后 Kiteline 和 VS Code 都能免密连接。"), 12, color: "Text2", lines: 0).Wrap(),
                    Ui.H(10, back, new Spacer(), trust));
                connected.IsVisible = true;
            }
            catch (Exception e)
            {
                message.Text = e.Message;
                stepsHost.Content = SshSteps(0);
                connect.IsEnabled = true;
            }
        }, true);
        bottom = Ui.H(10, new Spacer(), Form.Button(L("取消"), sheet.Close), connect);
        box.Children.Add(Ui.Text(L("填写服务器的用户名、地址和密码，Kiteline 会先连接检查，再一键配置免密登录。密码只用于这一次连接，不会被保存。"), 12.5, color: "Text2", lines: 0).Wrap());
        box.Children.Add(stepsHost);
        box.Children.Add(form);
        box.Children.Add(connected);
        box.Children.Add(message);
        box.Children.Add(bottom);
        Dispatcher.UIThread.Post(() => user.Focus(), DispatcherPriority.Background);
        return NavSheet.Scroll(box);
    }

    static Control SshSteps(int current)
    {
        var names = new[] { L("填写信息"), L("连接检查"), L("免密登录") };
        var row = new List<Control?>();
        for (var i = 0; i < 3; i++)
        {
            var on = i <= current;
            row.Add(Ui.H(4, Ui.Sym(i < current ? "checkmark.circle.fill" : "circle.fill", 11, on ? "Accent" : "Text3"),
                Ui.Text(names[i], 12, i == current ? FontWeight.SemiBold : FontWeight.Normal, on ? "Text" : "Text2")));
            if (i < 2) row.Add(Ui.Rule("Separator", 1).Size(18, 1));
        }
        return Ui.H(6, row.ToArray());
    }

    // MARK: Kiteline 电脑

    static Control Peer(NavSheet sheet, Action? changed)
    {
        var box = new StackPanel { Spacing = 10, Margin = new Thickness(20, 6, 20, 20) };
        var addressBox = Form.Field("", L("地址（IP 或域名，如 192.168.1.20；端口不是 8766 时写成 IP:端口；留空则经中继）"), 520);
        var codeBox = Form.Field("", L("6 位验证码"), 520);
        var message = Ui.Text("", 12, color: "Text2", lines: 0).Wrap();
        Tap? confirm = null;
        confirm = Form.Button(L("添加"), async () =>
        {
            var address = (addressBox.Text ?? "").Trim();
            var code = new string((codeBox.Text ?? "").Where(char.IsDigit).ToArray());
            if (code.Length != 6) { message.Text = L("请输入对方电脑上显示的 6 位验证码"); return; }
            confirm!.IsEnabled = false;
            message.Text = address.Length == 0 ? L("正在经 Kiteline 中继查找这个验证码对应的电脑…") : L("已发出请求，请在那台电脑上点「允许」（60 秒内）");
            try
            {
                await Model.Api.Post("/api/desktop/sources/peer/add", new JsonObject { ["address"] = address, ["code"] = code });
                changed?.Invoke();
                sheet.Close();
            }
            catch (Exception e) { message.Text = e.Message; confirm.IsEnabled = true; }
        }, true);
        box.Children.Add(Ui.Text(L("在那台电脑上打开 Kiteline「设置 → 手机访问」，填入它的地址和页面上显示的 6 位验证码，再到那台电脑上点「允许」。两台电脑之间先直接连接（局域网、公网 IP 或你自己的组网，免费），都连不上（不在同一网络、对方没有公网地址）时，开通了 Kiteline Pro 的电脑会自动经 Kiteline 中继连接；不知道地址时，地址留空、只填验证码，也会经中继添加。"), 12, color: "Text2", lines: 0).Wrap());
        box.Children.Add(addressBox);
        box.Children.Add(codeBox);
        box.Children.Add(message);
        box.Children.Add(Ui.H(10, new Spacer(), Form.Button(L("取消"), sheet.Close), confirm));
        return NavSheet.Scroll(box);
    }

    static void OpenUrl(string url)
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (Exception) { }
    }
}

/// 会话列表空着时居中显示（12-05 用户，同 Mac 版 EmptySessionsGuide）：没有 agent / 设备 → 「添加设备 / Agent」；
/// 没有项目 → 「打开项目」（新建任务时选电脑和文件夹）；都有 → 原来的提示 + 「打开项目」
public static class EmptySessionsGuide
{
    /// 在线设备上有没有装好的 agent：null = 还没问到；老 watcher 不认的当作「有」（不乱引导）
    static bool? hasAgent;
    static DateTime askedAt = DateTime.MinValue;
    static bool asking;
    public static event Action? Changed;

    static async void Refresh()
    {
        if (asking || DateTime.UtcNow - askedAt < TimeSpan.FromSeconds(30)) return;
        var live = AppModel.Shared.Sources.Where(s => s.Online && s.Kind != "kiteline").ToList();
        if (live.Count == 0) return;
        asking = true;
        askedAt = DateTime.UtcNow;
        bool found = false, unknown = false;
        foreach (var source in live)
        {
            try
            {
                var reply = await AppModel.Shared.Api.Get("/api/agent-setup", new Dictionary<string, string> { ["source"] = source.Id });
                var agents = reply.Arr("agents").Items().ToList();
                if (agents.Count == 0) unknown = true;
                if (agents.Any(a => a.Bool("installed") == true)) found = true;
            }
            catch { unknown = true; }
        }
        asking = false;
        var next = found || unknown;
        if (next != hasAgent) { hasAgent = next; Changed?.Invoke(); }
    }

    public static Control Make()
    {
        Refresh();
        Control Card(string symbol, string title, string text, string action, Action perform) => Ui.Stack(Orientation.Vertical, 10, Align.Center, [
            Ui.Sym(symbol, 26, "Text2"),
            Ui.Text(title, 13.5, FontWeight.SemiBold),
            new TextBlock { Text = text, FontSize = Look.Pt(11.5), TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, MaxWidth = 240 }.Res(TextBlock.ForegroundProperty, "Text2"),
            Form.Button(action, perform, prominent: true).Margin(0, 2, 0, 0)]);
        var add = new Tap(Ui.Text(L("添加设备 / Agent"), 11.5, color: "Text2").Pad(8, 3), () => AddSourceGuide.Open(), 6).Keys("Transparent", "Fill08");
        Control body;
        if (hasAgent == false)
            body = Card("sparkles", L("还没有可用的 Agent"), L("安装 Claude Code、Codex 等编程 Agent，或添加一台已经装好 Agent 的服务器、电脑。"),
                L("添加设备 / Agent"), () => AddSourceGuide.Open());
        else if (ProjectList.Loaded && ProjectList.Items.Count == 0)
            body = Ui.Stack(Orientation.Vertical, 12, Align.Center, [Card("folder.badge.plus", L("还没有项目"), L("打开电脑上的一个项目文件夹，选择 Agent，开始第一个任务。"),
                L("打开项目"), () => MainModel.Shared.NewTask()), add]);
        else
            body = Ui.Stack(Orientation.Vertical, 12, Align.Center, [Card("moon.stars", L("没有运行中的会话"), L("打开一个项目开始新任务；在 VS Code 或终端中运行的 Agent 会话也会自动出现在这里。"),
                L("打开项目"), () => MainModel.Shared.NewTask()), add]);
        body.HorizontalAlignment = HorizontalAlignment.Center;
        return body;
    }
}
