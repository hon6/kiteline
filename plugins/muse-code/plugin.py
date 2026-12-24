"""Muse Code（Meta 的终端编程 agent，命令 muse）：单独下发的插件。

11-05 对 Muse Code 1.4.14（Linux）用自带的 echo 服务商测了会话、记录、忙闲、回复、中断、关闭。
12-02 对 1.4.25 在 Mac、Win11、Linux 上接假模型（tools/agent-probe/fakellm.py：META_API_KEY 随便填 + --base-url 指过去，不用 Meta 账号；
测确认框时设 MUSE_DISABLE_APPROVAL_JUDGE=1，不然它的自动审核会自己批准）实测了确认、回答提问、工具调用的显示：
  数据目录 $XDG_DATA_HOME/muse（默认 ~/.local/share/muse；Mac 也认 ~/Library/Application Support/muse，Windows %LOCALAPPDATA%\\muse）：
    runtime/muse/sessions/<会话 id>.json   开着的会话：session_id、process_generation_hint（"pid=123"）、workspace_label
    sessions/<年>/<月>/<日>/<会话 id>/session.jsonl   追加写的事件日志，一行一条：sequence、recorded_at（微秒）、payload_type、payload
      runtime.session.route_facts     record.cwd
      session.name.changed            new_name（自动起的名字，如 hazel-comet）
      runtime.session（payload.kind = run）的 event.kind：
        started（prompt = 用户的话）、reasoning_committed / assistant_message_committed（text、message_id）、
        model_completed（usage：input_tokens、cached_tokens、output_tokens、reasoning_tokens）、
        terminal（terminal = completed / cancelled / failed）、run_retracted（中断时没出字：把那句话放回输入框）
  界面：忙时状态行有「esc to interrupt」，Esc 中断（中断后它把那句话放回输入框，Ctrl+U 清掉）；/exit 空闲时退出。
  确认框（1.4.25）：标题「Would you like to …?」+ 编号选项，当前项前有「⟩」（Windows 控制台里是「>」）；从当前项上下移到要选的再回车。
  提问（request_user_input）：每题一个选择框，末项「None of the above」按 Tab 写备注；写了备注最后多一页「Submit answers」。
  Windows 上没有 runtime 登记：会话目录的 .session.lock 被锁着 = 开着，按工作目录对到 muse.exe 进程；第一次运行要建沙箱账号（要管理员批准）。
额度：`muse usage` 能看订阅额度，要登录；本机不记。
"""
import glob
import json
import os
import re
import subprocess
import time

BUSY_MARK = "esc to interrupt"
APPROVAL_WORDS = ("Allow once", "Reject")   # 1.4.14 官方文档里的老样子（没有标题行），认得出但读不出选项
# 1.4.25 起的确认框：标题「Would you like to …?」，下面是编号选项，当前项前面有「⟩」（12-02 接假模型实测）
APPROVAL_TITLE = "Would you like to "
APPROVAL_KINDS = (("run the following command", "Bash"), ("allow this network access", "WebFetch"),
                  ("allow this file access", "Write"), ("allow this memory write", "Memory"), ("allow this tool action", "Tool"))
OPTION_LINE = re.compile(r"^\s*([⟩❯>›])?\s*(\d)\.\s+(.+?)\s*$")
# 选项原文 → (中文, 按钮样式)；英文就用它自己的原文。没见过的选项照原文显示、普通样式
OPTION_TEXT = {
    "allow once": ("允许", "primary"),
    "allow this stage once": ("允许这一步", "primary"),
    "yes, proceed": ("允许", "primary"),
    "approve": ("允许", "primary"),
    "allow": ("允许", "primary"),
    "allow for this session": ("允许，且本会话不再询问", "normal"),
    "yes, don't ask again this session": ("允许，且本会话不再询问", "normal"),
    "yes, and don't ask again for this command in this session": ("允许，本会话这条命令不再询问", "normal"),
    "always allow in this workspace": ("在这个项目里一直允许", "normal"),
    "always allow this mcp tool": ("一直允许这个 MCP 工具", "normal"),
    "always allow this network destination": ("一直允许访问这个地址", "normal"),
    "always allow": ("一直允许", "normal"),
    "abort the entire command": ("拒绝，停下整条命令", "destructive"),
    "reject once": ("拒绝", "destructive"),
    "reject": ("拒绝", "destructive"),
    "block for this session": ("拒绝，且本会话一直拒绝", "destructive"),
    "always deny this app": ("一直拒绝这个应用", "destructive"),
    "no, and tell muse code what to do differently": ("拒绝，并告诉 Muse Code 换个做法", "destructive"),
}
READ_ONLY = (("连不上这个 Muse Code 会话所在的终端窗口，只能查看", "Couldn't reach the terminal window this Muse Code session runs in, so it's view-only.")
             if os.name == "nt" else
             ("Muse Code 不在 tmux 中运行，只能查看；在 tmux 中启动 muse，或在 Kiteline 新建任务时选择 Muse Code（由 Kiteline 在后台运行）后即可从手机回复和确认",
              "Muse Code isn't running in tmux, so this session is view-only. Start muse in tmux, or choose Muse Code when creating a task in Kiteline (it runs in the background), to reply and confirm from your phone."))
# 老版本的确认框读不出选项：只能请用户回电脑确认
WAITING_LOCAL = ("Muse Code 正在等你确认。这个版本的确认框读不出选项，请在电脑上确认，或把 Muse Code 更新到最新版",
                 "Muse Code is waiting for your confirmation. Its options can't be read in this version, so confirm on your computer, or update Muse Code.")
TOOL_KINDS = ("tool_call_committed", "tool_call_started", "tool_call_requested")   # 1.4.14 文档里的单条写法
RESULT_KINDS = ("tool_result_committed",)
# 1.4.25 实际写的（12-02 实测）：一次模型回复的工具调用一条 assistant_tool_calls_committed（tool_calls: [{call_id, name, args}]），
# 结果一批一条 tool_result_batch_committed（results: [{tool_call_id, text}]）；提问 user_input_prompt_requested / _settled
TOOL_NAMES = {"shell": "Bash", "bash": "Bash", "exec_command": "Bash", "read_file": "Read", "apply_patch": "Edit", "edit_file": "Edit",
              "write_file": "Write", "search": "Grep", "web_fetch": "WebFetch", "web_search": "WebSearch",
              "request_user_input": "AskUserQuestion", "write_todos": "TodoWrite"}
QUESTION_MARKS = ("Enter to select", "Enter to edit or submit")   # 选择框 / 带备注时多出来的「Submit answers」确认页
NONE_OF_ABOVE = "None of the above"


def create(kl):
    # 终端：中台的通用终端层（tmux、Windows 控制台同一套，HOST_CAPS term.any）；老中台没有时只认 tmux
    _term_pane = getattr(kl, "term_pane", None) or kl.find_tmux_pane
    # Windows 控制台上的回复、确认、中断：在 Win11 真机实测过才开放（11-05：没测过的不放出来）
    WINDOWS_TESTED = True   # 12-02 Muse Code 1.4.25 + 假模型在 Win11 控制台实测通过（回复、确认、回答、中断、关闭）

    def alive_since(pid, since):
        """pid 活着、且不是重启后被别的进程复用的（登记时间 / 登记文件早于进程启动就不算）；旧版中台没有这个能力时退回 pid_alive"""
        check = getattr(kl, "pid_alive_since", None)
        return check(pid, since) if check else kl.pid_alive(pid)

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
            subprocess.run(["tmux", "send-keys", "-t", pane, name], capture_output=True, timeout=5)

    def data_dirs():
        out = []
        if os.environ.get("MUSE_DATA_DIR"):
            out.append(os.environ["MUSE_DATA_DIR"])
        if os.environ.get("XDG_DATA_HOME"):
            out.append(os.path.join(os.environ["XDG_DATA_HOME"], "muse"))
        out.append(os.path.join(kl.HOME, ".local", "share", "muse"))
        out.append(os.path.join(kl.HOME, "Library", "Application Support", "muse"))
        if os.environ.get("LOCALAPPDATA"):
            out.append(os.path.join(os.environ["LOCALAPPDATA"], "muse"))
        seen = []
        for path in out:
            if path not in seen and os.path.isdir(path):
                seen.append(path)
        return seen

    def run_event(entry):
        """一行日志 → (event.kind, event)；不是主会话的 run 事件返回 (None, {})"""
        if not isinstance(entry, dict) or entry.get("payload_type") != "runtime.session":
            return None, {}
        payload = entry.get("payload") if isinstance(entry.get("payload"), dict) else {}
        event = payload.get("event") if isinstance(payload.get("event"), dict) else {}
        if payload.get("kind") != "run" and not event.get("prompt"):
            return None, {}
        return event.get("kind"), event

    def ts_of(entry):
        value = entry.get("recorded_at")
        return int(value) // 1000 if isinstance(value, (int, float)) else None

    def tool_of(event):
        call = event.get("tool_call") if isinstance(event.get("tool_call"), dict) else event
        name = call.get("name") or call.get("tool_name") or "tool"
        args = call.get("arguments") if "arguments" in call else call.get("args") if "args" in call else call.get("input")
        if isinstance(args, str):
            try:
                args = json.loads(args)
            except ValueError:
                args = {"input": args}
        mapped = TOOL_NAMES.get(name, name)
        args = dict(args) if isinstance(args, dict) else {}
        if mapped == "Bash" and "cmd" in args:
            args["command"] = args.pop("cmd")
        return mapped, args, call.get("call_id") or call.get("tool_call_id") or call.get("id")

    def muse_normalize(offset, entry):
        kind, event = run_event(entry)
        if not kind:
            return []
        ts = ts_of(entry)
        items = []

        def base():
            return {"id": "%s.%d" % (entry.get("sequence", offset), len(items)), "ts": ts}

        if kind == "started" and isinstance(event.get("prompt"), str):
            text, _ = kl.clip(kl.strip_reminders(event["prompt"]).strip(), kl.USER_TEXT_MAX)
            if text:
                items.append(dict(base(), t="user", text=text))
        elif kind in ("assistant_message_committed", "reasoning_committed"):
            text = (event.get("text") or "").strip()
            if text and not (kind == "reasoning_committed" and text == "thinking"):
                items.append(dict(base(), t="text" if kind == "assistant_message_committed" else "thinking",
                                  text=kl.clip(text, kl.ASSISTANT_TEXT_MAX)[0]))
        elif kind in TOOL_KINDS or kind == "assistant_tool_calls_committed":
            calls = event.get("tool_calls") if kind == "assistant_tool_calls_committed" else [event]
            for call in calls if isinstance(calls, list) else []:
                if not isinstance(call, dict):
                    continue
                name, args, call_id = tool_of(call)
                items.append(dict(base(), t="tool", toolId=call_id, name=name, brief=kl.tool_brief(name, args), input=kl.shrink(args)))
        elif kind == "tool_result_batch_committed":
            for result in event.get("results") if isinstance(event.get("results"), list) else []:
                if not isinstance(result, dict):
                    continue
                output = result.get("text") if isinstance(result.get("text"), str) else json.dumps(result.get("text"), ensure_ascii=False)
                # 被拒的写成「tool denied: …」，没答的提问是 {"status":"aborted"…}
                failed = output.startswith("tool denied") or output.startswith('{"status":"aborted"')
                # bash 的结果是 JSON（command、exit_code、terminal_status、terminal_reason、output）：只显示输出，失败的带上原因
                try:
                    shell = json.loads(output) if output.lstrip().startswith("{") else None
                except ValueError:
                    shell = None
                if isinstance(shell, dict) and "exit_code" in shell and isinstance(shell.get("output"), str):
                    failed = shell.get("exit_code") not in (0, None) or shell.get("terminal_status") == "failed"
                    output = shell["output"].rstrip()
                    if failed and shell.get("terminal_reason"):
                        output = (output + "\n" if output else "") + str(shell["terminal_reason"]).strip()
                items.append(dict(base(), t="result", toolId=result.get("tool_call_id"), text=kl.clip(output, kl.TOOL_RESULT_MAX)[0], isError=failed))
        elif kind in RESULT_KINDS:
            output = event.get("output") if "output" in event else event.get("result")
            if not isinstance(output, str):
                output = json.dumps(output, ensure_ascii=False) if output is not None else ""
            items.append(dict(base(), t="result", toolId=event.get("call_id") or event.get("tool_call_id"),
                              text=kl.clip(output, kl.TOOL_RESULT_MAX)[0], isError=bool(event.get("is_error"))))
        elif kind == "terminal" and event.get("terminal") == "cancelled":
            items.append(dict(base(), t="event", text="已中断"))
        elif kind == "terminal" and event.get("terminal") == "failed":
            items.append(dict(base(), t="event", text="出错：%s" % (event.get("reason") or "")))
        return items

    def tail_entries(path, size=512 * 1024):
        try:
            total = os.path.getsize(path)
            with open(path, "rb") as handle:
                handle.seek(max(0, total - size))
                raw = handle.read().splitlines()
        except OSError:
            return []
        out = []
        for line in raw:
            if b'"sequence"' not in line:
                continue
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            if isinstance(entry, dict):
                out.append(entry)
        return out

    def head_facts(path):
        """日志开头：工作目录、服务商、自动起的名字"""
        facts = {"cwd": None, "provider": None, "name": None}
        try:
            with open(path, "rb") as handle:
                for index, raw in enumerate(handle):
                    if index > 400:
                        break
                    if b"route_facts" not in raw and b"session.name.changed" not in raw and b"runtime.session.metadata" not in raw:
                        continue
                    try:
                        entry = json.loads(raw)
                    except ValueError:
                        continue
                    payload = entry.get("payload") if isinstance(entry.get("payload"), dict) else {}
                    record = payload.get("record") if isinstance(payload.get("record"), dict) else {}
                    if payload.get("kind") == "route_facts":
                        facts["cwd"] = record.get("cwd")
                    elif payload.get("kind") == "metadata":
                        facts["provider"] = record.get("provider_id") or facts["provider"]
                        # 1.4.25 起不写 route_facts，工作目录在 metadata 的 workspace_root（12-02 实测）
                        facts["cwd"] = facts["cwd"] or record.get("workspace_root")
                    elif entry.get("payload_type") == "session.name.changed":
                        facts["name"] = payload.get("new_name")
        except OSError:
            pass
        return facts

    def scan(path):
        note = {"first": None, "message": None, "messageId": None, "busy": False, "model": None, "updated": 0, "question": None}
        for entry in tail_entries(path):
            kind, event = run_event(entry)
            if entry.get("payload_type") == "session.name.changed":
                note["name"] = (entry.get("payload") or {}).get("new_name")
            if kind == "started" and isinstance(event.get("prompt"), str):
                note["first"] = note["first"] or event["prompt"].strip()
                note["busy"] = True
            elif kind == "assistant_message_committed" and (event.get("text") or "").strip():
                note["message"], note["messageId"] = event["text"].strip(), "%s.0" % entry.get("sequence")
            elif kind == "terminal":
                note["busy"], note["question"] = False, None
            elif kind == "user_input_prompt_requested" and isinstance(event.get("questions"), list):
                note["question"] = {"callId": event.get("tool_call_id"), "questions": event["questions"]}
            elif kind == "user_input_prompt_settled":
                note["question"] = None
            elif kind == "model_request_configured" and event.get("model"):
                note["model"] = event.get("model")
        try:
            note["updated"] = int(os.path.getmtime(path) * 1000)
        except OSError:
            pass
        return note

    def usage_scan(path):
        """一份 session.jsonl 的 token：每次 model_completed 一次请求；input_tokens 按 OpenAI 口径含读缓存，减掉"""
        buckets = {}
        facts = head_facts(path)
        sid = os.path.basename(os.path.dirname(path))
        model = facts["provider"] or "muse"
        try:
            handle = open(path, "rb")
        except OSError:
            return []
        with handle:
            for raw in handle:
                if b'"model_completed"' not in raw:
                    continue
                try:
                    entry = json.loads(raw)
                except ValueError:
                    continue
                kind, event = run_event(entry)
                usage = event.get("usage") if kind == "model_completed" and isinstance(event.get("usage"), dict) else None
                ts = ts_of(entry)
                if not usage or not ts:
                    continue
                cached = int(usage.get("cached_tokens") or 0)
                values = (max(0, int(usage.get("input_tokens") or 0) - cached), usage.get("output_tokens"), cached, 0, 1)
                if any(values[:3]):
                    kl.usage_bucket(buckets, ts, event.get("model") or model, values, cwd=facts["cwd"], session=sid)
        return list(buckets.values())

    def session_log(sid):
        for data in data_dirs():
            found = glob.glob(os.path.join(data, "sessions", "*", "*", "*", sid, "session.jsonl"))
            if found:
                return found[0]
        return None

    def live_sessions():
        """runtime 登记的、进程还在的会话 → (会话 id, pid)"""
        out = []
        for data in data_dirs():
            for path in glob.glob(os.path.join(data, "runtime", "*", "sessions", "*.json")):
                try:
                    record = json.loads(kl.read_text(path) or "")
                except ValueError:
                    continue
                sid = record.get("session_id") if isinstance(record, dict) else None
                found = re.search(r"pid=(\d+)", str(record.get("process_generation_hint") or "")) if sid else None
                if found and alive_since(int(found.group(1)), path):
                    out.append((sid, int(found.group(1))))
        if os.name == "nt" and not out:
            out = windows_sessions()
        return out

    # 带值的选项（跳过它的值再找子命令）、不是交互会话的子命令
    VALUE_OPTS = ("--base-url", "--model", "--provider", "--preset", "-c", "--config", "--reasoning-effort", "--effort",
                  "--image", "--agents", "--contributor-mode")
    NOT_CHAT = ("exec", "serve", "mcp", "mxp", "acp", "attach", "sandbox", "config", "export", "trace", "model-profile", "skills",
                "voice", "plugins", "schema", "session-message", "sessions", "auth", "login", "logout", "usage", "init")

    def muse_chat(command):
        """命令行是不是交互的 muse（muse / muse resume …，带选项也算）"""
        command = (command or "").strip()
        if command.startswith('"'):
            exe, _, rest = command[1:].partition('"')
        else:
            exe, _, rest = command.partition(" ")
        if os.path.basename(exe.replace("\\", "/")).lower() not in ("muse", "muse.exe"):
            return False
        skip = False
        for arg in rest.split():
            if skip:
                skip = False
            elif arg in VALUE_OPTS:
                skip = True
            elif not arg.startswith("-"):
                return arg not in NOT_CHAT
        return True

    def windows_sessions():
        """Windows 上没有 runtime 登记（Mac / Linux 靠 unix socket 目录）。开着的会话目录里 .session.lock 被 Muse 锁住、读不了
        （Mac 上它写着 pid=…，Windows 上整段加锁，12-02 Win11 实测）；再按工作目录把会话对到 muse.exe 进程上，
        同一目录有几个时按启动先后对会话的先后"""
        if not hasattr(kl, "process_list") or not hasattr(kl, "process_cwd"):
            return []
        procs = []
        for proc in kl.process_list():
            if not muse_chat(proc.get("cmd")):
                continue
            cwd = kl.process_cwd(proc["pid"])
            if cwd:
                procs.append((proc.get("start") or 0, proc["pid"], os.path.normcase(os.path.abspath(cwd))))
        if not procs:
            return []
        since = min(start for start, _, _ in procs) - 120
        live = []
        for data in data_dirs():
            for lock in glob.glob(os.path.join(data, "sessions", "*", "*", "*", "*", ".session.lock")):
                folder = os.path.dirname(lock)
                try:
                    if os.path.getmtime(os.path.join(folder, "session.jsonl")) < since:
                        continue
                except OSError:
                    continue
                try:
                    with open(lock, "rb") as handle:
                        handle.read(64)
                    continue   # 读得到：没人锁着，会话已经关了
                except OSError:
                    pass       # 锁着（或刚好在写）：开着
                cwd = head_facts(os.path.join(folder, "session.jsonl"))["cwd"]
                if cwd:
                    live.append((os.path.getctime(folder), os.path.basename(folder), os.path.normcase(os.path.abspath(cwd))))
        out, used = [], set()
        for _, sid, cwd in sorted(live):
            pid = next((pid for _, pid, where in sorted(procs) if where == cwd and pid not in used), None)
            if pid:
                used.add(pid)
                out.append((sid, pid))
        return out

    def screen(pane):
        out = term_screen(pane)
        if not out:
            return None
        return "\n".join(out.rstrip().splitlines()[-30:])

    def approval(text):
        """屏幕上的确认框 → {"tool": 种类, "options": [(序号, 原文, 对象)], "current": 当前选中的序号}；没有返回 None。
        老版本（1.4.14 文档里的样子）认得出但没有选项：options 为空"""
        lines = (text or "").splitlines()
        heads = [i for i, line in enumerate(lines) if APPROVAL_TITLE in line]
        if not heads:
            return {"tool": "Bash", "options": [], "current": None} if all(w in (text or "") for w in APPROVAL_WORDS) else None
        head = lines[heads[-1]]
        tool = next((name for words, name in APPROVAL_KINDS if words in head), "Tool")
        options, current = [], None
        for line in lines[heads[-1] + 1:]:
            found = OPTION_LINE.match(line)
            if not found:
                continue
            # 「Yes, don't ask again this session (p)  example.com:443 (https)」：两个以上空格后面是对象（地址、路径），
            # 快捷键提示「(y)」「(esc)」去掉
            parts = re.split(r"\s{2,}", found.group(3).strip(), maxsplit=1)
            label = re.sub(r"\s*\((?:[a-z]|esc|enter|tab)\)$", "", parts[0], flags=re.I).strip()
            options.append((found.group(2), label, parts[1].strip() if len(parts) > 1 else ""))
            if found.group(1):
                current = found.group(2)
        return {"tool": tool, "options": options, "current": current or (options[0][0] if options else None)}

    def approval_open(text):
        return approval(text) is not None

    def option_cards(box):
        out = []
        for number, label, detail in (box or {}).get("options") or []:
            zh, style = OPTION_TEXT.get(label.lower().replace("\u2019", "'"), (label, "normal"))
            out.append({"key": number, "label": zh + ("：" + detail if detail else ""),
                        "labelEn": label + (": " + detail if detail else ""), "style": style})
        return out or None

    class MuseCode(kl.AgentPlugin):
        name = "Muse Code"

        def __init__(self):
            self.pids = {}
            self.boxes = {}   # 会话 id → 上次读到的确认框
            self.questions = {}   # 会话 id → 没答完的提问 {callId, questions}

        normalize = staticmethod(muse_normalize)
        parse_approval = staticmethod(approval)        # 单测用
        approval_cards = staticmethod(option_cards)

        def abilities(self):
            return ["view", "reply", "approve", "answer"]   # 中断不在这张清单里

        def launch(self, cwd, resume=None):
            """Kiteline 在自己的后台伪终端里起 Muse Code 的配方（中台 hosted_start 带 agent 时调）：不用用户自己开 tmux，
            起来以后读屏、发字、按键都走通用终端层。字样照 muse 1.4.14（11-13） 实测的画面写（比较时不分大小写）"""
            if resume and not (4 <= len(str(resume)) <= 128 and all(c.isalnum() or c in "_.:-" for c in str(resume))):
                return None
            return {"argv": ["muse", "resume", str(resume)] if resume else ["muse"],
                    # 输入提示符（信任框、登录画面里都没有它）。Windows 控制台里提示符画成 >（1.4.25，12-08 Win11 实测一直等不到 ❯ 超时），
                    # 再认输入框上方那行语音输入说明
                    "ready": ["\u276f", "voice input (alt+v"],
                    # 第一次在这个文件夹里跑会问信不信任它（默认选中「Trust and continue」）：用户在 Kiteline 里选了这个项目开任务，回车
                    "answers": [{"when": "do you trust this workspace?", "keys": ["Enter"]}],
                    # Windows 首次配置沙箱可能请求系统授权，和登录一样，留给用户本人处理。
                    "needsUser": ["log in with browser", "set an api key", "yes, set up the sandbox"],
                    "settle": 1.0}

        def detect(self):
            import shutil
            command = shutil.which("muse")
            return {"installed": bool(command) or bool(data_dirs()), "forms": {"cli": ""} if command else {}}

        def sessions(self):
            out = []
            now = int(time.time() * 1000)
            for sid, pid in live_sessions():
                path = session_log(sid)
                if not path:
                    continue
                facts = head_facts(path)
                note = scan(path)
                pane = term_pane(pid)
                self.pids[sid] = pid
                busy, waiting, box = note["busy"], False, None
                text = screen(pane) if pane else None
                if text is not None:
                    box = approval(text)
                    waiting = box is not None
                    busy = BUSY_MARK in text or waiting
                self.boxes[sid] = box
                # 提问：记录里有没答完的 request_user_input、屏幕上是它的选择框（读不到屏幕时信记录）
                question = note["question"] if note["question"] and (text is None or any(m in text for m in QUESTION_MARKS)) else None
                self.questions[sid] = question
                # 读得出选项才能从手机确认；老版本的确认框只显示「等你在电脑上确认」
                local_only = waiting and not option_cards(box)
                pending_id = ("approval-%d" % note["updated"]) if waiting else None
                if question and not waiting:
                    activity, reason, pending_tool, pending_id = "waiting", "等待回答提问", "AskUserQuestion", question["callId"]
                    first = next((q for q in question["questions"] if isinstance(q, dict)), {})
                    waiting_for = first.get("question") or "等待你回答"
                elif waiting:
                    activity, reason, waiting_for, pending_tool = "waiting", "等待确认", "等待你确认", box["tool"]
                elif busy:
                    activity, reason, waiting_for, pending_tool = "busy", "正在工作", None, None
                else:
                    activity, reason, waiting_for, pending_tool = "idle", note["message"], None, None
                cwd = facts["cwd"] or ""
                title = (note.get("name") or facts["name"] or note["first"] or sid[:8])[:60]
                out.append({
                    "pid": pid, "sessionId": sid, "name": title, "title": title, "cwd": cwd, "cwdShort": kl.display_cwd(cwd),
                    "status": activity, "waitingFor": waiting_for, "needs": None, "detail": None, "activity": activity,
                    "reason": reason, "activityText": None, "message": note["message"], "messageUuid": note["messageId"],
                    "error": None, "effort": None, "subagents": 0, "pendingTool": pending_tool,
                    "pendingId": pending_id, "startedAt": None,
                    "statusUpdatedAt": None, "updatedAt": note["updated"] or now, "version": None, "entrypoint": "muse",
                    "sessionKind": None, "tmuxPane": pane, "usage": None, "transcriptPath": path,
                    "transcriptUpdatedAt": note["updated"] or now, "agent": "muse-code",
                    "model": note["model"] or (facts["provider"] if facts["provider"] not in (None, "meta") else None),
                    "readOnly": not pane or local_only,
                    "readOnlyReason": (WAITING_LOCAL if local_only else READ_ONLY)[0] if (local_only or not pane) else None,
                    "readOnlyReasonEn": (WAITING_LOCAL if local_only else READ_ONLY)[1] if (local_only or not pane) else None,
                })
            return out

        def pending_options(self, snap):
            if snap.get("readOnly") or snap.get("activity") != "waiting" or snap.get("pendingTool") == "AskUserQuestion":
                return None
            return option_cards(self.boxes.get(snap.get("sessionId")))

        def _pane(self, sid):
            pid = self.pids.get(sid)
            pane = term_pane(pid) if pid else None
            if not pane:
                raise RuntimeError(READ_ONLY[0] if os.name == "nt" else "这个 Muse Code 会话不在 tmux 里运行，只能查看；在 tmux 中启动 muse，或在 Kiteline 新建任务时选择 Muse Code（由 Kiteline 在后台运行）后，就可以从手机回复和确认")
            return pid, pane

        def send(self, sid, text, images):
            pid, _ = self._pane(sid)
            if images:
                text = (text + "\n" + "\n".join("@" + p for p in images)).strip()
            # 忙时回车是插话（steer），Muse 会接着这一轮做
            kl.tmux_send(pid, text, [], True)
            return "已发送"

        def key(self, sid, key):
            _, pane = self._pane(sid)
            key = str(key).lower()
            text = screen(pane) or ""
            if key in ("esc", "escape"):
                if BUSY_MARK not in text:
                    return "当前没有进行中的任务"
                term_keys(pane, "Escape")
                time.sleep(0.6)
                # 还没出字就中断时，Muse 把那句话放回输入框：清掉，免得下一条接在后面
                term_keys(pane, "C-u")
                return "已中断"
            box = approval(text)
            numbers = [option[0] for option in (box or {}).get("options") or []]
            if not box:
                raise RuntimeError("现在没有等待确认的操作")
            if key not in numbers:
                raise RuntimeError("这个选项已经不在确认框里了，请刷新后再选")
            # 从当前选中的那项上下移到要选的，再回车。移动和回车分两次发（Windows 控制台里和方向键一起到的回车会被吞，12-01 CodeBuddy 实测）
            move = numbers.index(key) - numbers.index(box["current"] if box["current"] in numbers else numbers[0])
            if move:
                term_keys(pane, *(["Down"] * move if move > 0 else ["Up"] * -move))
                time.sleep(0.3)
            term_keys(pane, "Enter")
            return "已选择"

        def answer(self, sid, answers):
            """回答 request_user_input：每题是一个选择框（当前项前面有「⟩」，最后一项「None of the above」可按 Tab 加备注）。
            选项：从当前项移到要选的那项再回车；自己写的答案：移到「None of the above」，Tab 打开备注、输入、回车"""
            _, pane = self._pane(sid)
            question = self.questions.get(sid)
            if not question or not any(m in (screen(pane) or "") for m in QUESTION_MARKS):
                raise RuntimeError("这个会话现在没有待回答的提问")
            for index, item in enumerate(question["questions"]):
                if not isinstance(item, dict):
                    continue
                labels = [o.get("label") if isinstance(o, dict) else str(o) for o in item.get("options") or []]
                picked = kl._answer_for(answers, item.get("question"), index)
                choice = next((p for p in picked if p in labels), None)
                custom = None if choice is not None else next((p for p in picked if p), None)
                if choice is None and not custom:
                    raise RuntimeError("没有选择答案")
                target = labels.index(choice) if choice is not None else len(labels)
                rows = [found for found in (OPTION_LINE.match(line) for line in (screen(pane) or "").splitlines()) if found]
                current = next((int(found.group(2)) - 1 for found in rows if found.group(1)), 0)
                if target != current:
                    term_keys(pane, *(["Down"] * (target - current) if target > current else ["Up"] * (current - target)))
                    time.sleep(0.3)
                if custom:
                    term_keys(pane, "Tab")
                    time.sleep(0.3)
                    kl.tmux_send(self.pids[sid], custom, [], False)
                    time.sleep(0.3)
                term_keys(pane, "Enter")
                time.sleep(0.6)
            # 写了备注时最后多一页「Submit answers」（默认选中它）：回车提交
            if "Submit answers" in (screen(pane) or ""):
                term_keys(pane, "Enter")
            return "已回答"

        def close(self, sid):
            pid, pane = self._pane(sid)
            text = screen(pane) or ""
            if approval_open(text):
                raise RuntimeError("Muse Code 正在等你确认。请先在卡片中作出选择，再关闭会话")
            if BUSY_MARK in text:
                raise RuntimeError("Muse Code 正在工作，空闲时才能退出。请先中断，再关闭会话")
            kl.tmux_send(pid, "/exit", [], True)
            return "已关闭会话"

        def usage(self, since_ms):
            out = []
            folders = [os.path.join(data, "sessions") for data in data_dirs()]
            for path in kl.recent_files(folders, "session.jsonl", since_ms):
                if os.sep + "subagent" + os.sep in path:
                    continue
                out.extend(r for r in kl.cached_usage(path, usage_scan) if r["ts"] + 3600000 > since_ms)
            return out

    return MuseCode()
