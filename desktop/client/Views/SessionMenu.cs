using Avalonia.Layout;
using Avalonia;
using System.Text.Json.Nodes;
using Avalonia.Controls;
using Avalonia.Input.Platform;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 会话的操作：对话页收到后去做（打开面板、确认后中断……），同 Mac 版 KitelineKit.Action
public enum SessionAction { Files, Changes, Tests, Agents, Search, Stop, Mode, Model, Goal, Compact, Info, NewTask, Bottom, Terminal }

/// 左边栏、标签栏按钮、菜单要对话页做的事，交给开着这个会话的对话页（同 Mac 版 KitelineKit.perform）
public static class ChatActions
{
    public static event Action<string, SessionAction>? Requested;
    public static void Perform(string key, SessionAction action)
    {
        ChatPanes.Shared.Show(key);
        MainModel.Shared.Selection = key;
        Requested?.Invoke(key, action);
    }
}

/// 会话的右键菜单（同 Mac 版 SessionMenu）
public static class SessionMenu
{
    /// batchable：侧栏的行。右键的是多选里的一行时换成批量操作（标签栏上的菜单不换）
    public static IEnumerable<Control> Items(AppModel model, MainModel main, string key, bool batchable = false)
    {
        if (batchable && main.InMulti(key))
        {
            var picked = main.Multi.Select(model.Session).OfType<SessionInfo>().ToList();
            if (picked.Count > 1)
            {
                foreach (var c in Batch(model, main, picked)) yield return c;
                yield break;
            }
        }
        if (model.Session(key) is not SessionInfo item) yield break;
        yield return Ui.Item(L("在 VS Code 中打开"), () => Jump(key));
        if (!ChatPanes.Shared.Keys.Contains(key))
        {
            // 把右边当前那块一分为二放这个会话（同把它拖到右边那块的右边 / 下边）
            yield return Ui.Item(L("在右侧分屏打开"), () => OpenSplit(key, false));
            yield return Ui.Item(L("在下方分屏打开"), () => OpenSplit(key, true));
        }
        yield return Ui.Item(model.IsMarked(key) ? L("取消标记") : L("标记"), () => model.SetMarked(key, !model.IsMarked(key)));
        yield return Ui.Item(model.IsPinned(key) ? L("取消置顶") : L("置顶"), () => model.SetPinned(key, !model.IsPinned(key)));
        yield return Ui.Item(L("在此项目中新建会话…"), () => main.NewTask(item));
        // 会话群：和别的设备、别的项目里的会话互相发消息（后台支持才有）
        if (GroupState.Shared.Supported && item.CanReply) yield return Ui.Item(L("拉群协作…"), () => GroupPicker.Open([key], null));
        var muted = model.IsMuted(key);
        yield return Ui.Item(muted ? L("取消静音") : L("静音（仅在需要确认时提醒）"), () => model.SetMuted(key, !muted));
        // 权限模式、换模型、压缩：后台说这个 agent 有才给（caps）
        if (item.CanReply)
        {
            if (item.Can("mode")) yield return Ui.Item(L("权限模式…"), () => ChatActions.Perform(key, SessionAction.Mode));
            var tune = Tune(item);
            if (item.Can("model"))
                yield return Ui.Item(tune.Length == 0 ? L("模型和思考等级…") : L("模型和思考等级（%@）…", tune), () => ChatActions.Perform(key, SessionAction.Model));
            // 目标（/goal）：围着一个目标跨多轮一直做，确认达成才停（Claude Code 2.1.139 起、Codex 终端里的会话）
            if (item.Can("goal"))
                yield return Ui.Item(item.Goal is { } goal ? L("目标（%@）…", GoalText.Label(goal.State)) : L("设定目标…"), () => ChatActions.Perform(key, SessionAction.Goal));
            if (item.Can("compact"))
                yield return Ui.Item(L("压缩上下文（/compact）") + (item.Usage?.Percent is int p ? L(" · 已用 %@%", p) : "") + "…", () => ChatActions.Perform(key, SessionAction.Compact));
        }
        if (item.IsBusy) yield return Ui.Item(L("中断 %@", item.Speaker), () => _ = model.Press(key, "esc", L("已中断")));
        // 接力过的会话交接回去、带着内容给别的 agent 另开一个会话（见 RelayViews）
        foreach (var back in RelayViews.Backs(item)) yield return Ui.Item(L("交接回 %@", back.Label), () => _ = RelayViews.HandBack(key, back));
        var forks = RelayViews.ForkTargets(item);
        if (forks.Count > 0)
        {
            var sub = new MenuItem { Header = L("带着内容新开会话") };
            foreach (var target in forks) sub.Items.Add(Ui.Item(target.Label, () => _ = RelayViews.Fork(key, target)));
            yield return sub;
        }
        // 重启会话：关掉再接着这段对话打开，让 Agent 读到新的设置和技能（如 Kiteline 浏览器）；正在工作的等这一轮做完（同 Mac 版）
        if (model.Features.Contains("restart") && item.CanReply && item.Can("close"))
        {
            yield return Ui.Item(L("重启会话"), () => _ = Restart(model, [key]));
            yield return Ui.Item(L("批量重启会话…"), () => BatchRestart(model));
        }
        // 关闭会话（后台给 close 才有，目前是 Claude Code）：关掉 VS Code 里的标签页 / 终端里 /exit
        if (item.CanReply && item.Can("close")) yield return Ui.Item(L("关闭会话…"), () => Close(model, key));
        yield return Ui.Divider();
        if (item.Can("subagents"))
            yield return Ui.Item(item.Subagents > 0 ? L("子 agent（已派出 %@ 个）…", item.Subagents) : L("子 agent…"), () => ChatActions.Perform(key, SessionAction.Agents));
        yield return Ui.Item(L("查找聊天记录…"), () => ChatActions.Perform(key, SessionAction.Search));
        yield return Ui.Item(L("会话信息"), () => ChatActions.Perform(key, SessionAction.Info));
        if (item.Can("term")) yield return Ui.Item(L("切换终端"), () => ChatActions.Perform(key, SessionAction.Terminal));
        yield return Ui.Item(L("Agent 详情…"), () => AgentDetails.Open(key));
        // 游客链接：没装 Kiteline 的人用浏览器只读查看（后台支持才有）
        if (model.Features.Contains("share")) yield return Ui.Item(L("分享只读链接…"), () => GuestShare.Open(key));
        yield return Ui.Divider();
        yield return Ui.Item(L("复制工作目录"), () => Copy(item.Cwd ?? ""));
        yield return Ui.Item(L("复制会话名"), () => Copy(item.Title));
    }

    /// 侧栏多选后右键（同 Mac 版 BatchSessionMenu）：第一行是选中几个，下面是能批量做的操作；只对部分会话起作用的标出个数，一个都不支持的不列
    static IEnumerable<Control> Batch(AppModel model, MainModel main, List<SessionInfo> items)
    {
        var keys = items.Select(s => s.Key).ToList();
        var closable = items.Where(s => s.CanReply && s.Can("close")).Select(s => s.Key).ToList();
        var busy = items.Where(s => s.IsBusy).Select(s => s.Key).ToList();
        var allMarked = keys.All(model.IsMarked);
        var allPinned = keys.All(model.IsPinned);
        var allMuted = keys.All(model.IsMuted);
        yield return Ui.Item(L("已选中 %lld 个会话", items.Count), () => { }, enabled: false);
        yield return Ui.Divider();
        yield return Ui.Item(L("并排打开"), () => main.OpenSideBySide(keys));
        yield return Ui.Item(L("在标签页中打开"), () => main.OpenAsTabs(keys));
        yield return Ui.Divider();
        yield return Ui.Item(allMarked ? L("取消标记") : L("标记"), () => { foreach (var k in keys) if (model.IsMarked(k) == allMarked) model.SetMarked(k, !allMarked); });
        yield return Ui.Item(allPinned ? L("取消置顶") : L("置顶"), () => { foreach (var k in keys) if (model.IsPinned(k) == allPinned) model.SetPinned(k, !allPinned); });
        yield return Ui.Item(allMuted ? L("取消静音") : L("静音（仅在需要确认时提醒）"), () => { foreach (var k in keys) if (model.IsMuted(k) == allMuted) model.SetMuted(k, !allMuted); });
        var joinable = items.Where(s => s.CanReply).Select(s => s.Key).ToList();
        if (GroupState.Shared.Supported && joinable.Count > 1)
            yield return Ui.Item(L("拉这 %lld 个会话建群协作…", joinable.Count), () => { main.SetMulti([]); GroupPicker.Open(joinable, null); });
        if (busy.Count > 0 || closable.Count > 0) yield return Ui.Divider();
        if (busy.Count > 0)
            yield return Ui.Item(L("中断 %lld 个正在工作的会话", busy.Count), () => { foreach (var k in busy) _ = model.Press(k, "esc", L("已中断")); });
        if (closable.Count > 0)
        {
            if (model.Features.Contains("restart"))
                yield return Ui.Item(L("重启 %lld 个会话", closable.Count), () => { main.SetMulti([]); _ = Restart(model, closable); });
            yield return Ui.Item(L("关闭 %lld 个会话…", closable.Count), () => CloseMany(model, main, closable));
        }
        yield return Ui.Divider();
        yield return Ui.Item(L("复制会话名"), () => Copy(string.Join("\n", items.Select(s => s.Title))));
        yield return Ui.Item(L("取消选择"), () => main.SetMulti([]));
    }

    /// 批量关闭：问一次，逐个关
    static async void CloseMany(AppModel model, MainModel main, List<string> keys)
    {
        if (!await Dialogs.Confirm(L("正在进行的工作会中断。关闭后可在「历史会话」中恢复。"), L("关闭会话"), destructive: true, title: L("关闭选中的 %lld 个会话？", keys.Count))) return;
        main.SetMulti([]);
        foreach (var key in keys) await model.CloseSession(key);
    }

    /// 重启会话（单个或批量）：电脑端关掉再接着这段对话打开；正在工作的等这一轮做完
    public static async Task Restart(AppModel model, IReadOnlyList<string> keys)
    {
        if (keys.Count == 0) return;
        try
        {
            var reply = await model.Api.Post("/api/restart", new JsonObject { ["keys"] = new JsonArray(keys.Select(k => (JsonNode?)k).ToArray()) });
            var now = reply.Arr("restarted")?.Count ?? 0;
            var later = reply.Arr("queued")?.Count ?? 0;
            var failed = reply.Arr("failed")?.Items().ToList() ?? [];
            var parts = new List<string>();
            if (now > 0) parts.Add(L("正在重启 %d 个会话", now));
            if (later > 0) parts.Add(L("%d 个正在工作，这一轮做完后自动重启", later));
            if (failed.Count > 0) parts.Add(L("%d 个未能重启：%@", failed.Count, failed[0].Str("error") ?? ""));
            model.Flash(string.Join(L("；"), parts));
        }
        catch (Exception e) { model.Flash(e.Message); }
    }

    /// 批量重启：列出所有在跑、能重启的会话（默认全选），勾掉不要的，一起重启
    public static void BatchRestart(AppModel model)
    {
        var list = model.Sessions.Where(s => s.CanReply && s.Can("close")).ToList();
        var boxes = list.Select(s => new CheckBox
        {
            IsChecked = true,
            Content = Ui.V(2, Ui.Text(s.Title, 13).Trim(),
                           Ui.Text(string.Join(" · ", new[] { s.SourceName, s.CwdShort ?? "", s.IsBusy ? L("正在工作") : s.IsWaiting ? L("等你确认") : "" }
                               .Where(x => x.Length > 0)), 11.5, color: "Text2").Trim()),
            Tag = s.Key, Margin = new Thickness(0, 4),
        }).ToList();
        var all = new Tap(Ui.Text(L("全选 / 全不选"), 12, color: "Accent").Pad(8, 4), () =>
        {
            var on = boxes.Any(b => b.IsChecked != true);
            foreach (var b in boxes) b.IsChecked = on;
        }, 6);
        var content = Ui.VFill(8,
            Ui.Text(L("重启后对话不丢，Agent 会重新读取设置和技能（如 Kiteline 浏览器）。正在工作的会话等这一轮做完后自动重启，不会打断。"), 12, color: "Text2", lines: 3).Wrap(),
            all.HAlign(HorizontalAlignment.Left),
            Ui.VFill(0, boxes.ToArray<Control?>())).Pad(16);
        Window? window = null;
        var go = new Button { Content = L("重启所选"), Classes = { "accent" } };
        go.Click += (_, _) =>
        {
            var keys = boxes.Where(b => b.IsChecked == true).Select(b => (string)b.Tag!).ToList();
            window?.Close();
            _ = Restart(model, keys);
        };
        window = Sheets.Show(L("批量重启会话"), content, 520, 560, [go]);
    }

    /// 关闭会话（先确认）：会话越开越多、VS Code 里标签越开越多时用（同 Mac 版 KitelineModel.close）
    public static async void Close(AppModel model, string key)
    {
        var s = model.Session(key);
        var message = s is null || s.IsClaude
            ? L("关闭会话将关闭它在 VS Code 中的标签页（终端中的会话发送 /exit），Claude 随之结束此会话，正在进行的工作会中断。之后可在「历史会话」中恢复")
            : L("关闭会话将结束此 %@ 会话，并关闭或归档它在电脑上的窗口，正在进行的工作会中断。之后可在 %@ 中找回", s.Speaker, s.Speaker);
        if (await Dialogs.Confirm(message, L("关闭会话"), destructive: true))
            await model.CloseSession(key);
    }

    /// 「Opus 5.5 · 高」：模型和思考等级（同 Mac 版 SessionItem.tune）
    public static string Tune(SessionInfo s)
    {
        var parts = new List<string>();
        if (Tools.ModelName(s.Usage?.Model) is { Length: > 0 } m) parts.Add(m);
        if (s.Effort is { Length: > 0 } e && e != "auto") parts.Add(Effort.Name(e));
        return string.Join(" · ", parts);
    }

    public static void OpenSplit(string key, bool down)
    {
        if (ChatPanes.Shared.Keys.Contains(key)) ChatPanes.Shared.Show(key);
        else if (!ChatPanes.Shared.SplitFocused(key, down))
        {
            AppModel.Shared.Flash(L("右侧空间不足，无法继续分屏：请先关闭一个分屏，或放大窗口"));
            return;
        }
        MainModel.Shared.Selection = key;
    }

    /// 切到这个会话所在的 VS Code 窗口
    public static async void Jump(string key)
    {
        try { await AppModel.Shared.Api.Post("/api/desktop/jump", new Dictionary<string, object> { ["key"] = key }); }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); }
    }

    public static async void Copy(string text)
    {
        if (MainWindow.Current?.Clipboard is IClipboard clipboard)
        {
            await clipboard.SetTextAsync(text);
            AppModel.Shared.Flash(L("已复制"));
        }
    }
}

/// 思考等级（同 iOS 版 EffortLevel）
public static class Effort
{
    public static readonly (string Id, string Name)[] Levels = [("auto", "自动"), ("low", "低"), ("medium", "中"), ("high", "高"), ("xhigh", "超高"), ("max", "最高")];
    /// 别家 agent 才有的档（Codex：minimal、ultra、persistent）：只用来显示名字
    static readonly (string Id, string Name)[] Extra = [("none", "不思考"), ("minimal", "极低"), ("ultra", "极致"), ("persistent", "持续")];
    public static string Name(string id) => Levels.Concat(Extra).FirstOrDefault(l => l.Id == id).Name is { } name ? L(name) : id;
}
