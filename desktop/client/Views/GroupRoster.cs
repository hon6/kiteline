using System.ComponentModel;
using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

// 会话群的成员（同 iOS / Mac 版 Views/GroupRoster.swift；后台有 groupRoles 时才用，老版本后台还是 GroupsPage 里原来的成员面板）：
// - 成员条（Strip）：群聊页顶上一排成员（agent 的标志、角色、在不在干活），负责人排最前；点成员进它的设置，末尾「管理成员」
// - 成员面板：两页。名单页以 agent 为单位列出来，勾上 = 参与，下面是装着它的电脑；点 agent 进设置页（在这里选电脑、项目、
//   负责人、角色、职责、模型、思考强度、锁定），改完要点「确定」才生效，然后回名单页
// 面板放在群聊页右边的成员栏里（够宽常驻、窄的一列从顶上落下来，见 GroupChatPage.Place）

public sealed class GroupRosterPanel : StackPanel
{
    readonly string id;
    readonly Action close;
    readonly Action<string> mention;

    /// 设置页正在看的：哪个 agent、哪台电脑、哪个成员（null = 这台电脑上还没有，打开「参与」就是拉它进群）；agentId 为 null = 名单页
    string? agentId, memberKey;
    string sourceId = "";
    Draft draft = new(), baseline = new();
    bool customRole, saving;
    /// 各台电脑上的项目（/api/projects）：拉 agent 进群时选在哪个项目里开会话
    static List<(string SourceId, string Cwd, string Name)> projects = [];
    static bool projectsLoaded;

    /// 设置页上能改的几项（先改在这里，点「确定」才生效）；Model / Effort 空 = 跟随会话自己的
    sealed record Draft
    {
        public bool Joined, Lead, Lock;
        /// null = 跟着角色走（评审、调研默认只读，同电脑端 _review_role）
        public bool? ReadOnly;
        public string Cwd = "", Role = "", Duty = "", Model = "", Effort = "";
    }

    /// 评审、调研这类角色默认只读（判断和电脑端一致）
    static bool ReviewRole(string role) =>
        System.Text.RegularExpressions.Regex.IsMatch(role, "评审|审查|审核|审阅|调研|研究|review|research|audit", System.Text.RegularExpressions.RegexOptions.IgnoreCase);

    /// 名单页的一行：一个 agent、它装在哪几台电脑上、群里哪几个成员是它
    sealed record Row(string Id, string Name, List<GroupAgentDevice> Devices, List<GroupMember> Members)
    {
        public bool Usable => Devices.Any(d => d.Ok);
    }

    public GroupRosterPanel(string id, Action close, Action<string> mention)
    {
        this.id = id;
        this.close = close;
        this.mention = mention;
        Margin = new Thickness(12, 2, 12, 16);
        void Changed(object? s, PropertyChangedEventArgs e)
        {
            if (e.PropertyName == nameof(GroupState.Agents)) Dispatcher.UIThread.Post(Refresh);
        }
        AttachedToVisualTree += (_, _) =>
        {
            GroupState.Shared.PropertyChanged += Changed;
            if (!projectsLoaded) LoadProjects();
        };
        DetachedFromVisualTree += (_, _) => GroupState.Shared.PropertyChanged -= Changed;
    }

    async void LoadProjects()
    {
        projectsLoaded = true;
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/projects");
            projects = reply.Arr("projects").Items().Where(p => p.Str("cwd") is not null)
                .Select(p => (p.Str("sourceId") ?? "", p.Str("cwd")!, p.Str("name") ?? System.IO.Path.GetFileName(p.Str("cwd")!.TrimEnd('/', '\\')))).ToList();
            Refresh();
        }
        catch (Exception) { projectsLoaded = false; }
    }

    // MARK: 成员条

    public static Control Strip(GroupInfo group, Action<string> pick, Action manage)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(14, 7, 14, 7) };
        foreach (var m in group.Roster)
        {
            var lead = m.Key == group.Lead;
            var sub = string.Join(" · ", new[] { Agents.Info(m.AgentId).Name, m.Model is null ? null : Tools.ModelName(m.Model) }.Where(s => !string.IsNullOrEmpty(s)));
            var chip = new Tap(Ui.H(7, Face(m.AgentId, m.Key, 26), Ui.V(0, Ui.Text(group.Label(m), 11.5, FontWeight.SemiBold).Trim().MaxW(150), Ui.Text(sub, 10, color: "Text2").Trim().MaxW(150))).Pad(6, 0, 11, 0),
                () => pick(m.Key), 19) { Height = 38, BorderThickness = new Thickness(lead ? 1.2 : 0.6) };
            chip.Keys("Card", "Fill05");
            chip.Res(Border.BorderBrushProperty, lead ? "GroupTint" : "Fill08");
            row.Children.Add(chip);
        }
        foreach (var seat in group.Starting)
            row.Children.Add(Ui.Box(Ui.V(0, Ui.Text(seat.Role ?? Agents.Info(seat.Agent).Name, 11.5, FontWeight.SemiBold).Trim().MaxW(150), Ui.Text(L("正在启动…"), 10, color: "Text2")),
                new Thickness(12, 0), "Fill05", 19).Height(38));
        var manageTap = new Tap(Ui.Text(L("管理成员"), 11.5, FontWeight.Medium, "Text2").Pad(12, 0), manage, 19) { Height = 38, BorderThickness = new Thickness(1) };
        manageTap.Keys("Transparent", "Fill05");
        manageTap.Res(Border.BorderBrushProperty, "Fill15");
        row.Children.Add(manageTap);
        return new ScrollViewer
        {
            Content = row, HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Hidden,
            VerticalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled,
        };
    }

    /// 成员头像：agent 的标志（会话换过头像就按换的画），右下角一个点 = 在干活 / 等确认
    static Control Face(string agent, string? key, double size)
    {
        var face = (key is null ? null : SessionFace.Make(key, size, 0.26)) ?? AgentFaceView.Make(agent, null, size, 0.26);
        var session = key is null ? null : AppModel.Shared.Session(key);
        if (session is null || !(session.IsBusy || session.IsWaiting)) return face;
        var dot = Ui.Dot(size * 0.28, session.IsWaiting ? "Orange" : "Green");
        dot.HorizontalAlignment = HorizontalAlignment.Right;
        dot.VerticalAlignment = VerticalAlignment.Bottom;
        return new Panel { Width = size, Height = size, Children = { face, dot } };
    }

    // MARK: 名单页

    public void ShowList()
    {
        agentId = null;
        memberKey = null;
        Refresh();
    }

    /// 打开某个成员的设置
    public void Show(string key)
    {
        if (GroupState.Shared.Group(id)?.Member(key) is not GroupMember member) return;
        Open(member.AgentId, member.SourceId, key);
    }

    List<Row> Rows(GroupInfo group)
    {
        var rows = GroupState.Shared.Agents.Select(a => new Row(a.Id, a.Name, a.Devices, group.Members.Where(m => m.AgentId == a.Id).ToList())).ToList();
        // 后台还没回 agent 列表、或成员的 agent 不在列表里（那台电脑离线了）：按群里的成员凑出来，至少看得到、改得了
        foreach (var agent in group.Members.Select(m => m.AgentId).Distinct())
            if (rows.All(r => r.Id != agent)) rows.Add(new Row(agent, Agents.Info(agent).Name, [], group.Members.Where(m => m.AgentId == agent).ToList()));
        // 已经在群里的排前面，再是能拉的，最后是拉不了的
        return rows.OrderBy(r => r.Members.Count > 0 ? 0 : r.Usable ? 1 : 2).ToList();
    }

    public void Refresh()
    {
        Children.Clear();
        if (GroupState.Shared.Group(id) is not GroupInfo group) return;
        var rows = Rows(group);
        if (agentId is not null && rows.FirstOrDefault(r => r.Id == agentId) is Row row) Detail(group, row);
        else List(group, rows);
    }

    void List(GroupInfo group, List<Row> rows)
    {
        Spacing = 10;
        Children.Add(Ui.H(6, Ui.Text(L("选择参与的 agent"), 13.5, FontWeight.SemiBold), new Spacer(8), Ui.Text(L("已选 %@ 位", group.Members.Count.ToString()), 11.5, color: "Text2")).Margin(2, 4, 2, 0));
        foreach (var row in rows) Children.Add(AgentCard(group, row));
        if (rows.Count == 0) Children.Add(Ui.Text(L("正在读取…"), 12, color: "Text2").HAlign(HorizontalAlignment.Center).Margin(0, 20, 0, 20));
        Children.Add(Ui.Text(L("勾选即参与；轻点 agent 设置角色、模型，装在多台电脑上的在里面选电脑。"), 11, color: "Text2", lines: 0).Wrap().Margin(2, 2, 2, 0));
        // 存成阵容模板：下次新建群时一键照这套成员（电脑、项目、角色、模型、只读、负责人）开会话（同 iOS 版）
        if (GroupState.TemplatesSupported && group.Members.Any(m => !string.IsNullOrEmpty(m.Cwd)))
        {
            var gid = group.Id;
            var name = group.Name;
            Children.Add(new Tap(Ui.H(6, Ui.Sym("square.and.arrow.down", 13, "Text"), Ui.Text(L("存为阵容模板"), 13)).HAlign(HorizontalAlignment.Center).Pad(10, 9),
                () => _ = GroupState.Shared.SaveTemplate(gid, name), 10).Keys("Card", "Fill08").Margin(0, 6, 0, 0));
        }
    }

    Control AgentCard(GroupInfo group, Row row)
    {
        var on = row.Members.Count > 0;
        var blocked = !on && !row.Usable;
        var starting = group.Starting.Any(s => s.Agent == row.Id);
        var subtitle = on ? string.Join(L("、"), row.Members.Select(group.Label))
            : starting ? L("正在启动…")
            : blocked ? (row.Devices.Select(d => d.Reason).FirstOrDefault(r => r is not null) is string why ? L(why) : L("暂时不能加入群"))
            : L("未加入");
        var check = new Tap(Ui.Sym(on ? "checkmark.circle.fill" : "circle", 19, on ? "Accent" : "Text3").HAlign(HorizontalAlignment.Center), async () =>
        {
            if (on)
            {
                if (!await Dialogs.Confirm(L("将 %@ 移出群？它在这个群里的 %@ 位成员都会退出。", row.Name, row.Members.Count.ToString()), L("移出"), destructive: true)) return;
                foreach (var m in row.Members) await GroupState.Shared.Remove(id, m.Key);
            }
            else if (!blocked) Enter(row, null, true);
        }, 8) { Width = 28, Height = 34 };
        check.Keys("Transparent", "Transparent").Tip(on ? L("移出群") : L("加入群"));
        var head = Ui.H(10, check, AgentFaceView.Make(row.Id, null, 34, 0.26),
            Ui.VFill(2, Ui.Text(row.Name, 13, FontWeight.SemiBold).Trim(), Ui.Text(subtitle, 11, color: "Text2", lines: 2).Wrap()).Shrink().Grow(),
            blocked ? null : Ui.Sym("chevron.right", 11, "Text3"));
        var body = new StackPanel { Spacing = 8 };
        body.Children.Add(head);
        if (row.Devices.Count > 0 && !blocked)
        {
            var devices = new WrapPanel { Margin = new Thickness(38, 0, 0, -6) };
            foreach (var device in row.Devices)
            {
                var mine = row.Members.Where(m => m.SourceId == device.SourceId).ToList();
                var busy = mine.Any(m => AppModel.Shared.Session(m.Key)?.IsBusy == true);
                var tag = new Tap(Ui.H(4, busy ? Ui.Dot(6, "Green") : null, Ui.Text(Lang.Machine(device.Name), 11, color: mine.Count > 0 ? "Accent" : "Text2").Trim().MaxW(160)).Pad(9, 0),
                    () => Enter(row, device.SourceId, false), 12) { Height = 24, Margin = new Thickness(0, 0, 6, 6), Opacity = device.Ok || mine.Count > 0 ? 1 : 0.5 };
                tag.Keys(mine.Count > 0 ? "AccentFill10" : "Fill05", "Fill08");
                devices.Children.Add(tag);
            }
            body.Children.Add(devices);
        }
        var card = new Tap(body.Pad(12), blocked ? null : () => Enter(row, null, false), 12) { BorderThickness = new Thickness(1), Opacity = blocked ? 0.55 : 1 };
        card.Keys("Card", blocked ? "Card" : "Fill03");
        card.Res(Border.BorderBrushProperty, on ? "AccentFill20" : "Transparent");
        return card;
    }

    /// 进某个 agent 的设置页：没指定电脑就先到它已经参与的那台，没有就第一台能用的
    void Enter(Row row, string? device, bool joining)
    {
        var source = device ?? row.Members.FirstOrDefault()?.SourceId ?? row.Devices.FirstOrDefault(d => d.Ok)?.SourceId ?? row.Devices.FirstOrDefault()?.SourceId ?? "";
        var member = row.Members.FirstOrDefault(m => m.SourceId == source);
        Open(row.Id, source, member?.Key, joining && member is null);
    }

    void Open(string agent, string source, string? member, bool joining = false)
    {
        var group = GroupState.Shared.Group(id);
        var fresh = new Draft { Joined = joining };
        if (member is not null && group?.Member(member) is GroupMember m)
            fresh = new Draft
            {
                Joined = true, Cwd = m.Cwd ?? "", Lead = group.Lead == member, Role = m.Role ?? "", Duty = m.Duty ?? "",
                Model = m.Model ?? "", Effort = m.Effort ?? "", Lock = m.Lock, ReadOnly = m.ReadOnly,
            };
        agentId = agent;
        sourceId = source;
        memberKey = member is not null && group?.Member(member) is not null ? member : null;
        draft = fresh;
        baseline = memberKey is null ? new Draft() : fresh;
        customRole = false;
        Refresh();
    }

    // MARK: 设置页

    void Detail(GroupInfo group, Row row)
    {
        Spacing = 0;
        var device = row.Devices.FirstOrDefault(d => d.SourceId == sourceId);
        var member = memberKey is null ? null : group.Member(memberKey);
        var here = row.Members.Where(m => m.SourceId == sourceId).ToList();
        var machine = Lang.Machine(device?.Name ?? member?.Machine ?? AppModel.Shared.Sources.FirstOrDefault(s => s.Id == sourceId)?.Name ?? "");
        bool Dirty() => draft != baseline;
        // 新拉进群：要这台电脑能后台开会话、选好了项目
        bool Ready() => member is not null || !draft.Joined || (device?.Ok == true && draft.Cwd.Length > 0);
        void Set(Func<Draft, Draft> change) { draft = change(draft); Refresh(); }

        var back = new Tap(Ui.H(2, Ui.Sym("chevron.left", 11, "Accent"), Ui.Text(L("成员"), 13, color: "Accent")).Pad(4, 0), ShowList, 6) { Height = 28 };
        var confirm = new Tap(Ui.Text(L("确定"), 13, FontWeight.SemiBold, "Accent").Pad(6, 0), () => Save(row, member), 6) { Height = 28 };
        Children.Add(Ui.H(6, back, new Spacer(), Ui.Text(row.Name, 13.5, FontWeight.SemiBold).Trim(), new Spacer(), confirm).Margin(0, 2, 0, 4));

        if (row.Devices.Count > 0)
        {
            Children.Add(Caption(row.Devices.Count > 1 ? L("电脑（每台单独设置）") : L("电脑"), null));
            Children.Add(Options(row.Devices.Select(d => (Lang.Machine(d.Name) + (row.Members.Any(m => m.SourceId == d.SourceId) ? " ✓" : ""), d.SourceId == sourceId,
                (Action)(() => Open(row.Id, d.SourceId, row.Members.FirstOrDefault(m => m.SourceId == d.SourceId)?.Key))))));
        }
        // 同一台电脑上这个 agent 有好几个成员（不同项目）：选改哪一个，或再拉一个
        if (here.Count > 1 || (here.Count == 1 && memberKey is null))
        {
            Children.Add(Caption(L("这台电脑上的成员"), null));
            Children.Add(Options(here.Select(m => (group.Label(m) + (m.Project is { Length: > 0 } p ? " · " + p : ""), m.Key == memberKey, (Action)(() => Open(row.Id, sourceId, m.Key))))
                .Append((L("＋ 再拉一个"), memberKey is null, () => Open(row.Id, sourceId, null, true)))));
        }

        var session = member is null ? null : AppModel.Shared.Session(member.Key);
        var where = string.Join(" · ", new[] { machine, session is null ? null : session.IsBusy ? L("进行中") : L("空闲") }.Where(s => !string.IsNullOrEmpty(s)));
        Children.Add(Switch(L("在这台电脑上参与"), where, draft.Joined, v => Set(d => d with { Joined = v })).Margin(0, 14, 0, 0));
        if (member is null && device is { Ok: false, Reason: { } reason }) Children.Add(Note(L(reason)));

        if (draft.Joined)
        {
            Children.Add(Caption(L("项目"), null));
            if (member is not null)
                Children.Add(Ui.Text(member.Cwd ?? member.Project ?? L("未知"), 12, color: "Text2", lines: 2).Wrap());
            else
            {
                var mine = projects.Where(p => p.SourceId == sourceId).Take(8).ToList();
                var options = mine.Select(p => (p.Name, draft.Cwd == p.Cwd, (Action)(() => Set(d => d with { Cwd = p.Cwd })))).ToList();
                if (draft.Cwd.Length > 0 && mine.All(p => p.Cwd != draft.Cwd)) options.Add((System.IO.Path.GetFileName(draft.Cwd.TrimEnd('/', '\\')), true, () => { }));
                options.Add((L("其他文件夹…"), false, async () =>
                {
                    if (await FolderPicker.Pick(sourceId, machine, FolderPicker.UsualStart(mine.Select(p => p.Cwd))) is string path) Set(d => d with { Cwd = path });
                }));
                Children.Add(Options(options));
            }

            Children.Add(Switch(L("群负责人"), L("负责拆任务、派活、验收；一个群只有一位"), draft.Lead, v => Set(d => d with { Lead = v })).Margin(0, 14, 0, 0));

            Children.Add(Caption(L("角色"), draft.Lock && member is not null ? L("已锁定，负责人不能改") : L("负责人可以调整")));
            var presets = GroupState.Shared.Roles.Count > 0 ? GroupState.Shared.Roles.ToList() : ["前端", "后端", "测试", "设计", "文档", "审查"];
            if (draft.Role.Length > 0 && !presets.Contains(draft.Role)) presets.Add(draft.Role);
            Children.Add(Options(presets.Select(r => (L(r), draft.Role == r, (Action)(() => { customRole = false; Set(d => d with { Role = d.Role == r ? "" : r }); })))
                .Append((L("＋ 自定义"), customRole, () => { customRole = !customRole; Refresh(); }))));
            if (customRole) Children.Add(Field(draft.Role, L("角色名称（12 个字以内）"), 12, v => draft = draft with { Role = v }).Margin(0, 8, 0, 0));

            Children.Add(Caption(L("职责（一句话，成员都看得到）"), null));
            Children.Add(Field(draft.Duty, L("例如：订单接口与数据表"), 120, v => draft = draft with { Duty = v }));

            var models = device?.Models ?? [];
            Children.Add(Caption(L("模型"), models.Count == 0 ? null : L("按 %@ 上的账号列出", machine)));
            var modelOptions = new List<(string, bool, Action)> { (models.Count == 0 ? L("跟随 %@ 的设置", row.Name) : L("跟随设置"), draft.Model.Length == 0, () => Set(d => d with { Model = "" })) };
            foreach (var m in models.Concat(draft.Model.Length > 0 && !models.Contains(draft.Model) ? [draft.Model] : Array.Empty<string>()))
                modelOptions.Add((Tools.ModelName(m), draft.Model == m, () => Set(d => d with { Model = m })));
            Children.Add(Options(modelOptions));

            Children.Add(Caption(L("思考强度"), null));
            var efforts = device?.Efforts ?? [];
            if (efforts.Count == 0 && draft.Effort.Length == 0)
                Children.Add(Ui.Text(L("%@ 不支持调整思考强度", row.Name), 12, color: "Text2"));
            else
                Children.Add(Options(new[] { "" }.Concat(efforts).Concat(draft.Effort.Length > 0 && !efforts.Contains(draft.Effort) ? [draft.Effort] : Array.Empty<string>())
                    .Select(e => (L(Effort.Levels.FirstOrDefault(l => l.Id == (e.Length == 0 ? "auto" : e)).Name ?? e), draft.Effort == e, (Action)(() => Set(d => d with { Effort = e }))))));

            Children.Add(Switch(L("锁定"), L("角色、模型、思考强度只有我能改"), draft.Lock, v => Set(d => d with { Lock = v })).Margin(0, 14, 0, 0));
            Children.Add(Switch(L("只读"), L("只读代码、给结论，不改文件；评审、调研默认只读"), draft.ReadOnly ?? ReviewRole(draft.Role),
                v => Set(d => d with { ReadOnly = v })).Margin(0, 10, 0, 0));

            if (member is not null && session?.IsBusy == true && (draft.Model != baseline.Model || draft.Effort != baseline.Effort))
                Children.Add(Note(L("正在进行中：模型和思考强度等这一步结束后生效")));
            if (member is null && draft.Cwd.Length == 0)
                Children.Add(Note(L("请先选择项目。确定后，Kiteline 会在这台电脑的这个项目里后台开一个会话加入群。")));
        }
        else if (member is null) Children.Add(Note(L("打开上面的开关，这台电脑上的 %@ 就加入群。", row.Name)));
        else Children.Add(Note(L("确定后，它会退出这个群，之后收不到群消息。")));

        var actions = new List<Control?>();
        if (member is not null)
        {
            actions.Add(Button(L("@ 这位成员"), false, () => mention(member.Key)));
            if (member.Seat || session is not null) actions.Add(Button(L("查看过程"), false, () => { close(); MainModel.Shared.Selection = member.Key; }));
        }
        var dirty = Dirty();
        actions.Add(Button(saving ? L("正在保存…") : dirty ? L("确定并返回") : L("返回"), dirty && Ready(), () => { if (Dirty()) Save(row, member); else ShowList(); }));
        Children.Add(Ui.H(8, actions.ToArray()).Margin(0, 18, 0, 0));
        confirm.Opacity = dirty && Ready() && !saving ? 1 : 0.4;
    }

    async void Save(Row row, GroupMember? member)
    {
        if (saving || draft == baseline) return;
        if (member is null && draft.Joined && (draft.Cwd.Length == 0 || row.Devices.FirstOrDefault(d => d.SourceId == sourceId)?.Ok != true))
        {
            AppModel.Shared.Flash(L("请先选择项目"));
            return;
        }
        var now = draft;
        var was = baseline;
        saving = true;
        Refresh();
        var ok = true;
        if (member is not null)
        {
            if (!now.Joined) ok = await GroupState.Shared.Remove(id, member.Key);
            else
            {
                var changes = new JsonObject();
                if (now.Role != was.Role) changes["role"] = now.Role;
                if (now.Duty != was.Duty) changes["duty"] = now.Duty;
                if (now.Model != was.Model) changes["model"] = now.Model.Length == 0 ? null : now.Model;
                if (now.Effort != was.Effort) changes["effort"] = now.Effort.Length == 0 ? null : now.Effort;
                if (now.Lock != was.Lock) changes["lock"] = now.Lock;
                if (now.Lead != was.Lead) changes["lead"] = now.Lead;
                if (now.ReadOnly is bool readOnly && readOnly != (was.ReadOnly ?? false)) changes["readOnly"] = readOnly;
                ok = await GroupState.Shared.SetMember(id, member.Key, changes);
            }
        }
        else if (now.Joined)
        {
            var settings = new JsonObject();
            if (now.Role.Length > 0) settings["role"] = now.Role;
            if (now.Duty.Length > 0) settings["duty"] = now.Duty;
            if (now.Model.Length > 0) settings["model"] = now.Model;
            if (now.Effort.Length > 0) settings["effort"] = now.Effort;
            if (now.Lock) settings["lock"] = true;
            if (now.Lead) settings["lead"] = true;
            if (now.ReadOnly is bool readOnly) settings["readOnly"] = readOnly;
            ok = await GroupState.Shared.Seat(id, row.Id, sourceId, now.Cwd, settings);
            if (ok) AppModel.Shared.Flash(L("正在启动 %@，启动后自动加入群", row.Name));
        }
        saving = false;
        if (ok) ShowList(); else Refresh();
    }

    // MARK: 小零件

    static Control Caption(string title, string? trailing) =>
        Ui.H(6, Ui.Text(title, 11, color: "Text2"), new Spacer(8), trailing is null ? null : Ui.Text(trailing, 11, color: "Text2").Trim()).Margin(0, 16, 0, 7);

    internal static Control Options(IEnumerable<(string Title, bool On, Action Action)> options)
    {
        var wrap = new WrapPanel { Margin = new Thickness(0, 0, 0, -7) };
        foreach (var (title, on, action) in options)
        {
            var chip = new Tap(Ui.Text(title, 12, color: on ? "Accent" : "Text").Trim().MaxW(220).Pad(12, 0), action, 9)
            {
                Height = 30, Margin = new Thickness(0, 0, 7, 7), BorderThickness = new Thickness(0.8),
            };
            chip.Keys(on ? "AccentFill10" : "Card", "Fill08");
            chip.Res(Border.BorderBrushProperty, on ? "AccentFill20" : "Fill08");
            wrap.Children.Add(chip);
        }
        return wrap;
    }

    static Control Switch(string title, string detail, bool value, Action<bool> changed) =>
        Ui.Box(Ui.H(10, Ui.VFill(2, Ui.Text(title, 13, FontWeight.Medium), detail.Length > 0 ? Ui.Text(detail, 11, color: "Text2", lines: 2).Wrap() : null).Shrink().Grow(),
            new MacSwitch(value, changed)), new Thickness(12, 9), "Card", 10);

    static TextBox Field(string text, string watermark, int limit, Action<string> changed)
    {
        var box = new TextBox { Text = text, Watermark = watermark, MaxLength = limit, FontSize = Look.Pt(12.5), Padding = new Thickness(10, 7), HorizontalAlignment = HorizontalAlignment.Stretch };
        box.Classes.Add("search");
        box.TextChanged += (_, _) => changed(box.Text ?? "");
        return box;
    }

    static Control Note(string text) => Ui.Text(text, 11, color: "Text2", lines: 0).Wrap().Margin(0, 10, 0, 0);

    static Control Button(string title, bool primary, Action action)
    {
        var tap = new Tap(Ui.Text(title, 12.5, FontWeight.SemiBold, primary ? "White" : "Text").Trim().HAlign(HorizontalAlignment.Center).Pad(10, 0), action, 9) { Height = 36 };
        tap.Keys(primary ? "Accent" : "Card", primary ? "Accent" : "Fill08");
        return tap.Grow();
    }
}
