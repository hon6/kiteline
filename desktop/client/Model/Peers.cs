using System.Globalization;
using System.Text.Json.Nodes;
using Kiteline.Net;
using static Kiteline.Lang;

namespace Kiteline.Model;

// 会话之间的消息（Claude Code 的 SendMessage），同 iOS 版 Model/Peers.swift：
// - 对话里：发出的那步（tool SendMessage）和收到的那条（event）都带 peer，画成「致 / 来自某会话」的信件
// - 实时事件 peers / 接口 /api/peers：一条条往来（谁发给谁、什么时候发、对方什么时候读到），
//   给对话里的信件找状态用（侧栏上的纸鸢、风筝线 12-08 已去掉：列表要流畅）

/// 对话项上的往来信息：Dir = out 发出 / in 收到；Session 是对方的会话 id（同一台电脑上，对不上时为空）
public sealed record PeerInfo(string? Dir, string? To, string? Name, string? Session, string? Summary, string? Text, string? Body, string? MsgId)
{
    public bool Outgoing => Dir != "in";

    public static PeerInfo? Parse(JsonNode? n) => n is JsonObject
        ? new(n.Str("dir"), n.Str("to"), n.Str("name"), n.Str("session"), n.Str("summary"), n.Str("text"), n.Str("body"), n.Str("msgId"))
        : null;
}

/// 一条往来：From / To 是会话 key（来源#会话 id）
public sealed record PeerLink(string Id, string? From, string? To, string? FromName, string? ToName, string? FromTitle, string? ToTitle,
                              string? Summary, string? Text, double? SentAt, double? ReadAt, bool? Ok, string? Was)
{
    public double Stamp => SentAt ?? ReadAt ?? 0;

    public static PeerLink? Parse(JsonNode? n) => n.Str("id") is string id
        ? new(id, n.Str("from"), n.Str("to"), n.Str("fromName"), n.Str("toName"), n.Str("fromTitle"), n.Str("toTitle"),
              n.Str("summary"), n.Str("text"), n.Num("sentAt"), n.Num("readAt"), n.Bool("ok"), n.Str("was"))
        : null;
}

/// 用户可选的几样效果（设置 → 通用 → 会话之间的消息），键和 iOS / Mac 一样
public static class PeerPrefs
{
    public const string CardsKey = "peerCards", RopesKey = "peerRopes";
    public static bool Cards => Prefs.Bool(CardsKey, true);
    /// 分屏里同一封信的两张信件之间的绳子（见 Views/PeerRopes.cs）
    public static bool Ropes => Prefs.Bool(RopesKey, true);
    public static event Action? Changed;

    public static void Set(string key, bool on)
    {
        Prefs.Set(key, on);
        Changed?.Invoke();
    }
}

/// 往来的总账：后台推来的都记在这（最近两天的），放动画的队列也在这。只在界面线程用
public sealed class PeerBoard
{
    public static PeerBoard Shared { get; } = new();

    public Dictionary<string, PeerLink> Links { get; } = new();
    /// 发出那一步的工具调用 id → 正式的往来 id（对话里的信按工具调用找状态）
    readonly Dictionary<string, string> aliases = new();

    /// 有变化（新往来、对方读到）：对话里的信重画
    public event Action? Changed;

    /// 实时事件 peers / 接口 /api/peers 的一批（backfill = 刚连上补齐的旧往来）
    public void Receive(JsonNode? json, bool backfill = false)
    {
        var now = Format.NowMs;
        foreach (var link in json.Arr("links").Items().Select(PeerLink.Parse).OfType<PeerLink>())
        {
            if (link.Was is string was)
            {
                Links.Remove(was);
                if (was.StartsWith("t:")) aliases[was[2..]] = link.Id;
            }
            Links[link.Id] = link;
        }
        var cutoff = now - 2 * 86_400_000;
        if (Links.Count > 400)
            foreach (var old in Links.Where(kv => kv.Value.Stamp < cutoff).Select(kv => kv.Key).ToList()) Links.Remove(old);
        Changed?.Invoke();
    }

    /// 刚连上：拉最近一天的往来（后台旧、没有这个接口时就算了）
    public async Task Load(Api api)
    {
        try { Receive(await api.Get("/api/peers"), backfill: true); }
        catch (Exception) { }
    }

    /// 发出那一步（工具调用 id）对应的往来
    public PeerLink? LinkFor(string? toolId, string? msgId)
    {
        if (msgId is not null && Links.TryGetValue(msgId, out var byMsg)) return byMsg;
        if (toolId is null) return null;
        if (aliases.TryGetValue(toolId, out var id) && Links.TryGetValue(id, out var byAlias)) return byAlias;
        return Links.GetValueOrDefault("t:" + toolId);
    }

    /// 某条往来之后，对方有没有回过来
    public PeerLink? Reply(PeerLink link) =>
        link.From is null || link.To is null ? null
            : Links.Values.Where(l => l.From == link.To && l.To == link.From && l.Stamp > link.Stamp).MinBy(l => l.Stamp);
}
