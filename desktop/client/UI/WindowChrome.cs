using System.Diagnostics;
using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using Avalonia.Threading;
using SkiaSharp;
using static Kiteline.Lang;

namespace Kiteline.UI;

/// 窗口外框（同 Mac 的圆角窗口）：
/// - Windows 11：系统画圆角，窗口底不透明（12-08 去掉亚克力 / 云母：省显卡）；
/// - Linux：不用系统标题栏，自己画圆角、阴影、右上角窗口按钮（顺序照 GNOME 的 button-layout），四边拖动改大小。
///   窗口只在圆角外、阴影那一圈透明，里面全是不透明底色，不模糊、不透出桌面。
public static class WindowChrome
{
    /// Linux 窗口四周留给阴影（兼拖边改大小）的宽度；最大化时为 0
    public const double ShadowMargin = 18;
    public const double Radius = 14;

    /// 是否自己画外框（Linux）。离屏截图（--render）默认不画；KITELINE_RENDER_CHROME=1 照 Linux 桌面的样子画（自测看弹窗标题栏、窗口按钮）
    public static bool Custom => OperatingSystem.IsLinux() && (!Program.Headless || Environment.GetEnvironmentVariable("KITELINE_RENDER_CHROME") == "1");

    /// 打开前按所在屏幕的可用范围收小（矮屏幕上 780 高的窗口标题栏会跑到屏幕外、拖不动），再放到正中
    public static void FitToScreen(Window window, double margin = 40)
    {
        if (window.Screens.Primary?.WorkingArea is not { } area) return;
        var scale = window.Screens.Primary.Scaling;
        double maxW = area.Width / scale - margin, maxH = area.Height / scale - margin;
        if (window.MinWidth > maxW) window.MinWidth = maxW;
        if (window.MinHeight > maxH) window.MinHeight = maxH;
        if (window.Width > maxW) window.Width = maxW;
        if (window.Height > maxH) window.Height = maxH;
        window.WindowStartupLocation = WindowStartupLocation.CenterScreen;
    }

    /// 窗口按钮在左边还是右边（Linux 照 GNOME 设置；Windows 系统按钮在右边）
    public static bool ButtonsLeft { get; private set; }
    public static IReadOnlyList<string> Buttons { get; private set; } = ["minimize", "maximize", "close"];

    /// 右上角窗口按钮占的宽度（页面工具栏、标签栏右边让出来）
    public static double CaptionWidth => OperatingSystem.IsWindows() ? 138 : Custom && !ButtonsLeft ? CaptionButtons.WidthFor(Buttons.Count) : 0;
    /// 左上角窗口按钮占的宽度（侧栏顶上的新任务按钮往右挪）
    public static double CaptionLeftWidth => Custom && ButtonsLeft ? CaptionButtons.WidthFor(Buttons.Count) : 0;

    public static void Load()
    {
        if (!Custom) return;
        var layout = Gsettings("org.gnome.desktop.wm.preferences", "button-layout");
        if (string.IsNullOrEmpty(layout)) return;
        var parts = layout.Split(':');
        string[] Names(string s) => s.Split(',').Select(n => n.Trim()).Where(n => n is "minimize" or "maximize" or "close").ToArray();
        var left = Names(parts[0]);
        var right = parts.Length > 1 ? Names(parts[1]) : [];
        if (left.Length > 0 && right.Length == 0) { ButtonsLeft = true; Buttons = left; }
        else if (right.Length > 0) Buttons = right;
        if (!Buttons.Contains("close")) Buttons = [.. Buttons, "close"];   // 关闭总要有
    }

    public static string? Gsettings(string schema, string key)
    {
        try
        {
            using var p = Process.Start(new ProcessStartInfo("gsettings", ["get", schema, key]) { RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false });
            if (p is null) return null;
            var output = p.StandardOutput.ReadToEnd().Trim();
            p.WaitForExit(2000);
            return p.ExitCode == 0 ? output.Trim('\'') : null;
        }
        catch { return null; }
    }

    /// 标题栏那一带的空白处：拖动移窗口，双击最大化 / 还原
    public static void DragWindow(object? sender, PointerPressedEventArgs e)
    {
        if (!ReferenceEquals(e.Source, sender) || sender is not Visual v || TopLevel.GetTopLevel(v) is not Window w || !e.GetCurrentPoint(w).Properties.IsLeftButtonPressed) return;
        if (e.ClickCount == 2) w.WindowState = w.WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
        else w.BeginMoveDrag(e);
    }

    // MARK: Windows 11 圆角

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

    /// 让系统给窗口画圆角（Windows 11；Windows 10 没有这个属性，调了也没事）
    public static void RoundCorners(Window window)
    {
        if (!OperatingSystem.IsWindows() || window.TryGetPlatformHandle()?.Handle is not IntPtr hwnd) return;
        try
        {
            var round = 2;   // DWMWCP_ROUND
            DwmSetWindowAttribute(hwnd, 33, ref round, sizeof(int));   // DWMWA_WINDOW_CORNER_PREFERENCE
        }
        catch { }
    }
}

/// 侧栏底：不透明的侧栏色（12-08 起不再透出桌面 / 模糊壁纸，省显卡）。
/// 侧栏是浮动面板：四边离开窗口 Gap、圆角 Radius，外面一圈是窗口底色（SidebarFloatFrame）、一层柔和投影（FloatShadow）
public sealed class SidebarGlass : Control
{
    /// 浮动面板离窗口边、离右边内容的距离，面板圆角
    public const double Gap = 16, Radius = 20;

    /// 面板下面的柔和投影（单独一层：同一元素上的阴影会吞掉后画的内容）
    public static Border FloatShadow()
    {
        var shadow = new Border { Margin = new Thickness(Gap), CornerRadius = new CornerRadius(Radius), Background = Brushes.Transparent, IsHitTestVisible = false };
        void Update() => shadow.BoxShadow = shadow.ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark
            ? new BoxShadows(new BoxShadow { OffsetY = 10, Blur = 32, Spread = -6, Color = Palette.Color(0, 0.42) }, [new BoxShadow { Blur = 2, Color = Palette.Color(0, 0.20) }])
            : new BoxShadows(new BoxShadow { OffsetY = 8, Blur = 28, Spread = -6, Color = Palette.Color(0, 0.10) }, [new BoxShadow { Blur = 2, Color = Palette.Color(0, 0.04) }]);
        shadow.ActualThemeVariantChanged += (_, _) => Update();
        Update();
        return shadow;
    }

    public SidebarGlass()
    {
        IsHitTestVisible = false;
        ActualThemeVariantChanged += (_, _) => InvalidateVisual();
    }

    public override void Render(DrawingContext context)
    {
        var rect = new Rect(Bounds.Size);
        context.DrawRectangle(Palette.Get("Sidebar"), null, new RoundedRect(rect, Radius));
        // 面板一圈细边（也盖住和外圈窗口底色接缝处的抗锯齿）
        context.DrawRectangle(null, new Pen(Palette.Get("SidebarEdge"), 1), new RoundedRect(rect.Deflate(0.5), Radius - 0.5));
    }
}

/// 浮动侧栏外面那一圈：窗口底色（和右边内容同色），中间挖掉面板（系统玻璃要从这里透出来）；空白处按住拖窗口，同标题栏
public sealed class SidebarFloatFrame : Control
{
    public SidebarFloatFrame()
    {
        PointerPressed += WindowChrome.DragWindow;
        ActualThemeVariantChanged += (_, _) => InvalidateVisual();
    }

    public override void Render(DrawingContext context)
    {
        var rect = new Rect(Bounds.Size);
        var gap = SidebarGlass.Gap;
        if (rect.Width <= gap * 2 || rect.Height <= gap * 2) { context.FillRectangle(Palette.Get("Window"), rect); return; }
        var hole = new RectangleGeometry(rect.Deflate(gap), SidebarGlass.Radius, SidebarGlass.Radius);
        context.DrawGeometry(Palette.Get("Window"), null, new CombinedGeometry(GeometryCombineMode.Exclude, new RectangleGeometry(rect), hole));
    }
}

/// Linux 自己画的窗口按钮（同 GNOME 的样式：圆形淡底、细线图标；关闭在悬停时变红）
public sealed class CaptionButtons : StackPanel
{
    const double Size = 24, Gap = 8, Edge = 14;

    public static double WidthFor(int count) => count * Size + (count - 1) * Gap + Edge * 2;

    public CaptionButtons(Window window, IEnumerable<string> buttons)
    {
        Orientation = Orientation.Horizontal;
        Spacing = Gap;
        Margin = new Thickness(Edge, 0);
        VerticalAlignment = VerticalAlignment.Center;
        foreach (var name in buttons)
        {
            var glyph = new Glyph(name, window);
            var tap = new Tap(glyph, name switch
            {
                "minimize" => () => window.WindowState = WindowState.Minimized,
                "maximize" => () => window.WindowState = window.WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized,
                _ => window.Close,
            }, Size / 2) { Width = Size, Height = Size }.Keys("Fill08", name == "close" ? "Red" : "Fill12", name == "close" ? "Red" : "Fill15");
            tap.Cursor = Cursor.Default;
            tap.Tip(name switch { "minimize" => L("最小化"), "maximize" => L("最大化"), _ => L("关闭") });
            if (name == "close")
            {
                tap.PointerEntered += (_, _) => glyph.Hot = true;
                tap.PointerExited += (_, _) => glyph.Hot = false;
            }
            Children.Add(tap);
        }
    }

    sealed class Glyph : Control
    {
        readonly string name;
        bool hot;

        public Glyph(string name, Window window)
        {
            this.name = name;
            Width = Size;
            Height = Size;
            IsHitTestVisible = false;
            window.PropertyChanged += (_, e) => { if (e.Property == Window.WindowStateProperty) InvalidateVisual(); };
        }

        public bool Hot { set { hot = value; InvalidateVisual(); } }

        public override void Render(DrawingContext context)
        {
            var brush = hot ? Brushes.White : Palette.Get("Text");
            var pen = new Pen(brush, 1.2, lineCap: PenLineCap.Round);
            var c = Size / 2;
            switch (name)
            {
                case "minimize":
                    context.DrawLine(pen, new Point(c - 4, c + 0.5), new Point(c + 4, c + 0.5));
                    break;
                case "maximize":
                    if (TopLevel.GetTopLevel(this) is Window { WindowState: WindowState.Maximized })
                    {
                        context.DrawRectangle(null, pen, new Rect(c - 4, c - 2, 6, 6), 1, 1);
                        context.DrawLine(pen, new Point(c - 2, c - 4), new Point(c + 4, c - 4));
                        context.DrawLine(pen, new Point(c + 4, c - 4), new Point(c + 4, c + 2));
                    }
                    else context.DrawRectangle(null, pen, new Rect(c - 4, c - 4, 8, 8), 1.5, 1.5);
                    break;
                default:
                    context.DrawLine(pen, new Point(c - 3.8, c - 3.8), new Point(c + 3.8, c + 3.8));
                    context.DrawLine(pen, new Point(c + 3.8, c - 3.8), new Point(c - 3.8, c + 3.8));
                    break;
            }
        }
    }
}
