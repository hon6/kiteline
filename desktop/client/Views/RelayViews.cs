using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 换个 Agent 接力（同 iOS 版 RelayViews.swift；电脑端 desktop/kiteline/relay.py）：
/// 会话停在出错上（额度用完、登录失效、接口出错……）时，错误提示下面一个「换个 Agent 接力」，
/// 选另一家 agent 后它在同一台电脑、同一个项目里接着做；对话里中间一行「以下由 某某 接着做」，轻点看交接提示。
public static class RelayViews
{
    /// 连着的主机能换个 Agent 接力（状态的 features 含 relay）
    public static bool Supported => AppModel.Shared.Features.Contains("relay");

    /// 接力的一个候选：哪台电脑上的哪家 agent；Device 为 null = 和原会话同一台
    /// Back 有值 = 交接回前面干过的那个会话（它自己接着做，不另开）
    public record Target(string Agent, string AgentName, string SourceId, string? Device, RelayBack? Back = null)
    {
        public string Label => Device is null ? AgentName : $"{AgentName} · {Device}";
    }

    /// 接力的候选（同 iOS relayCandidates）：各台电脑上能在后台开会话的 agent，同一台电脑上的同一家除外；
    /// 另一台电脑上的只在主机支持跨电脑接力（relay2）时列出，同一台的排前面
    public static List<Target> Candidates(SessionInfo s)
    {
        var cross = AppModel.Shared.Features.Contains("relay2");
        var backs = Backs(s);
        var list = backs.Select(b => new Target(b.Agent, L("交接回 %@", b.Label), b.SourceId, null, b)).ToList();
        foreach (var a in GroupState.Shared.Agents)
            foreach (var d in a.Devices.Where(d => d.Ok))
            {
                var same = d.SourceId == s.SourceId;
                if (backs.Any(b => b.Agent == a.Id && b.SourceId == d.SourceId)) continue;
                if (same && a.Id == s.Agent) continue;
                if (!same && !cross) continue;
                list.Add(new Target(a.Id, a.Name, d.SourceId, same ? null : d.Name));
            }
        return list.OrderBy(t => t.Back is not null ? -1 : t.Device is null ? 0 : 1).ThenBy(t => t.Device ?? "").ToList();
    }

    /// 能交接回去的会话（后台支持才有）
    public static IReadOnlyList<RelayBack> Backs(SessionInfo s) =>
        AppModel.Shared.Features.Contains("relayBack") && s.CanReply ? s.Relay?.Back ?? [] : [];

    public static async Task<bool> PostRelay(string key, JsonObject body, string path = "/api/relay")
    {
        var model = AppModel.Shared;
        if (!model.Features.Contains("relayProject")) throw new InvalidOperationException(L("请先更新电脑端，再使用接力"));
        var query = new Dictionary<string, string> { ["key"] = key };
        body["projectConsent"] = new JsonObject();
        var reply = await model.Api.Post(path, body, query);
        if (reply?["projectRequired"] is not JsonObject required) return true;
        if (!await Dialogs.Confirm(L("接力需要在项目目录「%@」下创建 .kiteline 文件夹，并将项目唯一标识写入 .kiteline/project.json。取消后不会创建文件，也不会接力。", required.Str("cwd") ?? ""),
                L("创建并接力"), title: L("允许创建项目标识并接力？"))) return false;
        body["projectConsent"] = required.DeepClone();
        var result = await model.Api.Post(path, body, query);
        if (result?["projectRequired"] != null) throw new InvalidOperationException(L("会话或项目已变化，请重新接力"));
        return true;
    }

    /// 交接回前面干过的会话：它自己接着做，中间那几段整理好带给它
    public static async Task<bool> HandBack(string key, RelayBack to)
    {
        AppModel.Shared.Flash(L("正在交接回 %@，整理中间的内容…", to.Label));
        try
        {
            if (!await PostRelay(key, new JsonObject { ["backTo"] = to.Key })) return false;
            AppModel.Shared.Flash(L("已交接回 %@，它会先读中间的交接记录再接着做", to.Label));
            return true;
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); return false; }
    }

    /// 带着内容另开会话能选的：各台电脑上能在后台开会话的 agent，别家的排前面（同 iOS forkTargets）
    public static List<Target> ForkTargets(SessionInfo s)
    {
        if (!AppModel.Shared.Features.Contains("relayFork")) return [];
        if (GroupState.Shared.Agents.Count == 0) _ = GroupState.Shared.LoadAgents();
        return GroupState.Shared.Agents
            .SelectMany(a => a.Devices.Where(d => d.Ok).Select(d => new Target(a.Id, a.Name, d.SourceId, d.SourceId == s.SourceId ? null : d.Name)))
            .OrderBy(t => t.Device is not null ? 2 : t.Agent == s.Agent ? 1 : 0).ToList();
    }

    /// 带着这个会话的内容，给选的 agent 另开一个会话；原会话不动。新会话出现后自动打开
    public static async Task Fork(string key, Target target)
    {
        var model = AppModel.Shared;
        model.Flash(L("正在带着内容新开会话：%@…", target.Label));
        try
        {
            var known = model.SessionKeys();
            var sentUtc = DateTime.UtcNow;
            var reply = await model.Api.Post("/api/relay", new JsonObject { ["fork"] = true, ["agent"] = target.Agent, ["sourceId"] = target.SourceId },
                new Dictionary<string, string> { ["key"] = key });
            if (reply.Str("cwd") is { } cwd) model.AwaitNewSession(target.SourceId, cwd, known, sentUtc, reply.Str("sessionId"));
            model.Flash(L("已新开会话，它会先读一遍内容，再等你安排"));
        }
        catch (Exception e) { model.Flash(e.Message); }
    }

    /// 这条错误提示下面要不要放按钮：主机支持、已连接，会话正停在这条错误上（有错误、不忙、不等确认、能回复），
    /// 并且它是对话里最新的一条（不算 o 开头的 Claude 发图行；排序同 ChatItem.Compare）
    public static SessionInfo? Offer(string key, ChatItem item)
    {
        var model = AppModel.Shared;
        if (item.Level != "error" || !Supported || !model.Connected) return null;
        if (model.Session(key) is not { } s || string.IsNullOrEmpty(s.Error) || s.IsBusy || s.IsWaiting || !s.CanReply) return null;
        var newest = model.Chat(key).Items.Values.Where(i => !i.Id.StartsWith('o'))
            .Aggregate((ChatItem?)null, (best, i) => best is null || ChatItem.Compare(i, best) > 0 ? i : best);
        return newest?.Id == item.Id ? s : null;
    }

    /// 错误提示下面的「换个 Agent 接力」按钮：轻点弹出候选 agent
    public static Control Button(SessionInfo session)
    {
        // 候选要用到 agent 列表，没读过就读一次（同 LimitStrip）
        if (GroupState.Shared.Agents.Count == 0) _ = GroupState.Shared.LoadAgents();
        var button = new Tap(Ui.H(5, Ui.Sym("arrow.triangle.branch", 12, "Accent"), Ui.Text(L("换个 Agent 接力"), 11.5, FontWeight.SemiBold, "Accent")).Pad(10, 5), null, 14)
            .Keys("Fill06", "Fill10").Tip(L("换个 Agent 接力"));
        button.HorizontalAlignment = HorizontalAlignment.Center;
        button.Margin = new Thickness(0, 0, 0, 10);
        // 选了 agent、电脑端还在整理交接记录和启动（几秒到几十秒）：换成「正在交给 某某…」，不能再点
        var host = new ContentControl { Content = button, HorizontalAlignment = HorizontalAlignment.Center };
        button.Click = () => ShowMenu(button, session, async target =>
        {
            var wait = Ui.H(6, new KiteSpinner(12), Ui.Text(target.Back is { } b ? L("正在交接回 %@，整理中间的内容…", b.Label) : L("正在交给 %@，整理交接记录并启动…", target.Label), 11.5, FontWeight.SemiBold, "Text2"));
            wait.Margin = new Thickness(0, 0, 0, 10);
            wait.HorizontalAlignment = HorizontalAlignment.Center;
            host.Content = wait;
            var ok = target.Back is { } back ? await HandBack(session.Key, back) : await Hand(session.Key, target);
            if (ok) await Task.Delay(30000);   // 成功后这条错误提示不再是最新的，整行自己就换掉了；迟迟没变再恢复成按钮
            host.Content = button;
        });
        return host;
    }

    static void ShowMenu(Control anchor, SessionInfo s, Func<Target, Task> pick)
    {
        var menu = new MenuFlyout { Placement = PlacementMode.BottomEdgeAlignedLeft };
        var others = Candidates(s);
        if (others.Count == 0) menu.Items.Add(Ui.Item(L("没有可接力的其他 Agent"), () => { }, enabled: false));
        foreach (var target in others) menu.Items.Add(Ui.Item(target.Label, () => _ = pick(target)));
        menu.ShowAt(anchor);
    }

    /// 交给所选 agent 接着做（/api/relay，query 里带会话 key）
    static async Task<bool> Hand(string key, Target target)
    {
        var body = new JsonObject { ["agent"] = target.Agent };
        if (target.Device is not null) body["sourceId"] = target.SourceId;
        try
        {
            if (!await PostRelay(key, body)) return false;
            AppModel.Shared.Flash(L("已交给 %@ 接着做，它会先读交接记录、检查项目现状", target.Label));
            return true;
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); return false; }
    }

    /// 对话里接力的分隔行：两边细线、中间（标志）「以下由 某某 接着做」，轻点看发给它的交接提示全文
    public static Control Divider(RelayMark mark)
    {
        var color = "Text2";
        var name = mark.Name is { Length: > 0 } n ? n : Agents.Info(mark.Agent).Name;
        var hasPrompt = !string.IsNullOrEmpty(mark.Prompt);
        var label = Ui.H(5,
            new AgentGlyph(mark.Agent, 13, color),
            Ui.Text(L("以下由 %@ 接着做", name), 11.5, color: color),
            hasPrompt ? Ui.Sym("chevron.right", 9, color) : null);
        // 同「新消息」分隔行的写法：三列，左右细线撑开、中间是文字
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto,*"), Margin = new Thickness(40, 12) };
        var left = Ui.Rule();
        var right = Ui.Rule();
        left.VerticalAlignment = VerticalAlignment.Center;
        right.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(left, 0);
        Grid.SetColumn(label, 1);
        Grid.SetColumn(right, 2);
        grid.Children.Add(left);
        grid.Children.Add(label);
        grid.Children.Add(right);
        if (hasPrompt) grid.OnTap(() => Sheets.Text(L("交接记录"), mark.Prompt!));
        return grid;
    }
}
