using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Input.Platform;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform.Storage;
using Kiteline.Model;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 对话页底部的输入区（同 Mac 版 MacComposer）：常用语（平时收着，点下面那排最右边的「⌃」才出来）、附图、
/// 输入框（回车发送，Shift+回车换行，输入法选字的回车不算），Claude 在干活时红色停止键，空着时「+」选图，有字时绿色「发送」；
/// 输入框下面一排：权限模式、模型和思考等级、上下文、任务清单进度、子 agent。Ctrl+V 粘贴截图、把图拖进来都能附上。
/// 群聊页用的也是它（给了 group）：发到群里，下面那排换成「发给全部成员 ⌄」
public sealed class Composer : StackPanel
{
    const double Spacing0 = 8, Edge = 12, IconWidth = 34, IconInset = 2;
    readonly string key;
    readonly ChatStore chat;
    readonly TextBox input;
    readonly Border field;
    readonly Panel buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = Spacing0 - IconInset * 2, VerticalAlignment = VerticalAlignment.Bottom };
    readonly StackPanel quickRow = new() { IsVisible = false };
    /// 群：打了「@」浮出的一排成员（见 GroupBoard.cs 的 GroupMention）
    readonly ContentControl mentionRow = new() { IsVisible = false };
    readonly StackPanel attachRow = new() { Orientation = Orientation.Horizontal, Spacing = 10, IsVisible = false, Margin = new Thickness(0, 7, 0, 0) };
    readonly Panel chipRow = new DockPanel();
    SessionInfo? session;
    /// 发到群里（群聊页）：没有停止键、权限模式那排
    readonly ComposeGroup? group;
    /// 群聊页的输入栏：发给谁（成员面板里「@ 这位成员」改它）
    public ComposeGroup? Group => group;
    /// 工单对话（12-06 反馈：工单窗口的输入栏「尺寸，按钮样式，和全局不一样，要保持一致」，同 Mac 的 MacComposer desk）：
    /// 以客服身份发给提问人；常用语换成接待话术，下面那排放 DeskChips 给的（发图片或文件、语音、发给谁）
    readonly string? deskConv;
    public Func<IEnumerable<Control>>? DeskChips;

    public Action? OnStop, OnMode, OnModel, OnCompact, OnTodos, OnAgents;

    public Composer(string key, ComposeGroup? group = null, string? deskConv = null)
    {
        this.key = key;
        this.group = group;
        this.deskConv = deskConv;
        chat = AppModel.Shared.Chat(key);
        Spacing = Spacing0;
        MaxWidth = 832;
        Margin = new Thickness(24, Spacing0, 24, Edge);
        input = new TextBox
        {
            AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, FontSize = Look.Pt(14), MinHeight = 38, MaxHeight = 132,
            BorderThickness = new Thickness(0), Background = Brushes.Transparent, Padding = new Thickness(12, 9, 12, 9),
            VerticalContentAlignment = VerticalAlignment.Top, Classes = { "plain" },
            Text = AppModel.Shared.Draft(key) ?? "",
        };
        input.TextChanged += (_, _) => { AppModel.Shared.SetDraft(key, input.Text ?? ""); UpdateButtons(); UpdateMention(); };
        input.AddHandler(KeyDownEvent, OnKey, Avalonia.Interactivity.RoutingStrategies.Tunnel);
        input.PasteImages(6, Attach);
        field = new Border { Child = input, CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(0.5) };
        field.Res(Border.BackgroundProperty, "Surface").Res(Border.BorderBrushProperty, "Separator");
        var fieldShadow = new Border { CornerRadius = new CornerRadius(14), Background = Brushes.Transparent, BoxShadow = BoxShadows.Parse("0 2 10 0 #0F000000") };
        var fieldBox = new Panel { Children = { fieldShadow, field } };
        var row = new DockPanel { Margin = new Thickness(0, 0, -IconInset, 0) };
        DockPanel.SetDock(buttons, Dock.Right);
        buttons.Margin = new Thickness(Spacing0 - IconInset, 0, 0, 0);
        row.Children.Add(buttons);
        row.Children.Add(fieldBox);
        Children.Add(mentionRow);
        Children.Add(quickRow);
        Children.Add(attachRow);
        Children.Add(row);
        Children.Add(chipRow);
        DragDrop.SetAllowDrop(this, true);
        AddHandler(DragDrop.DropEvent, OnDrop);
        Update(group is null && deskConv is null ? AppModel.Shared.Session(key) : null);
    }

    public void Focus() => input.Focus();

    /// 语音转好的字接在输入框里（工单对话的「语音输入」）
    public void AppendText(string words)
    {
        input.Text = (input.Text ?? "").Length == 0 ? words : input.Text + words;
        input.CaretIndex = input.Text.Length;
        input.Focus();
    }

    /// 群：末尾在打「@xx」就在上面浮出对得上的成员，选了补全名字、加进收件人
    void UpdateMention()
    {
        var row = group is not null && GroupMention.Query(input.Text ?? "") is string query
            ? GroupMention.Row(group, query, name =>
            {
                input.Text = GroupMention.Apply(input.Text ?? "", name);
                input.CaretIndex = input.Text.Length;
                input.Focus();
                Update(null);   // 下面那排「发给 xx」跟着变
            })
            : null;
        mentionRow.Content = row;
        mentionRow.IsVisible = row is not null;
    }

    /// 自测用：哪个会话 / 群的输入栏；打字后按发送
    internal string TargetKey => key;
    internal void Submit(string text) { input.Text = text; Send(); }
    /// 自测用（步骤 grouptype）：只填字、不发送（看「@」浮出的成员）
    internal void Fill(string text) { input.Text = text; input.CaretIndex = text.Length; }

    bool Enabled => deskConv is not null ? DeskState.Shared.Online : group is not null || (session?.CanReply ?? true);
    /// 能附图：会话都能；群要后台收得了群里的图（老版本只收文字）
    bool CanAttach => group is null || GroupState.MediaSupported;
    bool HasContent => (input.Text ?? "").Trim().Length > 0 || chat.Attachments.Count > 0 || GoalOnly;
    /// 关闭的会话（已进历史）：输入框下面照样一排按钮（ResumeChips），发消息即恢复
    bool Closed => session is null && group is null && deskConv is null;
    /// 关闭的会话设了目标、输入框空着：也能发（恢复时只发 /goal）
    bool GoalOnly => Closed && chat.ResumeTune.Goal is not null;
    IReadOnlyList<string> Phrases => deskConv is not null ? DeskConvPane.PhraseList : AppModel.Shared.QuickReplies;
    bool QuickAvailable => Enabled && Phrases.Count > 0;

    /// 会话状态变了（在忙 / 能不能回复 / 用量……）：重画按钮和下面那排
    public void Update(SessionInfo? s)
    {
        session = s;
        if (s is not null)
        {
            chat.ResumeAgent = s.Agent;
            chat.ResumeOptions = s.AgentOptions;
        }
        else if (Closed && chat.ResumeAgent == "codex" && chat.ResumeOptions is null && !requestedOptions)
            _ = LoadCodexOptions();
        input.IsEnabled = Enabled;
        input.Watermark = deskConv is not null ? (DeskState.Shared.Online ? L("以客服身份回复") : L("客服不在线"))
            : group is not null
            ? (GroupState.Shared.Group(group.Id) is { Live: false } ? L("发消息，恢复成员会话接着协作") : L("在群里发消息，成员都会收到"))
            : s is null ? L("发送消息即可继续对话") : s.CanReply ? L("发消息给 %@", s.Speaker) : s.ReadOnlyNote;
        UpdateButtons();
        UpdateChips();
        UpdateQuick();
        UpdateAttachments();
    }

    bool requestedOptions;

    async Task LoadCodexOptions()
    {
        requestedOptions = true;
        try
        {
            var reply = await AppModel.Shared.Api.GetSlow("/api/launchable", new Dictionary<string, string> { ["sourceId"] = key.Split('#')[0] });
            var row = reply.Arr("agents").Items().FirstOrDefault(n => n.Str("id") == "codex");
            if (!Closed || chat.ResumeAgent != "codex") return;
            chat.ResumeOptions = AgentOptions.Parse(row.Get("options"));
            UpdateChips();
        }
        catch (Exception) { } // 电脑暂时不可用时仍可按默认值恢复
    }

    void UpdateButtons()
    {
        buttons.Children.Clear();
        if (session is { IsBusy: true, CanReply: true })
            buttons.Children.Add(new CircleGlyph(true, () => OnStop?.Invoke(), "Red").Tip(session.IsClaude ? L("中断 Claude（等同于在 VS Code 中按 Esc）") : L("中断 %@", session.Speaker)));
        if (HasContent)
        {
            var send = new Tap(Ui.Text(L("发送"), 14, FontWeight.SemiBold, "White"), Send, 14) { Height = 38, Padding = new Thickness(16, 0), Margin = new Thickness(IconInset, 0) };
            send.Keys("Action", "Action");
            send.Child!.HorizontalAlignment = HorizontalAlignment.Center;
            buttons.Children.Add(send);
        }
        else buttons.Children.Add(new CircleGlyph(false, Pick, "Text2").Tip(L("发送图片")));
        UpdateQuick();
    }

    /// 输入框下面那排：权限模式、模型、上下文……；最右边「⌃」展开 / 收起常用语
    /// 上一次画这排时用到的东西（见 UpdateChips）
    string? chipsSignature;

    void UpdateChips()
    {
        // 在跑的会话：这排用到的东西没变就不重画。会话状态每一两秒就来一次（更新时间、在做什么），以前每次都整排重建，
        // 6 列同时有输出时占界面线程一成（12-14 取样）；重建还会把横着滚过的这排滚回开头
        var signature = session is { CanReply: true } s0 && group is null && deskConv is null
            ? string.Join("|", s0.Caps, s0.Agent, s0.EntryPoint, s0.Usage?.Model, s0.Usage?.Percent, s0.Goal?.Running, s0.Goal?.State, s0.Speaker, s0.Subagents,
                PermissionMode.Badge(key), ModelLabel.Parts(key),
                chat.Todos.Count, chat.Todos.Count(t => t.Str("status") == "completed"), QuickAvailable, chat.QuickRepliesShown, Lang.Current)
            : null;
        if (signature is not null && signature == chipsSignature && chipRow.Children.Count > 0) return;
        chipsSignature = signature;
        chipRow.Children.Clear();
        if (!(session?.CanReply ?? false) && group is null && deskConv is null && !Closed && !QuickAvailable) { chipRow.IsVisible = false; return; }
        chipRow.IsVisible = true;
        if (QuickAvailable)
        {
            var shown = chat.QuickRepliesShown;
            var toggle = new Tap(Ui.Sym(shown ? "chevron.down" : "chevron.up", 11, shown ? "Accent" : "Text").HAlign(HorizontalAlignment.Center), () =>
            {
                chat.QuickRepliesShown = !chat.QuickRepliesShown;
                UpdateChips();
                UpdateQuick();
            }, 14) { Width = 28, Height = 28, Margin = new Thickness(Spacing0, 0, 0, 0) };
            toggle.Keys(shown ? "Tile" : "Field", "Fill12");
            toggle.Tip(shown ? L("收起常用语") : L("常用语"));
            DockPanel.SetDock(toggle, Dock.Right);
            chipRow.Children.Add(toggle);
        }
        if (deskConv is not null)
        {
            var chips = new StackPanel { Orientation = Orientation.Horizontal, Spacing = Spacing0 };
            foreach (var c in DeskChips?.Invoke() ?? []) chips.Children.Add(c);
            chipRow.Children.Add(FilterBar.WheelScroll(new ScrollViewer { Content = chips, HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled }));
        }
        else if (group is not null) chipRow.Children.Add(RecipientsChip(group));
        else if (Closed)
        {
            // 关闭的会话：权限模式、模型和思考等级、目标（同在跑的会话那排，发消息恢复时带上）
            var chips = new StackPanel { Orientation = Orientation.Horizontal, Spacing = Spacing0 };
            foreach (var c in ResumeChips.Make(key, chat, () => { UpdateChips(); UpdateButtons(); }, () => input.Text ?? "", () => input.Text = "")) chips.Children.Add(c);
            chipRow.Children.Add(FilterBar.WheelScroll(new ScrollViewer { Content = chips, HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled }));
        }
        else if (session is { CanReply: true } s)
        {
            // 上方给终端按钮的角标留地方：横着滚的一排会裁掉超出自己的部分，内容往下挪、整排再往上提回来
            var chips = new StackPanel { Orientation = Orientation.Horizontal, Spacing = Spacing0, Margin = new Thickness(0, 6, 6, 0) };
            foreach (var c in SessionChips.Make(key, s, chat, OnMode, OnModel, OnCompact, OnTodos, OnAgents)) chips.Children.Add(c);
            chipRow.Children.Add(FilterBar.WheelScroll(new ScrollViewer { Content = chips, Margin = new Thickness(0, -6, 0, 0), HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled }));
        }
    }

    /// 群：「发给全部成员 ⌄」，点开勾选只发给哪几个成员（同会话那排的小按钮）
    Control RecipientsChip(ComposeGroup target)
    {
        var info = GroupState.Shared.Group(target.Id);
        var picked = info?.Members.Where(m => target.Recipients.Contains(m.Key)).Select(m => info.Label(m)).ToList() ?? [];
        // 有负责人的群：不选时默认只发给负责人，「全部成员」要点一下
        var hasLead = GroupState.RolesSupported && info?.Lead is string leadKey && info.Member(leadKey) is not null;
        var everyone = target.Recipients.Contains(ComposeGroup.Everyone) || (!hasLead && picked.Count == 0);
        var steer = picked.Count > 0 && target.Recipients.Contains(ComposeGroup.Steer);
        var icon = Ui.Sym(steer ? "hand.raised" : picked.Count == 0 ? "person.2" : "person", 11, picked.Count == 0 ? "Text" : "Accent");
        icon.FontWeight = FontWeight.SemiBold;
        var label = Ui.Text(everyone ? L("发给全部成员") : picked.Count == 0 ? L("发给负责人")
            : steer ? L("打断并纠偏 %@", string.Join(L("、"), picked)) : L("只发给 %@", string.Join(L("、"), picked)), 11.5, color: picked.Count == 0 ? "Text" : "Accent");
        var content = Ui.H(4, icon, label.Shrink(), Ui.Sym("chevron.down", 9, picked.Count == 0 ? "Text" : "Accent"));
        if (picked.Count == 0) content.Opacity = 0.75;
        content.VerticalAlignment = VerticalAlignment.Center;
        var chip = new Tap(content, null, 14) { Height = 28, Padding = new Thickness(9, 0), HorizontalAlignment = HorizontalAlignment.Left, MaxWidth = 420 };
        chip.Keys("Field", "Fill12");
        chip.Menu(() =>
        {
            var now = GroupState.Shared.Group(target.Id);
            var members = now?.Roster.ToList() ?? [];
            void Changed() => UpdateChips();
            var none = !members.Any(m => target.Recipients.Contains(m.Key));
            var all = target.Recipients.Contains(ComposeGroup.Everyone) || (!hasLead && none);
            return [
                .. hasLead ? [(Control)Ui.Item(L("负责人（默认）"), () => { target.Recipients.Clear(); Changed(); }, check: none && !all ? "checkmark" : null)] : Array.Empty<Control>(),
                Ui.Item(L("全部成员"), () => { target.Recipients.Clear(); if (hasLead) target.Recipients.Add(ComposeGroup.Everyone); Changed(); }, check: all ? "checkmark" : null),
                Ui.Divider(),
                .. members.Select(m => (Control)Ui.Item(now!.Label(m), () =>
                {
                    target.Recipients.Remove(ComposeGroup.Everyone);
                    if (!target.Recipients.Remove(m.Key)) target.Recipients.Add(m.Key);
                    Changed();
                }, check: target.Recipients.Contains(m.Key) ? "checkmark" : null)),
                // 打断并纠偏：点了名的成员先停下手上的事（等确认的等于拒绝），再收到这句话，并被提醒先查现状
                .. ComposeGroup.SteerSupported && !none ? [Ui.Divider(), (Control)Ui.Item(L("打断并纠偏"), () =>
                {
                    if (!target.Recipients.Remove(ComposeGroup.Steer)) target.Recipients.Add(ComposeGroup.Steer);
                    Changed();
                }, check: target.Recipients.Contains(ComposeGroup.Steer) ? "checkmark" : null)] : Array.Empty<Control>(),
            ];
        });
        chip.Click = () => chip.OpenMenu();
        chip.Tip(L("选择发给哪些成员"));
        return chip;
    }

    /// 发一段字（常用语、发送键）：会话、群
    void SendText(string text, IReadOnlyList<ComposeAttachment> images)
    {
        if (deskConv is not null)
        {
            foreach (var image in images) DeskState.Shared.SendFile(deskConv, image.Name, image.Data);
            if (text.Length > 0) DeskState.Shared.Say(deskConv, text);
            return;
        }
        if (group is null) { AppModel.Shared.Send(key, text, images); return; }
        var target = group;
        // 有负责人的群：不点名时只发给负责人（由它拆任务、派活）；选了「全部成员」才发给所有人
        var lead = GroupState.RolesSupported ? GroupState.Shared.Group(target.Id)?.Lead : null;
        var steer = target.Recipients.Remove(ComposeGroup.Steer);   // 纠偏只管这一句
        if (steer) UpdateChips();
        var picked = target.Recipients.ToList();
        steer = steer && picked.Count > 0 && !picked.Contains(ComposeGroup.Everyone);
        var to = target.Recipients.Contains(ComposeGroup.Everyone) ? null
            : picked.Count > 0 ? picked : lead is not null ? new List<string> { lead } : null;
        _ = SendToGroup(target, text, to, images, steer);
    }

    async Task SendToGroup(ComposeGroup target, string text, List<string>? to, IReadOnlyList<ComposeAttachment> images, bool steer = false)
    {
        // 没发出去：把字放回输入框（输入框这时还空着的话）
        if (!await GroupState.Shared.Send(target.Id, text, to, images, steer) && text.Length > 0 && (input.Text ?? "").Length == 0) input.Text = text;
    }

    /// 常用语：点一下直接发，右键放进输入框；最后一个铅笔去编辑
    void UpdateQuick()
    {
        var show = chat.QuickRepliesShown && QuickAvailable && !HasContent && !(session?.IsWaiting ?? false);
        quickRow.IsVisible = show;
        if (!show) return;
        quickRow.Children.Clear();
        var wrap = new WrapPanel();
        foreach (var phrase in Phrases)
        {
            var text = phrase;
            var chip = new Tap(Ui.Text(text, 13).Pad(12, 0), () => SendText(text, []), 15) { Height = 30, MaxWidth = 360, Margin = new Thickness(0, 0, Spacing0, Spacing0) };
            chip.Keys("Field", "Fill10");
            chip.Child!.VerticalAlignment = VerticalAlignment.Center;
            chip.Menu(() => [Ui.Item(L("放进输入框"), () => { input.Text = text; input.CaretIndex = text.Length; input.Focus(); })]);
            wrap.Children.Add(chip);
        }
        var edit = new Tap(Ui.Sym("pencil", 12, "Text3").Pad(12, 0), () => SettingsWindow.Open("phrases"), 15) { Height = 30, Margin = new Thickness(0, 0, Spacing0, Spacing0) };
        edit.Keys("Field", "Fill10");
        edit.Child!.VerticalAlignment = VerticalAlignment.Center;
        edit.Tip(L("编辑快捷短语"));
        if (deskConv is null) wrap.Children.Add(edit);
        quickRow.Children.Add(wrap);
    }

    void UpdateAttachments()
    {
        attachRow.Children.Clear();
        attachRow.IsVisible = chat.Attachments.Count > 0;
        foreach (var item in chat.Attachments.ToList())
        {
            var cell = new Panel { Width = 96, Height = 96 };
            try
            {
                using var s = new MemoryStream(item.Preview);
                cell.Children.Add(new Image { Source = new Bitmap(s), Stretch = Stretch.UniformToFill, Width = 96, Height = 96 }.Clip(10)
                    .ZoomOnClick(() => chat.Attachments.Select(a => a.Data).ToList(), () => Math.Max(0, chat.Attachments.IndexOf(item))));
            }
            catch (Exception) { }
            var x = Ui.Sym("xmark", 10, "White");
            x.FontWeight = FontWeight.Bold;
            x.HorizontalAlignment = HorizontalAlignment.Center;
            var remove = new Tap(x, () => { chat.Attachments.Remove(item); UpdateAttachments(); UpdateButtons(); }, 11)
            {
                Width = 22, Height = 22, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
                RenderTransform = new TranslateTransform(7, -7), Background = new SolidColorBrush(Color.FromArgb(184, 0, 0, 0)),
            };
            remove.Normal = "Transparent";
            cell.Children.Add(remove);
            attachRow.Children.Add(cell);
        }
    }

    void OnKey(object? sender, KeyEventArgs e)
    {
        // 回车发送、Shift+回车换行（输入法还在组字时回车先交给输入法上屏，不会走到这里）
        if (e.Key == Key.Enter && !e.KeyModifiers.HasFlag(KeyModifiers.Shift) && !e.KeyModifiers.HasFlag(KeyModifiers.Control))
        {
            e.Handled = true;
            Send();
        }
    }

    void OnDrop(object? sender, DragEventArgs e)
    {
        if (e.Data.GetFiles() is { } files)
        {
            var list = new List<byte[]>();
            foreach (var f in files.OfType<IStorageFile>().Take(6))
                if (f.TryGetLocalPath() is string path && IsImage(path)) list.Add(File.ReadAllBytes(path));
            Attach(list);
        }
    }

    static bool IsImage(string path) => new[] { ".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".heic" }.Contains(Path.GetExtension(path).ToLowerInvariant());

    async void Pick()
    {
        if (!CanAttach) { AppModel.Shared.Flash(L("电脑端的 Kiteline 版本较旧，群里暂不能发图片，请更新")); return; }
        if (!Enabled || TopLevel.GetTopLevel(this)?.StorageProvider is not { } storage) return;
        var files = await storage.OpenFilePickerAsync(new FilePickerOpenOptions { AllowMultiple = true, Title = L("发送图片"), FileTypeFilter = [FilePickerFileTypes.ImageAll] });
        Attach(files.Select(f => f.TryGetLocalPath()).Where(p => p is not null).Select(p => File.ReadAllBytes(p!)).ToList());
    }

    /// 压成 JPEG 加进要发的图，一次最多 6 张（同 Mac 版 MacComposer.attach）
    public void Attach(IReadOnlyList<byte[]> list)
    {
        if (!CanAttach && list.Count > 0) { AppModel.Shared.Flash(L("电脑端的 Kiteline 版本较旧，群里暂不能发图片，请更新")); return; }
        foreach (var data in list.Take(Math.Max(0, 6 - chat.Attachments.Count)))
            if (ImagePrep.Prepare(data) is { } prepared)
                chat.Attachments.Add(new ComposeAttachment(Guid.NewGuid().ToString(), $"image-{chat.Attachments.Count + 1}.jpg", prepared.Jpeg, prepared.Preview));
        UpdateAttachments();
        UpdateButtons();
        input.Focus();
    }

    /// 空着输入框按回车发排队的第一条：等电脑回应前不重复发
    bool jumping;

    async Task Jump(string qid)
    {
        jumping = true;
        try { await AppModel.Shared.QueueAction(key, qid, "now"); }
        finally { jumping = false; }
    }

    void Send()
    {
        var text = (input.Text ?? "").Trim();
        if (!Enabled) return;
        if (text.Length == 0 && chat.Attachments.Count == 0 && !GoalOnly)
        {
            // 空着输入框按回车：有排队的消息就把最前面一条马上发出去（强插），再按再发下一条；没有排队的什么也不做（同 iOS）
            // 还在发往电脑的那条（Sending）跳过：它还没进电脑的队列，强插只会回「已发给 Claude」（12-01）
            if (group is null && deskConv is null && !jumping && chat.QueueRows(session).FirstOrDefault(r => !r.Sending) is { } first) _ = Jump(first.Id);
            return;
        }
        if (chat.Quote is string quote) { text = string.Join("\n", quote.Split('\n').Select(l => "> " + l)) + "\n\n" + text; chat.Quote = null; }
        SendText(text, chat.Attachments.ToList());
        input.Text = "";
        AppModel.Shared.SetDraft(key, "");
        chat.Attachments.Clear();
        UpdateAttachments();
        UpdateButtons();
        if (Closed) UpdateChips();   // 恢复时带上的设置已清掉：那排回到默认
    }
}

/// 输入栏发到群里（同 iOS / Mac 版 ComposeGroup）：发给哪几个成员（空 = 全部）；草稿、附图记在 @group:<群 id> 上
public sealed class ComposeGroup(string id)
{
    public string Id { get; } = id;
    public HashSet<string> Recipients { get; } = [];
    public string Key => MainModel.GroupPrefix + Id;
    /// Recipients 里放这个 = 明确要发给全部成员（有负责人的群，不选时默认只发给负责人）
    public const string Everyone = "*";
    /// Recipients 里放这个 = 打断并纠偏：先停下点名的成员手上的事，再把这句话送进去（只在点了名时有效）
    public const string Steer = "!steer";
    public static bool SteerSupported => AppModel.Shared.Features.Contains("groupSteer");
}

/// 细线圆圈里一个方块（停止）或加号（同 Mac 版 CircleGlyph）：圈 30，占位 34×38
public sealed class CircleGlyph : Tap
{
    public CircleGlyph(bool stop, Action action, string color) : base(new Art(stop, color), action, 0)
    {
        Width = 34;
        Height = 38;
        Keys("Transparent", "Transparent");
    }

    sealed class Art(bool stop, string color) : Control
    {
        public override void Render(DrawingContext context)
        {
            var brush = Palette.Get(color);
            var c = new Point(Bounds.Width / 2, Bounds.Height / 2);
            context.DrawEllipse(null, new Pen(brush, 1.6), c, 14.2, 14.2);
            if (stop) context.DrawRectangle(brush, null, new Rect(c.X - 5, c.Y - 5, 10, 10), 2, 2);
            else
            {
                var pen = new Pen(brush, 1.8, lineCap: PenLineCap.Round);
                context.DrawLine(pen, new Point(c.X, c.Y - 6), new Point(c.X, c.Y + 6));
                context.DrawLine(pen, new Point(c.X - 6, c.Y), new Point(c.X + 6, c.Y));
            }
        }
    }
}

/// 输入框下面那排小按钮（同 Mac 版 SessionChips）：权限模式、模型和思考等级、上下文、任务清单进度、派过的子 agent
public static class SessionChips
{
    public static IEnumerable<Control> Make(string key, SessionInfo s, ChatStore chat, Action? onMode, Action? onModel, Action? onCompact, Action? onTodos, Action? onAgents)
    {
        // 权限模式、换模型、压缩、子 agent：后台说这个 agent 有才给（caps）
        if (s.Can("mode"))
        {
            var mode = PermissionMode.Badge(key);
            yield return Chip(mode.Symbol, mode.Name, onMode);
        }
        if (s.Can("model"))
        {
            var (name, effort) = ModelLabel.Parts(key);
            var label = Ui.H(4, Ui.Text(name, 11.5, color: "Text").Opacity(0.75), effort is null ? null : Ui.Text(effort, 11.5, color: "Text2"));
            yield return Pill(label, onModel);
        }
        if (!s.Can("mode") && !s.Can("model"))
        {
            if (s.Agent == "codex" && s.AgentOptions is { } options)
            {
                var origin = s.EntryPoint switch { "codex-vscode" => "VS Code", "codex-desktop" => L("Codex 桌面版"), _ => L("Codex 终端") };
                void Explain() => _ = CodexOptions(s, origin);
                if (options.Mode is { } mode) yield return Chip(CodexMode.Symbol(mode), CodexMode.Title(mode), Explain);
                var (name, effort) = ModelLabel.Parts(key);
                if (s.Can("codex-terminal")) yield return Chip("terminal", L("转到终端"), () => _ = MoveCodex(s));
                yield return Chip("lock", origin + " · " + name + (effort is null ? "" : " · " + effort), Explain);
            }
            else
                yield return Pill(Ui.H(5, new AgentGlyph(s.Agent, 12, "Text"), Ui.Text(s.Usage?.Model ?? Agents.Info(s.Agent).Name, 11.5, color: "Text").Opacity(0.75)), null);
        }
        if (s.Usage?.Percent is int percent)
            // 电脑端能给上下文构成的：点开看被什么占着（压缩按钮在里面）；老版本电脑端照旧直接问要不要压缩
            yield return Pill(Ui.H(4, new ContextRing(percent), Ui.Text($"{percent}%", 11.5, color: "Text2").Digits()),
                s.Can("context") ? () => ContextSheet.Show(key) : s.Can("compact") ? onCompact : null);
        // 目标（/goal）：没设时点开写一个，设了的显示进行中 / 暂停（会话支持才有）
        if (s.Can("goal") && s.CanReply)
        {
            var goal = s.Goal is { Running: true } g ? g : null;
            var (fg, fill, _) = goal is null ? ("Text", "Field", "") : GoalText.Tint(goal.State);
            var icon = Ui.Sym(GoalText.Symbol(goal?.State ?? "active"), 11, fg);
            icon.FontWeight = FontWeight.SemiBold;
            var label = Ui.H(4, icon, Ui.Text(goal is null ? L("目标") : GoalText.Label(goal.State), 11.5, color: fg));
            var chip = (Tap)Pill(goal is null ? label.Opacity(0.75) : label, () => GoalSheet.Open(key));
            if (goal is not null) chip.Keys(fill, fill);
            yield return chip.Tip(L("设定目标：%@ 围绕目标持续工作，确认达成才停", s.Speaker));
        }
        var todos = chat.Todos;
        var done = todos.Count(t => t.Str("status") == "completed");
        if (todos.Count > 0 && done < todos.Count) yield return Chip("checklist", L("任务 %@/%@", done, todos.Count), onTodos);
        if (s.Subagents > 0 && s.Can("subagents")) yield return Chip("point.3.connected.trianglepath.dotted", L("子 agent %@", s.Subagents), onAgents);
        // 会话里的终端（开在会话所在的电脑上）：点开从底下升起终端面板，角标是开着几个
        if (s.Can("term")) yield return new Terminal.TerminalChip(s, chat);
    }

    static async Task MoveCodex(SessionInfo session)
    {
        var model = AppModel.Shared;
        if (session.Activity != "idle" || session.Queue?.Count > 0)
        {
            model.Flash(L("请等当前任务和排队消息处理完再转到终端"));
            return;
        }
        if (!await Dialogs.Confirm(L("确认后，请在 25 秒内退出 VS Code 中的这条会话。Kiteline 会在原电脑的终端继续同一条对话，保留历史记录。"),
            L("转到终端"), title: L("转到终端"))) return;
        try
        {
            await model.Api.Post("/api/hosted/move", new Dictionary<string, object> { ["codexTerminal"] = true },
                new Dictionary<string, string> { ["key"] = session.Key });
            model.Flash(L("已转到终端"));
        }
        catch (Exception ex) { model.Flash(ex.Message); }
    }

    static async Task CodexOptions(SessionInfo session, string origin)
    {
        var model = AppModel.Shared;
        var message = L("请在%@中更改权限、模型和思考强度或设置目标。", origin);
        if (!session.Can("codex-fork") || session.Cwd is null) { model.Flash(message); return; }
        if (!await Dialogs.Confirm(message + L("也可以在 Kiteline 创建独立副本，保留对话记录，从只读权限开始。原会话不受影响。"),
            L("创建后台副本"), title: L("在%@中管理此会话", origin))) return;
        try
        {
            await model.Api.Post("/api/new-session", new System.Text.Json.Nodes.JsonObject
            {
                ["sourceId"] = session.SourceId, ["cwd"] = session.Cwd, ["agent"] = "codex",
                ["codexFork"] = session.Key, ["submit"] = false, ["cid"] = Guid.NewGuid().ToString()
            });
            model.Flash(L("已请求创建后台副本，请在会话列表中查看"));
        }
        catch (Exception ex) { model.Flash(ex.Message); }
    }

    static Control Chip(string symbol, string text, Action? action)
    {
        var icon = Ui.Sym(symbol, 11, "Text");
        icon.FontWeight = FontWeight.SemiBold;
        return Pill(Ui.H(4, icon, Ui.Text(text, 11.5, color: "Text")).Opacity(0.75), action);
    }

    static Control Pill(Control content, Action? action)
    {
        var tap = new Tap(content, action, 14) { Height = 28, Padding = new Thickness(9, 0) };
        tap.Keys("Field", action is null ? "Field" : "Fill12");
        content.VerticalAlignment = VerticalAlignment.Center;
        if (action is null) tap.Cursor = Cursor.Default;
        return tap;
    }
}

/// 上下文占用的小圆环：90% 以上红、70% 以上橙，其余绿（同 Mac 版 ContextRing）
public sealed class ContextRing : Control
{
    readonly int percent;
    public ContextRing(int percent) { this.percent = percent; Width = 13; Height = 13; VerticalAlignment = VerticalAlignment.Center; }

    public override void Render(DrawingContext context)
    {
        var rect = new Rect(1.25, 1.25, 10.5, 10.5);
        context.DrawEllipse(null, new Pen(Palette.Get("Fill12"), 2.5), rect);
        var ratio = Math.Min(percent, 100) / 100.0;
        if (ratio <= 0) return;
        var color = percent >= 90 ? Palette.Get("Removed") : percent >= 70 ? Palette.Get("Orange") : Palette.Get("Added");
        var g = new StreamGeometry();
        using (var ctx = g.Open())
        {
            var c = rect.Center; var r = rect.Width / 2;
            var start = -Math.PI / 2; var end = start + Math.PI * 2 * Math.Min(ratio, 0.999);
            ctx.BeginFigure(new Point(c.X + r * Math.Cos(start), c.Y + r * Math.Sin(start)), false);
            ctx.ArcTo(new Point(c.X + r * Math.Cos(end), c.Y + r * Math.Sin(end)), new Size(r, r), 0, ratio > 0.5, SweepDirection.Clockwise);
            ctx.EndFigure(false);
        }
        context.DrawGeometry(null, new Pen(color, 2.5, lineCap: PenLineCap.Round), g);
    }
}

/// 关闭的会话（已进历史、还没恢复）输入框下面那排（同 iOS / Mac 版 ResumeChips，12-05 反馈：和在跑的会话一样有这排，只是输入框里的提示不同）：
/// 权限模式、模型和思考等级、目标。选的记在 ChatStore.ResumeTune，发消息恢复会话时带上（见 AppModel.Send）
public static class ResumeChips
{
    public static IEnumerable<Control> Make(string key, ChatStore chat, Action changed, Func<string> draft, Action clearDraft)
    {
        var tune = chat.ResumeTune;
        void Set(ResumeTune next) { chat.ResumeTune = next; changed(); }

        if (chat.ResumeAgent == "codex")
        {
            var choices = chat.ResumeOptions ?? new AgentOptions(null, null, null, false, [], CodexMode.All);
            var mode = Chip(Ui.H(4, Ui.Sym(CodexMode.Symbol(tune.Mode), 11, "Text"), Ui.Text(CodexMode.Title(tune.Mode), 11.5)), 0.75);
            mode.Menu(() => [
                Ui.Item(L("默认模式"), () => Set(tune with { Mode = null }), check: tune.Mode is null ? "" : null),
                .. choices.Modes.Select(m => (Control)Ui.Item(CodexMode.Title(m), () => Set(tune with { Mode = m }), check: tune.Mode == m ? "" : null))
            ]);
            mode.Click = () => mode.OpenMenu();
            yield return mode;

            var name = tune.Model is null ? L("默认模型") : choices.Name(tune.Model);
            var model = Chip(Ui.Text(name + (tune.Effort is string level ? " · " + Effort.Name(level) : ""), 11.5), 0.75);
            IReadOnlyList<string> Levels(string? id) => choices.EffortsOf(id ?? choices.Models.FirstOrDefault().Id);
            void Pick(string? id) => Set(tune with { Model = id, Effort = tune.Effort is string e && Levels(id).Contains(e) ? e : null });
            model.Menu(() => [
                Ui.Item(L("默认模型"), () => Pick(null), check: tune.Model is null ? "" : null),
                .. choices.Models.Select(m => (Control)Ui.Item(m.Name, () => Pick(m.Id), check: tune.Model == m.Id ? "" : null)),
                Ui.Divider(),
                Ui.Submenu(L("思考强度"), new string?[] { null }.Concat(Levels(tune.Model)).Select(e =>
                    (Control)Ui.Item(e is null ? L("自动") : Effort.Name(e), () => Set(tune with { Effort = e }), check: tune.Effort == e ? "" : null)))
            ]);
            model.Click = () => model.OpenMenu();
            yield return model;
        }
        else if (chat.ResumeAgent == Agents.DefaultId)
        {
            var mode = tune.Mode is string id ? PermissionMode.Cycle.FirstOrDefault(m => m.Id == id) : null;
            var modeChip = Chip(Ui.H(4, Ui.Sym(mode?.Symbol ?? "shield", 11, "Text"), Ui.Text(mode?.Name ?? L("默认模式"), 11.5)), 0.75);
            modeChip.Menu(() => [
                Ui.Item(L("默认模式"), () => Set(chat.ResumeTune with { Mode = null }), check: chat.ResumeTune.Mode is null ? "" : null),
                Ui.Divider(),
                .. PermissionMode.Cycle.Select(m => (Control)Ui.Item(m.Name, () => Set(chat.ResumeTune with { Mode = m.Id }), check: chat.ResumeTune.Mode == m.Id ? "" : null)),
            ]);
            modeChip.Click = () => modeChip.OpenMenu();
            modeChip.Tip(L("发送消息恢复此会话时即使用所选模式。"));
            yield return modeChip;

            var effort = new[] { tune.Effort is string e ? Effort.Name(e) : null, tune.Ultracode ? "Ultracode" : null }.OfType<string>().ToList();
            var modelChip = Chip(Ui.H(4, Ui.Text(tune.Model is string mid ? Tools.ModelName(mid) : L("默认模型"), 11.5),
                effort.Count > 0 ? Ui.Text(string.Join(" · ", effort), 11.5, color: "Text2") : null), 0.75);
            modelChip.Menu(() =>
            {
                var now = chat.ResumeTune;
                var models = ChatSheets.ModelChoices(now.Model, AppModel.Shared.Sessions.Select(s => s.Usage?.Model).OfType<string>());
                return [
                    Ui.Item(L("默认模型"), () => Set(chat.ResumeTune with { Model = null }), check: now.Model is null ? "" : null),
                    .. models.Select(m => (Control)Ui.Item(m.Name, () => Set(chat.ResumeTune with { Model = m.Id }), check: now.Model == m.Id ? "" : null)),
                    Ui.Divider(),
                    Ui.Submenu(L("思考等级"), Effort.Levels.Select(l => (Control)Ui.Item(L(l.Name),
                        () => Set(chat.ResumeTune with { Effort = l.Id == "auto" ? null : l.Id }), check: (now.Effort ?? "auto") == l.Id ? "" : null))),
                    Ui.Item("Ultracode", () => Set(chat.ResumeTune with { Ultracode = !chat.ResumeTune.Ultracode }), check: now.Ultracode ? "" : null),
                ];
            });
            modelChip.Click = () => modelChip.OpenMenu();
            modelChip.Tip(L("发送消息恢复此会话时即使用所选模型和思考等级，仅作用于此会话。"));
            yield return modelChip;
        }

        var goalChip = Chip(Ui.H(4, Ui.Sym("flag", 11, tune.Goal is null ? "Text" : "Accent"),
            Ui.Text(tune.Goal is null ? L("目标") : L("已设目标"), 11.5, color: tune.Goal is null ? "Text" : "Accent")), tune.Goal is null ? 0.75 : 1);
        goalChip.Click = () => GoalEditor(chat, Set, draft, clearDraft);
        yield return goalChip;
    }

    static Tap Chip(Control content, double opacity)
    {
        content.Opacity = opacity;
        content.VerticalAlignment = VerticalAlignment.Center;
        var chip = new Tap(content, null, 14) { Height = 28, Padding = new Thickness(9, 0), HorizontalAlignment = HorizontalAlignment.Left };
        chip.Keys("Field", "Fill12");
        return chip;
    }

    /// 写目标（同 iOS / Mac 版 DraftGoalSheet）：恢复此会话时第一句发 /goal；输入框里写着字、还没设目标时拿它当底稿，设好后清掉输入框
    static void GoalEditor(ChatStore chat, Action<ResumeTune> set, Func<string> draft, Action clearDraft)
    {
        NavSheet.Open(L("目标"), sheet =>
        {
            var typed = draft().Trim();
            var fromDraft = chat.ResumeTune.Goal is null && typed.Length > 0;
            var input = new TextBox
            {
                AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 110, MaxHeight = 260, FontSize = Look.Pt(14),
                Padding = new Thickness(10, 8), Background = Brushes.Transparent, BorderThickness = new Thickness(0),
                Watermark = L("例如：把登录模块的单元测试全部跑通，并修复发现的问题"), Text = chat.ResumeTune.Goal ?? (fromDraft ? typed : ""),
            };
            input.Classes.Add("plain");
            var field = new Border { CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(0.5), Child = input }
                .Res(Border.BackgroundProperty, "Surface").Res(Border.BorderBrushProperty, "Separator");
            Tap? ok = null;
            void Changed()
            {
                if (ok is null) return;
                ok.IsEnabled = (input.Text ?? "").Trim().Length > 0;
                ok.Opacity = ok.IsEnabled ? 1 : 0.4;
            }
            ok = Form.Button(L("设为目标"), () =>
            {
                var text = (input.Text ?? "").Trim();
                if (text.Length == 0) return;
                set(chat.ResumeTune with { Goal = text.Length > 4000 ? text[..4000] : text });
                if (fromDraft && text == typed) clearDraft();
                sheet.Close();
            }, prominent: true);
            input.TextChanged += (_, _) => Changed();
            Changed();
            Avalonia.Threading.Dispatcher.UIThread.Post(() => input.Focus(), Avalonia.Threading.DispatcherPriority.Background);
            var stack = new StackPanel { Spacing = 8, Margin = new Thickness(14, 4, 14, 16) };
            stack.Children.Add(field);
            stack.Children.Add(ChatSheets.Note(L("恢复此会话时第一句发送 /goal，Claude 围绕目标持续工作，确认达成才停；输入框中的内容随后发送。")));
            var clear = chat.ResumeTune.Goal is null ? null : Form.Button(L("清除目标"), () => { set(chat.ResumeTune with { Goal = null }); sheet.Close(); });
            stack.Children.Add(Ui.H(8, clear, new Spacer(), ok));
            return NavSheet.Scroll(stack);
        }, 540, 420);
    }
}

/// 权限模式（同 iOS / Mac 版 PermissionMode）
public sealed record PermissionMode(string Id, string Title, string Detail, string Symbol)
{
    public static readonly PermissionMode Manual = new("default", "手动", "每次修改文件前均需确认", "hand.raised");
    public static readonly PermissionMode AcceptEdits = new("acceptEdits", "自动接受编辑", "修改文件无需确认，其他操作照常确认", "chevron.left.forwardslash.chevron.right");
    public static readonly PermissionMode Plan = new("plan", "计划", "先分析代码并制定计划，经你批准后再执行", "list.bullet.clipboard");
    public static readonly PermissionMode Auto = new("auto", "自动", "通过安全检查的操作自动放行，存在风险的操作需要确认", "bolt");
    /// ⇧Tab 的顺序（和 VS Code 里模式菜单的顺序一样）
    public static readonly PermissionMode[] Cycle = [Manual, AcceptEdits, Plan, Auto];

    public string Name => L(Title);

    /// 对话记录里的值；没记过当作手动；跳过所有确认的模式不在 ⇧Tab 里，返回 null
    public static PermissionMode? From(string? raw) => raw is null ? Manual : Cycle.FirstOrDefault(m => m.Id == raw);

    /// 会话现在是哪个模式：刚切过、Claude Code 还没在记录里写下新模式时，先按切过去的算
    /// 菜单、输入框下面那颗按钮上的模式：Codex 显示它的四档，Claude Code 显示 ⇧Tab 那几档（null = 跳过所有确认）
    public static (string Symbol, string Name) Badge(string key)
    {
        if (AppModel.Shared.Session(key)?.AgentOptions is not null)
        {
            var mode = AgentCurrent(key);
            return (CodexMode.Symbol(mode), CodexMode.Title(mode));
        }
        var current = Current(key);
        return (current?.Symbol ?? "exclamationmark.shield", current?.Name ?? L("跳过确认"));
    }

    /// Codex 现在的权限模式：刚切过、后台还没报出来时按切过去的算
    public static string? AgentCurrent(string key)
    {
        var server = AppModel.Shared.Session(key)?.AgentOptions?.Mode;
        var chat = AppModel.Shared.Chat(key);
        return chat.AgentModeOverride is { } o && o.Baseline == server ? o.Mode : server;
    }

    public static PermissionMode? Current(string key)
    {
        var server = AppModel.Shared.Session(key)?.PermissionMode;
        var chat = AppModel.Shared.Chat(key);
        if (chat.ModeOverride is { } o && o.Baseline == server) return From(o.Mode);
        return From(server);
    }
}

/// 模型和思考等级的标签（同 Mac 版 ModelLabel）：「Opus 5.5  高」
public static class ModelLabel
{
    public static (string Name, string? Effort) Parts(string key)
    {
        var model = AppModel.Shared;
        var session = model.Session(key);
        var chat = model.Chat(key);
        var used = Baseline(session);
        var current = chat.ModelOverride is { } m && m.Baseline == used ? m.Model : used;
        var effortBase = EffortBaseline(session);
        var effortRaw = chat.EffortOverride is { } e && e.Baseline == effortBase ? e.Effort : effortBase;
        if (session?.AgentOptions is { } options)
        {
            // Codex：模型名用它模型列表里的写法，强度不知道就不写
            var label = options.Name(current);
            return (label.Length == 0 ? L("模型") : label, effortRaw is null ? null : Effort.Name(effortRaw));
        }
        var ultra = chat.UltracodeOverride is { } u && u.Baseline == (session?.Ultracode ?? false) ? u.On : session?.Ultracode ?? false;
        var name = Tools.ModelName(current);
        var effort = Effort.Name(effortRaw ?? "auto") + (ultra ? " · Ultracode" : "");
        return (name.Length == 0 ? L("模型") : name, effort);
    }

    /// 会话自己报的模型：Codex 这类看 agentOptions（后台从对话记录读的，切过的也算上），Claude Code 看用量里的
    public static string? Baseline(SessionInfo? session) => session?.AgentOptions?.Model ?? session?.Usage?.Model;

    /// 会话自己报的思考强度：同 Baseline
    public static string? EffortBaseline(SessionInfo? session) => session?.AgentOptions?.Effort ?? session?.Effort;
}
