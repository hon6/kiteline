using Avalonia;
using Avalonia.VisualTree;
using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Media.Imaging;
using Avalonia.Styling;
using Avalonia.Threading;
using Kiteline.Model;
using Kiteline.Net;
using Kiteline.UI;
using Kiteline.Views;

namespace Kiteline;

/// 自测（同 Mac 版 SelfTest）：离屏起一个主窗口连本机后台，按步骤操作、截图（没有屏幕的机器上也能跑）。
///   --render <png> [--dark] [--lang en] [--size 1120x760] [--steps "title:首页卡片间距;wait:2;shot:a.png;select:@today;shot:b.png"]
/// 不读写这台电脑上的偏好（截图之间互不影响）
static class SelfTest
{
    public static int Run(string[] args)
    {
        string? Arg(string name) { var i = Array.IndexOf(args, name); return i >= 0 && i + 1 < args.Length ? args[i + 1] : null; }
        var png = Arg("--render") ?? "shot.png";
        var size = (Arg("--size") ?? "1120x760").Split('x').Select(double.Parse).ToArray();
        var steps = Arg("--steps") ?? $"wait:3;shot:{png}";

        AppBuilder.Configure<App>().UseSkia().UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false }).SetupWithoutStarting();
        Window.WindowOpenedEvent.AddClassHandler<Window>((w, _) => { if (!opened.Contains(w)) opened.Add(w); });
        var app = Application.Current!;
        app.RequestedThemeVariant = args.Contains("--dark") ? ThemeVariant.Dark : ThemeVariant.Light;
        Palette.Install(app);
        var host = LocalHost.Find(args);
        if (host is null) { Console.Error.WriteLine("没找到后台：用 --server / --token 指定"); return 1; }
        // 截图默认中文（不跟系统，几次截图一致）；--lang en 截英文，步骤里 lang:en 测当场切换
        Lang.Pin(Arg("--lang") ?? "zh");
        App.Boot(host, remember: false);
        var window = new MainWindow { Width = size[0], Height = size[1] };
        window.Show();
        Pump(2.5);
        foreach (var step in steps.Split(';', StringSplitOptions.RemoveEmptyEntries))
        {
            var parts = step.Split(':', 2);
            var name = parts[0].Trim();
            var arg = parts.Length > 1 ? parts[1] : "";
            var model = AppModel.Shared;
            var main = MainModel.Shared;
            switch (name)
            {
                case "wait": Pump(double.Parse(arg)); break;
                case "select": main.Selection = arg.Length == 0 ? null : arg; break;
                // 新版界面（同 Mac 的自测步骤）：layout:new|classic、sidetab:<sessions|projects|todos|favorites>、
                // project:<项目名>（项目栏里选中它、分屏切到它那一套）/ project:off / project:file:<相对路径>（在分屏里开成文件标签）、popup:today|usage
                case "layout": Model.Layout.Set(arg != "classic"); break;
                case "sidetab": Model.Layout.SideTab = arg; break;
                // 切项目的快慢（12-02）：swbench:<项目名|off> 切过去，打出头一轮（切换 + 排版 + 画一帧）和之后 2 秒里主线程又忙了多久；
                // warm 打印留着几套、对话页几份（几份停着）；warm:limit:<几套>（0 = 不留，当基线）、warm:keep:<秒>
                case "swbench":
                {
                    // swbench:group:<会话组名>：切会话组（经典界面）
                    var benchGroup = arg.StartsWith("group:") ? TabGroupState.Shared.Items.FirstOrDefault(x => x.Name == arg[6..])?.Id : null;
                    var target = benchGroup is not null ? "" : arg == "off" ? "" : Model.ProjectList.Items.FirstOrDefault(x => x.Name == arg)?.Id;
                    if (target is null || (arg.StartsWith("group:") && benchGroup is null)) { Console.WriteLine("[capture] swbench：没有 " + arg); break; }
                    var benchWatch = System.Diagnostics.Stopwatch.StartNew();
                    if (benchGroup is not null) TabGroupState.Shared.Activate(benchGroup);
                    else { Model.Layout.OpenProject = target; Model.ProjectSpaces.Switch(target); }
                    Dispatcher.UIThread.RunJobs();
                    var layoutMs = benchWatch.Elapsed.TotalMilliseconds;   // 切换 + 建 / 换对话页 + 排版
                    AvaloniaHeadlessPlatform.ForceRenderTimerTick(); Dispatcher.UIThread.RunJobs();
                    window.CaptureRenderedFrame()?.Dispose();
                    var firstMs = benchWatch.Elapsed.TotalMilliseconds;
                    double later = 0, worst = 0;
                    var until = DateTime.Now.AddSeconds(2);
                    while (DateTime.Now < until)
                    {
                        benchWatch.Restart();
                        Dispatcher.UIThread.RunJobs(); AvaloniaHeadlessPlatform.ForceRenderTimerTick(); Dispatcher.UIThread.RunJobs();
                        var ms = benchWatch.Elapsed.TotalMilliseconds;
                        if (ms > 8) { later += ms; worst = Math.Max(worst, ms); }
                        Thread.Sleep(15);
                    }
                    Console.WriteLine($"[capture] 切到 {arg}：换好排好 {layoutMs:0}ms，连画一帧 {firstMs:0}ms，之后 2 秒里又忙 {later:0}ms（最长一轮 {worst:0}ms）");
                    break;
                }
                case "warm" when arg.StartsWith("limit:"): ChatPanes.WarmLimit = int.Parse(arg[6..]); break;
                case "warm" when arg.StartsWith("keep:"): ChatPanes.WarmMs = double.Parse(arg[5..]) * 1000; break;
                case "warm":
                {
                    var views = window.GetVisualDescendants().OfType<Views.ChatPanesView>().FirstOrDefault();
                    Console.WriteLine($"[capture] 留着：正显示 {ChatPanes.Shared.SpaceId.Replace("\n", "/")}，开着 {ChatPanes.Shared.Keys.Count} 个，留着的 {ChatPanes.Shared.WarmKeys.Count} 个；{views?.Summary}");
                    break;
                }
                // 项目栏的缓存（自测不读偏好）：projectscache:<json 文件，一组项目> 当作上次存的，再读一次
                case "projectscache": if (J.Parse(File.ReadAllBytes(arg)) is System.Text.Json.Nodes.JsonArray savedProjects) Model.ProjectList.SeedForTest(savedProjects); break;
                case "project" when arg == "off": Model.Layout.OpenProject = ""; Model.ProjectSpaces.Switch(""); break;
                case "project" when arg.StartsWith("file:"):
                    if (Model.ProjectList.Get(Model.Layout.OpenProject) is { } fp && Model.ProjectList.CodeKey(fp) is string ck) Model.CodeTabs.Open(ck, "file", arg[5..]);
                    else Console.WriteLine("project:file：还没选项目或项目没有会话");
                    break;
                case "project":
                    if (Model.ProjectList.Items.FirstOrDefault(x => x.Name == arg) is { } chosen) { Model.Layout.OpenProject = chosen.Id; Model.ProjectSpaces.Switch(chosen.Id); }
                    else Console.WriteLine("project：没有项目 " + arg + "（有 " + string.Join("、", Model.ProjectList.Items.Select(x => x.Name)) + "）");
                    break;
                // 状态栏的悬浮额度面板：fakelimits[:fable] 把额度和今日用量换成样例（fable 带一条 Fable 单算的周额度）；
                // limitshover 把面板开出来（离屏没有鼠标可移，走的是鼠标停上去时的同一个 ShowHover）
                case "fakelimits":
                {
                    var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                    string W(string kind, int percent, double hours) => $"{{\"kind\":\"{kind}\",\"percent\":{percent},\"resetsAt\":{now + (long)(hours * 3_600_000)}}}";
                    var vm = arg == "fable" ? $"{W("seven_day", 33, 66)},{W("seven_day_overage_included", 82, 66)}" : $"{W("five_hour", 86, 1)},{W("seven_day", 57, 130)}";
                    var json = $"{{\"devices\":[{{\"sourceId\":\"local\",\"name\":\"本机\",\"local\":true,\"agents\":["
                        + $"{{\"agent\":\"claude-code\",\"at\":{now - 180_000},\"windows\":[{W("five_hour", 42, 2.5)},{W("seven_day", 68, 20)}]}},"
                        + $"{{\"agent\":\"codex\",\"at\":{now - 1_500_000},\"plan\":\"plus\",\"windows\":[{W("five_hour", 18, 3.5)},{W("seven_day", 35, 90)}]}},"
                        + $"{{\"agent\":\"deepseek-harness\",\"at\":{now - 300_000},\"windows\":[],\"balances\":[{{\"currency\":\"CNY\",\"amount\":\"18.52\",\"kind\":\"main\"}},{{\"currency\":\"CNY\",\"amount\":\"5\",\"kind\":\"bonus\"}}]}}]}},"
                        + $"{{\"sourceId\":\"vm\",\"name\":\"虚拟机\",\"local\":false,\"agents\":[{{\"agent\":\"claude-code\",\"at\":{now - 60_000},\"plan\":\"{(arg == "fable" ? "max" : "")}\",\"windows\":[{vm}]}}]}}]}}";
                    foreach (var bar in window.GetVisualDescendants().OfType<Views.StatusBar>().ToList())
                        bar.SeedForTest(Views.LimitDevice.ParseAll(J.Parse(System.Text.Encoding.UTF8.GetBytes(json))), (83.84, 1_260_000, 356, 577_900_000));
                    break;
                }
                // limitshover:0.1 假装鼠标停在这一段左起一成的地方（面板中线跟着鼠标）
                case "limitshover":
                {
                    var at = double.TryParse(arg, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var f) ? f : 0.5;
                    var bars = window.GetVisualDescendants().OfType<Views.StatusBar>().ToList();
                    foreach (var bar in bars) bar.ShowHover(at);
                    Pump(0.5);
                    foreach (var bar in bars) Console.WriteLine($"[capture] 额度面板：{bar.HoverReport()}");
                    break;
                }
                case "popup": Views.PagePopup.Show(arg == "usage" ? Model.MainModel.UsageId : Model.MainModel.TodayId); break;
                case "tab": main.ListTab = arg; break;                                                          // 左边栏页签：sessions / groups / tabgroups
                // tabgroup:new:<名>:<会话标题,会话标题>：建一个会话组（同 Mac 的自测步骤）
                case "tabgroup" when arg.StartsWith("new:"):
                {
                    var spec = arg[4..].Split(':', 2);
                    var groupKeys = (spec.Length > 1 ? spec[1] : "").Split(',').Select(t => model.Sessions.FirstOrDefault(x => x.Title == t)?.Key).OfType<string>().ToList();
                    Console.WriteLine($"[capture] 建会话组 {spec[0]}（{groupKeys.Count} 个会话）：{TabGroupState.Shared.Create(spec[0], groupKeys)}");
                    break;
                }
                // tabgroup:dump：各组现在有哪些会话（* = 正显示的那组）
                case "tabgroup" when arg == "dump":
                    Console.WriteLine("[capture] 会话组：" + string.Join(" | ", TabGroupState.Shared.Items.Select(x => (x.Id == TabGroupState.Shared.Active ? "*" : "") + x.Name + "[" +
                        string.Join(",", x.Keys.Select(k => model.Sessions.FirstOrDefault(y => y.Key == k)?.Title ?? "?")) + "]")));
                    break;
                case "tabgroup": if (TabGroupState.Shared.Items.FirstOrDefault(x => x.Name == arg) is { } tg) TabGroupState.Shared.Activate(tg.Id); break;   // 切到这组（按名字）
                case "tabcolor": { var parts2 = arg.Split(':'); if (TabGroupState.Shared.Items.FirstOrDefault(x => x.Name == parts2[0]) is { } tc) TabGroupState.Shared.Update(tc.Id, tc.Name, parts2[1]); break; }   // 改组的颜色（组名:颜色id）
                case "tabedit": if (TabGroupState.Shared.Items.FirstOrDefault(x => x.Name == arg) is { } tEd) TabGroupEdit.Open(tEd.Id); break;   // 打开编辑弹窗
                case "tabpicker": TabGroupPicker.Open(null, []); break;   // 打开「新建会话组」选会话弹窗
                case "tabexpand": if (TabGroupState.Shared.Items.FirstOrDefault(x => x.Name == arg) is { } te) TabGroupState.Shared.ToggleExpanded(te.Id); break;   // 展开 / 收起这组
                case "groupmembers": Views.GroupChatPage.StartWithMembers = true; break;   // 之后打开的群聊页直接展开成员面板
                case "grouppick": Views.GroupPicker.Open([], null); break;                  // 点「建群」：拉群面板（什么都没勾）
                // 第一个群的输入栏（同会话的输入栏）：groupattach:<图片路径>[*张数] = 附图（同粘贴截图）；groupsend:<文字> = 打字后点发送；grouptype:<文字> = 只填字（看 @ 浮层）
                case "groupattach" or "groupsend" or "grouptype":
                    if (GroupState.Shared.Items.FirstOrDefault() is not GroupInfo g0) { Console.WriteLine("[capture] 还没有会话群"); break; }
                    if (window.GetVisualDescendants().OfType<Views.Composer>().FirstOrDefault(c => c.TargetKey == MainModel.GroupPrefix + g0.Id) is not Views.Composer box)
                    { Console.WriteLine("[capture] 群的输入栏没开着"); break; }
                    if (name == "groupsend") { box.Submit(arg); break; }
                    if (name == "grouptype") { box.Fill(arg); break; }
                    var shot = arg.Split('*');
                    box.Attach(Enumerable.Repeat(File.ReadAllBytes(shot[0]), shot.Length > 1 ? int.Parse(shot[1]) : 1).ToList());
                    break;
                // 第一个群：group = 开进当前块的标签；groupsplit = 开在右侧分屏；groupdrawer = 点标签栏上的成员按钮；groupjoin:<会话标题> = 把会话拖到群那块中间
                case "groupmember": if (GroupState.Shared.Items.FirstOrDefault() is GroupInfo gm) Views.GroupChatPage.OpenFirstMember(gm.Id); break;   // 第一位成员的设置页
                case "groupboard": if (GroupState.Shared.Items.FirstOrDefault() is GroupInfo gb) Views.GroupChatPage.ToggleBoard(gb.Id); break;   // 第一个群的任务板
                case "group" or "groupsplit" or "groupdrawer" or "groupjoin":
                    if (GroupState.Shared.Items.FirstOrDefault() is not GroupInfo first) { Console.WriteLine("[capture] 还没有会话群"); break; }
                    var groupKey = MainModel.GroupPrefix + first.Id;
                    if (name == "group") main.Selection = groupKey;
                    else if (name == "groupsplit") SessionMenu.OpenSplit(groupKey, false);
                    else if (name == "groupdrawer") Views.GroupChatPage.ToggleMembers(first.Id);
                    else if (model.Sessions.FirstOrDefault(x => x.Title == arg) is SessionInfo joiner)
                        Console.WriteLine($"[capture] 拖进群：{(Views.GroupChatPage.JoinDropped(joiner.Key, ChatPanes.Shared.Focused) ? "已进群" : "照常放")}");
                    break;
                case "title":
                    if (model.Sessions.FirstOrDefault(s => s.Title == arg) is SessionInfo s) main.Selection = s.Key;
                    else Console.WriteLine($"[capture] 没找到会话「{arg}」");
                    break;
                // 同在左边栏点了这一行（pick:<会话标题>）：没开着的开成标签；已经开成标签的切过去，标签边框闪主题色
                case "pick":
                    if (model.Sessions.FirstOrDefault(x => x.Title == arg) is SessionInfo toPick) main.Pick(toPick.Key);
                    else Console.WriteLine($"[capture] 没找到会话「{arg}」");
                    break;
                case "split" or "splitdown":
                    if (model.Sessions.FirstOrDefault(x => x.Title == arg) is SessionInfo t) SessionMenu.OpenSplit(t.Key, name == "splitdown");
                    break;
                case "query": main.Query = arg; break;
                // 会话浏览器画面放多大：browser:half / session / app / fullscreen / mini（对当前选中的会话）；browser:control 接管；collapse / expand 小窗收起成小圆钮、恢复
                case "browser":
                    if (main.Selection is string bkey)
                    {
                        if (arg == "control") _ = Views.BrowserStore.Shared.TakeOver(bkey);
                        else if (arg == "collapse") Views.BrowserStore.Shared.Dismiss(bkey, model.Session(bkey)?.Browser);
                        else if (arg == "expand") Views.BrowserStore.Shared.Expand(bkey);
                        else if (arg == "replay") _ = Views.BrowserReplayBar.Last?.TogglePlay();
                        else if (Enum.TryParse<Views.BrowserSize>(arg, true, out var bsize)) Views.BrowserStore.Shared.SetSize(bkey, bsize);
                    }
                    break;
                case "theme": Look.SetTheme(LookTheme.Named(arg)); break;
                // 改一项界面偏好（只在这次自测的内存里）：pref:todosGrouping=project，等号后面空着 = 删掉；
                // true / false 存成布尔（Prefs.Bool 只认布尔，如 pref:todosShowDone=true 展开「已完成」）
                case "pref":
                    var pref = arg.Split('=', 2);
                    var prefValue = pref.Length > 1 && pref[1].Length > 0 ? pref[1] : null;
                    Prefs.Set(pref[0], prefValue switch { "true" => true, "false" => false, _ => (object?)prefValue });
                    break;
                // 检查更新的几种状态：update:available / downloading / ready …（假数据）。available 带 prompt：后台说该弹了，会自动弹出更新弹窗；
                // 同时带一台旧版本的手机（phones），关掉更新弹窗后下一轮会弹「手机端有新版本」
                // update:ready+auto：自动更新装好了、在等空闲（不该自己弹出更新弹窗）
                case "update":
                    var updateAuto = arg.EndsWith("+auto");
                    arg = arg.Split('+')[0];
                    UpdateState.Shared.Inject(new System.Text.Json.Nodes.JsonObject
                    {
                        ["autoUpdate"] = updateAuto, ["silent"] = updateAuto, ["waitingFor"] = updateAuto ? "电脑有人在用" : "",
                        ["phase"] = arg, ["version"] = "1.0.22", ["current"] = "1.0.19", ["size"] = 38500000, ["received"] = 14200000, ["supported"] = true,
                        ["notes"] = "新功能\n· 新版本提醒", ["behind"] = 3, ["key"] = "linux:1.0.22", ["prompt"] = arg == "available",
                        ["releases"] = new System.Text.Json.Nodes.JsonArray(
                            new System.Text.Json.Nodes.JsonObject { ["version"] = "1.0.22", ["date"] = "2026-11-03", ["notes"] = "新功能\n· 新版本提醒：发现新版本时自动弹出，可勾选此版本不再提示\n· 手机与电脑互相提醒新版本", ["notesEn"] = "New\n· Update reminders\n· Your phone and computer remind each other about updates" },
                            new System.Text.Json.Nodes.JsonObject { ["version"] = "1.0.21", ["date"] = "2026-11-02", ["notes"] = "新功能\n· 数据流大屏", ["notesEn"] = "New\n· Flow board" },
                            new System.Text.Json.Nodes.JsonObject { ["version"] = "1.0.20", ["date"] = "2026-11-01", ["notes"] = "问题修复\n· 修正若干问题", ["notesEn"] = "Bug Fixes\n· Fixed several issues" }),
                        ["phones"] = new System.Text.Json.Nodes.JsonObject
                        {
                            ["version"] = "1.7", ["notes"] = "新功能\n· 打开 App 时提示新版本\n\n改进\n· 手机与电脑互相提醒", ["key"] = "ios:1.7", ["prompt"] = true,
                            ["devices"] = new System.Text.Json.Nodes.JsonArray(new System.Text.Json.Nodes.JsonObject { ["name"] = "hon6 的 iPhone", ["version"] = "1.5" }),
                        },
                    });
                    break;
                case "updatedialog": Views.UpdateDialog.Open(); break;
                case "skeletonshot":   // 骨架屏自测：skeletonshot:History:/tmp/x.png（每种 SkeletonKind 单独开窗截一张）
                {
                    var sk = arg.Split(':', 2);
                    var kind = Enum.Parse<Views.SkeletonKind>(sk[0]);
                    var win = new Window { Width = 820, Height = 760, Content = new Border { Padding = new Thickness(20, 8), Child = Views.Skeleton.Page(kind) }.Res(Border.BackgroundProperty, "Window") };
                    win.Show();
                    Pump(0.9);
                    Shot(win, sk[1]);
                    // 再连拍几帧（文件名加 -1、-2…）：看扫光有没有在移动
                    for (var f = 1; f <= 5; f++) { Pump(0.2); Shot(win, sk[1].Replace(".png", $"-{f}.png")); }
                    win.Close();
                    break;
                }
                case "phonedialog": Views.PhoneUpdateDialog.Open(auto: false); break;
                case "closeupdate": Views.UpdateDialog.Current?.Close(); break;
                case "dialogshot": Pump(0.4); if ((Views.Dialog.Last ?? Views.UpdateDialog.Current ?? Views.PhoneUpdateDialog.Current) is Window dialog) Shot(dialog, arg); break;
                case "updateshot": Pump(0.4); if (Views.UpdateDialog.Current is Window updateDialog) Shot(updateDialog, arg); else Console.Error.WriteLine("更新弹窗没开"); break;
                case "phoneshot": Pump(0.4); if (Views.PhoneUpdateDialog.Current is Window phoneDialog) Shot(phoneDialog, arg); else Console.Error.WriteLine("手机端弹窗没开"); break;
                case "link": Model.PromptLinks.Handle(arg); break;   // 当作点了这条提示词链接（kiteline://new#p=…）
                case "newtask": Views.NewTaskSheet.Open(arg.Length > 0 && Model.AppModel.Shared.Sessions.FirstOrDefault(x => x.Title == arg) is { } picked ? (picked.SourceId, picked.Cwd ?? "") : null); break;
                case "todoedit": Views.TodoEditor.Open(Views.TodoEditor.Target.New()); break;
                // send:<文字>：往选中的会话发一句（同在输入框里回车），测发送状态（排队、未出现、重新发送）
                case "send": if (main.Selection is string sendKey) model.Send(sendKey, arg, []); break;
                // pending：打印选中会话里还没回显的消息和状态（测排队、未出现、重新发送）
                case "pending":
                    if (main.Selection is string pendKey)
                        Console.WriteLine("[capture] 未回显的消息：" + string.Join(" | ", model.Chat(pendKey).Pending.Select(p => $"{p.Text}={p.State}{(p.Qid is { } q ? "#" + q : "")}")));
                    break;
                // sendimg:<图片路径>：只发一张图（同输入框里只附图回车），测纯图片的排队与回显
                case "sendimg":
                    if (main.Selection is string imgKey)
                    {
                        var bytes = System.IO.File.ReadAllBytes(arg);
                        model.Send(imgKey, "", [new ComposeAttachment(Guid.NewGuid().ToString("N"), System.IO.Path.GetFileName(arg), bytes, bytes)]);
                    }
                    break;
                // composerenter：输入框空着时按回车（Composer.Send），测「强插排队的第一条」跳过还在发送中的
                case "composerenter":
                {
                    var composer = window.GetVisualDescendants().OfType<Views.Composer>().FirstOrDefault(c => c.IsEffectivelyVisible);
                    typeof(Views.Composer).GetMethod("Send", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)?.Invoke(composer, null);
                    Console.WriteLine(composer is null ? "[capture] 没找到输入框" : "[capture] 空输入框回车");
                    break;
                }
                // queue:<动作>:<第几行，从 0 起>：对排队列表的这一行做 delete / now（同点那一行的按钮，走 AppModel.QueueAction），打印列表
                case "queue":
                {
                    var qa = arg.Split(':');
                    if (main.Selection is string qKey && model.Chat(qKey).QueueRows(model.Sessions.FirstOrDefault(s => s.Key == qKey)) is { } qrows)
                    {
                        Console.WriteLine("[capture] 排队列表：" + string.Join(" | ", qrows.Select(r => $"{r.Id} {r.Text} editable={r.Editable} sending={r.Sending}")));
                        if (qa.Length > 1 && int.TryParse(qa[1], out var qi) && qi < qrows.Count) _ = model.QueueAction(qKey, qrows[qi].Id, qa[0]);
                    }
                    break;
                }
                // 对话里的面板：action:files / changes / tests / agents / search / info / mode / model；openfile:<路径>；closedialog
                case "action":
                    if (Enum.TryParse<SessionAction>(arg, true, out var act) && main.Selection is string current) ChatActions.Perform(current, act);
                    break;
                case "openfile": if (main.Selection is string fileKey) ChatSheets.File(fileKey, arg); break;
                // 过程透明化的两个面板：tp:context（上下文构成）、tp:rewind:<第几轮>（撤回面板）
                case "tp" when main.Selection is string tpKey:
                    if (arg == "context") Views.ContextSheet.Show(tpKey);
                    else if (arg.StartsWith("rewind:") && int.TryParse(arg[7..], out var turn) && turn > 0)
                    {
                        var turns = Model.AppModel.Shared.Chat(tpKey).Items.Values.Where(x => x.T == "user" && x.Queued != true)
                            .OrderBy(x => x.Ts ?? 0).ThenBy(x => int.TryParse(x.Id.Split('.')[0], out var o) ? o : 0).ToList();
                        if (turns.Count >= turn && int.TryParse(turns[turn - 1].Id.Split('.')[0], out var offset)) Views.RewindSheet.Show(tpKey, offset);
                    }
                    break;
                case "share": if (main.Selection is string shareKey) Views.GuestShare.Open(shareKey); break;   // 分享只读链接面板（含发言申请）
                case "closedialog": Views.Dialog.Last?.Close(); break;
                // 代码 IDE：code:<explorer|scm|branches>、codefile:<路径>、codetab:history / diff:<路径> / commit:<提交号>
                case "code": if (main.Selection is string codeKey) Views.Code.CodeWindow.Open(codeKey, arg.Length > 0 ? arg : "explorer"); break;
                case "codefile": Views.Code.CodeWindow.Last?.OpenFile(arg); break;
                case "codetab": Views.Code.CodeWindow.Last?.SelfTestTab(arg); break;
                case "stageopen": foreach (var strip in window.GetVisualDescendants().OfType<Views.StageStrip>()) strip.Toggle(); break;   // 展开输入框上方的任务进展条
                // 弹窗对着哪一块会话：anchor = 当前显示的第一块对话（同在那一块里点了一下）
                case "anchor": Views.Dialog.Anchor = window.GetVisualDescendants().OfType<Views.ChatView>().FirstOrDefault(); break;
                // 最近打开的弹窗在哪、多大，主窗口和对着的那块会话在哪（核对是否居中）
                case "dialogpos":
                {
                    Pump(0.4);
                    var shown = Views.Dialog.Last ?? Views.ImageViewer.LastWindow;
                    if (shown is null) { Console.WriteLine("[capture] 没有开着的弹窗"); break; }
                    var anchorAt = Views.Dialog.Anchor is { } a ? $"{a.PointToScreen(new Point(0, 0))} {a.Bounds.Size}" : "无";
                    Console.WriteLine($"[capture] 弹窗 {shown.Position} {shown.FrameSize ?? shown.ClientSize}，可改大小 {shown.CanResize}，最小 {shown.MinWidth}×{shown.MinHeight}；主窗口 {window.Position} {window.ClientSize}；会话 {anchorAt}");
                    break;
                }
                // 看大图：imageview:<本机图片路径>；zoom:in / out / fit / actual；imageshot:<路径>
                case "imageview": Views.ImageViewer.ShowLocal([System.IO.File.ReadAllBytes(arg)], 0, System.IO.Path.GetFileName(arg)); break;
                case "zoom":
                    if (Views.ZoomImage.Last is { } zoom)
                    {
                        switch (arg) { case "in": zoom.ZoomBy(1.25); break; case "out": zoom.ZoomBy(0.8); break; case "fit": zoom.Fit(); break; case "actual": zoom.ActualSize(); break; }
                        Pump(0.3);
                        Console.WriteLine($"[capture] 缩放 {arg}：{Math.Round(zoom.Scale * 100)}%{(zoom.Fitting ? "（适合窗口）" : "")}");
                    }
                    break;
                case "imageshot": Pump(0.4); if (Views.ImageViewer.LastWindow is Window viewer) Shot(viewer, arg); break;
                // 收藏当前会话最后一条文字回复、最后一条带图的消息（同右键「收藏」）
                // translate[:engine]：点当前会话最后一条文字回复的「翻译」（跳过第一次的设置弹窗）；translate:ask 看设置弹窗；translated 打印状态
                case "translate":
                    if (main.Selection is string trKey && model.Chat(trKey).Items.Values.OrderBy(i => i.Ts ?? 0)
                            .LastOrDefault(i => i.T == "text" && i.Peer is null && !string.IsNullOrWhiteSpace(i.Text)) is { } trItem)
                    {
                        Model.Translator.Configured = arg != "ask";
                        if (arg.Length > 0 && arg != "ask") Model.Translator.Engine = arg;
                        Model.Translator.Tap(trItem.Id, trItem.Text!);
                        Console.WriteLine($"[capture] 翻译 {trItem.Id}");
                    }
                    break;
                case "autotranslate": Model.Translator.Configured = true; if (arg.Length > 0 && arg != "on" && arg != "off") Model.Translator.Engine = arg; Model.Translator.AutoTranslateOn = arg != "off"; break;
                case "translated":
                    if (main.Selection is string tdKey)
                        foreach (var it in model.Chat(tdKey).Items.Values)
                            if (Model.Translator.StateOf(it.Id) is { } st)
                                Console.WriteLine($"[capture] 翻译状态 {it.Id}={st.Phase} {st.Error} {(st.Text ?? "")[..Math.Min(60, (st.Text ?? "").Length)]}");
                    break;
                case "favlatest":
                    if (main.Selection is string favKey)
                    {
                        var items = model.Chat(favKey).Items.Values.OrderBy(i => i.Ts ?? 0).ToList();
                        if (items.LastOrDefault(i => i.T == "text" && !string.IsNullOrEmpty(i.Text)) is { } text) FavoriteState.Shared.Add(favKey, text, false);
                        if (items.LastOrDefault(i => i.Images is { Count: > 0 }) is { } pic) FavoriteState.Shared.Add(favKey, pic, pic.T == "user");
                        Pump(2);
                        Console.WriteLine($"[capture] 收藏 {FavoriteState.Shared.Items.Count} 条");
                    }
                    break;
                // 设置窗口：settings:<页>[:高度]（截长页时把窗口拉高），settingsshot:<路径>
                case "agent":
                {
                    // agent:<会话 key>|<子 agent id>[|full]
                    var target = arg.Split('|');
                    ChatSheets.OpenAgent(target[0], target[1], target.Length > 2 && target[2] == "full");
                    Pump(3);
                    break;
                }
                case "lang":
                    Lang.Pin(arg);
                    Pump(1.5);
                    break;
                case "settings":
                    var tab = arg.Split(':');
                    Views.SettingsWindow.Open(tab[0]);
                    if (tab.Length > 1 && Views.SettingsWindow.Current is Window sw) sw.Height = double.Parse(tab[1]);
                    break;
                case "settingsshot": Pump(0.4); if (Views.SettingsWindow.Current is Window settings) Shot(settings, arg); break;
                // 更新记录窗口：changelog 打开，changelogshot:<png> 截它
                case "changelog": Views.ChangelogWindow.Open(); break;
                // 新手引导：onboarding:<第几步，0～3>[:none]（none = 假装一个 Agent 都没检测到），onboardingshot:<png> 截它
                case "onboarding":
                    var ob = arg.Split(':');
                    Views.OnboardingWindow.PretendNone = ob.Length > 1 && ob[1] == "none";
                    Views.OnboardingWindow.Current?.Close();   // 每次重开：重新检测 Agent（none 才生效）
                    Pump(0.3);
                    Views.OnboardingWindow.Open(int.Parse(ob[0]));
                    Pump(4);
                    break;
                case "onboardingshot": Pump(0.4); if (Views.OnboardingWindow.Current is Window onboarding) Shot(onboarding, arg); break;
                // 放一只纸鸢：peerfly:发信标题>收信标题（按会话标题找 key；收信写不存在的标题 = 对方不在列表里，看「发给」小胶囊）
                case "peerfly":
                    var ends = arg.Split('>');
                    string? KeyOf(string title) => model.Sessions.FirstOrDefault(s => s.Title == title)?.Key;
                    Model.PeerBoard.Shared.Receive(new System.Text.Json.Nodes.JsonObject
                    {
                        ["links"] = new System.Text.Json.Nodes.JsonArray(new System.Text.Json.Nodes.JsonObject
                        {
                            ["id"] = "demo-" + Guid.NewGuid().ToString("N")[..6], ["from"] = KeyOf(ends[0]), ["to"] = KeyOf(ends[1]) ?? "other#" + ends[1],
                            ["toTitle"] = ends[1], ["sentAt"] = Model.Format.NowMs,
                        }),
                    });
                    break;
                case "changelogshot": Pump(0.4); if (Views.ChangelogWindow.Current is Window changelog) Shot(changelog, arg); break;
                // 开源许可窗口：licenses[:组件名] 打开（并选中那个组件），licensesshot:<png> 截它
                case "licenses": Views.LicensesWindow.Open(); if (arg.Length > 0) Views.LicensesWindow.Select(arg); break;
                case "licensesshot": Pump(0.4); if (Views.LicensesWindow.Current is Window licenses) Shot(licenses, arg); break;
                // 设置 → 插件：兼容表全部展开（在 settings:plugins 之前写）；插件出错的弹窗（之后用 dialogshot 截）
                case "pluginsexpand": Views.PluginsPage.ExpandAll = true; break;
                // 默认不接的插件打开前的确认框：optinconfirm:<插件 id>（之后用 dialogshot 截）
                case "optinconfirm":
                    var listing = model.Api.Get("/api/desktop/plugins");
                    for (var i = 0; i < 200 && !listing.IsCompleted; i++) Pump(0.05);
                    var plugin = listing.IsCompletedSuccessfully ? listing.Result.Arr("plugins").Items().FirstOrDefault(p => p.Str("id") == arg) : null;
                    if (plugin is not null && Views.PluginsPage.OptIn(plugin) is { } optIn) _ = Views.PluginsPage.ConfirmOptIn(plugin.Str("name") ?? arg, optIn);
                    break;
                case "pluginerror":
                    Views.PluginReport.Ask(new System.Text.Json.Nodes.JsonObject { ["key"] = "k", ["id"] = "codex", ["name"] = "Codex", ["version"] = "1.0.3",
                        ["error"] = arg.Length > 0 ? arg : "ValueError: thread/status 的格式变了", ["host"] = "本机" });
                    break;
                case "size": var wh = arg.Split('x').Select(double.Parse).ToArray(); window.Width = wh[0]; window.Height = wh[1]; break;
                case "cols": Console.WriteLine($"[capture] 分屏：{ChatPanes.Shared.Summary}；左边栏选中 {main.Selection ?? "-"}"); break;
                // panesizes：各块量过的大小和拖到右边缘那一点算出的落点（? = 没量过，拖标签只能落到中间、分不出列）
                case "panesizes":
                    Console.WriteLine("[capture] 各块大小：" + string.Join("；", ChatPanes.Shared.Panes.Select((p, i) =>
                        $"块{i + 1} " + (ChatPanes.Shared.Sizes.TryGetValue(p.Id, out var ps) ? $"{ps.Width:0}x{ps.Height:0} 右缘→{ChatPanes.Shared.Zone(ps.Width - 4, ps.Height / 2, p.Id, null, "x")}" : "? 右缘→" + ChatPanes.Shared.Zone(600, 300, p.Id, null, "x")))));
                    break;
                case "shot": Pump(0.4); Shot(window, arg); break;
                // 「查找聊天记录」面板：findtab:<all|image|file|video|audio|link|html|reply> 切页签，findtab:q=关键词 输入
                case "findtab": Views.ChatSheets.DebugFind?.Invoke(arg); break;
                // 文件卡片「打开所在文件夹」：folder:<路径>（对左边栏选中的会话；远端会话弹出所在文件夹面板，之后用 dialogshot 截）；
                // folder:!<路径> = 本机会话也用面板（不打开文件管理器）
                case "folder": if (main.Selection is string folderKey) Views.ChatSheets.RevealFolder(folderKey, arg.TrimStart('!'), null, arg.StartsWith('!')); break;
                // 会话里的终端：往正在看的终端里打字（keytext:ls -la）、按键（key:Enter / key:C+ctrl），走真的键盘事件
                case "keytext":
                    window.GetVisualDescendants().OfType<Terminal.TermView>().FirstOrDefault(v => v.IsEffectivelyVisible)?.FocusInput();
                    Pump(0.1);
                    window.KeyTextInput(arg);
                    break;
                case "key":
                    window.GetVisualDescendants().OfType<Terminal.TermView>().FirstOrDefault(v => v.IsEffectivelyVisible)?.FocusInput();
                    Pump(0.1);
                    var keyParts = arg.Split('+');
                    var mods = Avalonia.Input.RawInputModifiers.None;
                    if (keyParts.Contains("ctrl")) mods |= Avalonia.Input.RawInputModifiers.Control;
                    if (keyParts.Contains("shift")) mods |= Avalonia.Input.RawInputModifiers.Shift;
                    if (keyParts.Contains("alt")) mods |= Avalonia.Input.RawInputModifiers.Alt;
                    window.KeyPress(Enum.Parse<Avalonia.Input.Key>(keyParts[0], true), mods, Avalonia.Input.PhysicalKey.None, null);
                    window.KeyRelease(Enum.Parse<Avalonia.Input.Key>(keyParts[0], true), mods, Avalonia.Input.PhysicalKey.None, null);
                    break;
                // 在正在看的终端中间滚鼠标滚轮（wheel:3 往上三格、wheel:-3 往下），走真的指针滚轮事件
                case "wheel":
                    if (window.GetVisualDescendants().OfType<Terminal.TermView>().FirstOrDefault(v => v.IsEffectivelyVisible) is { } wheelTerm
                        && wheelTerm.TranslatePoint(new Avalonia.Point(wheelTerm.Bounds.Width / 2, wheelTerm.Bounds.Height / 2), window) is { } wheelAt)
                    {
                        window.MouseMove(wheelAt);
                        window.MouseWheel(wheelAt, new Avalonia.Vector(0, double.Parse(arg)));
                    }
                    else Console.Error.WriteLine("[selftest] wheel：没有正在看的终端");
                    break;
                // 普通鼠标上下滚轮在第几个横向条（放不下、只能横着滚的 ScrollViewer）上滚：hwheel:<第几个>,<格数，负 = 往下>；
                // 走真的指针滚轮事件，日志写滚动前后的横向位置（11-30 鼠标没法横着滚）
                // 横向一排的鼠标交互（11-30）：另开 300 宽的小窗放一排设备胶囊（点选后整排重建，同侧栏），依次截图：
                // 初始（右箭头）、按住拖动后（两边箭头、没触发点击）、点右边一个（滚到正中间）、悬停（滚动条）。hscrollui:<截图目录>
                case "hscrollui":
                {
                    var hsDir = arg.Length > 0 ? arg : Path.GetTempPath();
                    var hsHost = new Avalonia.Controls.Panel { Width = 260, Margin = new Thickness(20, 16) };
                    var hsWin = new Window { Width = 300, Height = 74, Content = hsHost };
                    hsWin.Res(Window.BackgroundProperty, "Sidebar");
                    var hsOptions = Enumerable.Range(1, 10).Select(i => ($"d{i}", $"设备 {i}", i)).ToList();
                    void Rebuild(string sel)
                    {
                        Console.WriteLine($"[capture] hscrollui 选中变成 「{sel}」");
                        hsHost.Children.Clear();
                        hsHost.Children.Add(ScopeBar.Build("desktopcomputer", "全部设备", hsOptions, sel, Rebuild));
                    }
                    Rebuild("");
                    hsWin.Show();
                    Pump(0.6);
                    ScrollViewer Strip() => hsWin.GetVisualDescendants().OfType<ScrollViewer>().First();
                    void State(string tag) => Console.WriteLine($"[capture] hscrollui {tag}：{HScrollAssist.Describe(Strip())}");
                    Point Mid(double x) => Strip().TranslatePoint(new Point(x, Strip().Bounds.Height / 2), hsWin) ?? default;
                    State("初始"); Shot(hsWin, Path.Combine(hsDir, "hs-1-initial.png"));
                    var hsStart = Mid(Strip().Bounds.Width / 2);
                    hsWin.MouseMove(hsStart);
                    hsWin.MouseDown(hsStart, Avalonia.Input.MouseButton.Left);
                    for (var i = 1; i <= 12; i++) { hsWin.MouseMove(new Point(hsStart.X - i * 10, hsStart.Y), Avalonia.Input.RawInputModifiers.LeftMouseButton); Pump(0.016); }
                    hsWin.MouseUp(new Point(hsStart.X - 120, hsStart.Y), Avalonia.Input.MouseButton.Left);
                    Pump(0.5);
                    State("拖动 120 后"); Shot(hsWin, Path.Combine(hsDir, "hs-2-dragged.png"));
                    // 点右半边一个完整露出来的胶囊（对准它的中心，别点在两个胶囊的空隙里）
                    var hsChip = Strip().GetVisualDescendants().OfType<ScopeChip>()
                        .Select(c => (c, x: c.TranslatePoint(new Point(c.Bounds.Width / 2, c.Bounds.Height / 2), Strip())?.X ?? -1))
                        .Where(t => t.x > Strip().Bounds.Width * 0.6 && t.x < Strip().Bounds.Width - 50).Select(t => t.c).FirstOrDefault();
                    var hsClick = hsChip?.TranslatePoint(new Point(hsChip.Bounds.Width / 2, hsChip.Bounds.Height / 2), hsWin) ?? Mid(Strip().Bounds.Width - 70);
                    hsWin.MouseMove(hsClick);
                    Pump(0.1);
                    var hsHit = Avalonia.Input.InputExtensions.InputHitTest(hsWin, hsClick) as Visual;
                    Console.WriteLine($"[capture] hscrollui 点击处：{hsHit?.GetType().Name} / {hsHit?.FindAncestorOfType<Tap>()?.GetType().Name}，按钮悬停 {hsHit?.FindAncestorOfType<Tap>()?.IsPointerOver}");
                    hsWin.MouseDown(hsClick, Avalonia.Input.MouseButton.Left);
                    hsWin.MouseUp(hsClick, Avalonia.Input.MouseButton.Left);
                    Pump(0.8);
                    State("点右边一个之后"); Shot(hsWin, Path.Combine(hsDir, "hs-3-centered.png"));
                    hsWin.MouseMove(Mid(Strip().Bounds.Width / 2));
                    Pump(0.4);
                    State("悬停"); Shot(hsWin, Path.Combine(hsDir, "hs-4-hover.png"));
                    hsWin.Close();
                    break;
                }
                case "hwheel":
                    var hw = arg.Split(',');
                    var strips = window.GetVisualDescendants().OfType<ScrollViewer>()
                        .Where(v => v.IsEffectivelyVisible && v.VerticalScrollBarVisibility == Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled && v.Extent.Width > v.Viewport.Width + 1).ToList();
                    Console.Error.WriteLine($"[selftest] 横向条 {strips.Count} 个：" + string.Join("；", strips.Select(v => $"{v.GetType().Name}({(v.Content as Control)?.GetType().Name}) 宽 {v.Viewport.Width:0}/{v.Extent.Width:0}")));
                    var hwIndex = int.Parse(hw[0]);
                    if (hwIndex < strips.Count && strips[hwIndex].TranslatePoint(new Avalonia.Point(strips[hwIndex].Bounds.Width / 2, strips[hwIndex].Bounds.Height / 2), window) is { } hwAt)
                    {
                        var before = strips[hwIndex].Offset.X;
                        window.MouseMove(hwAt);
                        window.MouseWheel(hwAt, new Avalonia.Vector(0, double.Parse(hw.Length > 1 ? hw[1] : "-1")));
                        Pump(0.2);
                        Console.Error.WriteLine($"[selftest] 鼠标滚轮 {(hw.Length > 1 ? hw[1] : "-1")}：{strips[hwIndex].GetType().Name} 横向位置 {before:0} → {strips[hwIndex].Offset.X:0}");
                    }
                    break;
                case "tree": Tree(window, arg); break;
                case "scrollpos":   // 对话区滚在哪：scrollpos:<标签>
                    foreach (var view in window.GetVisualDescendants().OfType<Views.ChatView>()) Console.Error.WriteLine($"[selftest] 滚动位置 {arg}：{view.SelfTestScroll()}");
                    break;
                case "scrollto":    // scrollto:<top|bottom|离顶多少>[,user]：带 user 当成人在滚，不带等于系统挪的位置
                    var scrollArgs = arg.Split(',');
                    foreach (var view in window.GetVisualDescendants().OfType<Views.ChatView>()) view.SelfTestScrollTo(scrollArgs[0], scrollArgs.Contains("user"));
                    break;
                case "sh":          // 跑一条测试命令（比如往合成会话里追加消息）
                    System.Diagnostics.Process.Start("/bin/sh", ["-c", arg])?.WaitForExit();
                    break;
                case "hoverdivider":
                    // 分隔条当作指针停在上面（看拖动把手）：arg = 沿线的位置
                    foreach (var divider in window.GetVisualDescendants().OfType<Views.ChatPanesView.PaneDivider>()) divider.DebugHover(double.Parse(arg));
                    break;
                case "copyshown": Views.CopyCorner.CaptureShown = true; break;
                // Agent 详情（按会话标题找）、设备详情（来源 id），之后用 dialogshot 截
                case "agentinfo":
                    if (model.Sessions.FirstOrDefault(x => x.Title == arg) is { } who) Views.AgentDetails.Open(who.Key);
                    break;
                case "machine": Views.AgentDetails.OpenMachine(arg); break;
                case "pickopen": Views.AgentDetails.DemoPick = true; break;
                case "hoverrow":
                    // 左边栏标题含 arg 的那张会话卡片当作鼠标停在上面（看右上角的「×」）
                    var hoverRow = window.GetVisualDescendants().OfType<Views.SessionRowView>().FirstOrDefault(r => r.ShownTitle?.Contains(arg) == true);
                    hoverRow?.Hover(true);
                    Console.WriteLine($"[capture] 悬停卡片「{arg}」：{(hoverRow is null ? "没找到" : "已悬停")}");
                    break;
                case "tap":
                    // 点一下写着这段字的按钮（最上面的窗口先找）：tap:打开其他文件夹…
                    var tapped = Windows().Reverse().SelectMany(w => w.GetVisualDescendants().OfType<Tap>())
                        .FirstOrDefault(t => t.IsEffectivelyVisible && t.GetVisualDescendants().OfType<TextBlock>().Any(b => b.Text == arg
                            || (arg.StartsWith('~') && arg.Length > 1 && (b.Text ?? "").Contains(arg[1..]))));   // tap:~轻点重新发送 = 字里含这段就算
                    Console.WriteLine(tapped is null ? $"[capture] 没找到按钮「{arg}」" : $"[capture] 点了「{arg}」");
                    tapped?.Click?.Invoke();
                    break;
                case "seldrag":
                {
                    // 跨段选字：模拟鼠标从含「起点字」那段的这几个字按下，拖到含「终点字」那段的这几个字后面松开；打印选中的文字。seldrag:原因找到|这里
                    var marks = arg.Split('|', 2);
                    Point? At(string mark, bool end)
                    {
                        foreach (var block in window.GetVisualDescendants().OfType<SelectableTextBlock>().Where(b => b.IsEffectivelyVisible))
                        {
                            var text = block.Inlines is { Count: > 0 } inl ? string.Concat(inl.OfType<Avalonia.Controls.Documents.Run>().Select(r => r.Text)) : block.Text ?? "";
                            var index = text.IndexOf(mark, StringComparison.Ordinal);
                            if (index < 0 || block.TextLayout is not { } layout) continue;
                            var rect = layout.HitTestTextPosition(end ? index + mark.Length - 1 : index);
                            var point = new Point(end ? rect.Right - 1 : rect.Left + 1, rect.Top + rect.Height / 2);
                            return block.TranslatePoint(point, window);
                        }
                        return null;
                    }
                    if (marks.Length < 2 || At(marks[0], false) is not Point down || At(marks[1], true) is not Point up) { Console.WriteLine($"[capture] seldrag 没找到「{arg}」"); break; }
                    window.MouseDown(down, Avalonia.Input.MouseButton.Left);
                    Pump(0.1);
                    window.MouseMove(new Point((down.X + up.X) / 2, (down.Y + up.Y) / 2), Avalonia.Input.RawInputModifiers.LeftMouseButton);
                    Pump(0.1);
                    window.MouseMove(up, Avalonia.Input.RawInputModifiers.LeftMouseButton);
                    Pump(0.1);
                    window.MouseUp(up, Avalonia.Input.MouseButton.Left);
                    Pump(0.2);
                    var selectedParts = window.GetVisualDescendants().OfType<SelectableTextBlock>().Where(b => b.SelectionEnd != b.SelectionStart).Select(b => b.SelectedText);
                    Console.WriteLine("[capture] 选中：" + string.Join(" ⏎ ", selectedParts));
                    break;
                }
                case "titleshot":
                    // 按标题截某个窗口：titleshot:新任务=路径.png
                    var pair = arg.Split('=', 2);
                    if (Windows().LastOrDefault(w => w.Title == pair[0]) is Window titled) Shot(titled, pair[1]); else Console.Error.WriteLine($"没有标题为「{pair[0]}」的窗口");
                    break;
                case "text":
                    // 单独画一行字（核对字体回退的宽度）：text:字号|文字|路径
                    var bits = arg.Split('|');
                    var tb = bits.Length > 4 ? Ui.Text(bits[1], double.Parse(bits[0]), color: bits[4]) : new TextBlock { Text = bits[1], FontSize = double.Parse(bits[0]), FontFamily = Look.Family };
                    if (bits.Length <= 4) tb.Foreground = Avalonia.Media.Brushes.White;
                    var holder = new Border { Child = bits.Length > 3 ? Ui.H(4, Ui.Sym("xmark.seal", 11, "Red"), tb) : tb, Background = Avalonia.Media.Brushes.DarkSlateGray, HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Left, VerticalAlignment = Avalonia.Layout.VerticalAlignment.Top,
                        CornerRadius = new CornerRadius(bits.Length > 3 ? 10 : 0), Padding = new Thickness(bits.Length > 3 ? 8 : 0, bits.Length > 3 ? 3 : 0) };
                    var probe2 = new Window { Width = 400, Height = 80, Content = holder, FontFamily = Look.Family };
                    probe2.Show(); Pump(0.3);
                    Console.WriteLine($"[capture] 「{bits[1]}」量出来 {tb.Bounds.Width:0.0}×{tb.Bounds.Height:0.0}，字体 {Look.Family}");
                    Shot(probe2, bits[2], 2); probe2.Close();
                    break;
                case "kite":
                    // 单独画一只大纸鸢（核对形状）：kite:路径
                    var probe = new Window { Width = 400, Height = 400, Content = new KiteIcon(384) };
                    probe.Show(); Pump(0.3); Shot(probe, arg, 2); probe.Close();
                    break;
                default: Console.WriteLine($"[capture] 不认识的步骤：{step}"); break;
            }
            Pump(0.3);
        }
        return 0;
    }

    /// 让界面线程跑一会儿：处理排队的任务（网络回来的数据）、推动画和重绘
    static void Pump(double seconds)
    {
        var until = DateTime.Now.AddSeconds(seconds);
        while (DateTime.Now < until)
        {
            Dispatcher.UIThread.RunJobs();
            AvaloniaHeadlessPlatform.ForceRenderTimerTick();
            Thread.Sleep(15);
        }
    }

    /// 排查用：列出界面层级（类型、位置、大小）；arg = 只列类型名里含这个的子树
    /// 离屏时没有应用生命周期管窗口：开过的窗口自己记（tap、titleshot 用）
    static readonly List<Window> opened = [];
    static IEnumerable<Window> Windows() => opened.Where(w => w.IsVisible);

    static void Tree(Visual root, string filter)
    {
        void Walk(Visual v, int depth, bool on)
        {
            var name = v.GetType().Name;
            on = on || filter.Length == 0 || name.Contains(filter);
            if (on)
            {
                var p = v.TranslatePoint(new Point(0, 0), root) ?? default;
                var text = v is TextBlock t ? $" \"{t.Text}\" {t.FontSize} {t.FontFamily.Name}" : "";
                Console.WriteLine($"{new string(' ', depth)}{name} ({p.X:0},{p.Y:0} {v.Bounds.Width:0}×{v.Bounds.Height:0}){(v.IsVisible ? "" : " 隐藏")}{text}");
            }
            foreach (var c in Avalonia.VisualTree.VisualExtensions.GetVisualChildren(v)) Walk(c, depth + 1, on);
        }
        Walk(root, 0, false);
    }

    /// 按 2 倍画成 PNG（和 Mac 版截图一样大）
    static void Shot(Window window, string path, double scale = 2)
    {
        var w = window.Bounds.Width > 0 ? window.Bounds.Width : window.Width;
        var h = window.Bounds.Height > 0 ? window.Bounds.Height : window.Height;
        using var bitmap = new RenderTargetBitmap(new PixelSize((int)(w * scale), (int)(h * scale)), new Vector(96 * scale, 96 * scale));
        bitmap.Render(window);
        bitmap.Save(path);
        Console.WriteLine($"[capture] {path} {(int)w}×{(int)h}");
    }
}
