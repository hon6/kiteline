using Avalonia;

namespace Kiteline;

static class Program
{
    public static string[] Args { get; private set; } = [];
    /// 离屏自测（没有真窗口：不画自己的外框）
    public static bool Headless { get; private set; }

    [STAThread]
    public static int Main(string[] args)
    {
        Args = args;
        // 自测：离屏把主窗口画成图片（同 Mac 版的 --render）：--render <png> [--dark] [--size 宽x高] [--steps "select:@today;wait:2;shot:x.png"]
        if (args.Contains("--render")) { Headless = true; return SelfTest.Run(args); }
        // 提示词链接（kiteline://new#…，系统按网址协议传进来）：已经开着一个就交给它，没开着就主窗口出来后弹「新任务」
        var link = Model.PromptLinks.FromArgs(args);
        // 已经开着一个：叫它到前面来，这份退出
        // 测多列卡顿的测试实例（KITELINE_BENCH_SECS，见 UI.StallProbe）不认已经开着的那份
        if (!UI.StallProbe.Bench && UI.SingleInstance.ActivateExisting(link)) return 0;
        Model.PromptLinks.Pending = link;
        if (!UI.StallProbe.Bench) UI.SingleInstance.Listen();
        BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);
        return 0;
    }

    /// X11 的窗口类名 kiteline：GNOME / KDE 按它对上 kiteline.desktop（概览、任务栏里显示 Kiteline 的图标，和菜单里的 Kiteline 归成一个程序）
    public static AppBuilder BuildAvaloniaApp() => AppBuilder.Configure<App>().UsePlatformDetect()
        .With(new X11PlatformOptions { WmClass = "kiteline" })
        .With(WindowsOptions())
        .LogToTrace();

    /// Windows 渲染后端：默认不动（Avalonia 自己挑，ANGLE 优先）。个别核显上 ANGLE（av_libglesv2.dll）占用偏高（12-07 反馈：开着窗口核显 50–60%，
    /// 把该 dll 改名后明显降低），硬件五花八门没法一刀切，所以给排查用的环境变量：KITELINE_RENDERING=wgl（直接走显卡 OpenGL）或 software（纯 CPU），
    /// 都带回退；不用再手动改名 dll。
    static Win32PlatformOptions WindowsOptions()
    {
        var mode = (Environment.GetEnvironmentVariable("KITELINE_RENDERING") ?? "").Trim().ToLowerInvariant();
        return mode switch
        {
            "wgl" => new Win32PlatformOptions { RenderingMode = [Win32RenderingMode.Wgl, Win32RenderingMode.AngleEgl, Win32RenderingMode.Software] },
            "software" => new Win32PlatformOptions { RenderingMode = [Win32RenderingMode.Software] },
            _ => new Win32PlatformOptions(),
        };
    }
}
