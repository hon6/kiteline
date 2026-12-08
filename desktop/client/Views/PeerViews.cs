using System.Globalization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Shapes;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Avalonia.VisualTree;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

// 会话之间的消息的几样界面（数据见 Model/Peers.cs），同 iOS / Mac 版 Views/PeerViews.swift：
// - PeerCard：对话里的一封信（致 / 来自某会话、纸鸢邮戳、折痕、主题、正文、落款、状态），轻点抬头跳到对方会话
// 侧栏会话列表上的风筝线、纸鸢传信 12-08 已去掉（列表要流畅）；开关在设置窗口「会话之间的消息」

/// 对话里的一封信
public sealed class PeerCard : Border
{
    readonly string key;
    readonly ChatItem item;
    readonly PeerInfo peer;
    readonly Flex statusRow = Ui.H(10);
    bool expanded;
    RichText? body;
    Control? expandLink;

    /// 信纸的底色：比普通气泡暖一点、浅一点，一眼看出是一封信
    static IBrush Paper => Palette.Brush(Palette.IsDark ? 0x262422u : 0xFBF8F2u);

    public static Control Make(string key, ChatItem item) => new PeerCard(key, item);

    PeerCard(string key, ChatItem item)
    {
        this.key = key;
        this.item = item;
        peer = item.Peer ?? new PeerInfo(null, null, null, null, null, null, null, null);
        var model = AppModel.Shared;
        var otherKey = OtherKey();
        var other = otherKey is not null && model.Session(otherKey) is SessionInfo s ? s.Title : peer.Name ?? L("其他会话");
        var me = model.Session(key)?.Title ?? L("本会话");

        // 抬头：「致 / 来自 某会话 ›」（能跳过去就可以点），右上角邮戳
        var heading = Ui.H(5,
            Ui.Text(peer.Outgoing ? L("致") : L("来自"), ChatType.Size, color: "Text2"),
            Ui.Text(other, ChatType.Size, FontWeight.SemiBold).Trim().Shrink(),
            otherKey is not null ? Ui.Sym("chevron.right", ChatType.Size * 0.75, "Text3") : null);
        Control head = heading;
        if (otherKey is not null)
        {
            head = new Tap(heading, () => MainModel.Shared.Selection = otherKey, 4).Keys("Transparent", "Transparent")
                .Tip(peer.Outgoing ? L("发给 %@", other) : L("来自 %@", other));
        }
        var top = new DockPanel { LastChildFill = true };
        var stamp = new PeerPostmark(item.Ts) { VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(8, 0, 0, 0) };
        DockPanel.SetDock(stamp, Dock.Right);
        top.Children.Add(stamp);
        top.Children.Add(head.VAlign(VerticalAlignment.Top));

        // 信纸上的一道折痕
        var fold = new Line { StartPoint = new Point(0, 0), EndPoint = new Point(1, 0), Stretch = Stretch.Fill, StrokeThickness = 0.6, StrokeDashArray = [5, 5], Height = 1 };
        fold.Res(Shape.StrokeProperty, "Fill12");

        var stack = new StackPanel { Spacing = ChatType.Px(8) };
        stack.Children.Add(top);
        stack.Children.Add(fold);
        if (Subject() is string subject && subject.Length > 0)
            stack.Children.Add(Ui.Text(subject, ChatType.Size, FontWeight.SemiBold, lines: 0).Wrap());
        var text = BodyText();
        body = new RichText(text, ChatType.Size) { MaxLines = 5 };
        stack.Children.Add(body);
        if (peer.Outgoing)
            stack.Children.Add(Ui.Text("—— " + me, ChatType.Size * 0.9, color: "Text2").Trim().HAlign(HorizontalAlignment.Right));
        if (text.Length > 170 || text.Count(c => c == '\n') > 4)
        {
            var link = Ui.Text(L("展开全文"), ChatType.Size * 0.85, color: "Accent");
            expandLink = new Tap(link, () =>
            {
                expanded = !expanded;
                body.MaxLines = expanded ? 0 : 5;
                link.Text = expanded ? L("收起") : L("展开全文");
            }, 4).Keys("Transparent", "Transparent");
        }
        stack.Children.Add(statusRow);
        UpdateStatus();

        Child = stack;
        Padding = new Thickness(ChatType.PadH + ChatType.Px(2), ChatType.PadV + ChatType.Px(4));
        CornerRadius = new CornerRadius(ChatType.Radius);
        Background = Paper;
        BorderThickness = new Thickness(0.7);
        this.Res(BorderBrushProperty, "Fill10");
        MaxWidth = ChatType.Px(380);
        HorizontalAlignment = HorizontalAlignment.Left;

        // 对方读到、回信了：状态那行跟着变（只在显示着的时候听）；分屏里登记给信绳（同一封信两张信件连起来）
        AttachedToVisualTree += (_, _) => { PeerBoard.Shared.Changed += UpdateStatus; Register(); };
        DetachedFromVisualTree += (_, _) => { PeerBoard.Shared.Changed -= UpdateStatus; PeerRopeBoard.Remove(this); };
        PointerEntered += (_, _) => { if (RopeId() is string id) PeerRopeBoard.Hover(id, true); };
        PointerExited += (_, _) => { if (RopeId() is string id) PeerRopeBoard.Hover(id, false); };
    }

    /// 这封信（往来）的 id：发出的那张、收到的那张一样
    string? RopeId()
    {
        if (!peer.Outgoing) return peer.MsgId;
        var result = item.ToolId is string tool ? AppModel.Shared.Chat(key).Results.GetValueOrDefault(tool) : null;
        return PeerBoard.Shared.LinkFor(item.ToolId, result?.MsgId)?.Id;
    }

    void Register()
    {
        PeerRopeBoard.Remove(this);
        if (RopeId() is string id) PeerRopeBoard.Add(new PeerRopeBoard.Card(this, id, peer.Outgoing, OtherKey()));
    }

    /// 对话项里的「对方会话 id」换成会话 key：往来只在同一台电脑上，来源和当前会话一样
    string? OtherKey()
    {
        var hash = key.IndexOf('#');
        return string.IsNullOrEmpty(peer.Session) || hash < 0 ? null : key[..hash] + "#" + peer.Session;
    }

    /// 主题：发出的用 SendMessage 的摘要；收到的从往来里找（发信那边写的摘要）
    string? Subject() => peer.Outgoing ? peer.Summary
        : peer.MsgId is string id && PeerBoard.Shared.Links.TryGetValue(id, out var link) ? link.Summary : null;

    /// 发出的全文在工具调用的 input.message；收到的全文在 peer.body
    string BodyText() => (peer.Outgoing ? item.Input.Str("message") ?? peer.Text : peer.Body ?? peer.Text ?? item.Text)?.Trim() ?? "";

    /// 发出的：已发出 → 对方已读 → 已回复；没送到标红。收到的：回过没有
    void UpdateStatus()
    {
        if (peer.Outgoing && this.IsAttachedToVisualTree() && !PeerRopeBoard.Cards.Any(c => c.View == this)) Register();
        statusRow.Children.Clear();
        var board = PeerBoard.Shared;
        (string Symbol, string Text, string Color)? status = null;
        if (peer.Outgoing)
        {
            var result = item.ToolId is string tool ? AppModel.Shared.Chat(key).Results.GetValueOrDefault(tool) : null;
            var link = board.LinkFor(item.ToolId, result?.MsgId);
            if (result?.IsError == true || link?.Ok == false) status = ("exclamationmark.circle", L("未送达"), "Removed");
            else if (link is not null && board.Reply(link) is not null) status = ("arrowshape.turn.up.backward", L("对方已回复"), "Text2");
            else if (link?.ReadAt is not null) status = ("checkmark.circle", L("对方已读"), "Text2");
            else if (result is not null || link is not null) status = ("envelope", L("已送达，等待对方处理"), "Text2");
            else status = ("paperplane", L("正在发送…"), "Text3");
        }
        else if (peer.MsgId is string id && board.Links.TryGetValue(id, out var link) && board.Reply(link) is not null)
        {
            status = ("arrowshape.turn.up.backward", L("已回复"), "Text2");
        }
        if (status is var (symbol, text, color))
            statusRow.Children.Add(Ui.H(5, Ui.Sym(symbol, ChatType.Size * 0.85, color), Ui.Text(text, ChatType.Size * 0.85, color: color)));
        statusRow.Children.Add(new Spacer());
        if (expandLink is not null) statusRow.Children.Add(expandLink);
    }
}

/// 信上的邮戳：一圈虚线圆里一只小纸鸢，下面是寄出的时间，略微歪着盖
public sealed class PeerPostmark : Control
{
    readonly double? time;

    public PeerPostmark(double? time)
    {
        this.time = time;
        Width = 38;
        Height = 38;
        RenderTransform = new RotateTransform(-12);
        IsHitTestVisible = false;
    }

    public override void Render(DrawingContext context)
    {
        var accent = Palette.GetColor("Accent");
        var ring = new Pen(new SolidColorBrush(accent, 0.45), 0.9, new DashStyle([2.8, 2.2], 0));
        context.DrawEllipse(null, ring, new Rect(0.5, 0.5, Width - 1, Height - 1));
        KiteMark.DrawStill(context, new Rect(11.5, 6, 15, 15), new SolidColorBrush(accent, 0.8));
        if (time is double ms)
        {
            var label = new FormattedText(Format.Clock(ms), CultureInfo.CurrentCulture, FlowDirection.LeftToRight,
                                          new Typeface(Look.Family, FontStyle.Normal, FontWeight.Medium), 8.5, new SolidColorBrush(accent, 0.75));
            context.DrawText(label, new Point((Width - label.Width) / 2, 22));
        }
    }
}
