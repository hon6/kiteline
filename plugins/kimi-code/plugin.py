"""Kimi Code（月之暗面的编程 agent，命令行 kimi，2.x 起 Node 版，取代已归档的 kimi-cli）：单独下发的插件。

11-04 对 2.5.0 实测（隔离 HOME + 假模型 tools/agent-probe/fakellm.py）：
  ~/.kimi-code/locks/sessions/<sessionId>.lock          开着的会话：{"pid", "startedAt", "clientIdentity", "hostname"……}
  ~/.kimi-code/session_index.jsonl                      {sessionId, sessionDir, workDir}
  <sessionDir>/state.json                               {id, cwd, title, lastPrompt, createdAt, updatedAt, lastTurnReason……}
  <sessionDir>/agents/main/wire.jsonl                   事件流（每个事件一行、实时写），时间是毫秒 time：
      turn.prompt（用户这一轮说的话，origin.kind=user）/ turn.ended（completed / cancelled）
      context.append_loop_event：content.part（一段写完才写一行：text / think）、tool.call（工具开始）、tool.result
      interaction.request（等确认：kind approval 审批 / question 提问）/ interaction.resolved
      usage.record（每次请求的 token：inputOther、output、inputCacheRead、inputCacheCreation）、llm.request（真实模型名）
  KIMI_CODE_HOME 改整个目录。
审批是先弹卡片、批准后才写 tool.call；提问是先写 tool.call 再弹卡片。所以等审批时从 interaction.request 出工具项，
批准后的 tool.call 按这份记录里出现过的审批 id 跳过（normalizer_for 按文件记着），不重复。
回复、确认、中断：会话在 tmux 里跑时经 tmux 发字、按键（终端界面：审批 1 允许一次 / 2 本会话都允许 / 3 拒绝；
提问按选项序号、再回车提交；忙时 Esc 中断这一轮）。桌面版、VS Code 扩展、不在 tmux 里的命令行只能看。
额度：Kimi Code 会员有 5 小时、7 天、本月额度和加油包余额，只有拿它的登录令牌问 api.kimi.com 才查得到，做成默认关的单项开关。
"""
import glob
import json
import os
import re
import shutil
import ssl
import subprocess
import time
import urllib.request
import uuid

TAIL_BYTES = 512 * 1024
# Kimi 的工具 → 手机认得的工具（参数名也对上：path → file_path）
TOOLS = {"Read": "Read", "Write": "Write", "Edit": "Edit", "Bash": "Bash", "Glob": "Glob", "Grep": "Grep",
         "TodoList": "TodoWrite", "FetchURL": "WebFetch", "AskUserQuestion": "AskUserQuestion", "ExitPlanMode": "ExitPlanMode",
         "Agent": "Agent"}
TODO_STATUS = {"pending": "pending", "in_progress": "in_progress", "done": "completed"}
READ_ONLY = (("连不上这个 Kimi Code 会话所在的终端窗口，只能查看", "Couldn't reach the terminal window this Kimi Code session runs in, so it's view-only.")
             if os.name == "nt" else
             ("Kimi Code 不在 tmux 中运行（或在桌面版、VS Code 中），只能查看；在 tmux 中启动 kimi，或在 Kiteline 新建任务时选择 Kimi Code（由 Kiteline 在后台运行）后即可从手机回复和确认",
              "Kimi Code isn't running in tmux (or runs in the desktop app or VS Code), so this session is view-only. "
              "Start kimi in tmux, or choose Kimi Code when creating a task in Kiteline (it runs in the background), to reply and confirm from your phone."))
# 锁文件里的 clientIdentity → 入口形态。VS Code 扩展 0.6 起把 SDK 跑在 VS Code 的扩展进程里（不再起 kimi 进程），
# 会话一打开就在 locks/sessions 下登记扩展进程的 pid，所以靠锁文件认得出来，只是只能查看
CLIENT_FORMS = {"kimi_code_cli": "cli", "kimi_code_vscode": "vscode", "kimi_code_desktop": "desktop"}
READ_ONLY_FORM = {
    "vscode": ("这个会话在 VS Code 的 Kimi Code 扩展中运行，目前只能查看：Kiteline 已为 VS Code 装好配套扩展，重启 VS Code 后即可从手机发消息"
               "（确认和中断仍需在电脑上操作）；或在 Kiteline 新建任务时选择 Kimi Code（由 Kiteline 在后台运行）",
               "This session runs in the Kimi Code extension for VS Code and is view-only for now. Kiteline has installed its companion extension "
               "for VS Code; restart VS Code to send messages from your phone (confirming and stopping still happen on your computer). "
               "Or choose Kimi Code when creating a task in Kiteline (it runs in the background)."),
    "desktop": ("这个会话在 Kimi Code 桌面版中运行，桌面版没有对外的操作接口，只能查看；在 Kiteline 新建任务时选择 Kimi Code（由 Kiteline 在后台运行），即可从手机回复和确认",
                "This session runs in the Kimi Code desktop app, which offers no external control, so it's view-only. "
                "Choose Kimi Code when creating a task in Kiteline (it runs in the background) to reply and confirm from your phone."),
}
# VS Code 里的 Kimi 面板：经配套扩展 assets/kimi-link（Kiteline for Kimi Code）从手机发消息。确认、中断只有鼠标按钮，做不了
EXTENSION_ID = "kiteline.kiteline-kimi-link"
KIMI_EXTENSION = "moonshot-ai.kimi-code"
HERE = os.path.dirname(os.path.abspath(__file__))
BEAT_FRESH = 20   # 扩展每 5 秒写一次心跳，20 秒没写就当窗口关了
VSCODE_LOCAL = ("这个会话在 VS Code 的 Kimi Code 扩展中运行。可以从手机发消息；确认和中断在 Kimi 面板里只有鼠标按钮，请在电脑上操作",
                "This session runs in the Kimi Code extension for VS Code. You can send messages from your phone; "
                "confirming and stopping are mouse-only buttons in the Kimi panel, so do them on your computer.")
# 等审批时的按钮：Kimi 终端界面的审批菜单 1 允许一次 / 2 本会话都允许 / 3 拒绝
OPTIONS = ({"key": "3", "label": "拒绝", "labelEn": "Deny", "style": "destructive"},
           {"key": "1", "label": "允许", "labelEn": "Allow", "style": "primary"},
           {"key": "2", "label": "允许，且本会话不再询问", "labelEn": "Allow for this session", "style": "normal"})
LIMIT_TTL = 10 * 60
# 终端界面欢迎框里的会话 id
SESSION_LINE = re.compile(r"Session:\s+(session_[0-9a-f-]{36})")


def create(kl):
    def ps_text():
        """「进程号 命令行」一行一个：中台的跨平台进程列举（HOST_CAPS proc.list，Windows 也行）；老中台退回 ps"""
        if hasattr(kl, "process_list"):
            return "\n".join("%d %s" % (p["pid"], p["cmd"]) for p in kl.process_list())
        try:
            return subprocess.run(["ps", "-axww", "-o", "pid=,command="], capture_output=True, text=True, timeout=5).stdout
        except (OSError, subprocess.SubprocessError):
            return ""

    def alive_since(pid, since):
        """pid 活着、且不是重启后被别的进程复用的（登记时间 / 登记文件早于进程启动就不算）；旧版中台没有这个能力时退回 pid_alive"""
        check = getattr(kl, "pid_alive_since", None)
        return check(pid, since) if check else kl.pid_alive(pid)

    # 终端：中台的通用终端层（tmux、Windows 控制台同一套，HOST_CAPS term.any）；老中台没有时只认 tmux
    _term_pane = getattr(kl, "term_pane", None) or kl.find_tmux_pane
    # Windows 控制台上的回复、确认、中断：在 Win11 真机实测过才开放（11-05：没测过的不放出来）
    WINDOWS_TESTED = True   # 12-01 Win11 实测：查看、允许、发消息、中断、关闭都通过

    def term_pane(pid):
        pane = _term_pane(pid)
        if pane and str(pane).startswith("console:") and not WINDOWS_TESTED:
            return None
        return pane

    def term_screen(pane, lines=None):
        if hasattr(kl, "term_screen"):
            return kl.term_screen(pane, lines)
        try:
            return subprocess.run(["tmux", "capture-pane", "-p", "-J", "-t", pane] + (["-S", "-%d" % lines] if lines else []),
                                  capture_output=True, text=True, timeout=5).stdout
        except (OSError, subprocess.SubprocessError):
            return ""

    def term_keys(pane, *names):
        if hasattr(kl, "term_keys"):
            return kl.term_keys(pane, *names)
        for name in names:
            term_keys(pane, name)

    KIMI_HOME = os.environ.get("KIMI_CODE_HOME") or os.path.join(kl.HOME, ".kimi-code")
    BOX = os.path.join(kl.DATA_DIR, "kimi-code", "vscode")
    # 装了 Kimi Code 扩展的 VS Code（正式版、Insiders）：配套扩展装到同一个扩展目录
    EXT_ROOTS = [os.path.join(kl.HOME, folder, "extensions") for folder in (".vscode", ".vscode-insiders")]

    def write_json(path, data):
        tmp = path + ".kl%d.tmp" % os.getpid()
        with open(tmp, "w", encoding="utf-8") as handle:
            json.dump(data, handle, ensure_ascii=False)
        os.replace(tmp, path)

    def copy_if_changed(source, target):
        with open(source, "rb") as handle:
            data = handle.read()
        try:
            with open(target, "rb") as handle:
                if handle.read() == data:
                    return False
        except OSError:
            pass
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target + ".tmp", "wb") as handle:
            handle.write(data)
        os.replace(target + ".tmp", target)
        return True

    def link_version():
        try:
            with open(os.path.join(HERE, "assets", "kimi-link", "package.json"), encoding="utf-8") as handle:
                return str(json.load(handle).get("version") or "0")
        except (OSError, ValueError):
            return "0"

    def install_link(root):
        """把 Kiteline for Kimi Code 装进这个 VS Code 扩展目录（文件 + extensions.json 登记一条），同 Cursor 插件的做法；重启 VS Code 后生效"""
        version = link_version()
        source = os.path.join(HERE, "assets", "kimi-link")
        # 插件目录正被换成新版本时扩展文件可能读不全：这轮先不装，免得把正在用的扩展当旧版本删掉（同 Cursor 插件，12-01）
        if version == "0" or not all(os.path.isfile(os.path.join(source, f)) for f in ("package.json", "extension.js")):
            return
        name = "%s-%s" % (EXTENSION_ID, version)
        folder = os.path.join(root, name)
        changed = False
        for file in ("package.json", "extension.js"):
            changed = copy_if_changed(os.path.join(HERE, "assets", "kimi-link", file), os.path.join(folder, file)) or changed
        if read_json(os.path.join(folder, "kiteline.json")) != {"dir": BOX}:
            write_json(os.path.join(folder, "kiteline.json"), {"dir": BOX})
        for old in glob.glob(os.path.join(root, EXTENSION_ID + "-*")):
            if os.path.basename(old) != name:
                shutil.rmtree(old, ignore_errors=True)
        registry = os.path.join(root, "extensions.json")
        entries = read_json(registry) if os.path.exists(registry) else []
        if not isinstance(entries, list):
            return
        mine = [e for e in entries if isinstance(e, dict) and (e.get("identifier") or {}).get("id") == EXTENSION_ID]
        if len(mine) == 1 and mine[0].get("version") == version:
            return
        posix = folder.replace("\\", "/")
        uri = "file://" + ("/" + posix if not posix.startswith("/") else posix)
        entries = [e for e in entries if e not in mine] + [{
            "identifier": {"id": EXTENSION_ID}, "version": version,
            "location": {"$mid": 1, "fsPath": folder, "external": uri, "path": posix if posix.startswith("/") else "/" + posix, "scheme": "file"},
            "relativeLocation": name,
            "metadata": {"installedTimestamp": int(time.time() * 1000), "source": "vsix", "pinned": True}}]
        write_json(registry, entries)
        kl.log("Kimi Code 插件：已在 %s 装 Kiteline for Kimi Code 扩展 %s（重启 VS Code 后生效）" % (root, version))

    def remove_link():
        for root in EXT_ROOTS:
            for old in glob.glob(os.path.join(root, EXTENSION_ID + "-*")):
                shutil.rmtree(old, ignore_errors=True)
            registry = os.path.join(root, "extensions.json")
            entries = read_json(registry)
            if isinstance(entries, list):
                kept = [e for e in entries if not (isinstance(e, dict) and (e.get("identifier") or {}).get("id") == EXTENSION_ID)]
                if len(kept) != len(entries):
                    write_json(registry, kept)

    def same_path(path):
        """比较目录用：Windows 上 Kimi 记成 c:/Users/…、VS Code 报 c:\\Users\\…，统一斜杠和大小写"""
        return os.path.normcase(os.path.normpath(path)) if isinstance(path, str) and path else ""

    def beats():
        """装了配套扩展、开着的 VS Code 窗口（扩展进程号 → 心跳）。扩展进程就是 Kimi 扩展所在的进程（同一个扩展进程）"""
        out = {}
        for path in glob.glob(os.path.join(BOX, "win-*.json")):
            data = read_json(path)
            if isinstance(data, dict) and time.time() * 1000 - (data.get("ts") or 0) < BEAT_FRESH * 1000:
                out[int(data.get("pid") or 0)] = data
        return out

    def box_call(cmd, pids, **extra):
        """经配套扩展在这些窗口里执行，等回执（6 秒）"""
        os.makedirs(BOX, exist_ok=True)
        rid = uuid.uuid4().hex[:12]
        write_json(os.path.join(BOX, "req-%s.json" % rid), dict(extra, id=rid, cmd=cmd, pids=list(pids), ts=int(time.time() * 1000)))
        ack, deadline = None, time.time() + 6
        try:
            while time.time() < deadline and ack is None:
                for path in glob.glob(os.path.join(BOX, "ack-%s-*.json" % rid)):
                    data = read_json(path)
                    if isinstance(data, dict):
                        ack = data
                time.sleep(0.1)
        finally:
            for path in glob.glob(os.path.join(BOX, "*-%s*.json" % rid)):
                try:
                    os.remove(path)
                except OSError:
                    pass
        if ack is None:
            raise RuntimeError("VS Code 没有响应：请确认 VS Code 已在安装插件后重启过")
        if not ack.get("ok"):
            raise RuntimeError("未能填入 VS Code 的 Kimi 输入框：%s" % (ack.get("error") or "未知原因"))

    def vscode_current(beat, exclude):
        """这个 VS Code 窗口的 Kimi 面板里当前那个对话：VS Code 建的（state.json 有 custom.vscode_legacy_approval）、
        在这个窗口打开的项目里、本窗口启动以后更新过的最新一个。VS Code 重启后 Kimi 面板是新的空对话，启动前的对话不算
        （它们空闲时不持锁，手机上发消息走后台续聊）"""
        since = int(beat.get("started") or 0)
        folders = {same_path(f) for f in beat.get("folders") or [] if isinstance(f, str)}
        try:
            with open(os.path.join(KIMI_HOME, "session_index.jsonl"), "rb") as handle:
                rows = [json.loads(raw) for raw in handle if raw.strip()]
        except (OSError, ValueError):
            rows = []
        best = None
        for row in rows:
            if not isinstance(row, dict) or same_path(row.get("workDir")) not in folders or row.get("sessionId") in exclude:
                continue
            state = read_json(os.path.join(row.get("sessionDir") or "", "state.json")) or {}
            if state.get("archived") or "vscode_legacy_approval" not in (state.get("custom") or {}):
                continue
            stamp = int(state.get("updatedAt") or 0)
            if stamp >= since and (best is None or stamp > best[0]):
                best = (stamp, row["sessionId"])
        return best[1] if best else None

    def read_json(path):
        try:
            return json.loads(kl.read_text(path) or "")
        except (ValueError, TypeError):
            return None

    def session_dir(sid):
        """会话目录：索引里有就用索引的，没有就在 sessions/ 下找"""
        try:
            with open(os.path.join(KIMI_HOME, "session_index.jsonl"), "rb") as handle:
                for raw in handle:
                    if sid.encode() in raw:
                        try:
                            row = json.loads(raw)
                        except ValueError:
                            continue
                        if row.get("sessionId") == sid and os.path.isdir(row.get("sessionDir") or ""):
                            return row["sessionDir"]
        except OSError:
            pass
        found = glob.glob(os.path.join(KIMI_HOME, "sessions", "*", sid))
        return found[0] if found else None

    def tool_of(name, args):
        mapped = TOOLS.get(name, name or "tool")
        args = dict(args) if isinstance(args, dict) else {}
        if "path" in args and "file_path" not in args and mapped in ("Read", "Write", "Edit"):
            args["file_path"] = args.pop("path")
        if mapped == "TodoWrite" and isinstance(args.get("todos"), list):
            args["todos"] = [{"content": t.get("title") or "", "activeForm": t.get("title") or "",
                              "status": TODO_STATUS.get(t.get("status"), "pending")}
                             for t in args["todos"] if isinstance(t, dict)]
        return mapped, args

    def display_args(display):
        """审批卡片里的 display → 工具参数（命令 / 文件）"""
        display = display if isinstance(display, dict) else {}
        if display.get("command"):
            return {"command": display["command"]}
        for key in ("path", "file", "filePath"):
            if display.get(key):
                return {"file_path": display[key]}
        return {k: v for k, v in display.items() if k != "kind" and isinstance(v, (str, int, float))}

    _approvals = {}   # 记录文件 → (大小, 这份记录里出现过的审批工具 id)

    def approval_ids(path):
        """这份记录里弹过审批的工具调用 id（这些在 interaction.request 时已出过工具项，tool.call 时跳过）"""
        try:
            size = os.path.getsize(path)
        except OSError:
            return set()
        hit = _approvals.get(path)
        if hit and hit[0] == size:
            return hit[1]
        ids = set()
        try:
            with open(path, "rb") as handle:
                for raw in handle:
                    if b'"interaction.request"' in raw and b'"approval"' in raw:
                        try:
                            entry = json.loads(raw)
                        except ValueError:
                            continue
                        if entry.get("kind") == "approval" and entry.get("toolCallId"):
                            ids.add(entry["toolCallId"])
        except OSError:
            pass
        _approvals[path] = (size, ids)
        return ids

    def kimi_normalize(offset, entry, path=None):
        """wire.jsonl 一行 → 对话项（user / text / thinking / tool / result）"""
        if not isinstance(entry, dict) or entry.get("agentId", "main") != "main":
            return []
        kind = entry.get("type")
        ts = entry.get("time") if isinstance(entry.get("time"), (int, float)) else None
        items = []

        def base():
            return {"id": "%d.%d" % (offset, len(items)), "ts": int(ts) if ts else None}

        if kind == "turn.prompt" and (entry.get("origin") or {}).get("kind", "user") == "user":
            parts = entry.get("input") if isinstance(entry.get("input"), list) else []
            text = "\n".join(p.get("text") for p in parts if isinstance(p, dict) and isinstance(p.get("text"), str))
            text, _ = kl.clip(kl.strip_reminders(text).strip(), kl.USER_TEXT_MAX)
            if text:
                items.append(dict(base(), t="user", text=text))
        elif kind == "context.append_loop_event":
            event = entry.get("event") if isinstance(entry.get("event"), dict) else {}
            etype = event.get("type")
            if etype == "content.part":
                part = event.get("part") if isinstance(event.get("part"), dict) else {}
                if part.get("type") == "text" and (part.get("text") or "").strip():
                    text, _ = kl.clip(part["text"].strip(), kl.ASSISTANT_TEXT_MAX)
                    items.append(dict(base(), t="text", text=text))
                elif part.get("type") == "think" and (part.get("think") or "").strip() and not part.get("hidden"):
                    text, _ = kl.clip(part["think"].strip(), kl.ASSISTANT_TEXT_MAX)
                    items.append(dict(base(), t="thinking", text=text))
            elif etype == "tool.call":
                if path and event.get("toolCallId") in approval_ids(path):
                    return []
                name, args = tool_of(event.get("name"), event.get("args"))
                items.append(dict(base(), t="tool", toolId=event.get("toolCallId"), name=name,
                                  brief=kl.tool_brief(name, args), input=kl.shrink(args)))
            elif etype == "tool.result":
                result = event.get("result") if isinstance(event.get("result"), dict) else {}
                output = result.get("output")
                if isinstance(output, list):
                    output = "\n".join(p.get("text") for p in output if isinstance(p, dict) and isinstance(p.get("text"), str))
                text, _ = kl.clip(output if isinstance(output, str) else json.dumps(output, ensure_ascii=False), kl.TOOL_RESULT_MAX)
                items.append(dict(base(), t="result", toolId=event.get("toolCallId"), text=text,
                                  isError=bool(result.get("isError"))))
        elif kind == "turn.ended" and entry.get("reason") == "cancelled":
            items.append(dict(base(), t="event", text="已中断"))
        elif kind == "interaction.request" and entry.get("kind") == "approval":
            request = entry.get("request") if isinstance(entry.get("request"), dict) else {}
            name, args = tool_of(request.get("toolName"), display_args(request.get("display")))
            items.append(dict(base(), t="tool", toolId=entry.get("toolCallId"), name=name,
                              brief=kl.tool_brief(name, args), input=kl.shrink(args)))
        return items

    def scan(path):
        """记录尾巴：第一句、最后一句回复、忙不忙、还没答的确认"""
        note = {"first": None, "message": None, "messageId": None, "busy": False, "pending": None, "model": None, "last": 0}
        try:
            size = os.path.getsize(path)
            with open(path, "rb") as handle:
                handle.seek(max(0, size - TAIL_BYTES))
                lines = handle.read().splitlines()
        except OSError:
            return note
        open_requests = {}
        for raw in lines:
            if b'"tools_snapshot"' in raw or b'"tool_select.' in raw:
                continue
            try:
                entry = json.loads(raw)
            except ValueError:
                continue
            if not isinstance(entry, dict) or entry.get("agentId", "main") != "main":
                continue
            kind = entry.get("type")
            if isinstance(entry.get("time"), (int, float)):
                note["last"] = int(entry["time"])
            # 2.8 起不再写 llm.request：真实模型名在每轮结束的 turn.ended.replyModel；还没结束过一轮时先用配置里的模型别名
            if kind == "turn.ended" and isinstance(entry.get("replyModel"), dict) and entry["replyModel"].get("model"):
                note["model"] = entry["replyModel"]["model"]
            elif kind in ("usage.record", "profile.bind") and not note["model"] and (entry.get("model") or entry.get("modelAlias")):
                note["model"] = entry.get("model") or entry.get("modelAlias")
            if kind == "turn.prompt":
                parts = entry.get("input") if isinstance(entry.get("input"), list) else []
                text = " ".join(p.get("text") for p in parts if isinstance(p, dict) and isinstance(p.get("text"), str)).strip()
                if text and (entry.get("origin") or {}).get("kind", "user") == "user":
                    note["first"] = note["first"] or text
                note["busy"] = True
            elif kind == "agent.turn.started":
                note["busy"] = True
            elif kind in ("turn.ended", "agent.turn.ended", "prompt.completed", "prompt.aborted"):
                note["busy"] = False
                open_requests.clear()
            elif kind == "interaction.request":
                open_requests[entry.get("id")] = entry
            elif kind == "interaction.resolved":
                open_requests.pop(entry.get("id"), None)
            elif kind == "llm.request" and entry.get("model"):
                note["model"] = entry["model"]
            elif kind == "context.append_loop_event":
                event = entry.get("event") if isinstance(entry.get("event"), dict) else {}
                part = event.get("part") if isinstance(event.get("part"), dict) else {}
                if event.get("type") == "content.part" and part.get("type") == "text" and (part.get("text") or "").strip():
                    note["message"], note["messageId"] = part["text"].strip(), event.get("uuid")
        if open_requests:
            note["pending"] = list(open_requests.values())[-1]
        return note

    def usage_scan(path):
        """一份记录的 token：usage.record 一次请求一行（inputOther 不含缓存，同 Claude 的口径）；模型名取最近一次 llm.request 的。
        Kimi Code 不记花费"""
        buckets, model, cwd = {}, None, None
        state = read_json(os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(path))), "state.json")) or {}
        cwd, sid = state.get("cwd"), state.get("id")
        try:
            handle = open(path, "rb")
        except OSError:
            return []
        with handle:
            for raw in handle:
                if b'"llm.request"' in raw:
                    try:
                        model = json.loads(raw).get("model") or model
                    except ValueError:
                        pass
                    continue
                if b'"usage.record"' not in raw:
                    continue
                try:
                    entry = json.loads(raw)
                except ValueError:
                    continue
                usage = entry.get("usage") if isinstance(entry.get("usage"), dict) else None
                ts = entry.get("time")
                if entry.get("type") != "usage.record" or not usage or not isinstance(ts, (int, float)):
                    continue
                values = (usage.get("inputOther"), usage.get("output"), usage.get("inputCacheRead"),
                          usage.get("inputCacheCreation"), 1)
                kl.usage_bucket(buckets, int(ts), model or entry.get("model") or "unknown", values, cwd=cwd, session=sid)
        return list(buckets.values())

    _cwds = {}   # pid → 工作目录（进程活着时不会变的，按 pid 记着）

    def kimi_processes():
        """本机的 Kimi Code 进程（Node 把进程名设成 kimi-code）→ 工作目录"""
        try:
            out = ps_text()
        except (OSError, subprocess.SubprocessError):
            return {}
        procs = {}
        for line in out.splitlines():
            parts = line.strip().split(None, 1)
            # Linux / Mac：Node 把进程名设成 kimi-code；Windows 改不了进程名，命令行是 node …\@moonshot-ai\kimi-code\dist\main.mjs（12-01 Win11 实测）
            command = parts[1].strip().replace("\\", "/").lower() if len(parts) == 2 else ""
            if len(parts) == 2 and parts[0].isdigit() and (command == "kimi-code" or ("@moonshot-ai/kimi-code/" in command and "main.mjs" in command)):
                pid = int(parts[0])
                if pid not in _cwds:
                    _cwds[pid] = process_cwd(pid)
                procs[pid] = _cwds[pid]
        for pid in list(_cwds):
            if pid not in procs:
                _cwds.pop(pid, None)
        return procs

    def process_cwd(pid):
        if hasattr(kl, "process_cwd"):   # 中台的跨平台版（HOST_CAPS proc.cwd，Windows 读 PEB；12-08 Win11 实测之前 Windows 上拿不到，新会话认不回来）
            return kl.process_cwd(pid)
        try:
            return os.readlink("/proc/%d/cwd" % pid)
        except OSError:
            pass
        try:   # Mac：没有 /proc
            out = subprocess.run([getattr(kl, "LSOF", "lsof"), "-a", "-p", str(pid), "-d", "cwd", "-Fn"], capture_output=True, text=True, timeout=5).stdout
            return next((l[1:] for l in out.splitlines() if l.startswith("n")), None)
        except (OSError, subprocess.SubprocessError):
            return None

    def same_dir(a, b):
        if not a or not b:
            return False
        return os.path.normcase(os.path.normpath(a)).rstrip("\\/") == os.path.normcase(os.path.normpath(b)).rstrip("\\/")

    def newest_in(cwd, exclude):
        """这个工作目录下最近更新的会话（还没被别的进程占的）"""
        best = None
        try:
            with open(os.path.join(KIMI_HOME, "session_index.jsonl"), "rb") as handle:
                rows = [json.loads(raw) for raw in handle if raw.strip()]
        except (OSError, ValueError):
            rows = []
        for row in rows:
            # Windows 上索引里写的是 C:/x/y，进程工作目录是 C:\\x\\y（12-08 Win11 实测）：比较前统一
            if not isinstance(row, dict) or not same_dir(row.get("workDir"), cwd) or row.get("sessionId") in exclude:
                continue
            state = read_json(os.path.join(row.get("sessionDir") or "", "state.json")) or {}
            if state.get("archived"):
                continue
            stamp = state.get("updatedAt") or 0
            if best is None or stamp > best[0]:
                best = (stamp, row["sessionId"])
        return best[1] if best else None

    def https_context():
        context = ssl.create_default_context()
        try:
            import certifi
            context.load_verify_locations(certifi.where())
        except Exception:   # noqa: BLE001 —— 没有 certifi 就只用系统的
            pass
        return context

    def access_token():
        """Kimi Code 登录后存在本机的令牌（credentials/*.json 里的 access_token，没过期的）；用钥匙串存的拿不到"""
        best = None
        for path in glob.glob(os.path.join(KIMI_HOME, "credentials", "*.json")):
            record = read_json(path)
            if not isinstance(record, dict) or not record.get("access_token"):
                continue
            expires = record.get("expires_at") or 0
            expires = expires / 1000.0 if expires > 1e11 else expires
            if expires and expires < time.time():
                continue
            if best is None or expires > best[0]:
                best = (expires, record["access_token"])
        return best[1] if best else None

    def base_url():
        config = kl.read_text(os.path.join(KIMI_HOME, "config.toml")) or ""
        override = os.environ.get("KIMI_CODE_BASE_URL")
        if override:
            return override.rstrip("/")
        # 登录的是国际站（api.kimi.ai）时，托管的服务地址写在配置里
        return "https://api.kimi.ai/coding/v1" if "api.kimi.ai" in config else "https://api.kimi.com/coding/v1"

    class KimiCode(kl.AgentPlugin):
        name = "Kimi Code"

        def __init__(self):
            self.pids = {}
            self.pending = {}     # 会话 id → 还没答的确认（interaction.request）
            self.limit_cache = (0, None)
            self.forms = {}       # 会话 id → cli / vscode / desktop
            self.pid_sids = {}    # kimi 进程 → 它持过锁的会话（一轮结束放锁后靠它认）
            self.windows = {}     # 装了配套扩展、开着 Kimi 的 VS Code 窗口：扩展进程号 → 心跳
            self.cwds = {}
            self.fills = {}       # 会话 id → 等电脑端把 VS Code 切到前台再填的字
            self.installed = 0

        def ensure(self):
            """装了 Kimi Code 扩展的 VS Code 里装配套扩展；每 10 分钟对一遍"""
            if time.time() - self.installed < 600:
                return
            self.installed = time.time()
            for root in EXT_ROOTS:
                if glob.glob(os.path.join(root, KIMI_EXTENSION + "-*")):
                    try:
                        os.makedirs(BOX, exist_ok=True)
                        install_link(root)
                    except OSError as exc:
                        kl.log("Kimi Code 插件：装 VS Code 配套扩展失败：%s" % exc)
            for path in glob.glob(os.path.join(BOX, "req-*.json")) + glob.glob(os.path.join(BOX, "ack-*.json")):
                try:
                    if os.path.getmtime(path) < time.time() - 60:
                        os.remove(path)
                except OSError:
                    pass

        def disable(self):
            remove_link()

        normalize = staticmethod(kimi_normalize)

        def normalizer_for(self, path):
            return lambda offset, entry: kimi_normalize(offset, entry, path)

        def launch(self, cwd, resume=None):
            """Kiteline 在自己的后台伪终端里起 Kimi Code 的配方（中台 hosted_start 带 agent 时调）：不用用户自己开 tmux，
            起来以后读屏、发字、按键都走通用终端层。字样照 kimi 2.5（11-13） 实测的画面写（比较时不分大小写）"""
            if resume and not (4 <= len(str(resume)) <= 128 and all(c.isalnum() or c in "_.:-" for c in str(resume))):
                return None
            return {"argv": ["kimi"] + (["--session", str(resume)] if resume else []),
                    # 右下角的上下文用量出来 = 进了主界面
                    "ready": ["context:"],
                    # 第一次在这个文件夹里跑会问信不信任它（默认选中「Trust and continue」）：用户在 Kiteline 里选了这个项目开任务，回车。
                    # 2.9 起标题改成「Trust this project?」（12-08 Mac 新目录实测，只认旧字样会停在框上 40 秒后报没启动完成）
                    "answers": [{"when": "trust this folder?", "keys": ["Enter"]}, {"when": "trust this project?", "keys": ["Enter"]}],
                    "settle": 1.0}

        def detect(self):
            command = shutil.which("kimi")
            return {"installed": os.path.isdir(KIMI_HOME) or bool(command), "forms": {"cli": ""} if command else {}}

        def live(self):
            """开着的会话 → (pid, 锁文件内容)。锁文件只在一轮进行中才有（11-04 实测 2.5.0），空闲的会话靠进程认：
            进程名 kimi-code → 在 tmux 里就从屏幕历史找欢迎框的「Session: session_…」，不然取它工作目录下最近的会话"""
            found, taken = {}, set()
            for lock in glob.glob(os.path.join(KIMI_HOME, "locks", "sessions", "*.lock")):
                record = read_json(lock)
                try:
                    pid = int(record["pid"])
                except (KeyError, TypeError, ValueError):
                    continue
                if alive_since(pid, lock):
                    sid = os.path.basename(lock)[:-len(".lock")]
                    found[sid] = (pid, record)
                    taken.add(pid)
                    self.pid_sids[pid] = sid
            procs = kimi_processes()
            for pid in [p for p in self.pid_sids if p not in procs and p not in taken]:
                self.pid_sids.pop(pid, None)
            for pid, cwd in procs.items():
                if pid in taken:
                    continue
                # 一轮进行中持锁时记下的会话：2.8 新会话的欢迎框里没有会话号（第一句发出后才建），Windows 上又取不到进程的工作目录，
                # 一轮结束、锁一放就认不回来了（12-01 Win11 实测）
                sid = self.pid_sids.get(pid)
                pane = term_pane(pid)
                if pane and not sid:
                    hits = SESSION_LINE.findall(term_screen(pane, 5000) or "")
                    sid = hits[-1] if hits else None
                if not sid and cwd:
                    sid = newest_in(cwd, set(found))
                if sid and sid not in found:
                    found[sid] = (pid, {})
            # VS Code 的 Kimi 面板：一轮进行中才持锁，空闲时靠配套扩展的心跳认「面板里当前那个对话」
            for pid, beat in beats().items():
                if beat.get("remote") or not beat.get("kimi") or pid in taken:
                    continue
                sid = vscode_current(beat, set(found))
                if sid:
                    found[sid] = (pid, {"clientIdentity": "kimi_code_vscode", "startedAt": beat.get("started")})
            return found

        def sessions(self):
            out = []
            now = int(time.time() * 1000)
            self.ensure()
            self.windows = {pid: beat for pid, beat in beats().items() if beat.get("kimi") and not beat.get("remote")}
            for sid, (pid, record) in self.live().items():
                folder = session_dir(sid)
                if not folder:
                    continue
                state = read_json(os.path.join(folder, "state.json")) or {}
                wire = os.path.join(folder, "agents", "main", "wire.jsonl")
                note = scan(wire) if os.path.isfile(wire) else scan("")
                updated = int(os.path.getmtime(wire) * 1000) if os.path.isfile(wire) else int(state.get("updatedAt") or now)
                cwd = state.get("cwd") or ""
                self.cwds[sid] = cwd
                # Windows 上存活的扩展进程也可能有 console 标识。先认 SDK 的身份，不能把面板消息发给控制台。
                client = record.get("clientIdentity") or "kimi_code_cli"
                form = CLIENT_FORMS.get(client, "cli" if "cli" in client else client)
                tmux = term_pane(pid) if form == "cli" else None
                self.pids[sid] = pid
                pending = note["pending"]
                self.pending[sid] = pending
                pending_tool, pending_id = None, None
                if pending:
                    request = pending.get("request") if isinstance(pending.get("request"), dict) else {}
                    if pending.get("kind") == "question":
                        pending_tool, reason, waiting = "AskUserQuestion", "等待回答提问", "等待你回答"
                    else:
                        pending_tool, args = tool_of(request.get("toolName"), display_args(request.get("display")))
                        reason, waiting = "等待确认：%s" % kl.tool_brief(pending_tool, args), "等待你确认 %s" % pending_tool
                    pending_id = pending.get("toolCallId")
                    activity = "waiting"
                elif note["busy"]:
                    activity, reason, waiting = "busy", "正在工作", None
                else:
                    activity, reason, waiting = "idle", note["message"], None
                title = state.get("title") if state.get("title") and state.get("titleKind") != "placeholder" else None
                title = (title or note["first"] or state.get("lastPrompt") or sid[8:16])[:60]
                ro_text = READ_ONLY_FORM.get(form, READ_ONLY)
                self.forms[sid] = form
                # VS Code 里、装了配套扩展的窗口：能从手机发消息（确认、中断只能在电脑上）
                window = self.windows.get(pid) if form == "vscode" else None
                sendable = bool(tmux) or bool(window)
                out.append({
                    "pid": pid, "sessionId": sid, "name": title, "title": title, "cwd": cwd, "cwdShort": kl.display_cwd(cwd),
                    "status": activity, "waitingFor": waiting, "needs": None, "detail": None, "activity": activity, "reason": reason,
                    "activityText": None, "message": note["message"], "messageUuid": note["messageId"], "error": None, "effort": None,
                    "subagents": 0, "pendingTool": pending_tool, "pendingId": pending_id,
                    "startedAt": record.get("startedAt") or state.get("createdAt"), "statusUpdatedAt": None,
                    "updatedAt": updated, "version": None, "entrypoint": "kimi-" + form,
                    "sessionKind": None, "tmuxPane": tmux, "usage": None, "transcriptPath": wire if os.path.isfile(wire) else None,
                    "transcriptUpdatedAt": updated, "agent": "kimi-code", "model": note["model"],
                    "readOnly": not sendable, "readOnlyReason": None if tmux else (VSCODE_LOCAL[0] if window else ro_text[0]),
                    "readOnlyReasonEn": None if tmux else (VSCODE_LOCAL[1] if window else ro_text[1]),
                })
            return out

        def pending_options(self, snap):
            if snap.get("readOnly") or snap.get("pendingTool") in ("AskUserQuestion", "ExitPlanMode") \
                    or self.forms.get(snap.get("sessionId")) == "vscode":
                return None
            return OPTIONS

        def _pid(self, sid):
            pid = self.pids.get(sid)
            if self.forms.get(sid) != "cli" or not pid or not term_pane(pid):
                raise RuntimeError("这个 Kimi Code 会话不在 tmux 里运行，只能查看；在 tmux 中启动 kimi，或在 Kiteline 新建任务时选择 Kimi Code（由 Kiteline 在后台运行）后，就可以从手机回复和确认")
            return pid

        def send(self, sid, text, images):
            if images:
                text = (text + "\n" + "\n".join("@" + p for p in images)).strip()
            pid = self.pids.get(sid)
            if self.forms.get(sid) == "vscode":
                return self.send_vscode(sid, pid, text)
            kl.tmux_send(self._pid(sid), text, [], True)
            return "已发送"

        def send_vscode(self, sid, pid, text):
            """VS Code 的 Kimi 面板：动作单交给电脑端——把这个 VS Code 窗口切到前台 → 回头请插件填字（配套扩展聚焦 Kimi 输入框、
            文字放进剪贴板）→ 核对前台后按粘贴键（VS Code 的粘贴命令进不了 Kimi 的网页面板）→ 回车（Kimi 设成 Ctrl+回车发送时按 Ctrl/⌘+回车）。
            Kimi 忙时发的会进它自己的排队；等确认时不发（回车不会替你确认，但确认卡片要先在电脑上点）"""
            window = self.windows.get(pid)
            if not window:
                raise RuntimeError(READ_ONLY_FORM["vscode"][0])
            if not text:
                raise RuntimeError("消息是空的")
            if self.pending.get(sid):
                raise RuntimeError("Kimi Code 正在 VS Code 中等你确认，请先在电脑上作出选择")
            if "keys" not in getattr(self, "host_ui", ()):
                raise RuntimeError("电脑上的 Kiteline 版本较旧，不能往 VS Code 的 Kimi 面板发消息，请更新 Kiteline")
            cwd = self.cwds.get(sid) or ""
            folders = [f for f in window.get("folders") or [] if same_path(f) == same_path(cwd)] or list(window.get("folders") or [cwd])
            self.fills[sid] = {"text": text, "pid": pid, "ts": time.time()}
            return {"message": "已发送", "ui": [{"do": "focus", "app": "vscode", "folder": folders[0]},
                                                {"do": "plugin", "step": "fill"}, {"do": "key", "name": "paste"},
                                                {"do": "key", "name": "mod+enter" if window.get("ctrlEnter") else "enter"}]}

        def ui_step(self, sid, step):
            """动作单里的「填字」：电脑端已经把 VS Code 切到前台，配套扩展聚焦 Kimi 输入框、把文字放进剪贴板"""
            fill = self.fills.pop(sid, None)
            if step != "fill" or not fill or time.time() - fill["ts"] > 60:
                raise RuntimeError("要发送的内容已过期，请重新发送")
            box_call("fill", [fill["pid"]], text=fill["text"])
            return "已填入"

        def key(self, sid, key):
            if self.forms.get(sid) == "vscode":
                raise RuntimeError(VSCODE_LOCAL[0])
            # 等审批：1 / 2 / 3；没有待确认时 Esc 中断这一轮
            kl.tmux_send(self._pid(sid), "", [key], False)
            return "已选择" if key not in ("esc", "escape") else "已发送 Esc"

        def answer(self, sid, answers):
            if self.forms.get(sid) == "vscode":
                raise RuntimeError(VSCODE_LOCAL[0])
            pid = self._pid(sid)
            pending = self.pending.get(sid)
            if not pending or pending.get("kind") != "question":
                raise RuntimeError("这个 Kimi Code 会话现在没有待回答的提问")
            questions = (pending.get("request") or {}).get("questions") or []
            keys = []
            for index, question in enumerate(questions):
                labels = [o.get("label") for o in question.get("options") or [] if isinstance(o, dict)]
                picked = kl._answer_for(answers, question.get("question"), index)
                choice = next((p for p in picked if p in labels), None)
                if choice is None:
                    raise RuntimeError("Kimi Code 的提问暂不支持从手机填写自定义答案，请从选项中选择")
                number = labels.index(choice) + 1
                if number > 4:
                    raise RuntimeError("这个选项需要在电脑上选择")
                keys.append(str(number))
            # 每题按序号，最后在「Ready to submit」那页回车提交
            for key in keys:
                kl.tmux_send(pid, "", [key], False)
                time.sleep(0.3)
            kl.tmux_send(pid, "", [], True)
            return "已回答"

        def closable(self, snap):
            return self.forms.get(snap.get("sessionId")) == "cli" and bool(snap.get("tmuxPane"))

        def close(self, sid):
            pid = self._pid(sid)
            if self.pending.get(sid):
                raise RuntimeError("Kimi Code 正在等你确认。终端中的会话需输入 /exit 并按回车才能关闭，此时回车会替你选中确认菜单中的选项，"
                                   "因此会话未关闭。请先在确认卡片中作出选择，再关闭会话")
            kl.tmux_send(pid, "/exit", [], True)
            return "已关闭会话"

        def usage(self, since_ms):
            out = []
            for path in kl.recent_files([os.path.join(KIMI_HOME, "sessions")], ".jsonl", since_ms):
                if os.path.basename(path) == "wire.jsonl" and os.path.basename(os.path.dirname(path)) == "main":
                    out.extend(r for r in kl.cached_usage(path, usage_scan) if r["ts"] + 3600000 > since_ms)
            return out

        def limits(self):
            on = getattr(self, "option_on", None)
            if not on or not on("usage"):
                return None
            at, cached = self.limit_cache
            if time.time() - at < LIMIT_TTL:
                return cached
            result = None
            token = access_token()
            if token:
                try:
                    request = urllib.request.Request(base_url() + "/usages", headers={
                        "Authorization": "Bearer " + token, "Accept": "application/json"})
                    with urllib.request.urlopen(request, timeout=8, context=https_context()) as response:
                        result = self.parse_limits(json.loads(response.read().decode("utf-8")))
                except Exception:   # noqa: BLE001 —— 查不到就不显示，过一会再试
                    result = None
            self.limit_cache = (time.time(), result)
            return result

        @staticmethod
        def parse_limits(payload):
            """/usages 的返回 → 规范 4.5 的格式（used_ratio 是 0~1 的比例）"""
            if not isinstance(payload, dict):
                return None
            usages = payload.get("usages") if isinstance(payload.get("usages"), dict) else {}
            windows = []
            for key, kind in (("limit_5h", "five_hour"), ("limit_7d", "seven_day"), ("limit_month_total", "month")):
                entry = usages.get(key)
                if not isinstance(entry, dict):
                    continue
                try:
                    ratio = float(entry.get("used_ratio"))
                except (TypeError, ValueError):
                    continue
                window = {"kind": kind, "percent": round(ratio * 100 if ratio <= 1.0 else ratio, 1)}
                reset = kl.parse_ts(entry.get("reset_time")) if isinstance(entry.get("reset_time"), str) else None
                if reset:
                    window["resetsAt"] = reset
                windows.append(window)
            balances = []
            wallet = payload.get("boosterWallet") if isinstance(payload.get("boosterWallet"), dict) else {}
            balance = wallet.get("balance") if isinstance(wallet.get("balance"), dict) else {}
            if balance.get("type") == "BOOSTER":
                try:
                    left = int(balance.get("amountLeft") or 0) / 1e6 / 100.0
                    currency = ((wallet.get("monthlyChargeLimit") or {}).get("currency") or
                                (wallet.get("monthlyUsed") or {}).get("currency") or "USD")
                    balances.append({"currency": currency, "amount": "%.2f" % left, "kind": "main"})
                except (TypeError, ValueError):
                    pass
            if not windows and not balances:
                return None
            return {"at": int(time.time() * 1000), "windows": windows, "balances": balances}

    return KimiCode()
