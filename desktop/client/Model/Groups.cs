using System.Text.Json.Nodes;
using CommunityToolkit.Mvvm.ComponentModel;
using static Kiteline.Lang;

namespace Kiteline.Model;

// 会话群（同 iOS 版 Model/Groups.swift；后台 groups.py / Mac 版 Groups.swift 存着，/api/groups + 实时通道的 groups、group_msg 事件）：
// 用户把几个会话（可以在不同电脑、不同项目里）拉进一个群，它们经 Kiteline 互相发消息协作；用户也在群里，能看到全部往来、直接发话。
// 成员会话全都关了 = 历史群；在历史群里发消息，后台会把成员会话恢复过来接着协作。

public sealed record GroupMember(string Key, string Title, string? Machine, string? Project, string? Agent)
{
    /// 角色（「后端」「测试」）、一句话职责：用户定的或负责人指派的；Model / Effort 是指定的模型、思考强度（null = 跟随会话自己的）；
    /// Lock = 用户锁定（负责人改不了）；Seat = Kiteline 为这个群开的会话（拉 agent 进群）
    public string? Cwd { get; init; }
    public string? Role { get; init; }
    public string? Duty { get; init; }
    public string? Model { get; init; }
    public string? Effort { get; init; }
    public bool Lock { get; init; }
    public bool Seat { get; init; }
    /// 只读成员：只读代码、给结论，不改文件（评审、调研默认只读）
    public bool ReadOnly { get; init; }
    public string SourceId => Key.Split('#', 2)[0];
    public string AgentId => string.IsNullOrEmpty(Agent) ? Agents.DefaultId : Agent;

    /// 「gpu-server · content-studio」
    public string Place => string.Join(" · ", new[] { Machine is null ? null : Lang.Machine(Machine), Project }.Where(s => !string.IsNullOrEmpty(s)));

    /// 现在叫什么：在跑的用会话列表里的标题（改过名的跟着变）
    public string Name => AppModel.Shared.Session(Key)?.Title ?? Title;

    public static GroupMember? Parse(JsonNode? n) =>
        n.Str("key") is string key ? new GroupMember(key, n.Str("title") ?? "", n.Str("machine"), n.Str("project"), n.Str("agent"))
        {
            Cwd = n.Str("cwd"), Role = n.Str("role"), Duty = n.Str("duty"), Model = n.Str("model"), Effort = n.Str("effort"),
            Lock = n.Truthy("lock"), Seat = n.Truthy("seat"), ReadOnly = n.Truthy("readOnly"),
        } : null;
}

/// 群消息里的一张图 / 一个文件：Ref 是电脑上存的文件名，Name 是原名
public sealed record GroupMedia(string Ref, string Name, long Size)
{
    public const string Path = "/api/groups/media";

    public static List<GroupMedia> List(JsonNode? n) =>
        n is JsonArray list ? list.Items().Where(m => m.Str("ref") is not null).Select(m => new GroupMedia(m.Str("ref")!, m.Str("name") ?? "", (long)(m.Num("size") ?? 0))).ToList() : [];
}

public sealed class GroupMessage
{
    public string Id = "";
    public double Ts;
    /// 成员 key；me = 用户；system = 群提示
    public string From = "system";
    public string FromTitle = "", Text = "";
    public List<string>? To;
    /// 各收件成员的投递状态：pending / sent / filled / ended / paused / failed
    public Dictionary<string, string> States = new();
    public Dictionary<string, string> Notes = new();
    public string? ItemId, Event;
    public List<string> Args = [];
    /// 用户随消息发的图、文件（存在电脑上，经 /api/groups/media 取）
    public List<GroupMedia> Images = [], Files = [];
    /// 任务板：计划卡片（负责人提交的计划）、拉人卡片（请求编号）
    public bool Plan;
    public string? Invite;
    /// 用户「打断并纠偏」发的（后台先停下了收件成员手上的事）
    public bool Steer;

    public bool Mine => From == "me";
    public bool System => From == "system";

    public static GroupMessage? Parse(JsonNode? n)
    {
        if (n.Str("id") is not string id) return null;
        static Dictionary<string, string> Map(JsonNode? o) =>
            o is JsonObject obj ? obj.Where(p => p.Value is not null).ToDictionary(p => p.Key, p => p.Value!.ToString()) : new();
        return new GroupMessage
        {
            Id = id, Ts = n.Num("ts") ?? 0, From = n.Str("from") ?? "system", FromTitle = n.Str("fromTitle") ?? "", Text = n.Str("text") ?? "",
            To = n.Get("to") is JsonArray ? n.Strings("to") : null, States = Map(n.Get("states")), Notes = Map(n.Get("notes")),
            ItemId = n.Str("itemId"), Event = n.Str("event"), Args = n.Get("args") is JsonArray ? n.Strings("args") : [],
            Images = GroupMedia.List(n.Get("images")), Files = GroupMedia.List(n.Get("files")),
            Plan = n.Truthy("plan"), Invite = n.Str("invite"), Steer = n.Truthy("steer"),
        };
    }

    /// 群提示显示成什么（按界面语言拼；不认识的种类用后台拼好的中文）
    public string EventText
    {
        get
        {
            var names = string.Join(L("、"), Args);
            return Event switch
            {
                "created" => L("建群：%@", names),
                "joined" => L("加入群：%@", names),
                "left" => L("移出群：%@", names),
                "renamed" => L("群名改为「%@」", names),
                "named" when Args.Count == 2 => L("%@ 给群起名「%@」", Args[0], Args[1]),
                "paused" => L("已暂停转发"),
                "resumed" => L("已继续转发"),
                "autopaused" => L("agent 之间已连续往来 %@ 条，已暂停转发；轻点「继续转发」接着投递", Args.FirstOrDefault() ?? ""),
                "lead" => L("%@ 成为负责人", names),
                "unlead" => L("%@ 不再是负责人", names),
                "role" when Args.Count == 2 => L("%@ 的角色改为「%@」", Args[0], Args[1]),
                "tuned" => L("%@ 的设置有调整", names),
                "seat_failed" when Args.Count == 2 => L("%@ 未能加入：%@", Args[0], Args[1]),
                // 任务板（12-02 第二期）
                "plan_pending" when Args.Count == 1 => L("负责人提交了计划（%@ 项任务），等你确认", Args[0]),
                "plan_ok" => L("你确认了计划，任务开始派发"),
                "plan_revise" => L("你对计划提了意见"),
                "task_sent" when Args.Count == 3 => L("%@ %@ 派给 %@", Args[0], Args[1], Args[2]),
                "task_review" when Args.Count == 3 => L("%@ %@ 已交付，等负责人验收", Args[0], Args[1]),
                "task_done" when Args.Count == 2 => L("%@ %@ 已完成", Args[0], Args[1]),
                "task_reject" when Args.Count == 3 => L("%@ %@ 被打回：%@", Args[0], Args[1], Args[2]),
                "task_blocked" when Args.Count == 4 => L("%@ %@ 受阻：%@", Args[0], Args[1], Args[3]),
                "task_dropped" when Args.Count == 2 => L("%@ %@ 已取消", Args[0], Args[1]),
                "task_reopen" when Args.Count == 2 => L("%@ %@ 重新打开", Args[0], Args[1]),
                "board_done" when Args.Count == 1 => L("全部 %@ 项任务已完成", Args[0]),
                "agreement" when Args.Count == 1 => L("新约定：%@", Args[0]),
                "invite" when Args.Count == 1 => L("负责人想拉 %@ 进群，等你允许", Args[0]),
                "invite_ok" when Args.Count == 1 => L("你允许拉 %@ 进群", Args[0]),
                "invite_no" when Args.Count == 1 => L("你没有同意拉 %@ 进群", Args[0]),
                _ => Text,
            };
        }
    }
}

public sealed class GroupInfo
{
    public string Id = "", Name = "";
    /// Marked 标记（排最上面、群名后一颗星）、Muted 免打扰（agent 发言不推送）：同会话
    public bool AutoName, Paused, Marked, Muted;
    public string? Topic;
    public double CreatedAt, UpdatedAt;
    public int Count;
    public List<GroupMember> Members = [];
    public GroupMessage? Last;
    /// 负责人（成员 key）；正在后台启动、还没成为成员的 agent
    public string? Lead;
    public List<GroupSeatPending> Starting = [];
    /// 任务板：任务、约定、计划（pending 等你确认 / approved / revise；null = 还没提交）、计划要不要先给你确认、负责人的拉人请求
    public List<GroupTask> Tasks = [];
    public List<string> Agreements = [];
    public string? PlanState, PlanNote;
    public bool ConfirmPlan = true;
    public List<GroupInvite> Invites = [];

    public GroupTask? FindTask(string id) => Tasks.FirstOrDefault(t => t.Id == id);
    public int BoardDone => Tasks.Count(t => t.State == "done");
    public int BoardTotal => Tasks.Count(t => t.State != "dropped");

    public GroupMember? Member(string key) => Members.FirstOrDefault(m => m.Key == key);

    /// 成员在群里怎么称呼：负责人 / 角色，没有角色用会话标题
    public string Label(GroupMember m) => m.Key == Lead ? L("负责人") : m.Role ?? m.Name;

    /// 负责人排最前，其余按进群先后
    public IEnumerable<GroupMember> Roster => Members.Where(m => m.Key == Lead).Concat(Members.Where(m => m.Key != Lead));

    /// 还有成员会话在跑的 = 进行中的群；全都关了 = 历史群
    public bool Live => Members.Any(m => AppModel.Shared.Session(m.Key) is not null);

    public static GroupInfo? Parse(JsonNode? n)
    {
        if (n.Str("id") is not string id) return null;
        return new GroupInfo
        {
            Id = id, Name = n.Str("name") ?? "", AutoName = n.Truthy("autoName"), Paused = n.Truthy("paused"), Topic = n.Str("topic"),
            Marked = n.Truthy("marked"), Muted = n.Truthy("muted"),
            CreatedAt = n.Num("createdAt") ?? 0, UpdatedAt = n.Num("updatedAt") ?? 0, Count = n.Int("count") ?? 0,
            Members = n.Arr("members").Items().Select(GroupMember.Parse).OfType<GroupMember>().ToList(), Last = GroupMessage.Parse(n.Get("last")),
            Lead = n.Str("lead"),
            Starting = n.Get("starting") is JsonArray ? n.Arr("starting").Items().Select(GroupSeatPending.Parse).ToList() : [],
            Tasks = n.Get("tasks") is JsonArray ? n.Arr("tasks").Items().Select(GroupTask.Parse).OfType<GroupTask>().ToList() : [],
            Agreements = n.Get("agreements") is JsonArray ? n.Arr("agreements").Items().Select(a => a.Str("text") ?? "").Where(t => t.Length > 0).ToList() : [],
            PlanState = n.Get("plan").Str("state"), PlanNote = n.Get("plan").Str("note"),
            ConfirmPlan = n.Get("confirmPlan") is null || n.Truthy("confirmPlan"),
            Invites = n.Get("invites") is JsonArray ? n.Arr("invites").Items().Select(GroupInvite.Parse).OfType<GroupInvite>().ToList() : [],
        };
    }
}

/// 任务板上的一项任务：State = todo 待派发 / doing 进行中 / review 待验收 / done 已完成 / blocked 受阻 / dropped 已取消；Note = 交付说明或受阻原因
public sealed record GroupTask(string Id, string Title, string? Detail, string? Owner, List<string> After, string State, string? Note)
{
    public bool Finished => State is "done" or "dropped";

    public static GroupTask? Parse(JsonNode? n) =>
        n.Str("id") is string id
            ? new GroupTask(id, n.Str("title") ?? "", n.Str("detail"), n.Str("owner"), n.Get("after") is JsonArray ? n.Strings("after") : [], n.Str("state") ?? "todo", n.Str("note"))
            : null;

    public static string Label(string state) => state switch
    {
        "doing" => L("进行中"),
        "review" => L("待验收"),
        "done" => L("已完成"),
        "blocked" => L("受阻"),
        "dropped" => L("已取消"),
        _ => L("待派发"),
    };
}

/// 负责人的拉人请求（等你允许）
public sealed record GroupInvite(string Id, string Agent, string Machine, string Project, string? Role, string? Why)
{
    public static GroupInvite? Parse(JsonNode? n) =>
        n.Str("id") is string id ? new GroupInvite(id, n.Str("agent") ?? Agents.DefaultId, n.Str("machine") ?? "", n.Str("project") ?? "", n.Str("role"), n.Str("why")) : null;
}

/// 正在后台启动的席位（拉 agent 进群后、会话起来前）
public sealed record GroupSeatPending(string Id, string Agent, string Machine, string Project, string? Role)
{
    public static GroupSeatPending Parse(JsonNode? n) =>
        new(n.Str("id") ?? "", n.Str("agent") ?? Agents.DefaultId, n.Str("machine") ?? "", n.Str("project") ?? "", n.Str("role"));
}

/// 拉人面板里一个 agent 装在的一台电脑：Ok = 能不能由 Kiteline 在这台电脑上后台开会话（不能的 Reason 写着原因）；
/// Models / Efforts 是这台电脑上能选的模型、思考强度（空 = 跟随它自己的设置）
public sealed record GroupAgentDevice(string SourceId, string Name, bool Live, bool Ok, string? Reason, List<string> Models, List<string> Efforts)
{
    public static GroupAgentDevice Parse(JsonNode? n) =>
        new(n.Str("sourceId") ?? "", n.Str("name") ?? "", n.Truthy("live"), n.Truthy("ok"), n.Str("reason"),
            n.Get("models") is JsonArray ? n.Strings("models") : [], n.Get("efforts") is JsonArray ? n.Strings("efforts") : []);
}

/// 拉人面板里的一个 agent（/api/groups/agents）：下面是装着它的电脑
public sealed record GroupAgent(string Id, string Name, List<GroupAgentDevice> Devices)
{
    public bool Usable => Devices.Any(d => d.Ok);

    public static GroupAgent? Parse(JsonNode? n) =>
        n.Str("id") is string id ? new GroupAgent(id, n.Str("name") ?? id, n.Arr("devices").Items().Select(GroupAgentDevice.Parse).ToList()) : null;
}

/// 各群概要 + 打开过的群的消息（同 iOS 版 GroupBoard）
public sealed partial class GroupState : ObservableObject
{
    public static GroupState Shared { get; } = new();

    [ObservableProperty] IReadOnlyList<GroupInfo> items = [];
    /// 群 id → 全部消息（打开群时取一次，之后跟着 group_msg 事件加）；变了 Version 加一
    readonly Dictionary<string, List<GroupMessage>> messages = new();
    [ObservableProperty] int version;

    public GroupInfo? Group(string id) => Items.FirstOrDefault(g => g.Id == id);
    public IReadOnlyList<GroupMessage> Messages(string id) => messages.TryGetValue(id, out var list) ? list : [];
    public IEnumerable<GroupInfo> Containing(string key) => Items.Where(g => g.Member(key) is not null);

    /// 连着的后台能拉群（老版本没有，不给入口）：取过一次群列表就算
    [ObservableProperty] bool supported;

    /// 能拉进群的 agent 和各自装在哪几台电脑上（成员面板打开时取；先显示上次的）、角色预设
    [ObservableProperty] IReadOnlyList<GroupAgent> agents = [];
    public IReadOnlyList<string> Roles { get; private set; } = [];

    /// 后台有群负责人、角色、拉 agent 进群（老版本没有：群聊页还是原来的成员面板）
    public static bool RolesSupported => AppModel.Shared.Features.Contains("groupRoles");

    /// 后台有任务板（计划确认、任务、约定、拉人许可）
    public static bool BoardSupported => AppModel.Shared.Features.Contains("groupBoard");

    /// 计划卡片：确认派发 / 提意见（意见作为你的话只发给负责人）
    public Task<bool> AnswerPlan(string id, bool approve, string note = "") =>
        Call("/api/groups/plan", new JsonObject { ["id"] = id, ["approve"] = approve, ["note"] = note });

    /// 任务：done 标为完成 / reopen 重新打开 / drop 取消
    public Task<bool> TaskAction(string id, string task, string action) =>
        Call("/api/groups/task", new JsonObject { ["id"] = id, ["task"] = task, ["action"] = action });

    /// 负责人提交的计划要不要先给你确认
    public Task<bool> SetConfirmPlan(string id, bool on) => Call("/api/groups/board", new JsonObject { ["id"] = id, ["confirmPlan"] = on });

    /// 拉人卡片：允许 / 不同意
    public Task<bool> AnswerInvite(string id, string invite, bool allow) =>
        Call("/api/groups/invite", new JsonObject { ["id"] = id, ["invite"] = invite, ["allow"] = allow });

    public async Task LoadAgents()
    {
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/groups/agents");
            if (reply?.Get("agents") is not JsonArray) return;
            Roles = reply.Get("roles") is JsonArray ? reply.Strings("roles") : [];
            Agents = reply.Arr("agents").Items().Select(GroupAgent.Parse).OfType<GroupAgent>().ToList();
        }
        catch (Exception) { }
    }

    /// 改成员的角色、职责、模型、思考强度、锁定，指派 / 取消负责人（changes 里写了哪项改哪项；值为 null = 清掉）
    public Task<bool> SetMember(string id, string key, JsonObject changes)
    {
        changes["id"] = id;
        changes["key"] = key;
        return Call("/api/groups/member", changes);
    }

    /// 拉一个 agent 进群：后台在那台电脑的项目里开一个会话，起来后成为成员
    public Task<bool> Seat(string id, string agent, string sourceId, string cwd, JsonObject settings)
    {
        settings["id"] = id;
        settings["agent"] = agent;
        settings["sourceId"] = sourceId;
        settings["cwd"] = cwd;
        return Call("/api/groups/seat", settings);
    }

    public async Task Load()
    {
        try
        {
            Apply(await AppModel.Shared.Api.Get("/api/groups"));
            Supported = true;
        }
        catch (Exception) { }
    }

    /// groups 事件、/api/groups：整份换掉
    public void Apply(JsonNode? reply)
    {
        if (reply?.Get("items") is not JsonArray) return;
        Items = Ordered(reply.Arr("items").Items().Select(GroupInfo.Parse).OfType<GroupInfo>());
        foreach (var gone in messages.Keys.Where(id => Group(id) is null).ToList()) messages.Remove(gone);
        Supported = true;
    }

    /// 标记的排前面，再按最近动静
    static List<GroupInfo> Ordered(IEnumerable<GroupInfo> list) => list.OrderByDescending(g => g.Marked).ThenByDescending(g => g.UpdatedAt).ToList();

    /// group_msg 事件：一条新消息，或投递状态变了
    public void Receive(JsonNode? json)
    {
        if (json.Str("id") is not string id || GroupMessage.Parse(json.Get("message")) is not GroupMessage message) return;
        Upsert(id, message);
    }

    public async Task LoadMessages(string id)
    {
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/groups/messages", new Dictionary<string, string> { ["id"] = id });
            messages[id] = reply.Arr("items").Items().Select(GroupMessage.Parse).OfType<GroupMessage>().ToList();
            Version++;
        }
        catch (Exception) { }
    }

    void Upsert(string id, GroupMessage message)
    {
        if (messages.TryGetValue(id, out var list))
        {
            var index = list.FindIndex(m => m.Id == message.Id);
            if (index >= 0) list[index] = message;
            else { list.Add(message); list.Sort((a, b) => a.Ts.CompareTo(b.Ts)); }
        }
        if (Group(id) is GroupInfo group && !message.System && (group.Last?.Ts ?? 0) <= message.Ts) group.Last = message;
        Version++;
    }

    // MARK: 操作

    /// 电脑支持阵容模板（存成员组合、一键建群）
    public static bool TemplatesSupported => AppModel.Shared.Features.Contains("groupTemplates");

    /// 阵容模板（电脑上存的常用成员组合）
    public async Task<List<GroupTemplate>> Templates()
    {
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/groups/templates");
            return (reply.Arr("items") ?? []).Select(GroupTemplate.Parse).OfType<GroupTemplate>().ToList();
        }
        catch { return []; }
    }

    /// 把群现在的成员存成阵容模板
    public async Task<bool> SaveTemplate(string id, string name)
    {
        var ok = await Call("/api/groups/template/save", new JsonObject { ["id"] = id, ["name"] = name });
        if (ok) AppModel.Shared.Flash(L("已存为阵容模板「%@」", name));
        return ok;
    }

    public Task<bool> DeleteTemplate(string template) => Call("/api/groups/template/delete", new JsonObject { ["template"] = template });

    /// 建群，返回群 id。seats：按阵容模板一个个开会话
    public async Task<string?> Create(IEnumerable<string> keys, string topic, string? name = null, JsonArray? seats = null)
    {
        try
        {
            var body = new JsonObject { ["keys"] = new JsonArray(keys.Select(k => (JsonNode)k).ToArray()), ["topic"] = topic };
            if (!string.IsNullOrEmpty(name)) body["name"] = name;
            if (seats is { Count: > 0 }) body["seats"] = seats.DeepClone();
            var reply = await AppModel.Shared.Api.Post("/api/groups/create", body);
            await Load();
            return reply.Get("group").Str("id");
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); return null; }
    }

    public Task<bool> Add(string id, IEnumerable<string> keys) => Call("/api/groups/add", new JsonObject { ["id"] = id, ["keys"] = new JsonArray(keys.Select(k => (JsonNode)k).ToArray()) });
    public Task<bool> Remove(string id, string key) => Call("/api/groups/remove", new JsonObject { ["id"] = id, ["key"] = key });
    public Task<bool> Rename(string id, string name) => Call("/api/groups/rename", new JsonObject { ["id"] = id, ["name"] = name });
    public Task<bool> Pause(string id, bool paused) => Call("/api/groups/pause", new JsonObject { ["id"] = id, ["paused"] = paused });
    public Task<bool> Delete(string id) => Call("/api/groups/delete", new JsonObject { ["id"] = id });

    /// 标记 / 免打扰：先在本机改（星星、铃铛立刻变），后台没接住再改回来；不用重取列表（后台会推 groups 事件）
    public async void Mark(string id, bool on) => await Flag(id, "/api/groups/mark", "marked", on, (g, v) => g.Marked = v);
    public async void Mute(string id, bool on) => await Flag(id, "/api/groups/mute", "muted", on, (g, v) => g.Muted = v);

    async Task Flag(string id, string path, string field, bool on, Action<GroupInfo, bool> set)
    {
        if (Group(id) is not GroupInfo group) return;
        set(group, on);
        Items = Ordered(Items);
        try { await AppModel.Shared.Api.Post(path, new JsonObject { ["id"] = id, [field] = on }); }
        catch (Exception e)
        {
            set(group, !on);
            Items = Ordered(Items);
            AppModel.Shared.Flash(e.Message);
        }
    }

    /// 后台能在群里收图、文件（老版本只收文字：输入栏不给「+」选图）
    public static bool MediaSupported => AppModel.Shared.Features.Contains("groupMedia");

    /// 在群里发话（可带图）：发给全部成员（或 to 里的几个）；关了的成员后台会先恢复它
    public async Task<bool> Send(string id, string text, IReadOnlyCollection<string>? to, IReadOnlyList<ComposeAttachment>? images = null, bool steer = false)
    {
        var body = new JsonObject { ["id"] = id, ["text"] = text };
        if (to is { Count: > 0 }) body["to"] = new JsonArray(to.Select(k => (JsonNode)k).ToArray());
        if (steer) body["steer"] = true;   // 打断并纠偏：后台先按 Esc 停下这几位手上的事
        if (images is { Count: > 0 })
            body["images"] = new JsonArray(images.Select(i => (JsonNode)new JsonObject { ["name"] = i.Name, ["data"] = Convert.ToBase64String(i.Data) }).ToArray());
        try
        {
            var reply = await AppModel.Shared.Api.Post("/api/groups/send", body);
            if (GroupMessage.Parse(reply.Get("message")) is GroupMessage message) Upsert(id, message);
            return true;
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); return false; }
    }

    async Task<bool> Call(string path, JsonObject body)
    {
        try
        {
            var reply = await AppModel.Shared.Api.Post(path, body);
            if (path == "/api/groups/delete") Apply(reply); else await Load();
            if (body["id"]?.ToString() is string id && Group(id) is not null) await LoadMessages(id);
            return true;
        }
        catch (Exception e) { AppModel.Shared.Flash(e.Message); return false; }
    }
}

/// 后台送进会话的群消息认出来（同 iOS 版 GroupText）：群名、带没带群说明、一条条谁说了什么
public static class GroupText
{
    public sealed record Part(string Who, string Text);
    public sealed record Inbound(string Name, bool Brief, List<Part> Parts);

    public static Inbound? Parse(string? text)
    {
        if (text is null || !(text.StartsWith("【Kiteline 会话群「") || text.StartsWith("【群「"))) return null;
        string name = "";
        bool brief = false, inBrief = false;
        var parts = new List<Part>();
        (string Who, string Text)? current = null;
        foreach (var raw in text.Split('\n'))
        {
            var line = raw.Trim();
            if (line.StartsWith("【Kiteline 会话群「")) { name = Between(line, "「", "」"); brief = inBrief = true; continue; }
            if (inBrief) { if (line.Length == 0) inBrief = false; continue; }
            var close = line.IndexOf('】');
            if (line.StartsWith("【群「") && close > 0)
            {
                if (current is { } c) parts.Add(new Part(c.Who, c.Text.Trim()));
                var head = line[..close];
                if (name.Length == 0) name = Between(head, "「", "」");
                var at = head.IndexOf("」· ", StringComparison.Ordinal);
                var rest = line[(close + 1)..];
                current = (at >= 0 ? head[(at + 3)..] : "", rest.StartsWith("（只发给你）") ? "" : rest);
                continue;
            }
            if (line.StartsWith("（回复群里：")) continue;
            if (current is { } cur) current = (cur.Who, cur.Text.Length == 0 ? raw : cur.Text + "\n" + raw);
        }
        if (current is { } last) parts.Add(new Part(last.Who, last.Text.Trim()));
        return name.Length == 0 ? null : new Inbound(name, brief, parts);
    }

    static string Between(string text, string open, string close)
    {
        var a = text.IndexOf(open, StringComparison.Ordinal);
        if (a < 0) return "";
        var b = text.IndexOf(close, a + open.Length, StringComparison.Ordinal);
        return b < 0 ? "" : text[(a + open.Length)..b];
    }
}

/// 阵容模板：常用的成员组合，一键建群（GET /api/groups/templates；同 iOS 版 GroupTemplate）
public sealed record GroupTemplate(string Id, string Name, JsonArray Seats, string Summary)
{
    public static GroupTemplate? Parse(JsonNode? n)
    {
        if (n.Str("id") is not string id || n.Arr("seats") is not { Count: > 0 } seats) return null;
        var summary = string.Join(" · ", seats.Select(seat =>
        {
            var role = seat.Str("role") ?? seat.Str("project") ?? "";
            return seat.Truthy("lead") ? Lang.L("负责人") + (role.Length == 0 ? "" : "·" + role) : role;
        }).Where(x => x.Length > 0));
        return new GroupTemplate(id, n.Str("name") ?? "", (JsonArray)seats.DeepClone(), summary);
    }
}
