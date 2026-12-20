using System.Diagnostics;
using Avalonia.Threading;
using Kiteline.Model;

namespace Kiteline.UI;

/// 界面线程停顿探针（同 Mac 版日志里的「主线程忙」）：后台线程每 10 毫秒往界面线程投一个最高优先级的小任务，
/// 记下它晚执行了多久；晚了超过 33 毫秒（掉两帧）就算一次停顿。只在设了环境变量时开，平时不跑。
///   KITELINE_STALL_PROBE=1      开探针，每 10 秒在标准输出打一行汇总
///   KITELINE_BENCH_SPLITS=6     （测多列卡顿用）会话列表到了以后，把前 6 个会话各开一个分屏
///   KITELINE_BENCH_SECS=60      分屏开好、再等 KITELINE_BENCH_WARM 秒（默认 10）后量这么多秒，打总结果并退出
/// 真窗口模式没有 --steps，所以多列测试靠这几个变量自动摆好；这时不认「已经开着一份」（测试实例可以和用户的并存）。
public static class StallProbe
{
    public static bool Bench => Environment.GetEnvironmentVariable("KITELINE_BENCH_SECS") is { Length: > 0 };
    static readonly object gate = new();
    static readonly List<double> lags = new();

    public static void Start()
    {
        var splits = int.TryParse(Environment.GetEnvironmentVariable("KITELINE_BENCH_SPLITS"), out var n) ? n : 0;
        var probe = Environment.GetEnvironmentVariable("KITELINE_STALL_PROBE") is { Length: > 0 } || Bench;
        if (!probe && splits == 0) return;
        if (probe) new Thread(Loop) { IsBackground = true, Name = "stall-probe" }.Start();
        if (splits > 0 || Bench) new Thread(() => Drive(splits)) { IsBackground = true, Name = "stall-bench" }.Start();
    }

    static void Loop()
    {
        var sw = Stopwatch.StartNew();
        var lastReport = sw.Elapsed;
        while (true)
        {
            var sent = sw.Elapsed;
            try { Dispatcher.UIThread.InvokeAsync(() => { }, DispatcherPriority.Send).Wait(TimeSpan.FromSeconds(2)); } catch { }
            var lag = (sw.Elapsed - sent).TotalMilliseconds;
            lock (gate) lags.Add(lag);
            if (lag > 33) Console.WriteLine($"[stall] 主线程忙 {lag:0}ms");
            if (!Bench && (sw.Elapsed - lastReport).TotalSeconds >= 10)
            {
                lastReport = sw.Elapsed;
                Console.WriteLine("[stall] 最近 10 秒：" + Summary(Take()));
            }
            Thread.Sleep(10);
        }
    }

    static List<double> Take() { lock (gate) { var v = lags.ToList(); lags.Clear(); return v; } }

    static string Summary(List<double> v) =>
        $"{v.Count} 次采样，超过 33ms {v.Count(x => x > 33)} 次、超过 16ms {v.Count(x => x > 16)} 次，最长 {(v.Count > 0 ? v.Max() : 0):0}ms，超过 33ms 的合计 {v.Where(x => x > 33).Sum():0}ms";

    static void Drive(int splits)
    {
        if (splits > 0)
        {
            // 等会话列表到（最多 60 秒）
            for (var i = 0; i < 600 && Dispatcher.UIThread.Invoke(() => AppModel.Shared?.Sessions.Count ?? 0) < splits; i++) Thread.Sleep(100);
            Thread.Sleep(2000);   // 主窗口出来
            // KITELINE_BENCH_SIZE=宽x高：先把主窗口摆成这么大（6 列每列至少 320 宽）
            if (Environment.GetEnvironmentVariable("KITELINE_BENCH_SIZE") is { Length: > 0 } size && size.Split('x') is [var bw, var bh])
                Dispatcher.UIThread.Invoke(() =>
                {
                    if (Avalonia.Application.Current?.ApplicationLifetime is Avalonia.Controls.ApplicationLifetimes.IClassicDesktopStyleApplicationLifetime { MainWindow: { } win })
                    { win.WindowState = Avalonia.Controls.WindowState.Normal; win.Width = double.Parse(bw); win.Height = double.Parse(bh); win.Position = new Avalonia.PixelPoint(0, 0); }
                });
            Thread.Sleep(1000);
            Dispatcher.UIThread.Invoke(() =>
            {
                var keys = AppModel.Shared.Sessions.Take(splits).Select(s => s.Key).ToList();
                if (keys.Count == 0) return;
                ChatPanes.Shared.Show(keys[0]);
                foreach (var key in keys.Skip(1)) Views.SessionMenu.OpenSplit(key, false);
                var win = (Avalonia.Application.Current?.ApplicationLifetime as Avalonia.Controls.ApplicationLifetimes.IClassicDesktopStyleApplicationLifetime)?.MainWindow;
                Console.WriteLine($"[stall] 开了 {ChatPanes.Shared.Panes.Count} 块分屏，窗口 {win?.Bounds.Width:0}x{win?.Bounds.Height:0}");
                Console.WriteLine($"[stall] PANES {ChatPanes.Shared.Panes.Count} window={win?.Bounds.Width:0}x{win?.Bounds.Height:0}");
            });
        }
        if (!Bench) return;
        var warm = double.TryParse(Environment.GetEnvironmentVariable("KITELINE_BENCH_WARM"), out var w) ? w : 10;
        Thread.Sleep(TimeSpan.FromSeconds(warm));
        Take();
        var secs = double.Parse(Environment.GetEnvironmentVariable("KITELINE_BENCH_SECS")!);
        Thread.Sleep(TimeSpan.FromSeconds(secs));
        var all = Take();
        Console.WriteLine($"[stall] 结果（{ChatPanes.Shared.Panes.Count} 块分屏、{secs:0} 秒）：" + Summary(all));
        // 同一结果的英文一行：Windows 计划任务里标准输出按系统代码页写，中文会变成问号，脚本认这一行
        Console.WriteLine($"[stall] RESULT panes={ChatPanes.Shared.Panes.Count} secs={secs:0} samples={all.Count} over33={all.Count(x => x > 33)} over16={all.Count(x => x > 16)} max={(all.Count > 0 ? all.Max() : 0):0}ms sum33={all.Where(x => x > 33).Sum():0}ms");
        Console.Out.Flush();
        Environment.Exit(0);
    }
}
