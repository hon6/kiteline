using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 订阅额度（/api/limits）的一个窗口：5 小时、本周，或别的（Codex 免费版 30 天一个窗口、网关的花费上限）
public sealed record LimitWindow(string Kind, double Percent, double? ResetsAt, int? Minutes, bool Reset)
{
    public static LimitWindow Parse(JsonNode n)
    {
        var window = new LimitWindow(n.Str("kind") ?? "", n.Num("percent") ?? 0, n.Num("resetsAt"), n.Int("minutes"), n.Bool("reset") ?? false);
        // 电脑暂时连不上时给的是记住的旧读数：过了重置时间的额度已经回来了
        return window.ResetsAt is double at && at <= DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()
            ? window with { Percent = 0, ResetsAt = null, Reset = true } : window;
    }

    public string Label => Kind switch
    {
        "five_hour" => L("5 小时"),
        "day" => L("今日"),
        "seven_day" => L("本周"),
        "month" => L("本月"),
        "spend_limit" => L("额度"),
        _ when WeeklyModel(Kind) is string model => L("本周 · %@", model),
        _ => (Minutes ?? 0) switch
        {
            >= 1440 => L("%@ 天", Minutes!.Value / 1440),
            > 0 => L("%@ 小时", Math.Max(1, Minutes!.Value / 60)),
            _ => L("额度"),
        },
    };

    /// 按模型单算的周额度是哪个模型的：「seven_day_opus」→「Opus」；Claude Code 把 Fable 这一档的叫 seven_day_overage_included。
    /// 不是这类窗口返回 null（同 iOS LimitWindow.weeklyModel）
    public static string? WeeklyModel(string kind)
    {
        const string prefix = "seven_day_";
        if (!kind.StartsWith(prefix, StringComparison.Ordinal) || kind.Length == prefix.Length) return null;
        var name = kind[prefix.Length..];
        if (name == "overage_included") return "Fable";
        return string.Join(" ", name.Split('_', StringSplitOptions.RemoveEmptyEntries).Select(part => char.ToUpperInvariant(part[0]) + part[1..]));
    }

    /// 说明里不写重置时间（和旁边「本周」那格同时重置的按模型周额度，见 LimitAgent.Slots）
    public bool QuietReset { get; init; }

    /// 「5 小时 · 22:10 重置」
    public string Caption => ResetText.Length == 0 || (QuietReset && !Reset) ? Label : $"{Label} · {ResetText}";

    /// 「22:10 重置」「明天 03:00 重置」「11月7日 重置」；不知道什么时候重置时为空
    public string ResetText
    {
        get
        {
            if (Reset) return L("已重置");
            if (ResetsAt is not double at) return "";
            var date = Format.Date(at);
            var time = Format.Clock(at);
            if (date.Date == DateTime.Today) return L("%@ 重置", time);
            if (date.Date == DateTime.Today.AddDays(1)) return L("%@ 重置", L("明天 %@", time));
            return L("%@ 重置", L("%@月%@日", date.Month, date.Day));
        }
    }

    /// 平时主题色，用到八成起红色（同 Mac 版）
    public string Tint => Percent >= 80 ? "Red" : "Accent";
}

/// 一笔余额（按量付费的 DeepSeek Harness）：main 充值的、bonus 赠送的
public sealed record LimitBalance(string Currency, string Amount, string Kind)
{
    public static LimitBalance Parse(JsonNode n) => new(n.Str("currency") ?? "CNY", n.Str("amount") ?? "0", n.Str("kind") ?? "main");

    /// 「¥18.52」：保留两位小数
    public string Text
    {
        get
        {
            var symbol = Currency switch { "USD" => "$", "CNY" => "¥", _ => Currency + " " };
            return double.TryParse(Amount, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var value)
                ? symbol + value.ToString("0.00", System.Globalization.CultureInfo.InvariantCulture) : symbol + Amount;
        }
    }
}

/// pending：还没有读数，这台电脑上开着的会话都是额度插件装上之前启动的，新开一个会话回复后才有
public sealed record LimitAgent(string Agent, double At, string? Plan, List<LimitWindow> Windows, List<LimitBalance> Balances, bool Pending)
{
    public static LimitAgent Parse(JsonNode n) =>
        new(n.Str("agent") ?? "claude-code", n.Num("at") ?? 0, n.Str("plan"), n.Arr("windows").Items().Select(LimitWindow.Parse).ToList(),
            n.Arr("balances").Items().Select(LimitBalance.Parse).ToList(), n.Bool("pending") ?? false);

    static readonly string[] Order = ["five_hour", "day", "seven_day", "month"];

    /// 格子，两格一行，按周期从短到长：5 小时、今日、本周、本月，后面跟按模型单算的周额度（Fable、Opus、Sonnet）和别的窗口——
    /// 电脑报了哪几种排哪几种，一种不丢（同 Mac 版；11-20 前只认前四种）。落单的那条画的时候占一整行
    public LimitWindow[] Slots
    {
        get
        {
            var picked = Order.Select(kind => Windows.FirstOrDefault(w => w.Kind == kind)).OfType<LimitWindow>().ToList();
            var seen = picked.Select(w => w.Kind).ToHashSet();
            var week = Windows.FirstOrDefault(w => w.Kind == "seven_day")?.ResetsAt;
            // 按模型的周额度和「本周」同一个时刻重置：不再写一遍重置时间（并排两格写不下，旁边那格就有）
            picked.AddRange(Windows.Where(w => seen.Add(w.Kind)).Select(w =>
                LimitWindow.WeeklyModel(w.Kind) is not null && w.ResetsAt is double at && week is double same && Math.Abs(at - same) < 120_000
                    ? w with { QuietReset = true } : w));
            return [.. picked];
        }
    }
}

public sealed record LimitDevice(string SourceId, string Name, bool Local, List<LimitAgent> Agents)
{
    public static List<LimitDevice> ParseAll(JsonNode? reply) =>
        reply.Arr("devices").Items().Select(n => new LimitDevice(n.Str("sourceId") ?? "", n.Str("name") ?? "", n.Bool("local") ?? false,
                                                                  n.Arr("agents").Items().Select(LimitAgent.Parse).ToList())).ToList();
}

/// 一条额度：上面一行「5 小时 · 22:10 重置」和已用百分比，下面一根横条（同 Mac 版 LimitBar，10-31：不要环形）
public sealed class LimitBar : Panel
{
    public LimitBar(LimitWindow window, bool compact)
    {
        // 放不下时整行等比缩小（同 Mac 版 minimumScaleFactor），别截成「13:02 …」
        var caption = new Viewbox
        {
            Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly, HorizontalAlignment = HorizontalAlignment.Left,
            Child = Ui.Text(window.Caption, compact ? 10.5 : 11.5, color: "Text2"),
        };
        var head = Ui.H(4,
            caption.Shrink(),
            new Spacer(4),
            Ui.Text($"{Math.Round(window.Percent):0}%", compact ? 12 : 13, FontWeight.SemiBold, window.Percent >= 80 ? window.Tint : "Text").Digits());
        Children.Add(Ui.VFill(4, head, new LimitTrack(window.Percent / 100, compact ? 5 : 6, window.Tint)));
        ToolTip.SetTip(this, $"{window.Caption} {Math.Round(window.Percent):0}%");
    }
}

/// 横条本身：灰色底条 + 主题色（八成起红色）已用部分，两头圆
sealed class LimitTrack : Control
{
    readonly double ratio;
    readonly string tint;

    public LimitTrack(double ratio, double height, string tint)
    {
        this.ratio = Math.Clamp(ratio, 0, 1);
        this.tint = tint;
        Height = height;
    }

    public override void Render(DrawingContext context)
    {
        var h = Bounds.Height;
        var radius = h / 2;
        context.DrawRectangle(Palette.Get("Fill08"), null, new Rect(0, 0, Bounds.Width, h), radius, radius);
        if (ratio <= 0) return;
        context.DrawRectangle(Palette.Get(tint), null, new Rect(0, 0, Math.Max(h, Bounds.Width * ratio), h), radius, radius);
    }
}

/// 额度面板：每台电脑每家 agent 一块——上面一行左边电脑名、右边 agent，下面「5 小时」「本周」两条各占一半并排（同 Mac 版，10-31）。
/// 侧栏大卡片、用量页共用
public static class LimitsBoard
{
    /// 每台电脑每家 agent 一块（用量页把它们并排放）
    public static List<Control> Blocks(List<LimitDevice> devices, bool compact) =>
        devices.SelectMany(d => d.Agents.Select(a => Block(d, a, compact))).ToList();

    /// compact：侧栏那样的窄处，字小一号
    public static Control Make(List<LimitDevice> devices, bool compact = true)
    {
        var stack = Ui.VFill(10);
        foreach (var block in Blocks(devices, compact))
        {
            if (stack.Children.Count > 0) stack.Children.Add(new Border { Height = 1, Opacity = 0.6 }.Res(Border.BackgroundProperty, "Separator"));
            stack.Children.Add(block);
        }
        return stack;
    }

    static Control Block(LimitDevice device, LimitAgent agent, bool compact)
    {
        var plan = string.IsNullOrEmpty(agent.Plan) ? "" : " · " + char.ToUpperInvariant(agent.Plan[0]) + agent.Plan[1..];
        var head = Ui.H(5,
            Ui.Sym(device.Local ? "laptopcomputer" : "server.rack", 11, "Text2"),
            Ui.Text(device.Name, compact ? 12 : 13, FontWeight.Medium, "Text2").Trim().Shrink(),
            new Spacer(6),
            // 读数是多久前的（旧了说明那台电脑一阵子没回复，额度可能已经变了）
            agent.At > 0 ? Ui.Text(Relative(agent.At), 11, color: "Text3") : null,
            new AgentGlyph(agent.Agent, compact ? 13 : 14, "Text"),
            Ui.Text(Kiteline.Model.Agents.Info(agent.Agent).Name + plan, compact ? 12.5 : 13.5, FontWeight.SemiBold).Trim());
        if (agent.Pending)
            return Ui.VFill(8, head, Ui.Text(L("已开着的会话不记额度，新开一个会话回复后显示"), compact ? 10.5 : 11.5, color: "Text2").Wrap());
        var body = Ui.VFill(compact ? 8 : 10);
        var slots = agent.Slots;
        for (var i = 0; i < slots.Length; i += 2)
            body.Children.Add(new EqualRow(compact ? 10 : 14, slots.Skip(i).Take(2).Select(w => (Control)new LimitBar(w, compact)).ToArray()));
        if (agent.Balances.Count > 0) body.Children.Add(BalanceLine(agent.Balances, compact));
        return Ui.VFill(8, head, body);
    }

    /// 「余额 ¥18.52 赠送 ¥5.00」（DeepSeek 按量付费，没有周期额度；同 Mac 版 BalanceLine）
    static Control BalanceLine(List<LimitBalance> balances, bool compact)
    {
        var paid = balances.Where(b => b.Kind != "bonus").ToList();
        var main = paid.Count == 0 ? balances : paid;
        List<LimitBalance> bonus = paid.Count == 0 ? [] : balances.Where(b => b.Kind == "bonus").ToList();
        return Ui.H(6,
            Ui.Text(L("余额"), compact ? 10.5 : 11.5, color: "Text2"),
            Ui.Text(string.Join(" · ", main.Select(b => b.Text)), compact ? 13 : 14, FontWeight.SemiBold).Digits().Trim(),
            bonus.Count == 0 ? null : Ui.Text(L("赠送 %@", string.Join(" · ", bonus.Select(b => b.Text))), compact ? 10.5 : 11.5, color: "Text2").Digits().Trim());
    }

    /// 手动刷新后的提示：有电脑的读数已经旧了（那台电脑一阵子没回复，Claude、Codex 只在回复时带出额度）就说明一句，
    /// 免得看到「4 小时前」没变以为没刷新（同 Mac 版）
    public static string RefreshedNote(List<LimitDevice> devices)
    {
        var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        var idle = devices.Any(d => d.Agents.Any(a => a.At > 0 && now - a.At > 10 * 60_000));
        return idle ? L("已刷新；额度随每次回复更新，空闲的电脑保持上次读数") : L("额度已刷新");
    }

    static string Relative(double? ms)
    {
        if (ms is not double t || t <= 0) return "";
        var span = DateTimeOffset.UtcNow - DateTimeOffset.FromUnixTimeMilliseconds((long)t);
        if (span.TotalSeconds < 60) return L("刚刚");
        if (span.TotalMinutes < 60) return L("%@ 分钟前", (int)span.TotalMinutes);
        if (span.TotalHours < 24) return L("%@ 小时前", (int)span.TotalHours);
        return Format.Short(t);
    }
}

/// 鼠标停在状态栏额度那几段上时浮出来的完整额度面板（同 Mac 版 TarsLimitsPanel，12-02 起）：顶上今天的 token 总数和花费，
/// 下面每台电脑每家 agent 一格——各个额度窗口（含 Fable、Opus 单算的周额度）一根横条带重置时间，按量付费的给余额；
/// 每格上面一条通栏细线。外面留一圈透明的放阴影（Margin）
public static class LimitsHover
{
    public const double Width = 348;
    const double Inset = 14;
    /// 面板外面那圈透明的（阴影画在里面）
    public const double Margin = 16;

    /// open：点面板（打开用量报表）；鼠标在面板上时底下「点击查看用量报表」提亮
    public static Control Card(List<LimitDevice> devices, (double Cost, double Output, double Requests, double Tokens)? usage, Action? open = null)
    {
        Control Line() => Ui.Rule().Margin(-Inset, 0, -Inset, 0);
        var head = Ui.H(6,
            Ui.Sym("chart.bar.fill", 11, "Accent"),
            Ui.Text(L("今日用量"), 13, FontWeight.SemiBold),
            new Spacer(8),
            usage is { Tokens: > 0 } u ? Ui.Text(L("%@ token", UsageFormat.Compact(u.Tokens)), 13, FontWeight.SemiBold).Digits() : null);
        var stack = Ui.VFill(12, Ui.VFill(3, head,
            usage is { } d ? Ui.Text(L("%@ · %@ 输出 · %@ 次", UsageFormat.Money(d.Cost), UsageFormat.Compact(d.Output), (int)d.Requests), 11, color: "Text2").Digits() : null));
        if (devices.Count == 0)
        {
            stack.Children.Add(Line());
            stack.Children.Add(Ui.Text(L("Claude Code 回复后显示 5 小时与本周额度"), 11, color: "Text2").Wrap());
        }
        else
            foreach (var block in LimitsBoard.Blocks(devices, compact: true))
            {
                stack.Children.Add(Line());
                stack.Children.Add(block);
            }
        stack.Children.Add(Line());
        var linkText = Ui.Text(L("点击查看用量报表"), 10.5, color: "Text3");
        var linkIcon = Ui.Sym("chevron.right", 8, "Text3");
        stack.Children.Add(Ui.H(4,
            Ui.Text(L("额度随每次回复更新"), 10.5, color: "Text3"),
            new Spacer(8),
            linkText, linkIcon).Margin(0, -2, 0, 0));
        var card = new Border { CornerRadius = new CornerRadius(12), Padding = new Thickness(Inset), BorderThickness = new Thickness(1), Child = stack }
            .Res(Border.BackgroundProperty, "Menu").Res(Border.BorderBrushProperty, "Separator");
        // 鼠标能移进面板：在面板上不收（见 StatusBar），点一下打开用量报表
        if (open is not null)
        {
            card.Cursor = new Cursor(StandardCursorType.Hand);
            void Link(string key) { linkText.Res(TextBlock.ForegroundProperty, key); linkIcon.Res(TextBlock.ForegroundProperty, key); }
            card.PointerEntered += (_, _) => Link("Accent");
            card.PointerExited += (_, _) => Link("Text3");
            card.PointerReleased += (_, e) => { if (e.InitialPressMouseButton == MouseButton.Left) open(); };
        }
        // 阴影单独一层垫在后面：元素自己带 BoxShadow 时后画的子元素会被吞掉（见 BrowserViews）
        var shadow = new Border { CornerRadius = new CornerRadius(12), Background = Brushes.Transparent, BoxShadow = BoxShadows.Parse("0 4 14 0 #2E000000"), IsHitTestVisible = false };
        var panel = new Panel { Width = Width, Margin = new Thickness(Margin), IsHitTestVisible = open is not null, Children = { shadow, card } };
        // 弹出层是另一棵树，不跟主窗口的字体走：自己套上「设置 → 外观」里选的字体
        Avalonia.Controls.Documents.TextElement.SetFontFamily(panel, Look.Family);
        return panel;
    }
}

/// 侧栏「今日用量」大卡片（同 Mac 版 SidebarLimitsTile，10-31）：右上角今天的 token 总数，下面各台电脑的额度条，花费这些明细点进去看；
/// 还没有额度读数时退回一行今天的花费
public sealed class SidebarLimitsTile : Tap
{
    /// tokens：右上角今天各台电脑一共用了多少 token（空 = 不显示）；busy / refresh：标题后面的刷新按钮（11-03）
    public SidebarLimitsTile(List<LimitDevice> devices, string tokens, string fallback, MainModel main, bool busy, Action refresh)
        : base(null, () => main.Selection = MainModel.UsageId, 12)
    {
        var selected = main.Selection == MainModel.UsageId;
        Padding = new Thickness(10);
        if (selected) { Keys("AccentFill16", "AccentFill16"); BorderThickness = new Thickness(1); this.Res(BorderBrushProperty, "AccentEdge40"); }
        else Keys("Fill05", "Fill08");
        // 刷新按钮放在卡片里：里面的 Tap 先接住按下，卡片本身不会跟着点开用量页
        Control icon = busy ? new Spinner(11) : Ui.Sym("arrow.clockwise", 11, "Text2");
        var reload = new Tap(icon.HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center), busy ? null : refresh, 11)
            { Width = 22, Height = 22, Margin = new Thickness(-2, 0, 0, 0) };
        ToolTip.SetTip(reload, L("刷新额度"));
        var head = Ui.H(6, new DuoIcon("chart.bar.fill", 28), Ui.Text(L("今日用量"), 13, FontWeight.SemiBold).Trim(), reload, new Spacer(6),
                        tokens.Length == 0 ? null : Ui.Text(tokens, 13, FontWeight.SemiBold).Digits(),
                        Ui.Sym("chevron.right", 11, "Text3"));
        Child = Ui.VFill(10, head, devices.Count == 0 ? Ui.Text(fallback, 11, color: "Text2").Trim() : LimitsBoard.Make(devices));
    }
}
