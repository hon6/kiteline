using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Media;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 额度用完后的接续（同 iOS 版 LimitResumeViews.swift；后台见 Sources/LimitResume.swift、desktop/kiteline/limit_resume.py）：
/// 会话因为订阅额度用完停下时，对话页输入框上方一条：几点恢复后自动继续；右边「…」里取消 / 现在继续 / 交给另一家 agent 接着做
public sealed class LimitStrip : Panel
{
    const double Corner = 12;
    readonly Border card = new() { CornerRadius = new CornerRadius(Corner), BorderThickness = new Thickness(0.5), ClipToBounds = true };
    SessionInfo? session;
    string? built;

    public static bool Supported => AppModel.Shared.Features.Contains("limitResume");

    public LimitStrip()
    {
        IsVisible = false;
        MaxWidth = 832;
        Margin = new Thickness(24, 0);
        // 同目标条：白底细边、浅阴影；阴影单独一层、不放子控件（离屏截图会把内容画到两倍的位置）
        card.Res(Border.BackgroundProperty, "Surface").Res(Border.BorderBrushProperty, "Separator");
        Children.Add(new Border { CornerRadius = new CornerRadius(Corner), Background = Brushes.Transparent, BoxShadow = BoxShadows.Parse("0 2 10 0 #0F000000") });
        Children.Add(card);
    }

    public void Update(SessionInfo? next)
    {
        session = next is { Error: not null, AutoResumeState: not null, AutoResumeAt: not null } && Supported ? next : null;
        IsVisible = session is not null;
        if (session is null) { built = null; return; }
        var signature = $"{session.Key}|{session.AutoResumeState}|{session.AutoResumeAt}|{session.AutoResumeTo}";
        if (signature == built) return;
        built = signature;
        Render();
        if (GroupState.Shared.Agents.Count == 0) _ = GroupState.Shared.LoadAgents();
    }

    void Render()
    {
        if (session is not SessionInfo s) return;
        var at = (s.AutoResumeAt ?? 0) - 60_000;   // 自动发的时间是恢复后一分钟：显示恢复时间，和对话里的提示一致
        var when = Format.ListTime(at);
        var detail = s.AutoResumeState switch
        {
            "waiting" => L("%@ 恢复后自动继续", when),
            "sent" => L("已自动发送「继续」"),
            "handoff" => L("已交给 %@ 接着做", Agents.Info(s.AutoResumeTo).Name),
            _ => L("%@ 恢复，到时不会自动继续", when),
        };
        var lines = Ui.VFill(2, Ui.Text(L("额度已用完"), 12.5, FontWeight.SemiBold, "Orange"), Ui.Text(detail, 11.5, color: "Text2").Trim());
        var more = new Tap(Ui.Sym("ellipsis.circle", 15, "Text2").Pad(5), () => { }, 6).Keys("Transparent", "Fill08").Tip(L("额度接续选项"));
        more.Click = () => ShowMenu(more, s);
        var row = Ui.H(8, Ui.Sym(s.AutoResumeState == "handoff" ? "arrow.triangle.branch" : "hourglass", 13, "Orange"), lines.Shrink(), new Spacer(4), more);
        card.Child = new Border { Child = row.Pad(12, 6, 8, 6), MinHeight = 34 };
    }

    void ShowMenu(Control anchor, SessionInfo s)
    {
        var menu = new MenuFlyout { Placement = PlacementMode.BottomEdgeAlignedRight };
        if (s.AutoResumeState == "waiting") menu.Items.Add(Ui.Item(L("取消自动继续"), () => _ = Act(s.Key, "cancel")));
        else if (s.AutoResumeState == "off") menu.Items.Add(Ui.Item(L("恢复后自动继续"), () => _ = Act(s.Key, "schedule")));
        menu.Items.Add(Ui.Item(L("现在继续"), () => _ = Act(s.Key, "now")));
        // 同一台电脑上能在后台开会话的别家 agent
        var others = GroupState.Shared.Agents.Where(a => a.Id != s.Agent && a.Devices.Any(d => d.SourceId == s.SourceId && d.Ok)).ToList();
        if (others.Count > 0)
            menu.Items.Add(Ui.Submenu(L("交给其他 Agent 接着做"), others.Select(a => (Control)Ui.Item(a.Name, () => _ = Act(s.Key, "handoff", a)))));
        menu.ShowAt(anchor);
    }

    /// action：cancel 不自动继续 / schedule 到点自动继续 / now 现在就继续 / handoff 交给 agent
    static async Task Act(string key, string action, GroupAgent? agent = null)
    {
        var body = new JsonObject { ["action"] = action };
        if (agent is not null) body["agent"] = agent.Id;
        try
        {
            if (action == "handoff")
            {
                if (!await RelayViews.PostRelay(key, body, "/api/limit-resume")) return;
            }
            else await AppModel.Shared.Api.Post("/api/limit-resume", body, new Dictionary<string, string> { ["key"] = key });
            AppModel.Shared.Flash(action switch
            {
                "now" => L("已发送「继续」"),
                "handoff" => L("已交给 %@，它会先读交接记录、检查项目现状再接着做", agent?.Name ?? ""),
                "cancel" => L("已取消自动继续"),
                _ => L("额度恢复后会自动继续"),
            });
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); }
    }
}
