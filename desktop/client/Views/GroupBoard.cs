using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Shapes;
using Avalonia.Layout;
using Avalonia.Media;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

// 群任务板（同 iOS / Mac 版 Views/GroupBoard.swift；后台有 groupBoard 时才显示）：
// - 群聊页成员条下面一条进度（Strip），轻点打开任务板
// - 任务板面板（GroupBoardPanel）：任务 / 约定两页 +「计划先给我确认」开关；放在成员栏那一块（同 Mac：够宽常驻右边、窄的从顶上落下）
// - 群里的计划卡片（确认派发 / 提意见）、拉人卡片（允许 / 不同意）
// 数据在电脑上（desktop/kiteline/group_board.py、Sources/Groups.swift 末尾），这里只显示和点按钮

public static class GroupBoardView
{
    public static bool Shows(GroupInfo group) => GroupState.BoardSupported && (group.Tasks.Count > 0 || group.PlanState == "pending");

    /// 状态的颜色（少颜色：完成绿、进行中和待验收主题色、受阻红，其余灰）
    public static string Color(string state) => state switch
    {
        "done" => "Green",
        "doing" or "review" => "Accent",
        "blocked" => "Removed",
        _ => "Text3",
    };

    /// 任务前面的小圆：待派发虚线、进行中圈里一点、待验收实心、完成打勾、受阻感叹号、取消一道横线
    public static Control Mark(string state, double size = 18)
    {
        var color = Color(state);
        var panel = new Panel { Width = size, Height = size };
        Ellipse Ring(string key, double width, IList<double>? dash = null)
        {
            var ring = new Ellipse { StrokeThickness = width, StrokeDashArray = dash is null ? null : new Avalonia.Collections.AvaloniaList<double>(dash) };
            return ring.Res(Shape.StrokeProperty, key);
        }
        Control Glyph(string symbol) => Ui.Sym(symbol, size * 0.5, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center);
        switch (state)
        {
            case "done":
                panel.Children.Add(new Ellipse().Res(Shape.FillProperty, color));
                panel.Children.Add(Glyph("checkmark"));
                break;
            case "review":
                panel.Children.Add(new Ellipse().Res(Shape.FillProperty, color));
                break;
            case "blocked":
                panel.Children.Add(new Ellipse().Res(Shape.FillProperty, color));
                panel.Children.Add(Ui.Text("!", size * 0.62, FontWeight.Bold, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center));
                break;
            case "doing":
                panel.Children.Add(Ring(color, 1.6));
                panel.Children.Add(new Ellipse { Width = size * 0.45, Height = size * 0.45 }.Res(Shape.FillProperty, color));
                break;
            case "dropped":
                panel.Children.Add(Ring("Text3", 1.4));
                panel.Children.Add(new Border { Width = size * 0.5, Height = 1.4, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center }.Res(Border.BackgroundProperty, "Text3"));
                break;
            default:
                panel.Children.Add(Ring("Text3", 1.4, [2, 1.6]));
                break;
        }
        ToolTip.SetTip(panel, GroupTask.Label(state));
        return panel;
    }

    /// 进度条：完成（绿）+ 待验收（主题色），其余是底色
    public static Control Bar(GroupInfo group)
    {
        var total = Math.Max(group.BoardTotal, 1);
        var done = group.BoardDone;
        var review = group.Tasks.Count(t => t.State == "review");
        var grid = new Grid { Height = 6, ColumnDefinitions = new ColumnDefinitions($"{done}*,{review}*,{Math.Max(total - done - review, 0)}*") };
        var a = new Border().Res(Border.BackgroundProperty, "Green");
        var b = new Border().Res(Border.BackgroundProperty, "Accent");
        Grid.SetColumn(b, 1);
        grid.Children.Add(a);
        grid.Children.Add(b);
        return new Border { Child = grid, CornerRadius = new CornerRadius(3), ClipToBounds = true, Height = 6 }.Res(Border.BackgroundProperty, "Fill08");
    }

    /// 群聊页成员条下面那一条：计划待确认 /「2/5」+ 进度条 + 待验收、受阻几项；轻点打开任务板
    public static Control Strip(GroupInfo group, Action open)
    {
        var review = group.Tasks.Count(t => t.State == "review");
        var blocked = group.Tasks.Count(t => t.State == "blocked");
        var extra = string.Join(L(" · "), new[] { review > 0 ? L("%@ 项待验收", review) : null, blocked > 0 ? L("%@ 项受阻", blocked) : null }.Where(s => s is not null));
        Flex row;
        if (group.PlanState == "pending")
            row = Ui.H(10, Ui.Sym("checklist", 13, "Text2"), Ui.Text(L("计划待确认"), 13, FontWeight.SemiBold),
                Ui.Text(L("%@ 项任务", group.Tasks.Count(t => t.State == "todo")), 11.5, color: "Text2"), new Spacer(), Ui.Sym("chevron.right", 10, "Text3"));
        else
            row = Ui.H(10, Ui.Sym("checklist", 13, "Text2"), Ui.Text($"{group.BoardDone}/{group.BoardTotal}", 13, FontWeight.SemiBold).Digits(), Bar(group).Grow(),
                extra.Length > 0 ? Ui.Text(extra, 11.5, color: blocked > 0 ? "Removed" : "Text2") : null, Ui.Sym("chevron.right", 10, "Text3"));
        var tap = new Tap(row.Pad(12, 0), open, 12) { Height = 38, BorderThickness = new Thickness(0.6), Margin = new Thickness(14, 0, 14, 6) };
        tap.Keys("Card", "Fill05");
        tap.Res(Border.BorderBrushProperty, "Fill08");
        return tap.Tip(L("任务板"));
    }

    static string Owner(GroupInfo group, GroupTask task) => task.Owner is string key && group.Member(key) is GroupMember m ? group.Label(m) : L("未指派");

    static Control Pill(string title, bool primary, Action action, bool enabled = true)
    {
        var tap = new Tap(Ui.Text(title, 12.5, FontWeight.SemiBold, primary ? "White" : "Text").Trim().HAlign(HorizontalAlignment.Center).Pad(10, 0), enabled ? action : null, 17)
        {
            Height = 34, Opacity = enabled ? 1 : 0.5,
        };
        tap.Keys(primary ? "Accent" : "Fill05", primary ? "Accent" : "Fill08");
        return tap.Grow();
    }

    static Border Card(Control content, bool highlight) =>
        new Border
        {
            Child = content, Padding = new Thickness(12), CornerRadius = new CornerRadius(16), BorderThickness = new Thickness(highlight ? 1 : 0.6),
            MaxWidth = 460, HorizontalAlignment = HorizontalAlignment.Center,
        }.Res(Border.BackgroundProperty, "Card").Res(Border.BorderBrushProperty, highlight ? "GroupTint" : "Fill08");

    /// 负责人提交的计划：还在等你确认的那张列出任务、带「提意见 / 确认派发」；之前的只写处理结果
    public static Control PlanCard(GroupInfo group, GroupMessage message, bool active)
    {
        var tasks = group.Tasks.Where(t => t.State != "dropped").ToList();
        var status = active ? L("等你确认") : group.PlanState == "approved" ? L("已确认") : group.PlanState == "revise" ? L("已提意见") : L("已更新");
        var stack = new StackPanel { Spacing = 8 };
        stack.Children.Add(Ui.H(6, Ui.Sym("checklist", 13, "GroupTint"), Ui.Text(L("负责人提交了计划"), 13, FontWeight.SemiBold), new Spacer(4), Ui.Text(status, 11.5, color: active ? "Accent" : "Text2")));
        if (active)
        {
            if (group.PlanNote is { Length: > 0 } note) stack.Children.Add(Ui.Text(note, 12, color: "Text2", lines: 0).Wrap());
            var list = new StackPanel { Spacing = 5 };
            foreach (var task in tasks.Take(8))
            {
                var meta = Owner(group, task) + (task.After.Count > 0 ? L(" · 等 %@", string.Join(L("、"), task.After)) : "");
                list.Children.Add(Ui.H(6, Ui.Text(task.Id, 11, color: "Text2").Digits().MinW(22), Ui.Text(task.Title, 12.5).Trim().Shrink(), Ui.Text(meta, 11, color: "Text2").Trim()));
            }
            if (tasks.Count > 8) list.Children.Add(Ui.Text(L("还有 %@ 项，在任务板里查看", tasks.Count - 8), 11, color: "Text2"));
            stack.Children.Add(list);
            var gid = group.Id;
            var busy = false;
            stack.Children.Add(Ui.H(8, Pill(L("提意见"), false, async () =>
            {
                if (await Code.CodeWindow.Prompt(L("对计划提意见"), L("意见只发给负责人，它改好后会重新提交计划。"), "", L("写下要调整的地方"), L("发送")) is string text)
                    await GroupState.Shared.AnswerPlan(gid, false, text);
            }), Pill(L("确认派发"), true, async () =>
            {
                if (busy) return;
                busy = true;
                await GroupState.Shared.AnswerPlan(gid, true);
                busy = false;
            })).Margin(0, 2, 0, 0));
        }
        else
        {
            var count = int.TryParse(message.Args.FirstOrDefault(), out var n) ? n : tasks.Count;
            stack.Children.Add(Ui.Text(L("共 %@ 项任务，在任务板里查看进度", count), 11.5, color: "Text2"));
        }
        return Card(stack, active);
    }

    /// 负责人想拉新 agent 进群：每次都要你允许；处理过了只剩一行提示
    public static Control InviteCard(GroupInfo group, GroupMessage message)
    {
        if (group.Invites.FirstOrDefault(i => i.Id == message.Invite) is not GroupInvite invite)
            return Ui.Box(Ui.Text(message.EventText, 11.5, color: "Text2", lines: 0).Wrap(), new Thickness(10, 3), "Fill05", 10).HAlign(HorizontalAlignment.Center);
        var stack = new StackPanel { Spacing = 8 };
        stack.Children.Add(Ui.H(6, Ui.Sym("person.2", 13, "GroupTint"), Ui.Text(L("负责人想拉新成员"), 13, FontWeight.SemiBold)));
        stack.Children.Add(Ui.Text(message.Args.FirstOrDefault() ?? message.Text, 12.5, lines: 0).Wrap());
        if (invite.Why is { Length: > 0 } why) stack.Children.Add(Ui.Text(why, 11.5, color: "Text2", lines: 0).Wrap());
        var gid = group.Id;
        stack.Children.Add(Ui.H(8, Pill(L("不同意"), false, () => _ = GroupState.Shared.AnswerInvite(gid, invite.Id, false)),
            Pill(L("允许"), true, () => _ = GroupState.Shared.AnswerInvite(gid, invite.Id, true))).Margin(0, 2, 0, 0));
        return Card(stack, true);
    }
}

/// 任务板面板：任务 / 约定两页 +「计划先给我确认」开关（同 iOS 版 GroupBoardPanel）
public sealed class GroupBoardPanel : StackPanel
{
    readonly string id;
    int tab;

    public GroupBoardPanel(string id)
    {
        this.id = id;
        Spacing = 10;
        Margin = new Thickness(12, 2, 12, 16);
    }

    public void Refresh()
    {
        Children.Clear();
        if (GroupState.Shared.Group(id) is not GroupInfo group) return;
        if (group.BoardTotal > 0)
            Children.Add(Ui.H(8, GroupBoardView.Bar(group).Grow(), Ui.Text(L("%@/%@ 完成", group.BoardDone, group.BoardTotal), 11.5, color: "Text2").Digits()).Margin(2, 4, 2, 0));
        Children.Add(Segments(group));
        if (tab == 0)
        {
            if (group.Tasks.Count == 0)
                Children.Add(Empty(group.Lead is null ? L("先在群成员里指定一位负责人：它会把要做的事拆成任务、按依赖派给成员并验收。")
                    : L("负责人还没有拆任务。它拆好后会把计划发到群里，等你确认后再派发。")));
            else
                foreach (var task in group.Tasks) Children.Add(Row(group, task));
        }
        else if (group.Agreements.Count == 0)
            Children.Add(Empty(L("负责人记下的接口、目录、规范等约定会列在这里，派任务时一并发给成员。")));
        else
        {
            var list = new StackPanel();
            for (var i = 0; i < group.Agreements.Count; i++)
            {
                if (i > 0) list.Children.Add(Ui.Rule("Fill08"));
                list.Children.Add(new SelectableTextBlock { Text = group.Agreements[i], FontSize = Look.Pt(12.5), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 8) }
                    .Res(TextBlock.ForegroundProperty, "Text"));
            }
            Children.Add(Ui.Box(list, new Thickness(12, 0), "Card", 12));
        }
        var gid = id;
        Children.Add(Ui.Box(Ui.H(10, Ui.VFill(2, Ui.Text(L("计划先给我确认"), 13, FontWeight.Medium),
                Ui.Text(L("负责人提交的计划经你确认后才派发；关掉后负责人加了任务就直接派发。"), 11, color: "Text2", lines: 0).Wrap()).Shrink().Grow(),
            new MacSwitch(group.ConfirmPlan, v => _ = GroupState.Shared.SetConfirmPlan(gid, v))), new Thickness(12, 9), "Card", 12).Margin(0, 4, 0, 0));
    }

    Control Segments(GroupInfo group)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*") };
        foreach (var (index, title) in new[] { (0, L("任务 %@", group.Tasks.Count)), (1, L("约定 %@", group.Agreements.Count)) })
        {
            var on = tab == index;
            var tap = new Tap(Ui.Text(title, 12, on ? FontWeight.SemiBold : FontWeight.Normal, on ? "Text" : "Text2").HAlign(HorizontalAlignment.Center), () => { tab = index; Refresh(); }, 8)
            {
                Height = 28, Margin = new Thickness(1, 0),
            };
            tap.Keys(on ? "Card" : "Transparent", on ? "Card" : "Fill05");
            Grid.SetColumn(tap, index);
            grid.Children.Add(tap);
        }
        return Ui.Box(grid, new Thickness(2), "Fill05", 10);
    }

    static Control Empty(string text) => Ui.Box(Ui.Text(text, 12, color: "Text2", lines: 0).Wrap(), new Thickness(12), "Card", 12).Opacity(0.85);

    Control Row(GroupInfo group, GroupTask task)
    {
        var owner = task.Owner is string key && group.Member(key) is GroupMember m ? group.Label(m) : L("未指派");
        var waiting = task.After.Where(dep => group.FindTask(dep) is GroupTask t && !t.Finished).ToList();
        var meta = string.Join(" · ", task.Id, owner, task.State == "todo" && waiting.Count > 0 ? L("等 %@", string.Join(L("、"), waiting)) : GroupTask.Label(task.State));
        var title = Ui.Text(task.Title, 13, FontWeight.SemiBold, task.State == "dropped" ? "Text2" : "Text", lines: 0).Wrap();
        if (task.State == "dropped") title.TextDecorations = TextDecorations.Strikethrough;
        var body = new StackPanel { Spacing = 3, Children = { title, Ui.Text(meta, 11, color: "Text2").Trim() } };
        if (task.Detail is { Length: > 0 } detail && !task.Finished) body.Children.Add(Ui.Text(detail, 11, color: "Text2", lines: 2).Wrap());
        if (task.Note is { Length: > 0 } note && task.State is "review" or "blocked" or "done")
        {
            var text = new SelectableTextBlock { Text = note, FontSize = Look.Pt(11), TextWrapping = TextWrapping.Wrap, MaxLines = 4 }.Res(TextBlock.ForegroundProperty, task.State == "blocked" ? "Removed" : "Text");
            body.Children.Add(Ui.Box(text, new Thickness(9, 6), task.State == "blocked" ? "RemovedFill10" : "Fill05", 8).Margin(0, 3, 0, 0));
        }
        var more = new Tap(Ui.Sym("ellipsis", 12, "Text2").HAlign(HorizontalAlignment.Center), null, 6) { Width = 26, Height = 22 };
        more.Keys("Transparent", "Fill08");
        more.Menu(() => Actions(task));
        more.Click = () => more.ContextMenu?.Open(more);
        var row = Ui.Box(Ui.HTop(10, GroupBoardView.Mark(task.State).Margin(0, 1, 0, 0), body.Shrink().Grow(), more.Tip(L("任务操作"))), new Thickness(12, 10), "Card", 14);
        row.Menu(() => Actions(task));
        return row;
    }

    IEnumerable<Control> Actions(GroupTask task)
    {
        var gid = id;
        if (task.State is not ("done" or "dropped")) yield return Ui.Item(L("标为完成"), () => _ = GroupState.Shared.TaskAction(gid, task.Id, "done"));
        if (task.State is "done" or "dropped" or "blocked" or "review") yield return Ui.Item(L("重新打开"), () => _ = GroupState.Shared.TaskAction(gid, task.Id, "reopen"));
        if (task.State is not ("done" or "dropped")) yield return Ui.Item(L("取消任务"), () => _ = GroupState.Shared.TaskAction(gid, task.Id, "drop"));
    }
}

/// 群输入框里打「@」：输入栏上方浮出一排成员（负责人、角色），选了把「@xx」补全、把它加进收件人（同 iOS / Mac 版 GroupBoard.swift 的 GroupMention）
public static class GroupMention
{
    static int At(string text) => Math.Max(text.LastIndexOf('@'), text.LastIndexOf('＠'));

    /// 「@」后面正在打的字（还没打空格、最多 12 个字）；末尾不是在点名就 null。@ 前面要是开头或空白，别把邮箱里的 @ 当成点名
    public static string? Query(string text)
    {
        var at = At(text);
        if (at < 0) return null;
        var rest = text[(at + 1)..];
        if (rest.Length > 12 || rest.Any(char.IsWhiteSpace)) return null;
        if (at > 0 && !char.IsWhiteSpace(text[at - 1])) return null;
        return rest;
    }

    /// 把末尾正在打的「@xx」换成「@名字 」
    public static string Apply(string text, string name)
    {
        var at = At(text);
        return (at < 0 ? text : text[..at]) + "@" + name + " ";
    }

    /// 那一排成员；没有对得上的返回 null。picked(名字) 时 target.Recipients 已经改好
    public static Control? Row(ComposeGroup target, string query, Action<string> picked)
    {
        if (GroupState.Shared.Group(target.Id) is not GroupInfo group) return null;
        var q = query.ToLowerInvariant();
        var rows = group.Members.Where(m => q.Length == 0 || new[] { group.Label(m), m.Name, m.Role ?? "" }.Any(s => s.ToLowerInvariant().Contains(q))).ToList();
        var everyone = L("所有人");
        var showsAll = q.Length == 0 || everyone.Contains(q);
        if (rows.Count == 0 && !showsAll) return null;
        var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        Control Chip(Control? face, string name, Action action)
        {
            var tap = new Tap(Ui.H(6, face, Ui.Text(name, 12.5).Trim().MaxW(160)).Pad(face is null ? 12 : 5, 0, 12, 0), action, 15) { Height = 30, BorderThickness = new Thickness(0.6) };
            tap.Keys("Card", "Fill08");
            tap.Res(Border.BorderBrushProperty, "Fill08");
            return tap.Tip(L("@ %@", name));
        }
        if (showsAll)
            line.Children.Add(Chip(Ui.Sym("person.2", 12, "Text2").Margin(4, 0, 0, 0), everyone, () =>
            {
                target.Recipients.Clear();
                target.Recipients.Add(ComposeGroup.Everyone);
                picked(everyone);
            }));
        foreach (var m in rows)
        {
            var name = group.Label(m);
            var key = m.Key;
            line.Children.Add(Chip(SessionFace.Make(key, 20, 0.26) ?? AgentFaceView.Make(m.AgentId, null, 20, 0.26), name, () =>
            {
                target.Recipients.Remove(ComposeGroup.Everyone);
                target.Recipients.Add(key);
                picked(name);
            }));
        }
        return new ScrollViewer
        {
            Content = line, HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Hidden,
            VerticalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled,
        };
    }
}
