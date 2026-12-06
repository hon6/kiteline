using System.Text.Json.Nodes;
using CommunityToolkit.Mvvm.ComponentModel;
using static Kiteline.Lang;

namespace Kiteline.Model;

// 工单模式（12-03，同 Mac / iPhone 的 Model/Desk.swift）：值守电脑上的 AI 客服接待企业微信、飞书里的提问人，
// 确认是系统问题时以提问人的名义提交工单、自动指派会话处理；处理会话交付反馈和测试报告后「待发版」，团队发版后点「已完成」，客服告诉提问人。
// 数据都在值守电脑上：/api/desk/state 拉整份，/api/desk/conv 拉一条对话，后台推 desk 事件（只带角标、配没配好、在不在线）

public sealed record DeskConv(string Id, string Channel, string Kind, string User, string Name, bool Group, double CreatedAt, double LastAt,
                              string LastText, string LastRole, double OpenedAt, double UserAt, string Attention, string AttentionNote,
                              IReadOnlyList<string> Tickets, int Unread, bool Online, bool Busy, string ChannelName)
{
    public string DisplayName => Name.Length > 0 ? Name : User;
    /// AI 客服此刻在做什么（「思考中…」「正在查阅资料…」，同提问人在企业微信 / 飞书里看到的那句）；没在回复时为空
    public string Working { get; init; } = "";
    /// 转给同事 / 客服建议建单的那条事件 → 建成的工单号；"" = 团队点了「忽略」（12-05）
    public IReadOnlyDictionary<string, string> HandoffTickets { get; init; } = new Dictionary<string, string>();
    /// 要你介入条的标题和说明：客服建议建单时说明是「建议创建工单：…」，标题就叫「建议创建工单」（同 iPhone）
    public (string Title, string Note) AttentionShown => Attention == "handoff" && AttentionNote.StartsWith("建议创建工单：")
        ? (L("建议创建工单"), AttentionNote["建议创建工单：".Length..])
        : (Attention switch { "blocked" => L("回复被拦下"), "error" => L("客服出错"), "handoff" => L("需要你插话"), _ => L("要你介入") }, AttentionNote);
    /// 打开了窗口还没说过话
    public bool OnlyOpened => UserAt == 0 && OpenedAt > 0;
    public double Latest => Math.Max(LastAt, OpenedAt);
    /// 「企微 · 群聊」
    public string PlaceLine => $"{Desk.ShortName(Kind)} · {(Group ? L("群聊") : L("私聊"))}";

    public static DeskConv? Parse(JsonNode? n) => n?.Str("id") is not string id ? null : new DeskConv(
        id, n.Str("channel") ?? "", n.Str("kind") ?? "", n.Str("user") ?? "", n.Str("name") ?? "", n.Bool("group") == true,
        n.Num("createdAt") ?? 0, n.Num("lastAt") ?? 0, n.Str("lastText") ?? "", n.Str("lastRole") ?? "", n.Num("openedAt") ?? 0, n.Num("userAt") ?? 0,
        n.Str("attention") ?? "", n.Str("attentionNote") ?? "", n.Strings("tickets"), (int)(n.Num("unread") ?? 0),
        n.Bool("online") == true, n.Bool("busy") == true, n.Str("channelName") ?? "")
    {
        Working = n.Str("working") ?? "",
        HandoffTickets = n.Get("handoffTickets") is JsonObject h ? h.ToDictionary(kv => kv.Key, kv => kv.Value?.ToString() ?? "") : new Dictionary<string, string>(),
    };
}

public sealed record DeskTest(string Name, bool Ok, string Result);
public sealed record DeskFeedback(string Cause, string Change, IReadOnlyList<DeskTest> Tests, int Passed, bool HasReport, double At)
{
    /// 处理会话写给提问人看的处理结果（ticket done --tell），完成告知里的 {处理}
    public string Tell { get; init; } = "";
}
public sealed record DeskSession(string Key, string Title, string Agent, string Cwd, string Machine, string Rule = "", double At = 0)
{
    public string Project => Path.GetFileName(Cwd.TrimEnd('/', '\\'));
}
public sealed record DeskAsker(string Conv, string Name, string Kind, double At);
public sealed record DeskEvent(double Ts, string Text);

public sealed record DeskTicket(string Id, string Title, string Kind, string Platform, string Detail, string Plain, IReadOnlyList<DeskAsker> Askers,
                                string Status, string Attention, string AttentionNote, double CreatedAt, double UpdatedAt, double DoneAt,
                                DeskSession? Session, DeskFeedback? Feedback, IReadOnlyList<DeskEvent> History)
{
    /// 哪个项目的（机器人绑了项目时客服建单带上）：项目名、哪台电脑
    public string ProjectName { get; init; } = "";
    public string ProjectMachine { get; init; } = "";
    public string ProjectCwd { get; init; } = "";
    /// 提问人发的截图（建单时自动带上）：在哪条对话里、ref
    public IReadOnlyList<DeskMedia> Images { get; init; } = [];
    /// 提问人怎么说的（完成告知「您之前反馈的「…」」用）；老工单没有就用标题
    public string Ask { get; init; } = "";
    public string AskText
    {
        get
        {
            var raw = (Ask.Length > 0 ? Ask : Title).Trim();
            var cut = raw.IndexOfAny(['。', '！', '？', '!', '?', '\n']);
            if (cut >= 0) raw = raw[..cut];
            return raw.Trim(' ', '，', ',', '；', ';', '：', ':', '「', '」');
        }
    }

    /// 完成告知里的 {处理}：「：」+ 处理结果（去掉句末标点）；处理会话没写就空（同 watcher desk_tell_text）
    public string TellText
    {
        get
        {
            var tell = (Feedback?.Tell ?? "").Trim().Trim('。', '.', '；', ';', '，', ',', ' ');
            if (tell.Length == 0) return "";
            // 处理结果是英文就用英文冒号（同 watcher desk_tell_text，12-07）
            var cjk = tell.Any(c => (c >= '\u3000' && c <= '\u9fff') || (c >= '\uff00' && c <= '\uffef'));
            return (cjk ? "：" : ": ") + tell;
        }
    }

    /// 处理会话要你介入（等确认 / 出错 / 停滞 / 指派没成）
    public bool NeedsYou => Status == "doing" && Attention.Length > 0 && Attention != "assigning" && Attention != "paused";
    public string Creator => Askers.FirstOrDefault()?.Name ?? "";
    /// 处理会话被团队暂停了（不推送、不算角标）
    public bool Paused => Status == "doing" && Attention == "paused";

    public string StatusLabel => Status switch
    {
        "review" => L("待发版"), "done" => L("已完成"), "dropped" => L("不处理"),
        _ => Attention == "assigning" ? L("正在指派") : Attention == "paused" ? L("已暂停") : NeedsYou ? AttentionLabel : L("处理中"),
    };

    public string AttentionLabel => Attention switch
    {
        "waiting" => L("等你确认"), "error" => L("处理出错"), "stalled" => L("停滞了"), "assign" => L("要你指派"), _ => L("要你介入"),
    };

    public static DeskTicket? Parse(JsonNode? n)
    {
        if (n?.Str("id") is not string id) return null;
        DeskSession? session = n.Get("session") is JsonObject s && s.Str("key") is { Length: > 0 } key
            ? new DeskSession(key, s.Str("title") ?? "", s.Str("agent") ?? "", s.Str("cwd") ?? "", s.Str("machine") ?? "", s.Str("rule") ?? "", s.Num("at") ?? 0) : null;
        DeskFeedback? feedback = n.Get("feedback") is JsonObject f
            ? new DeskFeedback(f.Str("cause") ?? "", f.Str("change") ?? "",
                f.Arr("tests").Items().Select(t => new DeskTest(t.Str("name") ?? "", t.Bool("ok") == true, t.Str("result") ?? "")).ToList(),
                (int)(f.Num("passed") ?? 0), f.Get("report") is JsonObject, f.Num("at") ?? 0) { Tell = f.Str("tell") ?? "" } : null;
        return new DeskTicket(id, n.Str("title") ?? "", n.Str("kind") ?? "", n.Str("platform") ?? "", n.Str("detail") ?? "", n.Str("plain") ?? "",
            n.Arr("askers").Items().Select(a => new DeskAsker(a.Str("conv") ?? "", a.Str("name") ?? "", a.Str("kind") ?? "", a.Num("at") ?? 0)).ToList(),
            n.Str("status") ?? "doing", n.Str("attention") ?? "", n.Str("attentionNote") ?? "", n.Num("createdAt") ?? 0, n.Num("updatedAt") ?? 0,
            n.Num("doneAt") ?? 0, session, feedback,
            n.Arr("history").Items().Select(h => new DeskEvent(h.Num("ts") ?? 0, h.Str("text") ?? "")).ToList())
        {
            ProjectName = n.Get("project") is JsonObject p ? p.Str("name") ?? "" : "",
            ProjectMachine = n.Get("project") is JsonObject q ? q.Str("machine") ?? "" : "",
            ProjectCwd = n.Get("project") is JsonObject r ? r.Str("cwd") ?? "" : "",
            Images = DeskMedia.List(n.Get("images")),
            Ask = n.Str("ask") ?? "",
        };
    }
}

/// 对话里的一条：user / ai / team / query / event
public sealed record DeskItem(string Id, double Ts, string Role, string Text, string By, bool Failed, bool Blocked, string Reason, string Original,
                              string Ticket, string Event, string Name, bool Ok, IReadOnlyDictionary<string, string> Params, bool Welcome, bool Rest, bool Notice)
{
    /// 提问人发来的、团队发出去的图片和文件（存在值守电脑上，/api/desk/media?key=<对话>&ref=）；没下载下来的放 Missing
    public IReadOnlyList<DeskMedia> Images { get; init; } = [];
    public IReadOnlyList<DeskMedia> Files { get; init; } = [];
    public IReadOnlyList<DeskMedia> Missing { get; init; } = [];
    public bool HasMedia => Images.Count + Files.Count + Missing.Count > 0;
    /// 客服标了和这张没关闭的工单是同一件事（ticket suggest --same）：一键时默认补充给它
    public string SuggestSame { get; init; } = "";

    public static DeskItem Parse(JsonNode n) => new(
        n.Str("id") ?? Guid.NewGuid().ToString(), n.Num("ts") ?? 0, n.Str("role") ?? "", n.Str("text") ?? "", n.Str("by") ?? "",
        n.Bool("failed") == true, n.Bool("blocked") == true, n.Str("reason") ?? "", n.Str("original") ?? "", n.Str("ticket") ?? "",
        n.Str("event") ?? "", n.Str("name") ?? "", n.Bool("ok") == true,
        n.Get("params") is JsonObject p ? p.ToDictionary(kv => kv.Key, kv => kv.Value?.ToString() ?? "") : new Dictionary<string, string>(),
        n.Bool("welcome") == true, n.Bool("rest") == true, n.Bool("notice") == true)
    {
        Images = DeskMedia.List(n.Get("images")), Files = DeskMedia.List(n.Get("files")), Missing = DeskMedia.List(n.Get("missing")),
        SuggestSame = n.Get("suggest").Str("same") ?? "",
    };
}

/// 对话里的一张图 / 一个文件（Ref 是值守电脑上存的文件名，Name 是原名）；没收到的带 Kind、Error；工单带的截图带 Conv
public sealed record DeskMedia(string Ref, string Name, long Size, string Kind, string Error, string Conv)
{
    public const string Path = "/api/desk/media";

    public static List<DeskMedia> List(JsonNode? n) => n is JsonArray list
        ? list.Items().Select(m => new DeskMedia(m.Str("ref") ?? "", m.Str("name") ?? "", (long)(m.Num("size") ?? 0), m.Str("kind") ?? "file",
            m.Str("error") ?? "", m.Str("conv") ?? "")).ToList()
        : [];
}

public sealed record DeskChannel(string Id, string Kind, string Name, string Status, string Error);

public static class Desk
{
    public static string ShortName(string kind) => kind switch { "wecom" => L("企微"), "feishu" => L("飞书"), "wechat" => L("微信"), _ => kind };
    /// 渠道小方块上的一个字：简称的头一个字（「企」「飞」，英文 W / F），同 Mac
    public static string Initial(string kind) { var s = ShortName(kind); return s.Length > 0 ? s[..1].ToUpperInvariant() : "·"; }
    public static string KindName(string kind) => kind switch { "wecom" => L("企业微信"), "feishu" => L("飞书"), "wechat" => L("微信客服"), _ => kind };

    /// 工单的时区（同 watcher 的 desk_now）：设置里选的（hours.tz + 选时的偏移 utcOffset）→ 电脑端的（autoTz / autoOffset）→ 这台电脑
    public static TimeZoneInfo Zone(JsonNode? hours)
    {
        var picked = (hours?.Str("tz") ?? "").Length > 0;
        var name = picked ? hours!.Str("tz") : hours?.Str("autoTz");
        var offset = hours?[picked ? "utcOffset" : "autoOffset"] is JsonValue v && v.TryGetValue<double>(out var o) ? o : (double?)null;
        if (!string.IsNullOrEmpty(name))
            try { return TimeZoneInfo.FindSystemTimeZoneById(name); } catch (Exception) { }
        return offset is { } m ? TimeZoneInfo.CreateCustomTimeZone("kiteline-desk", TimeSpan.FromMinutes(m), "", "") : TimeZoneInfo.Local;
    }

    /// 本机时刻换成工单时区的钟点
    public static DateTime ZonedNow(JsonNode? hours, DateTime local) => TimeZoneInfo.ConvertTime(local, TimeZoneInfo.Local, Zone(hours));

    /// 这台电脑的时区名（IANA，如 Asia/Shanghai；Windows 的「China Standard Time」换成 IANA）
    public static string LocalZoneId()
    {
        var id = TimeZoneInfo.Local.Id;
        return !id.Contains('/') && TimeZoneInfo.TryConvertWindowsIdToIanaId(id, out var iana) ? iana : id;
    }

    /// 工单时区的选项（同 Mac 版 DeskZones）
    public static readonly string[] CommonZones = ["Asia/Shanghai", "Asia/Hong_Kong", "Asia/Taipei", "Asia/Tokyo", "Asia/Singapore", "Asia/Dubai",
        "Europe/London", "Europe/Berlin", "America/New_York", "America/Chicago", "America/Los_Angeles", "Australia/Sydney", "UTC"];

    /// 「北京时间 UTC+8」
    public static string ZoneLabel(string id)
    {
        var name = id switch
        {
            "Asia/Shanghai" => L("北京时间"), "Asia/Hong_Kong" => L("香港"), "Asia/Taipei" => L("台北"), "Asia/Tokyo" => L("东京"),
            "Asia/Singapore" => L("新加坡"), "Asia/Dubai" => L("迪拜"), "Europe/London" => L("伦敦"), "Europe/Berlin" => L("柏林"),
            "America/New_York" => L("纽约"), "America/Chicago" => L("芝加哥"), "America/Los_Angeles" => L("洛杉矶"), "Australia/Sydney" => L("悉尼"),
            _ => id,
        };
        if (id == "UTC") return "UTC";
        TimeSpan offset;
        try { offset = TimeZoneInfo.FindSystemTimeZoneById(id).GetUtcOffset(DateTime.UtcNow); } catch (Exception) { return name; }
        var text = "UTC" + (offset < TimeSpan.Zero ? "-" : "+") + Math.Abs(offset.Hours) + (offset.Minutes != 0 ? ":" + Math.Abs(offset.Minutes).ToString("00") : "");
        return name + " " + text;
    }

    /// 判断某个时刻是不是工作时间（同 watcher 的 desk_in_hours：按星期几、起止时间，法定节假日、调休补班另列）
    public static bool InHours(JsonNode? hours, DateTime now)
    {
        if (hours is null || hours.Bool("enabled") != true) return true;
        now = ZonedNow(hours, now);
        var day = now.ToString("yyyy-MM-dd");
        if (hours.Strings("holidays").Contains(day)) return false;
        var weekday = ((int)now.DayOfWeek + 6) % 7 + 1;   // 1 = 周一 … 7 = 周日
        var days = hours.Arr("days") is JsonArray list ? list.Items().Select(d => (int)(d.GetValue<double>())).ToList() : [1, 2, 3, 4, 5];
        if (!days.Contains(weekday) && !hours.Strings("workdays").Contains(day)) return false;
        static int Minutes(string? hm) => hm is { } s && s.Split(':') is [var h, var m] && int.TryParse(h, out var hh) && int.TryParse(m, out var mm) ? hh * 60 + mm : -1;
        var start = Minutes(hours.Str("start") ?? "09:00");
        var end = Minutes(hours.Str("end") ?? "18:00");
        var minute = now.Hour * 60 + now.Minute;
        if (start < 0 || end < 0 || start == end) return true;
        return start < end ? minute >= start && minute < end : minute >= start || minute < end;
    }
}

/// 工单模式的状态：整份 state（对话、工单、渠道），开着的对话的消息；角标、配没配好、在不在线单独记（推送事件只带这几样）
public sealed partial class DeskState : ObservableObject
{
    public static DeskState Shared { get; } = new();

    [ObservableProperty] bool loaded;
    [ObservableProperty] bool online = true;
    [ObservableProperty] bool configured;
    /// 主机设置 →「实验性功能」里打开了工单（侧栏、图标栏的工单入口看它；旧版主机不报，按 configured）
    [ObservableProperty] bool deskOn;
    [ObservableProperty] int badge;
    [ObservableProperty] bool running;
    [ObservableProperty] IReadOnlyList<DeskConv> convs = [];
    [ObservableProperty] IReadOnlyList<DeskTicket> tickets = [];
    [ObservableProperty] IReadOnlyList<DeskChannel> channels = [];
    [ObservableProperty] int revision;
    public JsonNode? Hours { get; private set; }
    /// 启用了工单模式；值守电脑（本机 = hostLocal，给电脑名；Remote-SSH 值守给来源名）
    public bool Enabled { get; private set; }
    public string HostName { get; private set; } = "";
    public bool HostLocal { get; private set; } = true;
    public bool AgentReady { get; private set; } = true;

    /// 开着的对话：id → 消息
    readonly Dictionary<string, IReadOnlyList<DeskItem>> items = [];
    /// 正在发的插话（先显示，电脑回了再换成记录里的）
    public readonly Dictionary<string, List<string>> Sending = [];
    /// 工单窗口开着（开着才在 desk 事件后拉整份）
    public int Watchers;
    public readonly HashSet<string> OpenConvs = [];

    public IReadOnlyList<DeskItem> Items(string conv) => items.TryGetValue(conv, out var list) ? list : [];
    public DeskConv? Conv(string id) => Convs.FirstOrDefault(c => c.Id == id);
    public DeskTicket? Ticket(string id) => Tickets.FirstOrDefault(t => t.Id == id);

    /// 推送事件：{badge, configured, online}
    public void Receive(JsonNode? json)
    {
        if (json.Num("badge") is double b) Badge = (int)b;
        if (json.Bool("configured") is bool c) Configured = c;
        if ((json.Bool("deskOn") ?? json.Bool("configured")) is bool on) DeskOn = on;
        if (json.Bool("online") is bool o) Online = o;
        if (Watchers > 0) _ = Refresh();
    }

    bool refreshing, again;

    public async Task Refresh()
    {
        if (refreshing) { again = true; return; }
        refreshing = true;
        try
        {
            do
            {
                again = false;
                JsonNode? reply;
                try { reply = await AppModel.Shared.Api.Get("/api/desk/state"); }
                catch (Exception) { return; }
                if (reply is null) return;
                Loaded = true;
                Badge = (int)(reply.Num("badge") ?? 0);
                Online = reply.Bool("online") != false;
                DeskOn = reply.Bool("deskOn") ?? reply.Bool("configured") == true;
                if (!DeskOn) Configured = false;
                if (Online)
                {
                    Configured = reply.Bool("configured") == true;
                    Running = reply.Bool("running") == true;
                    AgentReady = reply.Bool("agentReady") != false;
                    Hours = reply.Get("hours")?.DeepClone();
                    Enabled = reply.Bool("enabled") == true;
                    HostName = reply.Str("hostName") ?? "";
                    HostLocal = reply.Bool("hostLocal") != false;
                    Convs = reply.Arr("convs").Items().Select(DeskConv.Parse).OfType<DeskConv>().ToList();
                    Tickets = reply.Arr("tickets").Items().Select(DeskTicket.Parse).OfType<DeskTicket>().ToList();
                    Channels = reply.Arr("channels").Items().Select(c => new DeskChannel(c.Str("id") ?? "", c.Str("kind") ?? "", c.Str("name") ?? "",
                        c.Str("status") ?? "", c.Str("error") ?? "")).ToList();
                }
                foreach (var id in OpenConvs.ToList()) await LoadConv(id, false);
                Revision++;
            } while (again);
        }
        finally { refreshing = false; }
    }

    public async Task LoadConv(string id, bool read = true)
    {
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/desk/conv", new Dictionary<string, string> { ["id"] = id, ["read"] = read ? "1" : "0" });
            items[id] = reply.Arr("items").Items().Select(DeskItem.Parse).ToList();
            if (read && Conv(id) is { Unread: > 0 } conv) Convs = Convs.Select(c => c.Id == id ? c with { Unread = 0 } : c).ToList();
            Revision++;
        }
        catch (Exception) { }
    }

    /// 以客服身份插话：先显示（发送中），电脑回了再刷新
    public async void Say(string conv, string text)
    {
        text = text.Trim();
        if (text.Length == 0) return;
        if (!Sending.TryGetValue(conv, out var list)) Sending[conv] = list = [];
        list.Add(text);
        Revision++;
        try
        {
            var reply = await AppModel.Shared.Api.Post("/api/desk/say", new JsonObject { ["conv"] = conv, ["text"] = text, ["by"] = AppModel.Shared.Me?.Name ?? "" });
            if (reply.Bool("ok") == false) AppModel.Shared.Flash(reply.Str("error") ?? L("发送失败"));
            else if (reply.Bool("sent") == false) AppModel.Shared.Flash(L("已记下，但渠道没发出去（机器人可能断开了）"));
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); }
        await LoadConv(conv, false);
        list.Remove(text);
        Revision++;
    }

    /// 正在发的图片、文件（对话里先显示「发送中」）：对话 id → 文件名
    public readonly Dictionary<string, List<string>> Uploading = [];
    /// 发给提问人的图片、文件最大 30 MB（同 Mac）
    public const int FileLimit = 30 * 1024 * 1024;

    /// 以客服身份发图片 / 文件：先显示「发送中」，值守电脑经渠道发出去后刷新
    public async void SendFile(string conv, string name, byte[] data)
    {
        if (data.Length > FileLimit) { AppModel.Shared.Flash(L("「%@」超过 30 MB，发不了", name)); return; }
        if (!Uploading.TryGetValue(conv, out var list)) Uploading[conv] = list = [];
        list.Add(name);
        Revision++;
        try
        {
            var reply = await AppModel.Shared.Api.Post("/api/desk/send_file", new JsonObject
            {
                ["conv"] = conv, ["name"] = name, ["data"] = Convert.ToBase64String(data), ["by"] = AppModel.Shared.Me?.Name ?? "",
            });
            if (reply.Bool("ok") == false) AppModel.Shared.Flash(reply.Str("error") ?? L("发送失败"));
            else if (reply.Bool("sent") == false)
                AppModel.Shared.Flash(reply.Str("error") is { Length: > 0 } why ? L("没发出去：%@", L(why)) : L("已记下，但渠道没发出去（机器人可能断开了）"));
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); }
        await LoadConv(conv, false);
        list.Remove(name);
        Revision++;
    }

    /// 正在重发的消息 id（按钮显示「重发中…」）
    public readonly HashSet<string> Resending = [];

    /// 没发出去的客服回复 / 插话再发一次（12-05 反馈：没有重发按钮啊）。发成了「没发出去」自己消失，没成提示原因
    public async void Resend(string conv, string id)
    {
        if (!Resending.Add(id)) return;
        Revision++;
        try
        {
            var reply = await AppModel.Shared.Api.Post("/api/desk/resend", new JsonObject { ["conv"] = conv, ["id"] = id });
            if (reply.Bool("ok") == false) AppModel.Shared.Flash(reply.Str("error") ?? L("操作失败"));
            else if (reply.Bool("sent") != true)
                AppModel.Shared.Flash(reply.Str("error") is { Length: > 0 } why ? L(why) : L("还是没发出去，稍后再试"));
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); }
        await LoadConv(conv, false);
        Resending.Remove(id);
        Revision++;
    }

    /// 发一个操作（已处理 / 已完成 / 不处理 / 重新指派），回的错误提示出来；成功后拉一遍
    public async Task<bool> Post(string path, JsonObject body)
    {
        try
        {
            var reply = await AppModel.Shared.Api.Post(path, body);
            if (reply.Bool("ok") == false) { AppModel.Shared.Flash(reply.Str("error") ?? L("操作失败")); return false; }
            await Refresh();
            return true;
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); return false; }
    }

    /// working / rest / offline（底部状态点、标题栏状态）
    public string Phase(DateTime now) => !Online ? "offline" : Desk.InHours(Hours, now) ? "working" : "rest";

    // 对话分组（同 Mac）：正在接待（说过话、在线或要你介入）/ 刚打开窗口 / 今天 / 更早
    public IEnumerable<DeskConv> Receiving => Convs.Where(c => !c.OnlyOpened && (c.Online || c.Busy || c.Attention.Length > 0));
    public IEnumerable<DeskConv> JustOpened => Convs.Where(c => c.OnlyOpened && c.Online);
    public IEnumerable<DeskConv> Today
    {
        get
        {
            var shown = Receiving.Concat(JustOpened).Select(c => c.Id).ToHashSet();
            var start = new DateTimeOffset(DateTime.Today).ToUnixTimeMilliseconds();
            return Convs.Where(c => !shown.Contains(c.Id) && c.Latest >= start);
        }
    }
    public IEnumerable<DeskConv> Earlier
    {
        get
        {
            var shown = Receiving.Concat(JustOpened).Concat(Today).Select(c => c.Id).ToHashSet();
            return Convs.Where(c => !shown.Contains(c.Id));
        }
    }

    public IEnumerable<DeskTicket> Filter(string filter) => filter switch
    {
        "review" => Tickets.Where(t => t.Status == "review"),
        "attention" => Tickets.Where(t => t.NeedsYou),
        "doing" => Tickets.Where(t => t.Status == "doing"),
        "done" => Tickets.Where(t => t.Status == "done"),
        "dropped" => Tickets.Where(t => t.Status == "dropped"),
        _ => Tickets,
    };

    /// 一位提问人的全部工单（一个提问人一条对话，可以有好几张）：没完的在前，各自新的在前
    public List<DeskTicket> TicketsOf(DeskConv conv)
    {
        var all = conv.Tickets.Select(Ticket).OfType<DeskTicket>().Reverse().ToList();
        return all.Where(t => t.Status is "doing" or "review").Concat(all.Where(t => t.Status is not ("doing" or "review"))).ToList();
    }

    /// 一键创建工单：按转给同事 / 客服建议那段对话建单（event 空 = 对话里最近那次），按自动指派规则开会话
    public async Task<bool> ToTicket(string conv, string? ev = null, IReadOnlyList<string>? items = null, string title = "", string kind = "", string note = "")
    {
        var body = new JsonObject { ["conv"] = conv, ["by"] = AppModel.Shared.Me?.Name ?? "" };
        if (ev is { Length: > 0 }) body["event"] = ev;
        if (items is { Count: > 0 })
        {
            body["items"] = new JsonArray(items.Select(i => (JsonNode?)JsonValue.Create(i)).ToArray());
            body["title"] = title; body["kind"] = kind; body["note"] = note;
        }
        var ok = await Post("/api/desk/to_ticket", body);
        if (ok) AppModel.Shared.Flash(L("已创建工单，正在按指派规则开会话处理"));
        return ok;
    }

    /// 补充给没关闭的工单：勾的聊天记录 + 说明发进它原来的处理会话接着做（12-06 反馈：派单时显示刚派的单，上下文接住）
    public async Task<bool> FollowUp(string conv, string ticket, string? ev, IReadOnlyList<string> items, string note)
    {
        var body = new JsonObject { ["conv"] = conv, ["ticket"] = ticket, ["by"] = AppModel.Shared.Me?.Name ?? "", ["note"] = note,
                                    ["items"] = new JsonArray(items.Select(i => (JsonNode?)JsonValue.Create(i)).ToArray()) };
        if (ev is { Length: > 0 }) body["event"] = ev;
        var ok = await Post("/api/desk/followup", body);
        if (ok) AppModel.Shared.Flash(L("已补充给工单 %@，发进原来的处理会话", ticket));
        return ok;
    }

    /// 这位提问人还没关闭的工单（新的在前，最多 3 张）
    public List<DeskTicket> OpenTickets(DeskConv conv) =>
        conv.Tickets.Select(Ticket).OfType<DeskTicket>().Where(t => t.Status is not ("done" or "dropped"))
            .OrderByDescending(t => t.CreatedAt).Take(3).ToList();

    /// 一位提问人最近的那张工单
    public DeskTicket? LatestTicket(DeskConv conv) =>
        conv.Tickets.Select(Ticket).OfType<DeskTicket>().OrderByDescending(t => t.UpdatedAt).FirstOrDefault();
}
