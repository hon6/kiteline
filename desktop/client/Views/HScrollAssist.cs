using Avalonia;
using Avalonia.Animation;
using Avalonia.Automation;
using Avalonia.Animation.Easings;
using Avalonia.Controls;
using Avalonia.Controls.Presenters;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Threading;
using Avalonia.VisualTree;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 横向滚动的一排（筛选胶囊、按钮条、标签栏）的鼠标交互，同 Mac 版 HScrollAssist（11-30）：
///  1. 哪边还有内容，哪边就渐渐淡出并有个箭头若隐若现地缓缓闪动，点箭头翻大半屏；
///  2. 指针停在这一排上：滚动条显示、指针变成左右拖动的样子，按住内容拖动或拖滚动条都能横着滚；
///  3. 选中项（标了 kl-selected 的胶囊）滚到正中间。FilterBar.WheelScroll 里统一挂上，横着滚的一排都有
public sealed class HScrollAssist
{
    public const string SelectedClass = "kl-selected";

    /// 同一排重建（侧栏每次刷新都会新建筛选条）时接着上次的位置：key → (选中的第几个, 横向位置)
    static readonly Dictionary<string, (int Selected, double Offset)> memo = new();

    readonly ScrollViewer scroll;
    readonly string? key;
    readonly Tap left, right;
    readonly Grid overlay;
    ScrollContentPresenter? presenter;
    bool hovering, pressed, dragging, placed;
    Point pressAt;
    double pressOffset;
    readonly List<(DateTime Time, double X)> samples = new();
    DispatcherTimer? glide;
    CancellationTokenSource? pulseLeft, pulseRight;

    public static ScrollViewer Attach(ScrollViewer scroll, string? key = null)
    {
        _ = new HScrollAssist(scroll, key);
        return scroll;
    }

    HScrollAssist(ScrollViewer scroll, string? key)
    {
        this.scroll = scroll;
        this.key = key;
        left = Arrow(true);
        right = Arrow(false);
        overlay = new Grid { IsHitTestVisible = true, Background = null, ClipToBounds = false };
        overlay.Children.Add(left);
        overlay.Children.Add(right);

        // 箭头放进滚动视图模板最外层的格子里（盖在内容上、不随内容滚）；渐隐遮罩挂在内容那层，不影响箭头和滚动条
        scroll.TemplateApplied += (_, e) =>
        {
            presenter = e.NameScope.Find<ScrollContentPresenter>("PART_ContentPresenter");
            if (scroll.GetVisualChildren().FirstOrDefault() is Panel root && !root.Children.Contains(overlay))
            {
                (overlay.Parent as Panel)?.Children.Remove(overlay);
                Grid.SetRowSpan(overlay, 9);
                Grid.SetColumnSpan(overlay, 9);
                root.Children.Add(overlay);
            }
            Dispatcher.UIThread.Post(Refresh, DispatcherPriority.Background);
        };
        scroll.DetachedFromVisualTree += (_, _) => { StopGlide(); pulseLeft?.Cancel(); pulseRight?.Cancel(); pulseLeft = pulseRight = null; };
        scroll.ScrollChanged += (_, _) => { Refresh(); Remember(); };
        scroll.LayoutUpdated += (_, _) => { if (!placed && scroll.Extent.Width > 0 && scroll.Viewport.Width > 0) { placed = true; Place(); } Refresh(); };
        scroll.PointerEntered += (_, _) => StartHover();
        scroll.PointerExited += (_, _) => { if (!dragging) StopHover(); };

        scroll.AddHandler(InputElement.PointerPressedEvent, (_, e) =>
        {
            StopGlide();
            pressed = Room > 0.5 && e.GetCurrentPoint(scroll).Properties.IsLeftButtonPressed && !OnScrollBar(e.Source);
            dragging = false;
            pressAt = e.GetPosition(scroll);
            pressOffset = scroll.Offset.X;
            samples.Clear();
        }, Avalonia.Interactivity.RoutingStrategies.Tunnel, handledEventsToo: true);
        scroll.AddHandler(InputElement.PointerMovedEvent, (_, e) =>
        {
            if (!pressed) return;
            var at = e.GetPosition(scroll);
            var dx = at.X - pressAt.X;
            if (!dragging)
            {
                if (Math.Abs(dx) <= 4) return;
                // 开始拖：指针归这一排，按下的那个按钮收到「移出」，松手不会当成点击
                dragging = true;
                e.Pointer.Capture(scroll);
                SetCursor(StandardCursorType.DragMove);
            }
            samples.Add((DateTime.UtcNow, at.X));
            if (samples.Count > 6) samples.RemoveAt(0);
            scroll.Offset = new Vector(Math.Clamp(pressOffset - dx, 0, Room), scroll.Offset.Y);
            e.Handled = true;
        }, Avalonia.Interactivity.RoutingStrategies.Tunnel, handledEventsToo: true);
        scroll.AddHandler(InputElement.PointerReleasedEvent, (_, e) =>
        {
            var was = dragging;
            pressed = dragging = false;
            if (!was) return;
            e.Pointer.Capture(null);
            e.Handled = true;
            // 松手时还在动：顺着惯性再滑一小段
            if (samples.Count >= 2 && (DateTime.UtcNow - samples[^1].Time).TotalMilliseconds < 80)
            {
                var seconds = (samples[^1].Time - samples[0].Time).TotalSeconds;
                if (seconds > 0.005)
                {
                    var velocity = (samples[^1].X - samples[0].X) / seconds;
                    if (Math.Abs(velocity) > 150) GlideTo(scroll.Offset.X - velocity * 0.18);
                }
            }
            if (scroll.IsPointerOver || new Rect(scroll.Bounds.Size).Contains(e.GetPosition(scroll))) SetCursor(StandardCursorType.SizeWestEast);
            else StopHover();
        }, Avalonia.Interactivity.RoutingStrategies.Tunnel, handledEventsToo: true);
    }

    double Room => Math.Max(0, scroll.Extent.Width - scroll.Viewport.Width);

    static bool OnScrollBar(object? source) =>
        source is Visual v && (v is ScrollBar || v.FindAncestorOfType<ScrollBar>() is not null);

    Tap Arrow(bool isLeft)
    {
        var icon = Ui.Sym(isLeft ? "chevron.left" : "chevron.right", 9, "Text2");
        icon.HorizontalAlignment = HorizontalAlignment.Center;
        icon.VerticalAlignment = VerticalAlignment.Center;
        var tap = new Tap(icon, () => Page(isLeft ? -1 : 1), 9)
        {
            Width = 18, Height = 18,
            HorizontalAlignment = isLeft ? HorizontalAlignment.Left : HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(2, 0),
            BorderThickness = new Thickness(1),
            IsVisible = false,
            Opacity = 0,
            Cursor = new Cursor(StandardCursorType.Arrow),
            RenderTransform = new TranslateTransform(),
        };
        tap.Keys("GlassSolid", "Fill12");
        tap.Res(Border.BorderBrushProperty, "Fill10");
        AutomationProperties.SetName(tap, isLeft ? L("向左滚动") : L("向右滚动"));
        return tap;
    }

    // ---- 箭头、渐隐 ----

    void Refresh()
    {
        var room = Room;
        var x = scroll.Offset.X;
        Show(left, room > 0.5 && x > 2, ref pulseLeft, true);
        Show(right, room > 0.5 && x < room - 2, ref pulseRight, false);
        Fade(left.IsVisible && pulseLeft is not null, right.IsVisible && pulseRight is not null);
        if (room <= 0.5 && hovering) StopHover();
    }

    void Show(Tap arrow, bool on, ref CancellationTokenSource? pulse, bool isLeft)
    {
        if (on == (pulse is not null)) return;
        pulse?.Cancel();
        pulse = null;
        if (on)
        {
            arrow.IsVisible = true;
            pulse = new CancellationTokenSource();
            // 若隐若现：透明度 0.45 ↔ 1、往外推 2 点，缓入缓出，来回不停
            new Animation
            {
                Duration = TimeSpan.FromSeconds(0.9),
                IterationCount = IterationCount.Infinite,
                PlaybackDirection = PlaybackDirection.Alternate,
                Easing = new SineEaseInOut(),
                Children =
                {
                    new KeyFrame { Cue = new Cue(0), Setters = { new Setter(Visual.OpacityProperty, 0.45), new Setter(TranslateTransform.XProperty, 0d) } },
                    new KeyFrame { Cue = new Cue(1), Setters = { new Setter(Visual.OpacityProperty, 1d), new Setter(TranslateTransform.XProperty, isLeft ? -2d : 2d) } },
                },
            }.RunAsync(arrow, pulse.Token);
        }
        else
        {
            arrow.Opacity = 0;
            arrow.IsVisible = false;
        }
    }

    /// 还有内容的那边让内容渐渐淡出（不管什么底色都对），箭头落在淡出的地方看得清
    /// 上次给遮罩用的（左、右、宽）：没变就不换。Refresh 挂在 LayoutUpdated 上，窗口里任何地方排一次版都会叫到，
    /// 以前每次都新建画刷换上，又引起一次重画（12-14 6 列取样占界面线程约 5%）
    (bool, bool, double, IBrush?)? faded;

    void Fade(bool fadeLeft, bool fadeRight)
    {
        if (presenter is not { } target) return;
        var width = target.Bounds.Width;
        if (faded == (fadeLeft, fadeRight, width, target.OpacityMask)) return;
        try { FadeCore(target, fadeLeft, fadeRight, width); }
        finally { faded = (fadeLeft, fadeRight, width, target.OpacityMask); }
    }

    static void FadeCore(ScrollContentPresenter target, bool fadeLeft, bool fadeRight, double width)
    {
        if ((!fadeLeft && !fadeRight) || width < 1) { target.OpacityMask = null; return; }
        var edge = Math.Min(0.4, 34 / width);
        var solid = Math.Min(0.45, 14 / width);
        var brush = new LinearGradientBrush { StartPoint = new RelativePoint(0, 0.5, RelativeUnit.Relative), EndPoint = new RelativePoint(1, 0.5, RelativeUnit.Relative) };
        var clear = Colors.Transparent;
        var opaque = Colors.Black;
        brush.GradientStops.Add(new GradientStop(fadeLeft ? clear : opaque, 0));
        brush.GradientStops.Add(new GradientStop(fadeLeft ? clear : opaque, solid));
        brush.GradientStops.Add(new GradientStop(opaque, edge));
        brush.GradientStops.Add(new GradientStop(opaque, 1 - edge));
        brush.GradientStops.Add(new GradientStop(fadeRight ? clear : opaque, 1 - solid));
        brush.GradientStops.Add(new GradientStop(fadeRight ? clear : opaque, 1));
        target.OpacityMask = brush;
    }

    // ---- 悬停：滚动条、光标 ----

    void StartHover()
    {
        if (Room <= 0.5) return;
        hovering = true;
        scroll.HorizontalScrollBarVisibility = ScrollBarVisibility.Auto;
        SetCursor(StandardCursorType.SizeWestEast);
    }

    void StopHover()
    {
        hovering = false;
        scroll.HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden;
        SetCursor(null);
    }

    /// 这一排和里面的按钮都用同一个光标（按钮自己是手形，不改的话指着按钮就变回手）；null = 还原
    void SetCursor(StandardCursorType? type)
    {
        var cursor = type is { } t ? new Cursor(t) : null;
        scroll.Cursor = cursor;
        foreach (var tap in (scroll.Content as Visual)?.GetVisualDescendants().OfType<Tap>() ?? [])
            tap.Cursor = cursor ?? new Cursor(StandardCursorType.Hand);
        if (scroll.Content is Tap self) self.Cursor = cursor ?? new Cursor(StandardCursorType.Hand);
    }

    // ---- 滚动 ----

    void Page(int direction) => GlideTo(scroll.Offset.X + direction * scroll.Viewport.Width * 0.7);

    /// 缓动滚到某处（0.3 秒，先快后慢）
    void GlideTo(double target)
    {
        StopGlide();
        var from = scroll.Offset.X;
        var to = Math.Clamp(target, 0, Room);
        if (Math.Abs(to - from) < 0.5) return;
        // 滑到一半这一排被重建（侧栏刷新）：新的那排直接接在终点
        if (key is not null) memo[key] = (selectedIndex, to);
        var start = DateTime.UtcNow;
        glide = new DispatcherTimer(TimeSpan.FromMilliseconds(15), DispatcherPriority.Render, (_, _) =>
        {
            var p = Math.Min(1, (DateTime.UtcNow - start).TotalSeconds / 0.3);
            var eased = 1 - Math.Pow(1 - p, 3);
            scroll.Offset = new Vector(from + (to - from) * eased, scroll.Offset.Y);
            if (p >= 1) StopGlide();
        });
        glide.Start();
    }

    void StopGlide() { glide?.Stop(); glide = null; }

    /// 第一次排好版：接着同一排上次的位置；选中项变了（或第一次出现）就把它滚到正中间
    void Place()
    {
        var content = scroll.Content as Visual;
        var chips = content?.GetVisualDescendants().OfType<Control>().Where(c => c.Classes.Contains(SelectedClass)).ToList() ?? [];
        var all = content?.GetVisualDescendants().OfType<Tap>().ToList() ?? [];
        var chip = chips.FirstOrDefault();
        var index = chip is Tap t ? all.IndexOf(t) : -1;
        selectedIndex = index;
        var hadMemo = key is not null && memo.TryGetValue(key, out _);
        var last = hadMemo ? memo[key!] : (-1, 0d);
        if (hadMemo) scroll.Offset = new Vector(Math.Clamp(last.Item2, 0, Room), scroll.Offset.Y);
        if (chip is not null && (!hadMemo || last.Item1 != index) && content is not null && chip.TranslatePoint(new Point(chip.Bounds.Width / 2, 0), content) is { } mid)
        {
            var target = mid.X - scroll.Viewport.Width / 2;
            if (hadMemo) GlideTo(target);
            else scroll.Offset = new Vector(Math.Clamp(target, 0, Room), scroll.Offset.Y);
        }
        if (key is not null && glide is null) memo[key] = (index, scroll.Offset.X);
    }

    int selectedIndex = -1;

    void Remember()
    {
        if (key is not null && placed && glide is null) memo[key] = (selectedIndex, scroll.Offset.X);
    }

    /// 自测：现在的状态
    public static string Describe(ScrollViewer scroll) =>
        $"偏移 {scroll.Offset.X:0}/{Math.Max(0, scroll.Extent.Width - scroll.Viewport.Width):0}，滚动条 {scroll.HorizontalScrollBarVisibility}，光标 {(scroll.Cursor is null ? "默认" : "已改")}，遮罩 {(scroll.GetVisualDescendants().OfType<Avalonia.Controls.Presenters.ScrollContentPresenter>().FirstOrDefault()?.OpacityMask is null ? "无" : "有")}";
}
