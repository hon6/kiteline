using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 工单窗口的小部件（12-03 v2，同 Mac / iPad 的 DeskStyle、DeskTabs、DeskPill……）：颜色、按钮、标签、开关一律用主程序的框架，不另起一套：
/// 栏底 = 侧栏色（Sidebar），内容区 = 对话底色（ChatBackground），选中 = 淡主题色底 + 细边（同侧栏选中行），
/// 按钮 = Kite 按钮样式，标签 = 卡片标签（淡色底、无边），开关 / 勾选 / 发送 = Action（同 Mac 的 Theme.wechatGreen），头像底 = IconTile
public static class DeskUi
{
    /// 栏底（左栏、右栏、设置导航）/ 内容区 / 输入框、页签底 / 抬高一层 / 两档细边
    public const string Panel = "Sidebar", Content = "ChatBackground", Field = "Fill05", Raised = "Fill10", Hair = "Fill10", Hair2 = "Fill15";
    /// 圆角（同 Mac 的 SideMetric.radius）
    public const double Radius = 6;

    /// Kite 按钮（同 Mac 的 DeskButtonStyle → KiteButtonStyle）：primary 主题色底白字；ghost 透明灰字；block 撑满、标准高 32；tight 紧凑 26
    public static Tap Button(string title, Action click, bool primary = false, bool ghost = false, bool block = false, bool tight = false, bool enabled = true, string? symbol = null)
    {
        var text = Ui.Text(title, 12.5, primary ? FontWeight.SemiBold : FontWeight.Medium, primary ? "White" : ghost ? "Text2" : "Text").Trim();
        Control face = symbol is null ? text : Ui.H(5, Ui.Sym(symbol, 11, primary ? "White" : "Text2"), text);
        face.HorizontalAlignment = HorizontalAlignment.Center;
        face.VerticalAlignment = VerticalAlignment.Center;
        var tap = new Tap(face, enabled ? click : null, Radius) { Padding = new Thickness(block ? 8 : 12, 0) };
        Kite.Style(tap, primary, block ? 32 : tight ? 26 : 28);
        if (ghost) { tap.Keys("Transparent", "Fill06", "Fill10"); tap.BorderBrush = Brushes.Transparent; }
        if (block) tap.HorizontalAlignment = HorizontalAlignment.Stretch;
        if (!enabled) { tap.Opacity = 0.45; tap.Cursor = Cursor.Default; }
        return tap;
    }

    /// 筛选按钮（同 Mac 的 DeskFilterButton = KiteLabel + kiteButton(prominent:)）：选中的主题色实底，后面带个数
    public static Tap Filter(string title, int count, bool on, Action click)
    {
        var face = Ui.H(5, Ui.Text(title, 12, FontWeight.Medium, on ? "White" : "Text"),
            count > 0 ? Ui.Text(count.ToString(), 11.5, FontWeight.SemiBold, on ? "White" : "Text2").Digits().Opacity(on ? 0.85 : 1) : null);
        face.VerticalAlignment = VerticalAlignment.Center;
        var tap = new Tap(face, click, Radius) { Padding = new Thickness(10, 0) };
        return Kite.Style(tap, on, 26);
    }

    /// 页签上的数（同 Mac 的 KiteBadge）：主题色小圆、白字
    public static Control Badge(int count, string color = "Accent") =>
        new Border
        {
            Child = Ui.Text(count > 99 ? "99+" : count.ToString(), 10, FontWeight.SemiBold, "White").Digits().HAlign(HorizontalAlignment.Center),
            MinWidth = 16, Height = 16, Padding = new Thickness(4, 0), CornerRadius = new CornerRadius(8), VerticalAlignment = VerticalAlignment.Center,
        }.Res(Border.BackgroundProperty, color);

    /// 卡片标签（同 Mac 的 DeskPill / CardTag）：淡色底、无边，可带小图标。color：Accent 主题色 / Green 绿 / Text2 灰
    public static Control Tag(string text, string color = "Text2", string? symbol = null, bool strong = false)
    {
        var fill = color switch { "Accent" => "AccentFill14", "Green" => "AddedFill", _ => "Fill06" };
        var fg = color == "Green" ? "Added" : color;
        return new Border
        {
            Child = Ui.H(4, symbol is null ? null : Ui.Sym(symbol, 9.5, fg), Ui.Text(text, 11, strong ? FontWeight.SemiBold : FontWeight.Medium, fg).Trim()),
            Padding = new Thickness(6, 1.5), CornerRadius = new CornerRadius(4), VerticalAlignment = VerticalAlignment.Center,
        }.Res(Border.BackgroundProperty, fill);
    }

    /// 细进度条（处理进度）：主题色，做完变绿
    public static Control Progress(double value, bool done)
    {
        var track = new Border { Height = 3, CornerRadius = new CornerRadius(1.5) }.Res(Border.BackgroundProperty, "Fill10");
        var bar = new Border { Height = 3, CornerRadius = new CornerRadius(1.5), HorizontalAlignment = HorizontalAlignment.Left }.Res(Border.BackgroundProperty, done ? "Added" : "Accent");
        var panel = new Panel { Children = { track, bar }, Height = 3 };
        panel.SizeChanged += (_, e) => bar.Width = Math.Max(3, e.NewSize.Width * Math.Clamp(value, 0, 1));
        return panel;
    }

    /// 渠道小方块（同 Mac 的 DeskChannelTile）：IconTile 底、主题色的渠道简称头一个字（「企」「飞」，英文 W / F）
    public static Control ChannelTile(string kind, double size = 22, string? dot = null)
    {
        var tile = new Border
        {
            Width = size, Height = size, CornerRadius = new CornerRadius(size * 0.27),
            Child = Ui.Text(Desk.Initial(kind), size * 0.46, FontWeight.SemiBold, "Accent")
                .HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center),
        }.Res(Border.BackgroundProperty, "IconTile");
        if (dot is null) return tile;
        var mark = new Border
        {
            Width = 7, Height = 7, CornerRadius = new CornerRadius(3.5), BorderThickness = new Thickness(1.5), Margin = new Thickness(0, 0, -2, -2),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom,
        }.Res(Border.BackgroundProperty, dot).Res(Border.BorderBrushProperty, Panel);
        return new Panel { Width = size, Height = size, Children = { tile, mark } };
    }

    /// 选中 / 悬停的一行（同侧栏选中行：淡主题色底 + 细边，圆角 6）
    public static Tap Row(Control child, Action click, bool on)
    {
        var tap = new Tap(child, click, Radius) { BorderThickness = new Thickness(1) };
        if (on) { tap.Keys("AccentFill14", "AccentFill14"); tap.Res(Border.BorderBrushProperty, "AccentEdge32"); }
        else { tap.Keys("Transparent", "Fill06", "Fill08"); tap.BorderBrush = Brushes.Transparent; }
        return tap;
    }

    /// 卡片（右栏的项目 / 会话卡、设置的分组）：淡一层底 + 细边，圆角 8
    public static Border Card(Control child, Thickness? padding = null) =>
        Frame(child, 8, "Fill03", Hair, padding ?? new Thickness(12, 10));

    /// 点了弹出菜单（左键）
    public static T WithMenu<T>(this T tap, Func<IEnumerable<Control>> items) where T : Tap
    {
        tap.Menu(items);
        tap.Click = () => tap.OpenMenu();
        return tap;
    }

    /// 菜单里的灰字说明（点不了）
    public static MenuItem Note(string text) => new() { Header = text, IsEnabled = false };

    /// 一层细边的圆角框
    public static Border Frame(Control? child, double radius, string? background, string edge = Hair, Thickness? padding = null)
    {
        var b = new Border { Child = child, CornerRadius = new CornerRadius(radius), BorderThickness = new Thickness(1), Padding = padding ?? default };
        if (background is not null) b.Res(Border.BackgroundProperty, background);
        return b.Res(Border.BorderBrushProperty, edge);
    }

    /// 底下一条细线（栏头、分节）
    public static Border BottomRule(Control child, string edge = Hair) =>
        new Border { Child = child, BorderThickness = new Thickness(0, 0, 0, 1) }.Res(Border.BorderBrushProperty, edge);

    /// 搜索框：放大镜 + 输入，30 高、底色一层、圆角 6
    public static Border Search(string watermark, string text, Action<string> changed, double width = double.NaN)
    {
        var box = new TextBox { Watermark = watermark, Text = text, Classes = { "plain" }, FontSize = Look.Pt(12.5), Padding = new Thickness(0), VerticalContentAlignment = VerticalAlignment.Center,
                                Background = Brushes.Transparent, BorderThickness = new Thickness(0) };
        box.TextChanged += (_, _) => changed(box.Text ?? "");
        var frame = new Border { Child = Ui.H(7, Ui.Sym("magnifyingglass", 11.5, "Text3"), box.Grow()), CornerRadius = new CornerRadius(Radius), Padding = new Thickness(10, 0) }
            .Res(Border.BackgroundProperty, Field);
        frame.Height = 30;
        frame.Width = width;
        return frame;
    }

    /// 两列的小表（左列灰字）；一行可以是链接（主题色，点了打开）或灰字补充
    public record Row2(string Label, string Value, bool Link = false, bool Dim = false, Action? Action = null);

    public static Control KV(IEnumerable<Row2> rows)
    {
        // 一张表：左列按最长的标签定宽（至少 70；英文 Handling session 这类不截断），各行对齐
        var grid = new Grid { ColumnDefinitions = { new ColumnDefinition(GridLength.Auto) { MinWidth = 70, MaxWidth = 130 }, new ColumnDefinition(GridLength.Star) }, ColumnSpacing = 12, RowSpacing = 7 };
        var r = 0;
        foreach (var row in rows)
        {
            grid.RowDefinitions.Add(new RowDefinition(GridLength.Auto));
            var value = Ui.Text(row.Value, 12.5, color: row.Link ? "Accent" : row.Dim ? "Text3" : "Text").Wrap();
            Control right = row.Action is { } act ? new Tap(value, act, 4).Keys("Transparent", "Fill05").HAlign(HorizontalAlignment.Left) : value;
            var label = Ui.Text(row.Label, 12.5, color: "Text3").Wrap().VAlign(VerticalAlignment.Top);
            Grid.SetRow(label, r);
            Grid.SetRow(right, r);
            Grid.SetColumn(right, 1);
            grid.Children.Add(label);
            grid.Children.Add(right);
            r++;
        }
        return grid;
    }

    /// 右栏的一节：小标题（可无）+ 右边补一句 + 内容，底下一条细线
    public static Control Section(string? title, Control body, string? trailing = null, string trailingColor = "Text2", bool last = false)
    {
        var stack = Ui.VFill(8);
        if (title is not null)
            stack.Children.Add(Ui.H(6, Ui.Text(title, 11.5, FontWeight.Medium, "Text3"), new Spacer(), trailing is null ? null : Ui.Text(trailing, 11.5, color: trailingColor)));
        stack.Children.Add(body);
        return new Border { Child = stack, Padding = new Thickness(16, 12), BorderThickness = new Thickness(0, 0, 0, last ? 0 : 1) }.Res(Border.BorderBrushProperty, Hair);
    }

    /// 多选框（15 方、圆角 4）：选中 Action 色实心 + 白勾（同 Mac 的 DeskCheck），没选一圈细边
    public static Control Check(bool on, bool enabled = true)
    {
        var box = new Border { Width = 15, Height = 15, CornerRadius = new CornerRadius(4), BorderThickness = new Thickness(on ? 0 : 1.2), Opacity = enabled ? 1 : 0.3 };
        if (on) { box.Res(Border.BackgroundProperty, "Action"); box.Child = Ui.Sym("checkmark", 9, "White").HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center); }
        else box.Res(Border.BorderBrushProperty, "Text3");
        return box;
    }

    /// 横着滚的一排（话术、筛选）：不显示滚动条，滚轮横着滚
    public static ScrollViewer HScroll(Control content) =>
        FilterBar.WheelScroll(new ScrollViewer { Content = content, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled });
}

/// 开关（30×18，同 Mac 的 DeskSwitch）：开是 Action 色（同主程序的开关、待办打勾）
public sealed class DeskSwitch : Control
{
    const double W = 30, H = 18;
    bool on;
    readonly Action<bool> changed;

    public DeskSwitch(bool on, Action<bool> changed)
    {
        this.on = on;
        this.changed = changed;
        Width = W;
        Height = H;
        Cursor = new Cursor(StandardCursorType.Hand);
        VerticalAlignment = VerticalAlignment.Center;
        PropertyChanged += (_, e) => { if (e.Property == IsEnabledProperty) InvalidateVisual(); };
        ActualThemeVariantChanged += (_, _) => InvalidateVisual();
    }

    public bool IsOn { get => on; set { if (on == value) return; on = value; InvalidateVisual(); } }

    protected override void OnPointerPressed(PointerPressedEventArgs e) { base.OnPointerPressed(e); e.Handled = true; }

    protected override void OnPointerReleased(PointerReleasedEventArgs e)
    {
        base.OnPointerReleased(e);
        if (!IsEnabled || e.InitialPressMouseButton != MouseButton.Left) return;
        on = !on;
        InvalidateVisual();
        changed(on);
        e.Handled = true;
    }

    public override void Render(DrawingContext context)
    {
        var track = new Rect(0, 0, W, H);
        context.DrawRectangle(Palette.Get(on ? "Action" : "Fill15"), null, track, H / 2, H / 2);
        var r = 7.0;
        var center = new Point(on ? W - 2 - r : 2 + r, H / 2);
        context.DrawEllipse(Brushes.White, new Pen(new SolidColorBrush(Colors.Black, 0.08), 0.5), center, r, r);
        if (!IsEnabled) context.DrawRectangle(new SolidColorBrush(Colors.Gray, 0.35), null, track, H / 2, H / 2);
    }
}

/// 对话 / 工单 / 客服设置（同 Mac 的 DeskSegment）：底色一层、选中那段淡主题色底 + 细边（同侧栏选中行），「工单」后面带数
public sealed class DeskSegment : Border
{
    readonly ContentControl badgeHost = new();
    int count;

    public DeskSegment(string tab, int ticketCount, Action<string> changed)
    {
        count = ticketCount;
        Padding = new Thickness(2);
        CornerRadius = new CornerRadius(DeskUi.Radius + 2);
        this.Res(BackgroundProperty, DeskUi.Field);
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*,*"), ColumnSpacing = 2 };
        (string Id, string Title)[] items = [("convs", L("对话")), ("tickets", L("工单")), ("settings", L("客服设置"))];
        for (var i = 0; i < items.Length; i++)
        {
            var (id, title) = items[i];
            var on = id == tab;
            var label = Ui.Text(title, 12.5, on ? FontWeight.SemiBold : FontWeight.Medium, on ? "Text" : "Text2");
            Control face = id == "tickets" ? Ui.H(5, label, badgeHost) : label;
            // 放不下就等比缩小（同 Mac 的 minimumScaleFactor）：英文「Support settings」在三等分里会被截断
            var fit = new Viewbox { Child = face, Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            var cell = new Tap(fit, () => changed(id), DeskUi.Radius) { Height = 26, Padding = new Thickness(6, 0), BorderThickness = new Thickness(1) };
            if (on) { cell.Keys("AccentFill14", "AccentFill14"); cell.Res(BorderBrushProperty, "AccentEdge32"); }
            else { cell.Keys("Transparent", "Fill05"); cell.BorderBrush = Brushes.Transparent; }
            Grid.SetColumn(cell, i);
            grid.Children.Add(cell);
        }
        Child = grid;
        badgeHost.Content = count > 0 ? DeskUi.Badge(count) : null;
    }

    /// 工单数变了（完成、新来的待发版）只换小圆，不重搭
    public void SetTicketCount(int n)
    {
        if (n == count) return;
        count = n;
        badgeHost.Content = n > 0 ? DeskUi.Badge(n) : null;
    }
}

/// 右栏顶上的两个页签（同 Mac 的 DeskTabs）：工单 / 提问人
public sealed class DeskTabs : Border
{
    public DeskTabs(IEnumerable<(string Id, string Title, int Badge)> items, string selected, Action<string> pick)
    {
        Padding = new Thickness(2);
        CornerRadius = new CornerRadius(DeskUi.Radius + 2);
        this.Res(BackgroundProperty, DeskUi.Field);
        var list = items.ToList();
        var grid = new Grid { ColumnSpacing = 2 };
        for (var i = 0; i < list.Count; i++)
        {
            grid.ColumnDefinitions.Add(new ColumnDefinition(GridLength.Star));
            var (id, title, badge) = list[i];
            var on = id == selected;
            var face = Ui.H(5, Ui.Text(title, 12, on ? FontWeight.SemiBold : FontWeight.Medium, on ? "Text" : "Text2"), badge > 0 ? DeskUi.Badge(badge) : null)
                .HAlign(HorizontalAlignment.Center).VAlign(VerticalAlignment.Center);
            var cell = new Tap(face, () => pick(id), DeskUi.Radius) { Height = 26, BorderThickness = new Thickness(1) };
            if (on) { cell.Keys("AccentFill14", "AccentFill14"); cell.Res(BorderBrushProperty, "AccentEdge32"); }
            else { cell.Keys("Transparent", "Fill05"); cell.BorderBrush = Brushes.Transparent; }
            Grid.SetColumn(cell, i);
            grid.Children.Add(cell);
        }
        Child = grid;
    }
}

/// 「正在输入」的三个点（客服在想、在查时跟在那句状态后面）
public sealed class DeskTypingDots : Control
{
    readonly Avalonia.Threading.DispatcherTimer timer;
    int phase;

    public DeskTypingDots()
    {
        Width = 18;
        Height = 6;
        VerticalAlignment = VerticalAlignment.Center;
        timer = new Avalonia.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(380) };
        timer.Tick += (_, _) => { phase = (phase + 1) % 3; InvalidateVisual(); };
        AttachedToVisualTree += (_, _) => timer.Start();
        DetachedFromVisualTree += (_, _) => timer.Stop();
    }

    public override void Render(DrawingContext context)
    {
        var color = Palette.GetColor("Accent");
        for (var i = 0; i < 3; i++)
            context.DrawEllipse(new SolidColorBrush(color, i == phase ? 1 : 0.35), null, new Point(3 + i * 6, 3), 2.2, 2.2);
    }
}
