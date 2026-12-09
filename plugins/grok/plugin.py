"""Grok Build（xAI 的终端编程 agent，命令 grok）：单独下发的插件。

11-04 对 1.0.70 实测（隔离 HOME + 假模型 tools/agent-probe/fakellm.py，~/.grok/config.toml 的 [model.x] 配自定义地址，不用账号）：
  ~/.grok/sessions/<URL 编码的工作目录>/<会话 id（UUIDv7）>/（GROK_HOME 改目录）：
    summary.json    info.cwd、generated_title / session_summary、current_model_id、created_at、session_kind
    updates.jsonl   ACP 的 session/update，一行一个、实时写；回复的流式分片 Grok 自己合好了才写（一条消息一行）：
                    user_message_chunk / agent_message_chunk / agent_thought_chunk、tool_call（toolCallId、title、rawInput）、
                    tool_call_update（status completed / failed、content）、plan、turn_completed（stop_reason、这一轮的 usage）
    events.jsonl    turn_started / turn_ended、phase_changed（waiting_for_model / tool_execution / permission_prompt……）、
                    permission_requested / permission_resolved（allow / deny）
  进程一直开着自己会话的 events.jsonl：按进程打开的文件对上会话（Linux /proc，Mac lsof）。
  确认框：1 以后全部自动允许 / 2 总是允许这条 / 3 允许 / 4 拒绝 / 5 永不允许，按数字就提交；提问框按选项数字（z 自己填），回车提交。
  忙时发的消息 Grok 自己排队；中断是 Ctrl+C（Esc 不中断），在「等模型」时中断不写 turn_ended、还把那句话放回输入框，
  所以在 tmux 里以界面为准（忙时状态行有 [stop]），中断后 Ctrl+U 清掉输入框。
用量：turn_completed 的 usage 按模型（modelUsage），inputTokens 含读缓存（11-04 用 FAKE_CACHED_TOKENS 实测），换成不含缓存的口径。
"""
import glob
import json
import hashlib
import os
import re
import shutil
import sqlite3
import subprocess
import time
from urllib.parse import unquote

TOOLS = {"run_terminal_command": "Bash", "read_file": "Read", "search_replace": "Edit", "write": "Write", "grep": "Grep",
         "list_dir": "LS", "todo_write": "TodoWrite", "ask_user_question": "AskUserQuestion", "spawn_subagent": "Agent",
         "exit_plan_mode": "ExitPlanMode", "monitor": "Bash"}
TAIL_BYTES = 512 * 1024
BUSY_MARKS = ("[stop]", "Ctrl+c:cancel")
READ_ONLY = (("连不上这个 Grok Build 会话所在的终端窗口，只能查看", "Couldn't reach the terminal window this Grok Build session runs in, so it's view-only.")
             if os.name == "nt" else
             ("Grok Build 不在 tmux 中运行，只能查看；在 tmux 中启动 grok，或在 Kiteline 新建任务时选择 Grok Build（由 Kiteline 在后台运行）后即可从手机回复和确认",
              "Grok Build isn't running in tmux, so this session is view-only. Start grok in tmux, or choose Grok Build when creating a task in Kiteline (it runs in the background), to reply and confirm from your phone."))
# 确认框：数字就提交。3 允许 / 2 总是允许这条命令 / 4 拒绝
# 2.0（unified 通道，Cursor 那套工具名）：Shell / Read / StrReplace / Write / Glob / Grep / Delete / TodoWrite / AskQuestion / Task
TOOLS_V2 = {"Shell": "Bash", "StrReplace": "Edit", "AskQuestion": "AskUserQuestion", "Task": "Agent"}
ASK_NAMES = ("ask_user_question", "AskQuestion")
# 2.0 的确认框有两种，编号不同，按数字就提交（12-08 对 2.0.15 实测）：
#   逐条询问（agent 模式）：1 总是允许这条 / 3 允许 / 4 拒绝 / 5 永不允许
#   auto-review 拦下来的：  2 允许 / 3 拒绝 / 4 永不允许，「总是允许」那行没有编号（Win11 实测：写死 3 = 允许时按成了拒绝）
# 所以按钮用固定的键名（老版电脑端也放行的 1 / 2 / 4；esc 是中断，不能占），按的时候读屏幕上「Yes, proceed」等前面的实际数字再按
OPTIONS_V2 = ({"key": "4", "label": "拒绝", "labelEn": "Deny", "style": "destructive"},
              {"key": "1", "label": "允许", "labelEn": "Allow", "style": "primary"},
              {"key": "2", "label": "总是允许这条命令", "labelEn": "Always allow this command", "style": "normal"})
V2_ACTIONS = {"1": "allow", "2": "always", "4": "reject"}
APPROVAL_V2 = ("Yes, proceed", "No, reject")
OPTIONS = ({"key": "4", "label": "拒绝", "labelEn": "Deny", "style": "destructive"},
           {"key": "3", "label": "允许", "labelEn": "Allow", "style": "primary"},
           {"key": "2", "label": "总是允许这条命令", "labelEn": "Always allow this command", "style": "normal"})


def create(kl):
    def ps_text():
        """「进程号 命令行」一行一个：中台的跨平台进程列举（HOST_CAPS proc.list，Windows 也行）；老中台退回 ps"""
        if hasattr(kl, "process_list"):
            return "\n".join("%d %s" % (p["pid"], p["cmd"]) for p in kl.process_list())
        try:
            return subprocess.run(["ps", "-axww", "-o", "pid=,command="], capture_output=True, text=True, timeout=5).stdout
        except (OSError, subprocess.SubprocessError):
            return ""

    # 终端：中台的通用终端层（tmux、Windows 控制台同一套，HOST_CAPS term.any）；老中台没有时只认 tmux
    _term_pane = getattr(kl, "term_pane", None) or kl.find_tmux_pane
    # Windows 控制台上的回复、确认、中断：在 Win11 真机实测过才开放（11-05：没测过的不放出来）
    WINDOWS_TESTED = True   # 12-01 Win11 实测：查看、发消息、允许、中断（Ctrl+C）、关闭都通过；会话靠 active_sessions.json 认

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

    GROK_HOME = os.environ.get("GROK_HOME") or os.path.join(kl.HOME, ".grok")
    SESSIONS = os.path.join(GROK_HOME, "sessions")
    # 2.0 起的「unified」通道（config.toml [cli] channel = "unified"，agent-host 守护进程跑会话）：会话在 agent-host/sessions/<id>/，
    # grok 进程拿着 agent-host/session-leases/<id>.lock。对话不再写 updates.jsonl，在 session.sqlite 里，
    # 插件把它抄进自己的一份 jsonl（UNIFIED_COPY），交给中台按记录文件跟——历史、搜索、实时推送都走和 1.x 一样的路
    UNIFIED = os.path.join(GROK_HOME, "agent-host", "sessions")
    LEASES = os.path.join(GROK_HOME, "agent-host", "session-leases")
    UNIFIED_COPY = os.path.join(kl.DATA_DIR, "plugins", "grok", "unified")

    def read_json(path):
        try:
            return json.loads(kl.read_text(path) or "")
        except (ValueError, TypeError):
            return None

    def tail_lines(path, size=TAIL_BYTES):
        try:
            total = os.path.getsize(path)
            with open(path, "rb") as handle:
                handle.seek(max(0, total - size))
                return handle.read().splitlines()
        except OSError:
            return []

    def text_of(content):
        if isinstance(content, dict):
            content = [content]
        out = []
        for part in content if isinstance(content, list) else []:
            if not isinstance(part, dict):
                continue
            inner = part.get("content") if part.get("type") == "content" else part
            if isinstance(inner, dict) and isinstance(inner.get("text"), str):
                out.append(inner["text"])
        return "\n".join(out)

    def tool_of(name, args):
        mapped = TOOLS.get(name, name or "tool")
        args = dict(args) if isinstance(args, dict) else {}
        if name in TOOLS_V2 or name in ("Read", "Write", "Glob", "Grep", "Delete"):
            mapped = TOOLS_V2.get(name, name)
            if "path" in args and mapped in ("Read", "Edit", "Write", "Delete"):
                args["file_path"] = args.pop("path")
            if mapped == "Write" and "contents" in args:
                args["content"] = args.pop("contents")
            if mapped == "Glob":
                if "glob_pattern" in args:
                    args["pattern"] = args.pop("glob_pattern")
                if "target_directory" in args:
                    args["path"] = args.pop("target_directory")
            if mapped == "AskUserQuestion" and isinstance(args.get("questions"), list):
                # 换成客户端认的格式（同 Claude 的 AskUserQuestion）：question / options[{label}] / multiSelect
                args["questions"] = [{"question": q.get("prompt") or q.get("question") or "", "header": q.get("id") or "",
                                      "multiSelect": bool(q.get("allow_multiple") or q.get("allowMultiple")),
                                      "options": [{"label": o.get("label") or "", "description": ""}
                                                  for o in q.get("options") or [] if isinstance(o, dict)]}
                                     for q in args["questions"] if isinstance(q, dict)]
        if mapped == "Read" and "target_file" in args:
            args["file_path"] = args.pop("target_file")
        if mapped == "LS" and "target_directory" in args:
            args["path"] = args.pop("target_directory")
        if mapped == "TodoWrite" and isinstance(args.get("todos"), list):
            args["todos"] = [{"content": t.get("content") or t.get("title") or "", "activeForm": t.get("content") or "",
                              "status": "completed" if t.get("status") in ("completed", "done", "cancelled") else t.get("status") or "pending"}
                             for t in args["todos"] if isinstance(t, dict)]
        return mapped, args

    def call_name(update):
        meta = (update.get("_meta") or {}).get("x.ai/tool") if isinstance(update.get("_meta"), dict) else None
        return (meta or {}).get("name") or update.get("title")

    def grok_normalize(offset, entry):
        """updates.jsonl 一行 → 对话项（2.0 的会话是插件抄出来的 jsonl，一行一条消息）"""
        if isinstance(entry, dict) and entry.get("kl") == "grok-unified":
            return u_items(offset, entry.get("message") if isinstance(entry.get("message"), dict) else {}, entry.get("ts"))
        params = entry.get("params") if isinstance(entry, dict) and isinstance(entry.get("params"), dict) else {}
        update = params.get("update") if isinstance(params.get("update"), dict) else {}
        kind = update.get("sessionUpdate")
        meta = params.get("_meta") if isinstance(params.get("_meta"), dict) else {}
        ts = meta.get("agentTimestampMs") or ((entry.get("timestamp") or 0) * 1000) or None
        items = []

        def base():
            return {"id": "%d.%d" % (offset, len(items)), "ts": int(ts) if ts else None}

        if kind == "user_message_chunk":
            text, _ = kl.clip(kl.strip_reminders(text_of(update.get("content"))).strip(), kl.USER_TEXT_MAX)
            if text:
                items.append(dict(base(), t="user", text=text))
        elif kind in ("agent_message_chunk", "agent_thought_chunk"):
            text = text_of(update.get("content")).strip()
            if text:
                items.append(dict(base(), t="text" if kind == "agent_message_chunk" else "thinking",
                                  text=kl.clip(text, kl.ASSISTANT_TEXT_MAX)[0]))
        elif kind == "tool_call":
            name, args = tool_of(call_name(update), update.get("rawInput"))
            items.append(dict(base(), t="tool", toolId=update.get("toolCallId"), name=name,
                              brief=kl.tool_brief(name, args), input=kl.shrink(args)))
        elif kind == "tool_call_update" and update.get("status") in ("completed", "failed"):
            text = text_of(update.get("content"))
            items.append(dict(base(), t="result", toolId=update.get("toolCallId"), text=kl.clip(text, kl.TOOL_RESULT_MAX)[0],
                              isError=update.get("status") == "failed"))
        elif kind == "plan" and isinstance(update.get("entries"), list):
            todos = [{"content": e.get("content") or "", "activeForm": e.get("content") or "",
                      "status": "completed" if e.get("status") == "completed" else e.get("status") or "pending"}
                     for e in update["entries"] if isinstance(e, dict)]
            tid = "plan-%d" % offset
            items.append(dict(base(), t="tool", toolId=tid, name="TodoWrite", brief="TodoWrite", input={"todos": todos}))
            items.append(dict(base(), t="result", toolId=tid, text="", isError=False))
        elif kind == "turn_completed" and update.get("stop_reason") == "cancelled":
            items.append(dict(base(), t="event", text="已中断"))
        return items

    def scan(folder):
        """会话目录 → 第一句、最后一句回复、还没结果的工具调用（updates）、忙 / 等确认（events）"""
        note = {"first": None, "message": None, "messageId": None, "pending": None, "busy": False, "approval": False,
                "updated": 0}
        updates = os.path.join(folder, "updates.jsonl")
        calls = {}
        for index, raw in enumerate(tail_lines(updates)):
            try:
                entry = json.loads(raw)
            except ValueError:
                continue
            update = ((entry.get("params") or {}).get("update") or {}) if isinstance(entry, dict) else {}
            kind = update.get("sessionUpdate")
            if kind == "user_message_chunk":
                text = text_of(update.get("content")).strip()
                note["first"] = note["first"] or text
            elif kind == "agent_message_chunk":
                text = text_of(update.get("content")).strip()
                if text:
                    note["message"], note["messageId"] = text, ((entry.get("params") or {}).get("_meta") or {}).get("eventId")
            elif kind == "tool_call":
                calls[update.get("toolCallId")] = update
            elif kind == "tool_call_update" and update.get("status") in ("completed", "failed"):
                calls.pop(update.get("toolCallId"), None)
            elif kind == "turn_completed":
                calls.clear()
        if calls:
            note["pending"] = list(calls.values())[-1]
        for raw in tail_lines(os.path.join(folder, "events.jsonl"), 128 * 1024):
            try:
                event = json.loads(raw)
            except ValueError:
                continue
            kind = event.get("type")
            if kind == "turn_started":
                note["busy"], note["approval"] = True, False
            elif kind == "turn_ended":
                note["busy"], note["approval"] = False, False
            elif kind == "permission_requested" and event.get("tool_name") != "ask_user_question":
                note["approval"] = True
            elif kind == "permission_resolved":
                note["approval"] = False
        try:
            note["updated"] = int(max(os.path.getmtime(updates), os.path.getmtime(os.path.join(folder, "events.jsonl"))) * 1000)
        except OSError:
            pass
        return note

    def usage_scan(path):
        """一份 updates.jsonl 的 token：每轮 turn_completed 的 usage.modelUsage（按模型），输入减掉读缓存。Grok 不记花费"""
        buckets = {}
        folder = os.path.dirname(path)
        summary = read_json(os.path.join(folder, "summary.json")) or {}
        cwd = (summary.get("info") or {}).get("cwd")
        sid = os.path.basename(folder)
        try:
            handle = open(path, "rb")
        except OSError:
            return []
        with handle:
            for raw in handle:
                if b'"turn_completed"' not in raw:
                    continue
                try:
                    entry = json.loads(raw)
                except ValueError:
                    continue
                update = (entry.get("params") or {}).get("update") or {}
                usage = update.get("usage") if isinstance(update.get("usage"), dict) else None
                if not usage:
                    continue
                ts = int((entry.get("timestamp") or 0) * 1000)
                per_model = usage.get("modelUsage") if isinstance(usage.get("modelUsage"), dict) and usage["modelUsage"] else {"unknown": usage}
                for model, u in per_model.items():
                    cached = int(u.get("cachedReadTokens") or 0)
                    values = (max(0, int(u.get("inputTokens") or 0) - cached), u.get("outputTokens"), cached,
                              u.get("cacheCreationTokens"), u.get("modelCalls") or 1)
                    kl.usage_bucket(buckets, ts, model, values, cwd=cwd, session=sid)
        return list(buckets.values())

    # --- 2.0 unified 通道 ---

    def is_unified(folder):
        return os.path.dirname(os.path.realpath(folder)) == os.path.realpath(UNIFIED)

    def pb_hashes(blob, inline=None):
        """根 blob（protobuf）里字段 1 的一串 32 字节哈希 = 按顺序的各条消息。
        inline（列表）：顺带收进行中那条还没单独存的消息（直接嵌在状态里的 {"role": …} JSON）"""
        out, i, n = [], 0, len(blob or b"")

        def varint(at):
            value, shift = 0, 0
            while at < n:
                byte = blob[at]
                at += 1
                value |= (byte & 0x7F) << shift
                shift += 7
                if not byte & 0x80:
                    return value, at
            raise ValueError("truncated")

        try:
            while i < n:
                key, i = varint(i)
                field, wire = key >> 3, key & 7
                if wire == 0:
                    _, i = varint(i)
                elif wire == 1:
                    i += 8
                elif wire == 5:
                    i += 4
                elif wire == 2:
                    size, i = varint(i)
                    if field == 1 and size == 32:
                        out.append(blob[i:i + 32].hex())
                    elif inline is not None and blob[i:i + 8] == b'{"role":':
                        inline.append(bytes(blob[i:i + size]))
                    i += size
                else:
                    break
        except ValueError:
            pass
        return out

    def u_connect(path):
        """守护进程开着时 -shm 在，只读打开能看到 WAL 里最新的；关掉后（没有 -shm）只读打不开，按不可变的读"""
        url = "file:%s" % path.replace("\\", "/").replace("?", "%3f").replace("#", "%23")
        try:
            conn = sqlite3.connect(url + "?mode=ro", uri=True, timeout=2)
            conn.execute("select 1 from ItemTable limit 1")
            return conn
        except sqlite3.Error:
            return sqlite3.connect(url + "?immutable=1", uri=True, timeout=2)

    def u_messages(folder):
        """会话 → [(哈希, 消息)]，按对话顺序"""
        path = os.path.join(folder, "session.sqlite")
        if not os.path.isfile(path):
            return []
        try:
            conn = u_connect(path)
        except sqlite3.Error:
            return []
        try:
            root = None
            row = conn.execute("select value from ItemTable where key = 'agentHost:sessionManifest'").fetchone()
            if row:
                try:
                    root = json.loads(row[0]).get("latestRootBlobIdHex")
                except (ValueError, AttributeError, TypeError):
                    root = None
            root = root or (read_json(os.path.join(folder, "meta.json")) or {}).get("latestRootBlobIdHex")
            if not root:
                return []
            row = conn.execute("select value from cursorDiskKV where key = ?", ("agentKv:blob:" + root,)).fetchone()
            hashes = pb_hashes(bytes(row[0]) if row and row[0] is not None else b"")
            # 根要等这一步做完才换：等确认、等回答时，那次工具调用在更新的「对话状态」里（以根为前缀），
            # 而且还没单独存、直接嵌在状态里。取最近写的那份；嵌着的按内容算 sha256（blob 的键就是内容的 sha256，以后正式存了也对得上）
            inline = []
            for (value,) in conn.execute("select value from cursorDiskKV where key like 'agentKv:blob:%' order by rowid desc limit 60"):
                value = value if isinstance(value, bytes) else str(value or "").encode("utf-8")
                if not value or value[:1] == b"{":
                    continue
                found = []
                longer = pb_hashes(value, found)
                if hashes and len(longer) >= len(hashes) and longer[:len(hashes)] == hashes and (len(longer) > len(hashes) or found):
                    hashes, inline = longer, found
                    break
            blobs = {}
            for at in range(0, len(hashes), 200):
                part = hashes[at:at + 200]
                for key, value in conn.execute("select key, value from cursorDiskKV where key in (%s)" % ",".join("?" * len(part)),
                                               ["agentKv:blob:" + h for h in part]):
                    blobs[key[len("agentKv:blob:"):]] = value
        except sqlite3.Error:
            return []
        finally:
            conn.close()
        for payload in inline:
            h = hashlib.sha256(payload).hexdigest()
            if h not in blobs:
                hashes.append(h)
                blobs[h] = payload
        out = []
        for h in hashes:
            value = blobs.get(h)
            try:
                message = json.loads(value.decode("utf-8") if isinstance(value, bytes) else value or "")
            except (ValueError, UnicodeDecodeError, TypeError):
                continue
            if isinstance(message, dict) and message.get("role") in ("user", "assistant", "tool"):
                out.append((h, message))
        return out

    def u_parts(content):
        if isinstance(content, str):
            return [{"type": "text", "text": content}]
        return [p for p in content if isinstance(p, dict)] if isinstance(content, list) else []

    def u_user_text(content):
        """用户那句话：<user_query> 里的；开头附带的环境说明（<user_info> 这类整段标签）不算用户说的"""
        text = "\n".join(p.get("text") or "" for p in u_parts(content) if p.get("type") == "text")
        match = re.search(r"<user_query>\s*(.*?)\s*</user_query>", text, re.S)
        if match:
            return match.group(1)
        stripped = text.strip()
        if re.fullmatch(r"(?:\s*<([\w-]+)>.*?</\1>\s*)+", stripped, re.S):
            return ""
        return stripped

    def u_items(offset, message, ts):
        """一条消息 → 对话项（id 按 jsonl 的行位置，同 1.x）"""
        items = []

        def base():
            return {"id": "%d.%d" % (offset, len(items)), "ts": ts}

        role = message.get("role")
        if role == "user":
            text, _ = kl.clip(kl.strip_reminders(u_user_text(message.get("content"))).strip(), kl.USER_TEXT_MAX)
            if text:
                items.append(dict(base(), t="user", text=text))
        elif role == "assistant":
            for part in u_parts(message.get("content")):
                kind = part.get("type")
                if kind in ("text", "reasoning") and (part.get("text") or "").strip():
                    items.append(dict(base(), t="text" if kind == "text" else "thinking",
                                      text=kl.clip(part["text"].strip(), kl.ASSISTANT_TEXT_MAX)[0]))
                elif kind == "tool-call":
                    name, args = tool_of(part.get("toolName"), part.get("args") if "args" in part else part.get("input"))
                    items.append(dict(base(), t="tool", toolId=part.get("toolCallId"), name=name,
                                      brief=kl.tool_brief(name, args), input=kl.shrink(args)))
        elif role == "tool":
            for part in u_parts(message.get("content")):
                if part.get("type") != "tool-result":
                    continue
                result = part.get("result") if "result" in part else part.get("output")
                text = result if isinstance(result, str) else json.dumps(result, ensure_ascii=False)
                items.append(dict(base(), t="result", toolId=part.get("toolCallId"), text=kl.clip(text, kl.TOOL_RESULT_MAX)[0],
                                  isError=bool(part.get("isError"))))
        return items

    _copied = {}   # 会话 id → 已抄进 jsonl 的消息（u_key）

    def u_key(h, message):
        """去重用的身份：进行中嵌在状态里的那份和之后正式存的那份字节不一定一样（哈希不同），
        agent 的消息按它自己的 id、工具结果按调用 id 认；用户的话等没有 id 的按内容哈希"""
        if message.get("role") == "assistant":
            calls = sorted(str(p.get("toolCallId")) for p in u_parts(message.get("content")) if p.get("type") == "tool-call" and p.get("toolCallId"))
            if calls:
                return "call:" + ",".join(calls)
            if isinstance(message.get("id"), str):
                return "id:" + message["id"]
        if message.get("role") == "tool":
            ids = sorted(str(p.get("toolCallId")) for p in u_parts(message.get("content")) if p.get("toolCallId"))
            if ids:
                return "tool:" + ",".join(ids)
        return h

    def u_sync(folder):
        """把 session.sqlite 里还没抄过的消息追加进插件自己的 jsonl（按内容哈希去重：压缩上下文改写了前面的也不会重复）→ jsonl 路径"""
        sid = os.path.basename(folder)
        copy = os.path.join(UNIFIED_COPY, sid + ".jsonl")
        done = _copied.get(sid)
        if done is None:
            done = set()
            try:
                with open(copy, "rb") as handle:
                    for raw in handle:
                        try:
                            done.add(json.loads(raw).get("h"))
                        except (ValueError, AttributeError):
                            pass
            except OSError:
                pass
            _copied[sid] = done
        fresh = [(u_key(h, m), m) for h, m in u_messages(folder)]
        fresh = [(k, m) for at, (k, m) in enumerate(fresh) if k not in done and k not in [x for x, _ in fresh[:at]]]
        if fresh:
            now = int(time.time() * 1000)
            try:
                os.makedirs(UNIFIED_COPY, exist_ok=True)
                with open(copy, "a", encoding="utf-8") as handle:
                    for h, message in fresh:
                        handle.write(json.dumps({"kl": "grok-unified", "h": h, "ts": now, "message": message}, ensure_ascii=False) + "\n")
                        done.add(h)
            except OSError:
                return None
        return copy if os.path.isfile(copy) else None

    def u_note(folder, copy):
        """同 scan()：第一句、最后一句回复、还没结果的工具调用；忙不忙看界面（没有界面时看最后一条是不是还在等回复）"""
        note = {"first": None, "message": None, "messageId": None, "pending": None, "busy": False, "approval": False, "updated": 0}
        calls, last_role = {}, None
        for raw in tail_lines(copy) if copy else []:
            try:
                entry = json.loads(raw)
            except ValueError:
                continue
            message = entry.get("message") if isinstance(entry, dict) else None
            if not isinstance(message, dict):
                continue
            role = message.get("role")
            if role == "user":
                text = u_user_text(message.get("content")).strip()
                if text:
                    note["first"] = note["first"] or text
                    last_role = "user"
            elif role == "assistant":
                last_role = "assistant"
                for part in u_parts(message.get("content")):
                    if part.get("type") == "text" and (part.get("text") or "").strip():
                        note["message"], note["messageId"] = part["text"].strip(), entry.get("h")
                    elif part.get("type") == "tool-call":
                        calls[part.get("toolCallId")] = {"toolCallId": part.get("toolCallId"), "title": part.get("toolName"),
                                                         "rawInput": part.get("args") if "args" in part else part.get("input")}
                        last_role = "tool-call"
            elif role == "tool":
                last_role = "tool"
                for part in u_parts(message.get("content")):
                    calls.pop(part.get("toolCallId"), None)
        if calls:
            note["pending"] = list(calls.values())[-1]
        meta = read_json(os.path.join(folder, "meta.json")) or {}
        try:
            note["updated"] = int(meta.get("updatedAtMs") or os.path.getmtime(os.path.join(folder, "session.sqlite")) * 1000)
        except (OSError, TypeError, ValueError):
            pass
        # 没有界面可看时：最后一条不是 agent 的回复、而且最近还在动，算忙
        note["busy"] = last_role in ("user", "tool", "tool-call") and time.time() * 1000 - note["updated"] < 10 * 60 * 1000
        return note

    def u_usage_scan(path):
        """2.0 每个会话的 usage.json：turns 一轮一条（endedAt、modelUsage），输入减掉读缓存（口径同 1.x）"""
        data = read_json(path) or {}
        folder = os.path.dirname(path)
        cwd = ((read_json(os.path.join(folder, "meta.json")) or {}).get("workspacePaths") or [None])[0]
        sid = data.get("sessionId") or os.path.basename(folder)
        buckets = {}
        for turn in data.get("turns") or []:
            if not isinstance(turn, dict):
                continue
            ts = kl.parse_ts(str(turn.get("endedAt") or "")[:23] + "Z") if turn.get("endedAt") else None
            if not ts:
                continue
            per_model = turn.get("modelUsage") if isinstance(turn.get("modelUsage"), dict) and turn["modelUsage"] else \
                {turn.get("primaryModelId") or "unknown": turn}
            for model, u in per_model.items():
                if not isinstance(u, dict):
                    continue
                cached = int(u.get("cachedReadTokens") or 0)
                values = (max(0, int(u.get("inputTokens") or 0) - cached), u.get("outputTokens"), cached,
                          u.get("cacheCreationTokens"), u.get("modelCalls") or 1)
                kl.usage_bucket(buckets, ts, model, values, cwd=cwd, session=sid)
        return list(buckets.values())

    def unified_for_cwd(cwd, taken, started=None):
        """看不到进程开着的文件时（Windows）：这个目录下、进程启动（started，秒）以后建的、还没归到别的进程的 2.0 会话里最近动过的。
        不知道启动时间就不认（宁可一时认不出，也别把新开的进程当成旧会话）"""
        if not cwd or not started or not os.path.isdir(UNIFIED):
            return None
        best, best_at = None, -1
        want = os.path.normcase(os.path.realpath(cwd))
        for name in os.listdir(UNIFIED):
            folder = os.path.join(UNIFIED, name)
            if folder in taken:
                continue
            meta = read_json(os.path.join(folder, "meta.json")) or {}
            if meta.get("isArchived") or (meta.get("createdAtMs") or 0) < started * 1000 - 5000:
                continue
            paths = [os.path.normcase(os.path.realpath(p)) for p in meta.get("workspacePaths") or [] if isinstance(p, str)]
            if want in paths and (meta.get("updatedAtMs") or 0) > best_at:
                best, best_at = folder, meta.get("updatedAtMs") or 0
        return best

    _opened = {}   # pid → 它开着的会话目录

    def grok_processes():
        """grok 进程 → 它开着的会话目录（进程一直开着自己会话的 events.jsonl）"""
        try:
            out = ps_text()
        except (OSError, subprocess.SubprocessError):
            return {}
        found, waiting = {}, []
        active = active_sessions()
        for line in out.splitlines():
            parts = line.strip().split(None, 1)
            if len(parts) != 2 or not parts[0].isdigit():
                continue
            exe = os.path.basename(parts[1].split()[0])
            if exe not in ("grok", "xai-grok-pager", "grok.exe"):
                continue
            pid = int(parts[0])
            folder = session_of(pid, active)
            if folder:
                found[pid] = folder
            else:
                waiting.append((pid, parts[1]))
        # 2.0 在 Windows 上看不到进程开着的文件（Mac / Linux 靠租约文件，不走这里）：
        # 带 --resume <id> 的就是那个会话；否则在进程工作目录下找它启动以后才建的会话——还没发第一句时没有会话，不能归给旧的
        starts = {}
        if waiting and os.name == "nt" and hasattr(kl, "process_list"):
            try:
                starts = {p["pid"]: p.get("start") for p in kl.process_list()}
            except Exception:
                starts = {}
        for pid, command in waiting if os.name == "nt" else []:
            args = command.split()
            folder = None
            for flag in ("--resume", "-r"):
                if flag in args[:-1]:
                    candidate = os.path.join(UNIFIED, args[args.index(flag) + 1].strip('"'))
                    if os.path.isdir(candidate) and "/" not in args[args.index(flag) + 1] and "\\" not in args[args.index(flag) + 1]:
                        folder = candidate
            if not folder and hasattr(kl, "process_cwd"):
                try:
                    folder = unified_for_cwd(kl.process_cwd(pid), set(found.values()), starts.get(pid))
                except Exception:
                    folder = None
            if folder:
                found[pid] = folder
        return found

    def active_sessions():
        """GROK_HOME/active_sessions.json：开着的会话 [{session_id, pid, cwd, opened_at}]（1.0.96 实测，三端都有）→ {pid: 会话目录}。
        Windows 没有 /proc、lsof，只能靠它；Linux / Mac 也先用它，读不到再看进程开着的文件"""
        try:
            with open(os.path.join(GROK_HOME, "active_sessions.json"), encoding="utf-8") as handle:
                rows = json.load(handle)
        except (OSError, ValueError):
            return {}
        out = {}
        for row in rows if isinstance(rows, list) else []:
            sid, pid = (row or {}).get("session_id"), (row or {}).get("pid")
            if not isinstance(sid, str) or not isinstance(pid, int) or "/" in sid or "\\" in sid or sid.startswith("."):
                continue
            folders = glob.glob(os.path.join(SESSIONS, "*", sid))
            if folders:
                out[pid] = folders[0]
        return out

    def session_of(pid, active=None):
        folder = (active if active is not None else active_sessions()).get(pid)
        if folder:
            return folder
        paths = []
        try:
            for fd in os.listdir("/proc/%d/fd" % pid):
                try:
                    paths.append(os.readlink("/proc/%d/fd/%s" % (pid, fd)))
                except OSError:
                    pass
        except OSError:
            try:   # Mac：没有 /proc
                out = subprocess.run([getattr(kl, "LSOF", "lsof"), "-p", str(pid), "-Fn"], capture_output=True, text=True, timeout=5).stdout
                paths = [l[1:] for l in out.splitlines() if l.startswith("n")]
            except (OSError, subprocess.SubprocessError):
                paths = []
        # 比较前都换成真实路径：Mac 上 lsof 报的是 /private/tmp/…（/tmp 是软链接），GROK_HOME、家目录在软链接下也一样（12-01 Mac 实测认不出会话）
        leases = {LEASES, os.path.realpath(LEASES)}
        for path in paths:   # 2.0：grok 进程拿着 agent-host/session-leases/<会话 id>.lock
            if not path.endswith(".lock"):
                continue
            for candidate in (path, os.path.realpath(path)):
                if os.path.dirname(candidate) in leases:
                    folder = os.path.join(UNIFIED, os.path.basename(candidate)[:-len(".lock")])
                    if os.path.isdir(folder):
                        return folder
        roots = {SESSIONS, os.path.realpath(SESSIONS)}
        for path in paths:
            if not path.endswith(os.sep + "events.jsonl"):
                continue
            for candidate in (path, os.path.realpath(path)):
                for root in roots:
                    if candidate.startswith(root + os.sep):
                        return os.path.join(SESSIONS, os.path.relpath(os.path.dirname(candidate), root))
        return None

    def approval_menu(text):
        """2.0 确认框上带编号的选项 → {"allow": "2", "reject": "3", "always": "1" 或 None}。没编号的行（always-approve 模式）不算"""
        menu = {"allow": None, "reject": None, "always": None}
        for line in (text or "").splitlines():
            # 行首的边框各端画得不一样（Mac ┃、Windows 控制台没有），单选圈也是：前缀只要求不是字母数字
            match = re.match(r"^[^0-9A-Za-z]*?(\d)\s+\(\s*\S?\s*\)\s+(.+?)\s*$", line)
            if not match:
                continue
            number, label = match.group(1), match.group(2)
            if label.startswith("Yes, proceed"):
                menu["allow"] = number
            elif label.startswith("No, reject"):
                menu["reject"] = number
            elif label.startswith("Always allow"):
                menu["always"] = number
        return menu

    def screen_call(text):
        """2.0 确认框（「Allow `rm`?」下一行「│ 命令」）→ 和落盘的工具调用同样形状"""
        lines = text.splitlines()
        for index, line in enumerate(lines):
            match = re.search(r"Allow `([^`]+)`\?", line)
            if match:
                detail = next((re.sub(r"^[\s┃]*│\s?", "", l).strip() for l in lines[index + 1:index + 3] if "│" in l), "")
                return {"toolCallId": "approval-%x" % (hash(detail) & 0xffffffff), "title": "Shell",
                        "rawInput": {"command": detail or match.group(1)}}
        return {"toolCallId": "approval", "title": "Shell", "rawInput": {}}

    def screen(pane):
        out = term_screen(pane)
        if not out:
            return None
        return "\n".join(out.rstrip().splitlines()[-25:])

    class Grok(kl.AgentPlugin):
        name = "Grok Build"

        def __init__(self):
            self.pids = {}
            self.pending = {}   # 会话 id → 等回答的提问（tool_call）
            self.approving = {}   # 会话 id → 是否停在确认框上（发消息前查：这时打字回车会选中默认的允许）
            self.unified = set()   # 2.0 unified 通道的会话（确认框的编号不同）
            self.menus = {}        # 2.0 会话 → 当前确认框上各选项的实际编号（approval_menu）

        normalize = staticmethod(grok_normalize)

        def approval_menu(self, text):
            """2.0 确认框 → 各选项的实际编号（单测用）"""
            return approval_menu(text)

        def unified_messages(self, folder):
            """2.0 会话目录 → [(哈希, 消息)]（只读，单测用）"""
            return u_messages(folder)

        def launch(self, cwd, resume=None):
            """Kiteline 在自己的后台伪终端里起 Grok 的配方（中台 hosted_start 带 agent 时调）：不用用户自己开 tmux，
            起来以后读屏、发字、按键都走通用终端层。字样照 grok 命令行（11-13） 实测的画面写（比较时不分大小写）"""
            if resume and not (4 <= len(str(resume)) <= 128 and all(c.isalnum() or c in "_.:-" for c in str(resume))):
                return None
            return {"argv": ["grok"] + (["--resume", str(resume)] if resume else []),
                    # 新开：首页菜单、右下角的登录状态；恢复：对话下面输入框的按键提示（恢复时没有首页）
                    "ready": ["resume session", "logged in", "ctrl+x:shortcuts"],
                    # 2.0 第一次在某个文件夹里跑会问信不信任它（「Yes, proceed  y」）：用户在 Kiteline 里选了这个项目开任务，按 y（12-08 Mac 真账号实测，
                    # 隔离目录里没碰到，真实环境新文件夹会卡在这里直到超时）
                    "answers": [{"when": "do you trust the contents of this directory?", "keys": ["y"]}],
                    # 没登录时停在浏览器授权上：要用户本人在终端里登录
                    "needsUser": ["approve in your browser", "waiting for approval"],
                    "settle": 1.0}

        def detect(self):
            command = shutil.which("grok")
            return {"installed": os.path.isdir(SESSIONS) or os.path.isdir(UNIFIED) or bool(command), "forms": {"cli": ""} if command else {}}

        def sessions(self):
            out = []
            now = int(time.time() * 1000)
            for pid, folder in grok_processes().items():
                sid = os.path.basename(folder)
                unified = is_unified(folder)
                if unified:   # 2.0：标题、目录、模型在 meta.json 等几个小文件里，对话抄进插件自己的 jsonl
                    meta = read_json(os.path.join(folder, "meta.json")) or {}
                    copy = u_sync(folder)
                    note = u_note(folder, copy)
                    summary = {"generated_title": meta.get("title"), "session_kind": "cli",
                               "current_model_id": (kl.read_text(os.path.join(folder, "grok-session-model")) or "").strip() or None}
                    cwd = next((p for p in meta.get("workspacePaths") or [] if isinstance(p, str)), None) or kl.HOME
                else:
                    summary = read_json(os.path.join(folder, "summary.json")) or {}
                    note = scan(folder)
                    cwd = (summary.get("info") or {}).get("cwd") or unquote(os.path.basename(os.path.dirname(folder)))
                pane = term_pane(pid)
                self.pids[sid] = pid
                busy, approval = note["busy"], note["approval"]
                text = screen(pane) if pane else None
                if text is not None and unified:
                    busy = any(mark in text for mark in BUSY_MARKS)   # 2.0 没有 events.jsonl：忙不忙只看界面
                elif text is not None and busy and not approval and not any(mark in text for mark in BUSY_MARKS):
                    busy = False   # 「等模型」时被 Ctrl+C 中断不写 turn_ended：以界面为准
                pending = note["pending"]
                question = pending if pending and call_name(pending) in ASK_NAMES else None
                if unified:
                    self.unified.add(sid)
                    approval = bool(text) and all(mark in text for mark in APPROVAL_V2)
                    self.menus[sid] = approval_menu(text) if approval else None
                    if approval and (not pending or question):
                        pending = screen_call(text)   # 确认框出来时那次调用还没落盘：照界面上那条命令
                        question = None
                self.pending[sid] = question
                self.approving[sid] = bool(approval and pending)
                pending_tool = pending_id = waiting = None
                if approval and pending:
                    pending_tool, args = tool_of(call_name(pending), pending.get("rawInput"))
                    pending_id = pending.get("toolCallId")
                    activity, reason, waiting = "waiting", "等待确认：%s" % kl.tool_brief(pending_tool, args), "等待你确认 %s" % pending_tool
                elif question and busy:
                    pending_tool, pending_id = "AskUserQuestion", question.get("toolCallId")
                    activity, reason, waiting = "waiting", "等待回答提问", "等待你回答"
                elif busy:
                    activity, reason = "busy", "正在工作"
                else:
                    activity, reason = "idle", note["message"]
                title = (summary.get("generated_title") or summary.get("session_summary") or note["first"] or sid[:8])[:60]
                updates = (copy or "") if unified else os.path.join(folder, "updates.jsonl")
                started = meta.get("createdAtMs") if unified else \
                    (kl.parse_ts((summary.get("created_at") or "")[:23] + "Z") if summary.get("created_at") else None)
                out.append({
                    "pid": pid, "sessionId": sid, "name": title, "title": title, "cwd": cwd, "cwdShort": kl.display_cwd(cwd),
                    "status": activity, "waitingFor": waiting, "needs": None, "detail": None, "activity": activity, "reason": reason,
                    "activityText": None, "message": note["message"], "messageUuid": note["messageId"], "error": None, "effort": None,
                    "subagents": 0, "pendingTool": pending_tool, "pendingId": pending_id,
                    "startedAt": started,
                    "statusUpdatedAt": None, "updatedAt": note["updated"] or now, "version": None,
                    "entrypoint": "grok-" + (summary.get("session_kind") or "cli"), "sessionKind": None, "tmuxPane": pane,
                    "usage": None, "transcriptPath": updates if os.path.isfile(updates) else None,
                    "transcriptUpdatedAt": note["updated"] or now, "agent": "grok", "model": summary.get("current_model_id"),
                    "readOnly": not pane, "readOnlyReason": None if pane else READ_ONLY[0],
                    "readOnlyReasonEn": None if pane else READ_ONLY[1],
                })
            return out

        def pending_options(self, snap):
            if snap.get("readOnly") or snap.get("pendingTool") in ("AskUserQuestion", "ExitPlanMode"):
                return None
            sid = snap.get("sessionId")
            if sid not in self.unified:
                return OPTIONS
            menu = self.menus.get(sid) or {}
            # 这次的框没有带编号的「总是允许」（auto-review 拦下来的那种）就不给这个按钮
            return tuple(o for o in OPTIONS_V2 if V2_ACTIONS[o["key"]] != "always" or menu.get("always"))

        def _pid(self, sid):
            pid = self.pids.get(sid)
            pane = term_pane(pid) if pid else None
            if not pane:
                raise RuntimeError("这个 Grok Build 会话不在 tmux 里运行，只能查看；在 tmux 中启动 grok，或在 Kiteline 新建任务时选择 Grok Build（由 Kiteline 在后台运行）后，就可以从手机回复和确认")
            return pid, pane

        def send(self, sid, text, images):
            pid, pane = self._pid(sid)
            # 停在确认框上时打字 + 回车会选中默认的「Yes, proceed」（12-08 Mac 真账号实测：发第二句把被拦下的 rm 放行了）：先让用户在确认卡片里选
            on_screen = screen(pane) if pane else None
            if self.approving.get(sid) or (on_screen and all(mark in on_screen for mark in APPROVAL_V2)):
                raise RuntimeError("Grok Build 正在等你确认，请先在确认卡片中作出选择")
            if images:
                text = (text + "\n" + "\n".join("@" + p for p in images)).strip()
            kl.tmux_send(pid, text, [], True)   # 忙时 Grok 自己排队
            return "已发送"

        def key(self, sid, key):
            pid, pane = self._pid(sid)
            key = str(key).lower()
            if key in ("esc", "escape"):
                text = screen(pane) or ""
                if not any(mark in text for mark in BUSY_MARKS):
                    return "当前没有进行中的任务"
                term_keys(pane, "C-c")
                time.sleep(0.5)
                # 「等模型」时中断，Grok 把那句话放回输入框：清掉，免得下一条接在后面
                term_keys(pane, "C-u")
                return "已中断"
            if sid in self.unified:
                action = V2_ACTIONS.get(key)
                if not action:
                    raise RuntimeError("不支持的选项：%s" % key)
                text = screen(pane) or ""
                if not all(mark in text for mark in APPROVAL_V2):
                    raise RuntimeError("Grok Build 现在没有等待确认的操作")
                number = approval_menu(text).get(action)
                if not number:
                    if action == "always":
                        raise RuntimeError("这次的确认没有「总是允许这条命令」的选项，请选择允许或拒绝")
                    raise RuntimeError("没能在 Grok Build 的确认框上找到这个选项，请在电脑上操作")
                kl.tmux_send(pid, "", [number], False)
                return "已选择"
            if key not in ("2", "3", "4"):
                raise RuntimeError("不支持的选项：%s" % key)
            kl.tmux_send(pid, "", [key], False)
            return "已选择"

        def answer(self, sid, answers):
            pid, pane = self._pid(sid)
            question = self.pending.get(sid)
            if not question:
                raise RuntimeError("这个 Grok Build 会话现在没有待回答的提问")
            questions = (question.get("rawInput") or {}).get("questions") or []
            for index, item in enumerate(questions):
                labels = [o.get("label") for o in item.get("options") or [] if isinstance(o, dict)]
                picked = kl._answer_for(answers, item.get("question") or item.get("prompt"), index)
                choice = next((p for p in picked if p in labels), None)
                if choice is not None and labels.index(choice) < 9:
                    # 按选项序号（1–9）直接选
                    term_keys(pane, str(labels.index(choice) + 1))
                else:
                    custom = next((p for p in picked if p), None)
                    if not custom:
                        raise RuntimeError("没有选择答案")
                    term_keys(pane, "z")   # z 跳到自己填的那行
                    time.sleep(0.3)
                    kl.tmux_send(pid, custom, [], False)
                time.sleep(0.4)
                if question_open(pane):   # 回车：选中并到下一题，最后一题提交
                    kl.tmux_send(pid, "", [], True)
                    time.sleep(0.4)
            return "已回答"

        def close(self, sid):
            pid, pane = self._pid(sid)
            if self.pending.get(sid) or "Yes, proceed" in (screen(pane) or ""):
                raise RuntimeError("Grok Build 正在等你确认或回答。请先在卡片中作出选择，再关闭会话")
            kl.tmux_send(pid, "/quit", [], True)
            return "已关闭会话"

        def usage(self, since_ms):
            out = []
            for path in kl.recent_files([SESSIONS], "updates.jsonl", since_ms):
                out.extend(r for r in kl.cached_usage(path, usage_scan) if r["ts"] + 3600000 > since_ms)
            for path in kl.recent_files([UNIFIED], "usage.json", since_ms) if os.path.isdir(UNIFIED) else []:
                out.extend(r for r in kl.cached_usage(path, u_usage_scan) if r["ts"] + 3600000 > since_ms)
            return out

    def question_open(pane):
        """提问框还开着（底下有 Enter:submit）"""
        return "Enter:submit" in (screen(pane) or "")

    return Grok()
