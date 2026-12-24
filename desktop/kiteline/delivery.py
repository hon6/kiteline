"""把手机上的输入送进 Claude Code 会话（对应 Mac 版 Delivery.swift）。

Claude Code 没有可写的 stdin，投递只能走前端，按会话的宿主分几条路：
  1. VS Code 扩展里的会话：找到会话所在的 VS Code 窗口、用扩展的 URI 切到这个会话，
     核对前台标签确实是它，再粘贴 + 回车（Windows：Win32 + SendInput；
     Linux：VS Code 里的 Kiteline 配套扩展切会话、核对、粘贴，uinput 虚拟键盘按回车，见 delivery_bridge；没装扩展的 X11 用 xdotool）
  2. 终端里的 CLI 会话、在 tmux 里：交给 watcher 用 tmux 精确投递
  3. Windows 本机终端里的 CLI 会话：直接写进它的控制台输入缓冲区（不用抢前台）
宁可不发，也不能发错会话：对不上就报原因。
Codex、OpenCode 的会话不走这几条：watcher 连着它们自己的本机服务，发消息、确认、回答提问都走协议（见 via_agent）。
"""

import os
import threading
import time
import unicodedata
import urllib.parse
import uuid

from . import config, log

DRY_RUN = os.environ.get("KITELINE_DRY_RUN") == "1" or os.environ.get("CCPULSE_DRY_RUN") == "1"
ATTACH_PREFIX = "[附图] "
FILE_PREFIX = "[附件] "   # 手机发来的文件（PDF、Excel……）：原样留在消息里，Claude 自己去读，手机认出来画成文件卡片
KEYS = ("enter", "return", "esc", "escape", "1", "2", "3", "4", "shift+tab")

last_delivered = None   # 自测断言用：(key, text, submit)
# 按会话 key 取最新的记录（app 启动时设成 store.record）：投递途中回头看 Claude 是不是刚弹出了确认框
LOOKUP = None
# 粘贴、按键要占着前台和剪贴板：HTTP 服务一条连接一个线程，几条同时来（连点常用语、几个分屏块前后脚发）会互相抢——
# 上一条投完把前台还回去时下一条正要按回车，就成了「VS Code 不在前台」，文字还留在输入框里。排队一条一条来（同 Mac 版 Delivery.serialized）
_FRONT = threading.Lock()


# 没能替用户免掉扩展链接的确认框（见 remotessh.trust_claude_links）时回给手机的话（同 Mac 版 Delivery.linkConfirmation）
LINK_CONFIRMATION = "电脑上的 VS Code 弹出了确认框，询问是否允许 Claude Code 扩展打开链接。请在电脑上勾选「不再询问」并点击「打开」后重新发送，此消息未发送"
LINK_CONFIRMATION_PRESS = "电脑上的 VS Code 弹出了确认框，询问是否允许 Claude Code 扩展打开链接。请在电脑上勾选「不再询问」并点击「打开」后重试，未按下按键"


class Outcome(dict):
    def __init__(self, ok, submitted=False, message="", keep_front=False):
        super().__init__(ok=ok, submitted=submitted, message=message)
        # VS Code 弹着确认框：不把前台还回去（切走的话框会被盖住，用户在电脑前也像是它自己消失了）
        self.keep_front = keep_front

    @property
    def ok(self):
        return self["ok"]


# 电脑互联（peers.py）：App 启动时放进来，别的 Kiteline 电脑上的会话交给它投递
PEERS = [None]

def attachments_of(body):
    """手机随消息带的图（images）和文件（files：别的 App 里「用其他应用打开」发来的 PDF、Excel……）：[{name, data(base64), file}]，图在前。
    文字发送、按住说话、新任务、恢复会话都可能带（同 Mac 版 MobileServer.attachments）"""
    out = []
    for field in ("images", "files"):
        for item in (body or {}).get(field) or []:
            if item.get("data"):
                out.append({"name": item.get("name") or ("file" if field == "files" else "image.jpg"), "data": item["data"],
                            "file": field == "files"})
    return out


def split_staged(paths, attachments=None):
    """stage 回来的路径按原来是图还是文件分开；不给 attachments 就都当图"""
    kinds = [bool(a.get("file")) for a in attachments] if attachments else [False] * len(paths)
    return [p for p, f in zip(paths, kinds) if not f], [p for p, f in zip(paths, kinds) if f]


def compose(text, paths, attachments=None):
    """消息正文 + 附图行 / 附件行（附图行手机上还原成图片，附件行画成文件卡片；Claude 看到的是普通路径）"""
    body = (text or "").strip()
    images, files = split_staged(paths, attachments)
    if not images and not files:
        return body
    lines = "\n".join([ATTACH_PREFIX + p for p in images] + [FILE_PREFIX + p for p in files])
    lead = "请查看我发来的文件：" if not images else ("请查看我发来的图片和文件：" if files else "请查看我发来的图片：")
    return "%s\n\n%s" % (body or lead, lines)


def via_agent(snap):
    """Claude Code 以外的 agent（Codex、OpenCode）的会话：消息、确认都交给 watcher 走协议，不碰前台"""
    return (snap.get("agent") or "claude-code") != "claude-code"


def _agent_request(payload, record, source, submitted):
    try:
        response = source.request(dict(payload, sessionId=record.snap.get("sessionId")), timeout=30)
    except Exception as exc:  # noqa: BLE001
        return Outcome(False, False, str(exc))
    if response.get("gone"):
        outcome = Outcome(False, False, response["message"])
        outcome["gone"] = True
        return outcome
    actions = response.get("ui")
    if isinstance(actions, list) and actions and all(isinstance(a, dict) for a in actions):
        # 插件回了动作单（watcher 的 HOST_CAPS「ui.keys」）：在这台电脑上按顺序做（同 Mac 版 Delivery.runUIActions）。
        # 远端来源的会话界面也在这台电脑上
        def plugin_step(step):
            source.request({"cmd": "agent_ui", "sessionId": record.snap.get("sessionId"), "step": step}, timeout=15)
        try:
            with _FRONT:
                problem = _backend().run_ui(actions, plugin_step)
        except Exception as exc:
            problem = str(exc) or "发送失败"
        if response.get("claim") and payload.get("qid"):
            try:
                source.request({"cmd": "agent_queue", "action": "finish", "sessionId": record.snap["sessionId"],
                                "qid": payload["qid"], "claim": response["claim"], "success": not problem}, timeout=10)
            except Exception:
                log.write("排队消息的操作回执未送达")
        if problem:
            return Outcome(False, False, problem)
    # 会话正在工作时发的（watcher 回 later）：各端放进「排队中」列表（同 Mac 版 agentRequest，12-22 用户）
    outcome = Outcome(True, submitted, response.get("message") or "已送达")
    if submitted and response.get("later") is True:
        outcome["later"] = True
        if response.get("qid"):
            outcome["qid"] = response["qid"]
    return outcome


def via_bridge(record):
    """会话的 claude 进程加载了 Kiteline 装的 mod（watcher 快照的 bridge）：消息、中断、确认、回答提问直接交给会话进程，
    不切窗口、不粘贴、不按键，用户在电脑上做别的事不受打扰（见 watcher 的 bridge_send）。装 mod 之前就开着的会话走原来的路
    （同 Mac 版 Delivery.viaBridge）"""
    if via_agent(record.snap):
        return False
    current = (LOOKUP(record.key) if LOOKUP else None) or record
    return current.snap.get("bridge") is True


def _waiting_now(record):
    current = (LOOKUP(record.key) if LOOKUP else None) or record
    return current.snap.get("activity") == "waiting"


def bridge_key(key, record):
    """手机上的按键换成 mod 的指令：等确认时 1 / 回车 = 允许、2 = 允许且本会话不再询问、Esc / 3 = 拒绝（同在电脑上按 Esc）；
    不在等确认时 Esc = 中断。别的键 mod 做不了，返回 None 照旧按键"""
    if _waiting_now(record):
        decision = {"1": "allow", "enter": "allow", "return": "allow", "2": "allow_session",
                    "esc": "deny", "escape": "deny", "3": "deny"}.get(key)
        if not decision:
            return None
        # 带上手机卡片对应的工具（Bash、AskUserQuestion……）：mod 按它找确认框，对不上就不答（手机看到的已经过时）
        current = (LOOKUP(record.key) if LOOKUP else None) or record
        tool = current.snap.get("pendingTool")
        return dict({"op": "perm", "decision": decision}, **({"tool": tool} if tool else {}))
    return {"op": "abort"} if key in ("esc", "escape") else None


def bridge_answers(answers):
    """手机答的 [{question, picked, other}] → {问题: 选了什么}（多选、自己写的用「, 」连起来）"""
    out = {}
    for item in answers or []:
        if not isinstance(item, dict) or not isinstance(item.get("question"), str):
            continue
        labels = [str(p) for p in item.get("picked") or [] if p]
        other = (item.get("other") or "").strip() if isinstance(item.get("other"), str) else ""
        if other:
            labels.append(other)
        if labels:
            out[item["question"]] = ", ".join(labels)
    return out


def _bridge(fields, record, source):
    """交给 mod 做一件事。返回 mod 的结果：ok / idle（要中断时本来就空闲）/ none（没有在等的确认框）；
    没接上（mod 没加载、会话卡住、远端还是老 watcher）返回 None，调用方照旧走前台"""
    response = _bridge_reply(fields, record, source)
    return None if response is None else (response.get("result") or "ok")


UNSURE = object()   # _bridge_reply：指令发出去了、一直没等到回音（那边可能已经送到了）


def _bridge_reply(fields, record, source, unsure=False):
    """同 _bridge，回 watcher 的整份回执（排队时带 qid）。
    unsure=True（发消息用）：一直等不到回音时回 UNSURE 而不是 None：没接上可以放心走前台，等不到回音时那边可能已经送到了，再发一遍就重复"""
    # 每条指令一个编号：回应没等到（链路卡了一下）时拿同一个编号再问一遍，watcher 不会重复送、把那一次的结果给我们
    #（watcher 的 bridge_bid；老 watcher 不认编号，重问等于再发一遍，只问一次）。
    # 新 watcher（bridge_wait）：那一次还没做完时再问回 pending，就拿同一个编号一直问到有结果（最多约 40 秒），
    # 不再「问两次没回音就改走前台」：机器忙、链路卡的时候那边其实送到了，前台再发一遍 Claude 就收到两遍（12-02 审查）
    features = getattr(source, "features", None) or ()
    patient = "bridge_wait" in features
    request = dict(fields, cmd="bridge", sessionId=record.snap.get("sessionId"), bid=uuid.uuid4().hex)
    if patient:
        request["wait"] = True
    repeatable = "bridge_bid" in features
    name = record.snap.get("name")
    started = time.time()
    attempt = 0
    while True:
        try:
            response = source.request(request, timeout=9.5 if patient else (4.5 if attempt == 0 else 5))
        except Exception as exc:  # noqa: BLE001
            if patient and time.time() - started < 30:
                log.write("后台送达（%s）：%s，拿同一个编号再问" % (name, exc))
                time.sleep(1.5)   # 连接断着的时候请求立刻失败：隔一会儿再问，别空转
                attempt += 1
                continue
            if patient:
                log.write("后台送达（%s）：%s，结果不明" % (name, exc))
                return UNSURE if unsure else None
            if attempt == 0 and repeatable:
                log.write("后台送达（%s）：%s，再问一次" % (name, exc))
                attempt += 1
                continue
            log.write("后台送达失败（%s）：%s，改走前台" % (name, exc))
            return None
        if response.get("bridged") is True:
            return response
        if response.get("pending") is True:
            if time.time() - started < 40:
                attempt += 1
                continue
            log.write("后台送达（%s）：%d 秒还没做完，结果不明" % (name, time.time() - started))
            return UNSURE if unsure else None
        log.write("后台送达没接上（%s），改走前台" % name)
        return None


def landed(text, since, record, source):
    """这句话到了会话没有：问 watcher 对话记录里（since 秒之后）和排队列表里有没有（watcher 的 landed）。
    True = 到了；False = 确实没有；None = 问不到（连接不通、老 watcher、不是 Claude Code 的会话、没有文字可对）"""
    if source is None or via_agent(record.snap) or record.kind == "kiteline" or not (text or "").strip() \
            or "landed" not in (getattr(source, "features", None) or ()):
        return None
    try:
        found = source.request({"cmd": "landed", "sessionId": record.snap.get("sessionId"), "text": text, "since": since * 1000}, timeout=6).get("landed")
    except Exception:  # noqa: BLE001
        return None
    return found if isinstance(found, bool) else None


# 动作单里认得的程序（插件写的 app 名 → 给用户看的名字）；各平台怎么认窗口见 delivery_win / delivery_bridge 的 run_ui
UI_APPS = {"cursor": "Grok Build (Cursor)", "vscode": "VS Code"}   # vscode：Kimi Code 插件往 VS Code 的 Kimi 面板发消息
UI_UNSUPPORTED = "当前版本的 Kiteline 不支持这一步，请更新 Kiteline"


def ui_problem(actions, why, filled):
    """动作单停在半路：插件填进去了没有（填了 = 文字留在输入框里），告诉用户"""
    shown = next((UI_APPS[a.get("app")] for a in actions if a.get("app") in UI_APPS), "编辑器")
    if filled:
        return "消息已填入 %s 的输入框，但未能自动发送：%s，请在电脑上按回车发送" % (shown, why)
    return "此消息未发送：%s" % why


def stage(attachments, source):
    """图片先落到会话所在的机器上（watcher 的 put_file），拿到路径再写进消息。返回路径列表，失败抛错"""
    paths = []
    for item in attachments:
        response = source.request({"cmd": "put_file", "name": item["name"], "data": item["data"]}, timeout=120)
        if not response.get("path"):
            raise RuntimeError("watcher 未返回路径")
        paths.append(response["path"])
    return paths


# 在 tmux 里运行 claude 的现成命令：在项目目录里运行；已有同名会话就直接接回去（就绪检查、发送失败的提示都用它）
TMUX_COMMAND = "tmux new -A -s claude claude"

# VS Code 远程连接（Remote-SSH / WSL / 容器）的服务端目录：会话的 claude 进程在这里面跑时，编辑器窗口在另一台电脑上
REMOTE_EDITOR_DIRS = (".vscode-server", ".vscode-server-insiders", ".vscodium-server", ".cursor-server", ".windsurf-server")
# 插件回 stalled（Claude Code 收下了却一直没开始处理）时给客户端看的话，同 Mac 版 Delivery.stalledMessage
STALLED_MESSAGE = ("Claude Code 收下了这条消息，但一直没有开始处理，会话可能卡住了。可以重新发送（会先核对，不会重复），或在电脑上重新打开这个会话")
REMOTE_EDITOR_MESSAGE = ("该会话运行在 VS Code 远程连接（Remote-SSH）中，编辑器窗口在另一台电脑上，无法从这台电脑发送。"
                         "请在打开该 VS Code 窗口的电脑上使用 Kiteline（Mac 版可在设置 → 来源中通过 SSH 添加这台电脑）")


def remote_editor(pid):
    """会话的 claude 进程是不是 VS Code 远程连接服务端里的（只认得出 Linux）"""
    if not pid or not config.IS_LINUX:
        return False
    try:
        path = os.readlink("/proc/%d/exe" % int(pid))
    except (OSError, ValueError):
        return False
    return any("/%s/" % folder in path for folder in REMOTE_EDITOR_DIRS)


def _backend():
    if config.IS_WINDOWS:
        from . import delivery_win
        return delivery_win
    from . import delivery_bridge
    return delivery_bridge


_opened_lock = threading.Lock()
OPENED_PROJECTS = {}   # Kiteline 最近替用户打开的项目 → 时刻：这几分钟里 Claude Code 问「信任此文件夹」就替用户答（见 alerts.decide_trust）


def note_opened(cwd):
    """要替用户在这个项目里开会话（新任务、打开 / 恢复会话）时记一下：用户在手机上选了这个项目，相当于已经同意信任它"""
    if not cwd:
        return
    now = time.time()
    with _opened_lock:
        for key in [k for k, at in OPENED_PROJECTS.items() if now - at > 300]:
            OPENED_PROJECTS.pop(key, None)
        OPENED_PROJECTS[cwd] = now


def recently_opened(folder):
    """folder 是 Kiteline 最近替用户打开的项目（或它的上级文件夹）"""
    now = time.time()
    with _opened_lock:
        return any(now - at < 300 and (cwd == folder or cwd.startswith(folder.rstrip("/\\") + "/") or cwd.startswith(folder.rstrip("/\\") + "\\"))
                   for cwd, at in OPENED_PROJECTS.items())


def editor_link(session_id, scheme="vscode", prompt=None, shell_decodes=False):
    """扩展自带的 URI：切到这个会话的标签；带 prompt 时把内容预填进输入框（扩展只预填、不提交）。
    预填只对新开的面板有效（新任务、恢复已关闭的会话）：会话标签已经打开时扩展只把它调到前面，内容不会填进去。
    shell_decodes：Windows 用 ShellExecute 打开协议链接时会先解码一次，内容要再编一层，不然 + 变空格、& 之后被截掉"""
    query = urllib.parse.urlencode({"session": session_id}).replace("+", "%2B") if session_id else ""
    if prompt is not None:
        value = urllib.parse.quote(prompt, safe="")
        if shell_decodes:
            value = urllib.parse.quote(value, safe="")
        query += ("&" if query else "") + "prompt=" + value
    return "%s://anthropic.claude-code/open%s" % (scheme, "?" + query if query else "")


def waiting_problem(record):
    """Claude 正在等你确认（允许 / 拒绝、提问的选项、计划审批）：这时输入框被确认框换掉，粘贴进不去，
    回车会替你选中确认框里默认的「允许」（10-25 在 Linux 测试机上实测：消息没发出去，一条命令被执行了）。
    按键式投递（VS Code、终端、tmux）一律不发；Codex、OpenCode 这类走协议的不受影响（同 Mac 版 Delivery.waitingProblem）。None = 可以发"""
    if via_agent(record.snap):
        return None
    current = (LOOKUP(record.key) if LOOKUP else None) or record
    snap = current.snap
    if snap.get("activity") != "waiting":
        return None
    what = snap.get("waitingFor") or snap.get("needs") or ("等待确认：%s" % snap["pendingTool"] if snap.get("pendingTool") else "允许或拒绝")
    return ("Claude 正在等你确认（%s）。此时发送消息，回车会替你选中确认框中的默认选项，因此消息未发送。"
            "请先在确认卡片中作出选择，再重新发送" % what)


def waiting_midway(record, where="VS Code 输入框"):
    """投递途中（粘贴之后、回车之前）Claude 弹出了确认框：回车就会替你选中默认选项，不按了（文字留在输入框里）。None = 可以按"""
    problem = waiting_problem(record)
    if not problem:
        return None
    log.write("投递途中 Claude 弹出了确认框，不按回车：%s" % problem[:60])
    return "发送途中 Claude 弹出了确认框，为避免回车替你选中默认选项，消息已填入%s但未提交。请先在确认卡片中作出选择，再到 VS Code 中按回车" % where


def send(text, attachments, record, source, submit, siblings, allow_waiting=False, front=False):
    """发文本（可带图）。siblings：同一来源、同一目录下的其他会话数（认「Claude Code」通用标签用）。
    front：不走后台送达、直接走前台（强插时 Claude Code 不收插件提交的，见 queue）。
    allow_waiting：回答提问时先按 Esc 关掉了提问框，watcher 还没来得及更新状态，不拦。
    走后台送达的会话等确认时也能发：不按回车，消息排在确认之后（后台没接上、改走前台时再拦）"""
    global last_delivered
    if record.kind == "kiteline":
        # 互联的别的 Kiteline 电脑上的会话：文件经它传到会话所在机器，文字交给那台电脑投递（VS Code 在那台上）
        try:
            paths = stage(attachments, source) if attachments else []
        except Exception as exc:  # noqa: BLE001
            return Outcome(False, False, "图片或文件传输到会话所在机器失败：%s" % exc)
        ok, submitted, message, reply = PEERS[0].deliver("/api/send", record, {"text": compose(text, paths, attachments), "submit": submit}, full=True)
        outcome = Outcome(ok, submitted, message)
        if reply.get("later"):
            outcome["later"] = True
            if reply.get("qid"):
                outcome["qid"] = reply["qid"]
        return outcome
    if not allow_waiting and not (submit and via_bridge(record)):
        problem = waiting_problem(record)
        if problem:
            return Outcome(False, False, problem)
    try:
        paths = stage(attachments, source) if attachments else []
    except Exception as exc:  # noqa: BLE001
        return Outcome(False, False, "图片或文件传输到会话所在机器失败：%s" % exc)
    prompt = compose(text, paths, attachments)
    if not prompt:
        return Outcome(False, False, "内容为空")
    snap = record.snap
    if DRY_RUN:
        last_delivered = (record.key, prompt, submit)
        log.write("[dry-run] 投递到 %s（submit=%s）：%s" % (snap.get("name"), "true" if submit else "false", prompt[:400]))   # 400：Windows 的临时目录路径长，120 会把交接文件路径截断（接口测试要从这里认路径）
        return Outcome(True, submit, "dry-run")
    if via_agent(snap):
        # 图片按图片给（Codex、OpenCode 都收本地图片路径），不拼进文字；文件只能写成路径交给它自己读
        images, files = split_staged(paths, attachments)
        # ui：这台电脑会替插件按键（插件回动作单时执行，见 _agent_request；Cursor 编辑器空闲时发消息靠它）
        return _agent_request({"cmd": "agent_send", "kitelineQueue": True, "text": compose(text, files, [{"file": True}] * len(files)), "images": images,
                               "ui": ["keys"]}, record, source, True)
    # 只填不提交（submit = False）要把字留在 VS Code 输入框里，后台做不到，照旧走前台
    if submit and not front and via_bridge(record):
        asked = time.time()
        reply = _bridge_reply({"op": "send", "text": prompt}, record, source, unsure=True)
        if reply is UNSURE:
            # 指令交出去了、一直没等到回音：先看对话记录和排队列表。到了就算送达；确实没到才走前台；连这都问不到，照实说不确定
            found = landed(prompt, asked, record, source)
            if found is True:
                log.write("后台送达 %s：回音没等到，对话记录里已有这条，不另发" % snap.get("name"))
                return Outcome(True, True, "已提交")
            if found is None:
                outcome = Outcome(False, False, "会话所在的设备暂时没有回应，无法确认这条消息是否送达。连接恢复后重新发送时会先核对，不会重复")
                outcome["unsure"] = True
                return outcome
            log.write("后台送达 %s：回音没等到，对话记录里没有这条，改走前台" % snap.get("name"))
            reply = None
        if reply is not None:
            result = reply.get("result") or "ok"
            log.write("后台送达 %s（%s）：%s" % (snap.get("name"), result, prompt[:60]))
            if result == "stalled":
                # Claude Code 收下了却一直没开始处理（插件 v10，12-03 一个会话就这样吞了四句话）：照实报没送进去，
                # 标成结果不明，重新发送时先核对对话记录（server.r_send），它后来自己开始了也不会重复（同 Mac 版）
                outcome = Outcome(False, False, STALLED_MESSAGE)
                outcome["unsure"] = True
                return outcome
            if result == "later":
                # Claude 正在做这一轮：排在当前这批工具跑完后读到。各端在输入框上方的排队列表里显示（qid 对上会话快照 queue）
                outcome = Outcome(True, True, "已排队，当前这一步完成后会读到")
                outcome["later"] = True
                if reply.get("qid"):
                    outcome["qid"] = reply["qid"]
                return outcome
            return Outcome(True, True, "已提交")
        problem = None if allow_waiting else waiting_problem(record)
        if problem:
            return Outcome(False, False, problem)
    entry = snap.get("entrypoint")
    if entry is None or entry == "claude-vscode":
        if record.kind == "local" and remote_editor(snap.get("pid")):
            return Outcome(False, False, REMOTE_EDITOR_MESSAGE)
        problem = untitled_problem(record, siblings)
        if problem:
            return Outcome(False, False, problem)
        with _FRONT:
            return _backend().send_vscode(prompt, record, submit, siblings, check_waiting=not allow_waiting)
    if (snap.get("tmuxPane") or snap.get("hosted")) and snap.get("pid"):
        # tmux 里的、Kiteline 后台托管的（watcher 写进它的伪终端）：都不碰前台
        try:
            source.request({"cmd": "tmux_send", "pid": snap["pid"], "text": prompt, "submit": submit}, timeout=20)
            return Outcome(True, submit, "已送达" if snap.get("hosted") else "已通过 tmux 送达")
        except Exception as exc:  # noqa: BLE001
            # 写进终端的请求没有编号可重问：出错（多半是超时）时字可能已经键进去了，标成结果不明，同一条再来时先核对（server.r_send）
            outcome = Outcome(False, False, str(exc))
            if submit:
                outcome["unsure"] = True
            return outcome
    if record.kind == "local" and config.IS_WINDOWS and snap.get("pid"):
        from . import delivery_win
        with _FRONT:
            return delivery_win.send_console(prompt, snap["pid"], submit)
    return Outcome(False, False, "终端中的 CLI 会话需在 tmux 中运行才能远程发送：在项目目录里用 %s 启动 Claude Code" % TMUX_COMMAND)


_DEFERRED_MODES = {}
_MODE_LOCK = threading.Lock()


def _wait_for_mode(record, source, times, siblings, token):
    """等 Claude 真正空闲才按键。换了进程、模式或用户重新选择后丢弃旧操作。"""
    try:
        while LOOKUP:
            time.sleep(0.5)
            current = LOOKUP(record.key)
            if not current or any(current.snap.get(k) != record.snap.get(k) for k in ("pid", "startedAt")):
                return
            if (current.snap.get("effort") or {}).get("mode") != (record.snap.get("effort") or {}).get("mode"):
                return
            with _MODE_LOCK:
                if _DEFERRED_MODES.get(record.key) is not token:
                    return
                if current.snap.get("activity") != "idle":
                    continue
                del _DEFERRED_MODES[record.key]
            outcome = press("shift+tab", times, current, source, siblings, in_front=True)
            if not outcome.ok:
                log.write("切换权限模式失败：%s" % outcome["message"])
            return
    finally:
        with _MODE_LOCK:
            if _DEFERRED_MODES.get(record.key) is token:
                del _DEFERRED_MODES[record.key]


def press(key, times, record, source, siblings, in_front=False):
    """确认框选项 / 中断：enter / esc / 1 / 2 / 3 / shift+tab；times = 连按几次。in_front：不走后台送达"""
    global last_delivered
    times = max(1, min(int(times or 1), 6))
    if record.kind == "kiteline":
        return Outcome(*PEERS[0].deliver("/api/key", record, {"key": key, "times": times}))
    key = (key or "").lower()
    snap = record.snap
    # 别家 agent（插件）的会话：按键原样交给 watcher，由插件自己认——插件的确认按钮（pendingOptions）用它自己的键名
    # （y / tab / allow / once / deny……），不在下面这张 Claude Code 用的表里，先查表会把手机上点的按钮全拦掉（12-01 Win11 实测 Cursor 命令行）
    if via_agent(snap) and not DRY_RUN:
        # 1 允许 / 2 本会话都允许 / Esc 拒绝（不在等确认时 Esc = 中断）：watcher 换成 Codex、OpenCode 的说法
        return _agent_request({"cmd": "agent_key", "key": key}, record, source, False)
    if (not in_front and not DRY_RUN and "mode_prompt" in getattr(source, "features", ())
            and (key == "shift+tab" or key.startswith("kl-mode-"))):
        picking = key.startswith("kl-mode-")
        if not picking:
            with _MODE_LOCK:
                _DEFERRED_MODES.pop(record.key, None)
        try:
            result = source.request({"cmd": "agent_key" if picking else "mode_prompt", "sessionId": snap["sessionId"],
                                     "key": key, "times": times}, timeout=10)
        except Exception as exc:
            return Outcome(False, False, str(exc))
        if result.get("ok") is False:
            return Outcome(False, False, result["error"])
        count = result.get("times")
        if count not in (1, 2, 3):
            return Outcome(True, False, "已取消")
        if result.get("afterTurn"):
            token = object()
            with _MODE_LOCK:
                _DEFERRED_MODES[record.key] = token
            threading.Thread(target=_wait_for_mode, args=(record, source, count, siblings, token), daemon=True).start()
            return Outcome(True, False, "本轮结束后切换")
        return press("shift+tab", count, record, source, siblings, in_front=True)
    if key not in KEYS:
        return Outcome(False, False, "不支持的按键：%s" % key)
    if DRY_RUN:
        last_delivered = (record.key, "<key:%s>" % key, False)
        log.write("[dry-run] 在 %s 按键 %s" % (snap.get("name"), key))
        return Outcome(True, False, "dry-run")
    bridged = not in_front and times == 1 and via_bridge(record)
    if bridged and key in ("1", "2", "3") and not _waiting_now(record):
        # 手机上的确认卡片过期了（已在电脑上答过、Claude 接着在做）：数字键按下去会落进输入框
        return Outcome(False, False, "该确认已在电脑上处理")
    fields = bridge_key(key, record) if bridged else None
    if fields:
        result = _bridge(fields, record, source)
        if result == "ok":
            log.write("后台送达 %s：%s（%s）" % (snap.get("name"), fields["op"], key))
            return Outcome(True, False, "已按下 %s" % key)
        if result == "idle":
            return Outcome(True, False, "当前没有进行中的回复")
        if result == "none" and not _waiting_now(record):
            # 确认框已经没了（在电脑上答过了）：别再去按键，按下去就落进输入框了
            return Outcome(False, False, "该确认已在电脑上处理")
        # 没接上，或等的不是工具确认（mod 管不到的框）：照旧切过去按键
    entry = snap.get("entrypoint")
    if entry is None or entry == "claude-vscode":
        if record.kind == "local" and remote_editor(snap.get("pid")):
            return Outcome(False, False, REMOTE_EDITOR_MESSAGE.replace("无法从这台电脑发送", "无法从这台电脑操作"))
        problem = untitled_problem(record, siblings)
        if problem:
            return Outcome(False, False, problem.replace("此消息未发送", "未按下按键"))
        with _FRONT:
            return _backend().press_vscode(key, times, record, siblings)
    if (snap.get("tmuxPane") or snap.get("hosted")) and snap.get("pid"):
        try:
            source.request({"cmd": "tmux_send", "pid": snap["pid"], "keys": [key] * times}, timeout=20)
            return Outcome(True, False, "已按下 %s" % key)
        except Exception as exc:  # noqa: BLE001
            return Outcome(False, False, str(exc))
    if record.kind == "local" and config.IS_WINDOWS and snap.get("pid"):
        from . import delivery_win
        with _FRONT:
            return delivery_win.press_console(key, times, snap["pid"])
    return Outcome(False, False, "终端中的 CLI 会话需在 tmux 中运行才能远程操作：在项目目录里用 %s 启动 Claude Code" % TMUX_COMMAND)


UNTITLED_CLOSE = ("「%s」还没有标题（尚未发送消息，或标题正在生成），VS Code 中同一项目的标签页都名为「Claude Code」，暂时无法确定要关闭哪一个。"
                  "为避免关错，会话未关闭。刚发过消息的请稍后再试；未使用的空白标签页可在 VS Code 中直接关闭")


QUEUE_ACTIONS = ("move", "edit", "delete", "now", "hold")


def queue(action, qid, text, direction, record, source, siblings=0, on=None):
    """排队的消息（Claude 忙时发的、还在 mod 里等着）：move（dir -1 / 1）、edit（text）、delete、now（强插：中断当前这一步，
    排队的马上进会话）。会话的 mod 是老版本（只在会话启动时加载，快照里没有 queue）时只有强插能做（等同按 Esc）。同 Mac 版 Delivery.queue"""
    if record.kind == "kiteline":
        body = {"action": action, "id": qid}
        if text is not None:
            body["text"] = text
        if direction is not None:
            body["dir"] = direction
        if on is not None:
            body["on"] = on
        ok, submitted, message, reply = PEERS[0].deliver("/api/queue", record, body, full=True)
        outcome = Outcome(ok, submitted, message)
        if reply.get("gone"):
            outcome["gone"] = True
        return outcome
    # 「还没发出去的第一句」（watcher 的 HOSTED_FIRST_QID）不在送达插件的队里，由后台会话的守护进程处理：插件没加载也能操作（同 Mac）
    first_prompt = qid == "kl-first-prompt"
    if via_agent(record.snap) and not first_prompt:
        if not qid.startswith("kq-"):
            return Outcome(False, False, "消息已交给原应用，请在原应用中管理")
        fields = {"cmd": "agent_queue", "action": action, "qid": qid, "ui": ["keys"]}
        fields.update({k: v for k, v in (("text", text), ("dir", direction), ("on", on)) if v is not None})
        return _agent_request(fields, record, source, action in ("now", "flush"))
    if not first_prompt and not via_bridge(record):
        return Outcome(False, False, "这个会话不支持排队消息")
    if record.snap.get("queue") is None and not first_prompt:
        if action != "now":
            return Outcome(False, False, "重新打开这个会话后才能调整排队的消息")
        if _bridge({"op": "abort"}, record, source) is None:
            return Outcome(False, False, "未能中断，请在电脑上查看")
        return Outcome(True, True, "已中断当前这一步，排队的消息马上发送")
    fields = {"op": "queue", "action": action, "qid": qid}
    if text is not None:
        fields["text"] = text
    if direction is not None:
        fields["dir"] = direction
    if on is not None:
        fields["on"] = on
    reply = _bridge_reply(fields, record, source)
    result = None if reply is None else (reply.get("result") or "ok")
    if result is None:
        return Outcome(False, False, "未能连接会话，请稍后再试")
    if result == "blocked":
        return Outcome(False, False, "Claude Code 正停在提示框上，提示框关闭后将自动发送这条消息")
    if result == "none":
        # gone：这条已经不在 mod 的队列里（交给 Claude 了 / 在别处删了），客户端撤掉这一行（同 Mac 版 Outcome.gone）
        outcome = Outcome(False, False, "这条消息在保存前已发给 Claude，修改未发送" if action == "edit" else "这条消息已发给 Claude")
        outcome["gone"] = True
        return outcome
    if result == "dropped":
        # 电脑上刚按了停止，Claude Code 不收插件提交的（watcher 的 bridge_dropped）：从前台发出去（算你亲自输入），发出去了再从队列里删掉
        if not reply.get("text"):
            return Outcome(False, False, "未能发送，请在电脑上查看")
        outcome = send(reply["text"], [], record, source, True, siblings, front=True)
        if outcome.get("ok") and outcome.get("submitted"):
            _bridge({"op": "queue", "action": "delete", "qid": qid}, record, source)
        return outcome
    return Outcome(True, action == "now", "已中断当前这一步，排队的消息马上发送" if action == "now" else "已更新")


def _retitle(record, source):
    """没标题的会话先起个名字再关（同 Mac 版 Delivery.retitle）：别的会话发来的通知、斜杠命令开头的会话，Claude 不起标题，
    VS Code 标签一直叫「Claude Code」，同项目有别的会话时认不出是哪个、永远关不掉（11-22）。会话加载了 mod、
    记录里已有对话时经 mod 执行 /rename <列表里显示的名字>，VS Code 标签跟着改名，等快照里出现标题（最多 8 秒）。
    返回带标题的新记录；做不到返回 None"""
    snap = record.snap
    name = " ".join((snap.get("name") or "").split())
    if not name or not via_bridge(record) or not snap.get("messageUuid") or not LOOKUP:
        return None
    result = _bridge({"op": "send", "text": "/rename %s" % name}, record, source)
    if result != "ok":   # 忙着（later）或没接上：不等
        log.write("关闭会话：给「%s」起标题没成（%s）" % (name, result or "未接上"))
        return None
    log.write("关闭会话：「%s」没有标题，已经 mod 执行 /rename" % name)
    deadline = time.time() + 8
    while time.time() < deadline:
        current = LOOKUP(record.key)
        if current and (current.snap.get("title") or "").strip():
            return current
        time.sleep(0.4)
    return None


def close(record, source, siblings):
    """关闭会话：VS Code 里关掉它的标签页（Ctrl+W = 关闭编辑器，Claude Code 随之结束这个会话）；终端里的 CLI 发 /exit。
    关掉的会话进「历史会话」，之后可以恢复。正在开着的会话越积越多、VS Code 里标签越开越多时用（同 Mac 版 Delivery.close）"""
    global last_delivered
    snap = record.snap
    if record.kind == "kiteline":
        return Outcome(*PEERS[0].deliver("/api/close", record, {}))
    if DRY_RUN:
        last_delivered = (record.key, "<close>", False)
        log.write("[dry-run] 关闭会话 %s" % snap.get("name"))
        return Outcome(True, False, "dry-run")
    if via_agent(snap):
        # Codex、OpenCode 这些：交给 watcher 里的插件（各家怎么关见 watcher/kiteline-watch.py 各插件的 close）
        return _agent_request({"cmd": "agent_close"}, record, source, False)
    entry = snap.get("entrypoint")
    if entry is None or entry == "claude-vscode":
        if record.kind == "local" and remote_editor(snap.get("pid")):
            return Outcome(False, False, REMOTE_EDITOR_MESSAGE.replace("无法从这台电脑发送", "无法从这台电脑操作"))
        if not (snap.get("title") or "").strip() and siblings:
            named = _retitle(record, source)
            if not named:
                return Outcome(False, False, UNTITLED_CLOSE % (snap.get("name") or ""))
            record, snap = named, named.snap
        with _FRONT:
            outcome = _backend().press_vscode("ctrl+w", 1, record, siblings)
    else:
        # 终端里的 CLI（tmux、Windows 控制台）：发 /exit。Claude 等确认时不发（回车会替你选中默认选项）
        if waiting_problem(record):
            return Outcome(False, False, CLOSE_WHILE_WAITING)
        outcome = send("/exit", [], record, source, True, siblings)
    if outcome.ok:
        if entry is None or entry == "claude-vscode":
            # 关的是 VS Code 里的标签：这个项目其余的会话都在后台运行的话，窗口也用不着了（见 editor_windows.py）
            from . import editor_windows
            editor_windows.settle(None, "closed", snap.get("cwd") or "", record.source_id, key=record.key)
        return Outcome(True, False, "已关闭会话")
    message = outcome["message"].replace("此消息未发送", "会话未关闭").replace("未按下按键", "会话未关闭")
    return Outcome(False, False, message, keep_front=outcome.keep_front)


CLOSE_WHILE_WAITING = ("Claude 正在等你确认。终端中的会话需输入 /exit 并按回车才能关闭，此时回车会替你选中确认框中的默认选项，因此会话未关闭。"
                       "请先在确认卡片中作出选择，再关闭会话")


def answer(text, record, source, siblings, answers=None):
    """回答提问：先 Esc 关掉提问框，再把答案作为消息提交。
    Codex、OpenCode 的提问是协议里的请求：把选项原样答回去；对不上待答的提问再退回发一条消息"""
    if answers and "asyncId" in answers[0]:
        if record.snap.get("agent") != "codex" or DRY_RUN:
            return Outcome(False, False, "提问已更新或已回答，请查看最新消息")
        outcome = _agent_request({"cmd": "codex_async_answer", "answers": answers}, record, source, True)
        if outcome.get("later"):
            outcome["submitted"] = False
        return outcome
    if via_agent(record.snap) and not DRY_RUN:
        outcome = _agent_request({"cmd": "agent_answer", "answers": answers or []}, record, source, True)
        if outcome.ok:
            return outcome
        return send(text, [], record, source, True, siblings)
    # 后台送达：选项原样答给提问框（Claude 收到的是「问题 = 选了什么」，电脑上的提问框随之关掉），不用先 Esc 再发一句话
    picked = bridge_answers(answers) if via_bridge(record) and not DRY_RUN else {}
    if picked and _bridge({"op": "answer", "answers": picked}, record, source) == "ok":
        return Outcome(True, True, "已回答")
    outcome = press("esc", 1, record, source, siblings, in_front=bool(picked))
    if not outcome.ok:
        return outcome
    if not DRY_RUN:
        time.sleep(1.2)
    return send(text, [], record, source, True, siblings, allow_waiting=True)


def tab_names(snap):
    """核对 VS Code 前台标签时认的名字（同 Mac 版 SessionSnapshot.tabCandidates）：标题；Claude 没起成标题时
    watcher 拿第一句当标题，另在 tabNames 给标签可能显示的名字（当场发的是第一句，重开 VS Code 恢复的是那时的最近一句）。空 = 还没发过消息"""
    names = [snap.get("title")] + list(snap.get("tabNames") or [])
    return [n.strip() for n in names if isinstance(n, str) and n.strip()]


def tab_matches(tab, title):
    """标签名和会话标题对得上（VS Code 可能截断长标题，两边都按前缀比；空白都并成一个空格，同扩展）。
    title 也可以是一组名字（tab_names），对上一个就算"""
    if isinstance(title, (list, tuple)):
        return any(tab_matches(tab, name) for name in title)
    a = " ".join(tab.replace("…", "").split())
    b = " ".join((title or "").replace("…", "").split())
    if len(a) < 2 or len(b) < 2:
        return False
    if a == b:
        return True
    n = min(len(a), len(b), 16)
    return n >= 4 and a[:n] == b[:n]


def split_title(full):
    """VS Code 窗口标题拆成（当前标签名, 项目名）：
    「● 首页卡片间距 - ccpulse [SSH: 192.168.1.10] - Visual Studio Code」→（首页卡片间距, ccpulse）"""
    sep = " — " if " — " in full else " - "
    parts = [p.strip() for p in full.split(sep)]
    tab = parts[0].replace("● ", "").strip() if parts else full
    project = parts[1].split(" [")[0].strip() if len(parts) > 2 else ""
    return tab, project


def title_place(title):
    """窗口标题里项目那段：「文件 - ccpulse [SSH: 192.168.1.10] - Visual Studio Code」→「ccpulse [SSH: 192.168.1.10]」"""
    sep = " — " if " — " in title else " - "
    parts = [p.strip() for p in title.split(sep) if p.strip()]
    if parts and parts[-1] in ("Visual Studio Code", "Visual Studio Code - Insiders", "VSCodium", "Cursor"):
        parts = parts[:-1]
    return parts[-1] if parts else ""


UNTITLED_MESSAGE = ("「%s」在 VS Code 中尚未发送过消息，标签页名称为「Claude Code」，无法识别目标会话。为避免发错会话，此消息未发送。"
                    "请先在 VS Code 中发送第一条消息；如不再使用，关闭该空白标签页即可")


def focus_elsewhere(record, place):
    """键盘焦点在别处、放不进这个会话的输入框时回给手机的话（同 Mac 版 Delivery.focusElsewhere；按键的把「此消息未发送」换掉）"""
    display = (record.snap.get("title") or "").strip() or record.snap.get("name", "")
    return ("VS Code 的键盘焦点在%s，未能移到「%s」的输入框。为避免误输入，此消息未发送。请在电脑上点一下该会话的输入框后重试"
            % (place, display))


FOCUS_LEFT_MESSAGE = "文字已粘贴，但提交前 VS Code 的键盘焦点移到了%s，为避免误操作，未按回车。请在电脑上检查该会话的输入框"

# 粘贴后、回车后读输入框核对（同 Mac 版 Delivery.sendToVSCode）：10-31 投递时前台被别的程序抢走，粘贴落在那个程序里，
# 回车按在空输入框上，却报了「已提交」。粘贴落空的再粘一次还不行 → PASTE_MISSED（输入框是空的，手机上可以放心重发）；
# 回车没提交上的补按一次还不行 → SUBMIT_MISSED（字留在输入框里，按「已填入、未提交」报）
PASTE_MISSED = "未能将消息粘贴进 VS Code 的输入框，消息未发送"
SUBMIT_MISSED = "消息已在 VS Code 输入框中，但按回车后未能提交。请在电脑上检查该会话的输入框"


def normalized(text):
    """空白统一成一个空格（输入框里的字和发过去的可能差在换行上）；先做兼容规范化（NFKC）：
    新版 Claude Code 扩展把链接带来的提示词规范化后才填进输入框，全角的「：，（）」都成了半角（同 Mac 版 ClaudeInput）"""
    return " ".join(unicodedata.normalize("NFKC", text).split())


def submitted_from(now, pasted, prompt):
    """回车后输入框里不再是粘贴后的那段话：提交上了。开头一截还在的不算（回车被输入法拿去上屏、或变成了换行）；读不出（None）的不拦"""
    if now is None:
        return True
    head = normalized(prompt)[:24]
    return now != pasted and (len(head) < 4 or head not in now)


def poll(seconds, check, step=0.15):
    """每 step 秒看一次 check，成立返回 True，到时间返回 False"""
    until = time.time() + seconds
    while True:
        if check():
            return True
        if time.time() >= until:
            return False
        time.sleep(step)


def untitled_problem(record, siblings):
    """还没发过消息的会话、同目录下又有别的会话：标签都叫「Claude Code」，认不出是哪个。
    在动 VS Code 之前就拒绝——不然内容会先预填进扩展新开的空白标签，留在输入框里"""
    if (record.snap.get("title") or "").strip() or not siblings:
        return None
    return UNTITLED_MESSAGE % (record.snap.get("name") or "")


def front_problem(front_title, record, siblings):
    """前台 VS Code 窗口当前标签是不是这个会话；不是的话返回原因（None = 没问题）"""
    if front_title is None:
        return "VS Code 不在前台（电脑可能已锁屏，或被其他应用遮挡）。为避免误输入到其他应用，此消息未发送"
    snap = record.snap
    title = (snap.get("title") or "").strip()
    display = title or snap.get("name", "")
    tab, project = split_title(front_title)
    folder = os.path.basename((snap.get("cwd") or "").rstrip("/\\"))
    if tab == "Claude Code" and project == folder and siblings == 0:
        return None
    if not title:
        return UNTITLED_MESSAGE % display
    if not tab_matches(tab, tab_names(snap)):
        log.write("前台标签「%s」不是会话「%s」，不投递" % (tab, display))
        return ("未能切换到会话「%s」（VS Code 当前为「%s」）。为避免发错会话，此消息未发送。"
                "请先在 VS Code 中打开该会话的标签页后再发送" % (display, tab))
    return None


def window_matches(title, folder, remote):
    """按窗口标题找会话所在窗口：标题形如「文件 - 根目录名 - Visual Studio Code」，远端带「[SSH: 主机]」"""
    sep = " — " if " — " in title else " - "
    segments = [s.strip() for s in title.split(sep)]
    if remote:
        return any(s.startswith("%s [SSH: " % folder) for s in segments)
    return "[SSH:" not in title and folder in segments
