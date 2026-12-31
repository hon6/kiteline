"""watcher 接 Codex、OpenCode、DeepSeek Harness、Proma 的测试：不需要真的装这几家。

覆盖：
  - Codex rollout 解析：上下文注入不当成用户的话；shell / apply_patch / update_plan / 提问对上 Bash / Edit / TodoWrite / AskUserQuestion；
    工具输出去掉头部、按退出码判失败；尾部扫描认出还没结果的工具
  - OpenCode 消息解析：工具名、字段名对上 Claude Code；提问；出错、中断
  - 假的 Codex 守护进程（Unix socket 上的 WebSocket + JSON-RPC）：会话列表、状态广播、等确认时自动附着并收到补发的请求、
    按键 → 审批决定、发消息（空闲 turn/start、忙时 turn/steer）、中断、回答提问、空闲后退订、会话关闭后消失
  - 假的 OpenCode 插件桥（HTTP + 事件流）：登记文件发现、令牌、权限请求 → 按键 → 回复、发消息、增量、进程退出后清理
  - OpenCode 插件安装 / 删除：只在装了 OpenCode 的机器上装，关掉时只删自己的
  - 假的 DeepSeek Harness 网页服务（HTTP + WebSocket 多路流，按 DSH 的格式验 cookie）：读签名密钥、探测、
    列表 / 投影 / 对话项、审批 → 按键 → $events/result、提问 → 回答、忙时插话 / 空闲开新一轮、中断、翻历史、
    增量、会话删除、密钥对不上时不重试、进程退出后断开
  - Proma：落盘消息的规整（时间、工具、出错、旧格式），会话列表（最近动过的、子会话、草稿、归档），
    在跑 / 做完的判断、工作目录、只读；Proma 没开时一个都不列
  - Cursor 插件：hook.py 记录（对话记录与 hook 结果按 id 配对、待办合并、排队消息作 followup），装 / 删 hook 和配套扩展，
    列表、等确认（Agent Host 日志）、经扩展允许 / 拒绝 / 中断、忙时排队

用法：python3 tests/test_agents.py
"""
import base64
import hashlib
import http.server
import importlib.util
import json
import os
import queue
import shutil
import socket
import sqlite3
import struct
import subprocess
import sys
import tempfile
import threading
import time
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
WATCHER = os.path.join(HERE, "..", "watcher", "kiteline-watch.py")

ROOT = tempfile.mkdtemp(prefix="kl-agents-test-")
os.environ["CODEX_HOME"] = os.path.join(ROOT, "codex")
os.environ["CCPULSE_DATA_DIR"] = os.path.join(ROOT, "data")
os.environ["XDG_CONFIG_HOME"] = os.path.join(ROOT, "xdg-config")
os.environ["XDG_DATA_HOME"] = os.path.join(ROOT, "xdg-data")
os.environ["DSH_HOME"] = os.path.join(ROOT, "dsh")
os.environ["CCPULSE_PROMA_DIR"] = os.path.join(ROOT, "proma")

spec = importlib.util.spec_from_file_location("watcher", WATCHER)
W = importlib.util.module_from_spec(spec)
spec.loader.exec_module(W)

PASS, FAIL = [0], []


def check(name, cond, detail=""):
    if cond:
        PASS[0] += 1
        print("  [PASS] %s" % name)
    else:
        FAIL.append(name)
        print("  [FAIL] %s %s" % (name, detail))


def wait(predicate, timeout=5.0):
    end = time.time() + timeout
    while time.time() < end:
        value = predicate()
        if value:
            return value
        time.sleep(0.05)
    return None


print("== Claude Code 设备详情")
with mock.patch.object(W, "HOME", ROOT), mock.patch.object(W, "claude_forms", return_value={}), \
        mock.patch.dict(os.environ, CLAUDE_CONFIG_DIR=os.path.join(ROOT, "custom-claude")):
    check("没有安装形态且自定义配置目录不存在，不误报已安装", "claude" not in W.machine_info())
    os.makedirs(os.environ["CLAUDE_CONFIG_DIR"])
    check("仅有自定义配置目录也能识别内置支持，不虚报 CLI 或扩展",
          W.machine_info().get("claude") == {"installed": True, "forms": {}})


print("== Windows 上查看 npm 安装的 Copilot 版本")
cli_dir = os.path.join(ROOT, "npm", "node_modules", "@github", "copilot")
os.makedirs(cli_dir)
copilot_cmd = os.path.join(ROOT, "npm", "copilot.cmd")
with mock.patch.object(W, "IS_WINDOWS", True), mock.patch.object(W.subprocess, "run") as launch:
    for installed, expected in (("0.0.340", True), ("1.0.122", False), ("unknown", False)):
        with open(os.path.join(cli_dir, "package.json"), "w", encoding="utf-8") as f:
            json.dump({"name": "@github/copilot", "version": installed}, f)
        check("Copilot 包版本 %s 的升级提示" % installed,
              bool(W.agent_version_issue("copilot", copilot_cmd)) == expected)
    check("版本检查不启动 npm 引导程序", not launch.called)


def rollout_line(kind, payload, ts="2026-10-23T02:00:00.000Z"):
    return {"timestamp": ts, "type": kind, "payload": payload}


# ---------------------------------------------------------------------------
print("== Codex rollout 解析")

items = W.normalize_codex_line(10, rollout_line("response_item", {"type": "message", "role": "user", "content": [
    {"type": "input_text", "text": "<environment_context>\n  <cwd>/x</cwd>\n</environment_context>"}]}))
check("环境上下文不当成用户的话", items == [], str(items))
items = W.normalize_codex_line(20, rollout_line("response_item", {"type": "message", "role": "user", "content": [
    {"type": "input_text", "text": "帮我跑一下测试"}, {"type": "input_image", "image_url": "data:image/png;base64,AAAA"}]}))
check("用户的话 + 图片引用", len(items) == 1 and items[0]["t"] == "user" and items[0]["text"] == "帮我跑一下测试"
      and items[0]["images"][0] == {"ref": "20.1", "mime": "image/png"} and items[0]["id"] == "20.0", str(items))
items = W.normalize_codex_line(30, rollout_line("response_item", {"type": "message", "role": "assistant", "content": [
    {"type": "output_text", "text": "好的，开始。"}]}))
check("回复", items and items[0]["t"] == "text" and items[0]["text"] == "好的，开始。", str(items))
items = W.normalize_codex_line(40, rollout_line("response_item", {"type": "reasoning", "summary": [],
                                                                  "content": [{"type": "reasoning_text", "text": "想一想"}]}))
check("思考（没有摘要时用原文）", items and items[0]["t"] == "thinking" and items[0]["text"] == "想一想", str(items))
items = W.normalize_codex_line(50, rollout_line("response_item", {"type": "function_call", "name": "exec_command", "call_id": "c1",
                                                                  "arguments": json.dumps({"cmd": "npm test", "justification": "跑测试"})}))
check("exec_command → Bash", items and items[0]["name"] == "Bash" and items[0]["input"]["command"] == "npm test"
      and items[0]["input"]["description"] == "跑测试" and items[0]["toolId"] == "c1" and items[0]["brief"] == "Bash: npm test", str(items))
patch = "*** Begin Patch\n*** Update File: /w/notes.md\n@@\n alpha\n-beta\n+gamma\n*** End Patch"
items = W.normalize_codex_line(60, rollout_line("response_item", {"type": "function_call", "name": "exec_command", "call_id": "c2",
                                                                  "arguments": json.dumps({"cmd": "apply_patch '%s'" % patch})}))
check("shell 里调 apply_patch → Edit（改动前后的文本）", items and items[0]["name"] == "Edit"
      and items[0]["input"] == {"file_path": "/w/notes.md", "old_string": "alpha\nbeta", "new_string": "alpha\ngamma"}, str(items))
items = W.normalize_codex_line(70, rollout_line("response_item", {"type": "custom_tool_call", "name": "apply_patch", "call_id": "c3",
                                                                  "input": "*** Begin Patch\n*** Add File: a.txt\n+x\n+y\n*** End Patch"}))
check("apply_patch 新建文件 → Write", items and items[0]["name"] == "Write" and items[0]["input"]["content"] == "x\ny", str(items))
items = W.normalize_codex_line(80, rollout_line("response_item", {"type": "function_call", "name": "update_plan", "call_id": "c4",
                                                                  "arguments": json.dumps({"plan": [{"step": "写代码", "status": "completed"},
                                                                                                    {"step": "跑测试", "status": "in_progress"}]})}))
check("update_plan → TodoWrite", items and items[0]["name"] == "TodoWrite"
      and [t["status"] for t in items[0]["input"]["todos"]] == ["completed", "in_progress"], str(items))
items = W.normalize_codex_line(90, rollout_line("response_item", {"type": "function_call", "name": "request_user_input", "call_id": "c5",
                                                                  "arguments": json.dumps({"questions": [{"id": "q1", "header": "方案", "question": "用哪个？",
                                                                                                          "options": [{"label": "A", "description": "快"}]}]})}))
check("request_user_input → AskUserQuestion", items and items[0]["name"] == "AskUserQuestion"
      and items[0]["input"]["questions"][0]["options"][0]["label"] == "A", str(items))
items = W.normalize_codex_line(100, rollout_line("response_item", {"type": "function_call_output", "call_id": "c1", "output":
    "Chunk ID: 1\nWall time: 0.1 seconds\nProcess exited with code 1\nOriginal token count: 3\nOutput:\nFAIL x\n"}))
check("工具输出去掉头部，退出码非 0 记失败", items and items[0]["t"] == "result" and items[0]["text"] == "FAIL x" and items[0]["isError"], str(items))
# Codex 的 exec / view_image 把实际看过的图片放在工具输出，不要求原文件仍存在。
tool_path = os.path.join(ROOT, "tool-images.jsonl")
for kind in ("function_call_output", "custom_tool_call_output"):
    blocks = [{"type": "input_text", "text": "seen"}, {"type": "input_image", "image_url": "data:image/jpeg;base64,QUJD"},
              {"type": "input_image", "image_url": "https://example.invalid/test.png"}, None,
              {"type": "input_image", "image_url": "data:image/png;base64,REVG"}]
    entry = rollout_line("response_item", {"type": kind, "call_id": "shot", "output": blocks})
    with open(tool_path, "wb") as handle:
        handle.write(b"{}\n" + json.dumps(entry).encode() + b"\n")
    row = W.codex_dedup_normalizer(tool_path)(3, entry)[0]
    check(kind + " → 保留两张图的原下标，正文不含图像数据",
          row["text"] == "seen" and row.get("images") == [{"ref": "3.1", "mime": "image/jpeg"}, {"ref": "3.4", "mime": "image/png"}]
          and "base64" not in json.dumps(row))
    check(kind + " → 按需读取工具图片", W.codex_media(tool_path, "3.4") == {"mime": "image/png", "data": "REVG"})
    blocks[0]["text"] = "Script running with cell ID 7"
    frame = W.codex_dedup_normalizer(tool_path)(3, entry)
    check(kind + " → 运行中保留截图，不提前结束工具", frame and frame[0]["t"] == "agent_image" and len(frame[0]["images"]) == 2)
check("认不出的行返回空", W.normalize_codex_line(110, rollout_line("token_usage_record", {})) == []
      and W.normalize_codex_line(111, {"type": "turn_context", "payload": {}}) == [])
aborted = W.normalize_codex_line(120, rollout_line("response_item", {"type": "message", "role": "user", "content": [
    {"type": "input_text", "text": "<turn_aborted>\nThe user interrupted the previous turn on purpose.\n</turn_aborted>"}]}))
aborted += W.normalize_codex_line(121, rollout_line("event_msg", {"type": "turn_aborted", "reason": "interrupted"}))
check("一次中断只记一个「已中断」（给模型看的说明 + 事件）", [i["text"] for i in aborted] == ["已中断"], str(aborted))

path = os.path.join(ROOT, "rollout.jsonl")
with open(path, "w") as handle:
    for obj in (rollout_line("response_item", {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "第一句话"}]}),
                rollout_line("response_item", {"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": "收到"}]}),
                rollout_line("response_item", {"type": "function_call", "name": "exec_command", "call_id": "z1", "arguments": "{\"cmd\": \"ls\"}"})):
        handle.write(json.dumps(obj) + "\n")
scan = W.scan_codex_rollout(path)
check("尾部扫描：最后一句回复、还在跑的工具、标题兜底", scan["message"] == "收到" and scan["pendingTool"] == "Bash"
      and scan["pendingBrief"] == "Bash: ls" and scan["firstUser"] == "第一句话", str(scan))
items, more, _ = W.read_history(path, None, 10, W.normalize_codex_line)
check("历史翻页用 Codex 的规整函数", [i["t"] for i in items] == ["user", "text", "tool"] and not more, str(items))

# Codex 0.166 起的 event_msg/item_completed（GitHub issue #3）：只记这种的要认出来；和 response_item 都记的只留先出现的那份
def done(item, turn="t1"):
    return rollout_line("event_msg", {"type": "item_completed", "thread_id": "th", "turn_id": turn, "item": item})


got = W.normalize_codex_line(5, done({"type": "CommandExecution", "id": "call_9", "command": ["/bin/zsh", "-lc", "ls -a"],
                                      "cwd": "file:///w", "aggregated_output": "a\nb\n", "exit_code": 2, "status": "completed"}))
check("item_completed 的命令 → 工具 + 结果（退出码非 0 算出错）",
      [i["t"] for i in got] == ["tool", "result"] and got[0]["name"] == "Bash" and got[0]["input"]["command"] == "ls -a"
      and got[1]["text"] == "a\nb" and got[1]["isError"] and got[0]["toolId"] == got[1]["toolId"] == "call_9", str(got))
got = (W.normalize_codex_line(6, done({"type": "UserMessage", "id": "u1", "content": [{"type": "text", "text": "你好"}]}))
       + W.normalize_codex_line(7, done({"type": "AgentMessage", "id": "m1", "content": [{"type": "Text", "text": "收到"}]}))
       + W.normalize_codex_line(8, done({"type": "Reasoning", "id": "r1", "summary_text": ["想一想"], "raw_content": []}))
       + W.normalize_codex_line(9, done({"type": "McpToolCall", "id": "mc1", "server": "fs", "tool": "read", "arguments": {"p": 1},
                                         "result": {"content": [{"type": "text", "text": "内容"}]}})))
check("item_completed 的用户话 / 回复 / 推理 / MCP 工具",
      [(i["t"], i.get("text") or i.get("name")) for i in got]
      == [("user", "你好"), ("text", "收到"), ("thinking", "想一想"), ("tool", "mcp__fs__read"), ("result", "内容")], str(got))

qa_rows = [{"questionItemId": json.dumps(["request_user_input_async", "call_temp", n]),
            "question": "问题 %s" % n, "answer": a} for n, a in enumerate(["先跳过", "合并并推送", "从 master 创建"])]
qa_body = "<send_user_message_question_reply>\n%s\n</send_user_message_question_reply>" % json.dumps(qa_rows)
qa_expected = "1. 问题 0\n→ 先跳过\n\n2. 问题 1\n→ 合并并推送\n\n3. 问题 2\n→ 从 master 创建"
for entry in [done({"type": "UserMessage", "content": [{"type": "text", "text": qa_body}]}),
              rollout_line("response_item", {"type": "message", "role": "user", "content": [{"type":"input_text", "text":qa_body}]})]:
    msg = W.normalize_codex_line(1, entry)
    check("Codex 异步问答只显示问题与答案 " + entry["type"], len(msg) == 1 and msg[0]["text"] == qa_expected)
for other in ("示例 " + qa_body, qa_body[:-1], qa_body.replace("answer", "unknown"), qa_body.replace("[{", "[x{")):
    check("普通文字、结构不符和不完整的问答保留原文", W._codex_question_reply(other) == other)
tool, args = W.codex_tool("request_user_input_async", {"questions": [{"title":"哪一项？","options":["A","B"]}]})
check("Codex 异步提问标题和字符串选项", tool == "AskUserQuestion" and args["questions"][0]["question"] == "哪一项？"
      and args["questions"][0]["options"][1]["label"] == "B")

dup_path = os.path.join(ROOT, "rollout-dup.jsonl")
lines = [rollout_line("response_item", {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "建文件"}],
                                        "internal_chat_message_metadata_passthrough": {"turn_id": "t1"}}),
         done({"type": "UserMessage", "id": "u9", "content": [{"type": "text", "text": "建文件"}]}),
         rollout_line("response_item", {"type": "function_call", "name": "exec_command", "call_id": "call_1", "arguments": "{\"cmd\": \"touch a\"}"}),
         rollout_line("response_item", {"type": "function_call_output", "call_id": "call_1", "output": "ok"}),
         done({"type": "CommandExecution", "id": "call_1", "command": "touch a", "aggregated_output": "ok", "exit_code": 0}),
         done({"type": "AgentMessage", "id": "msg_1", "content": [{"type": "Text", "text": "好了"}]}),
         rollout_line("response_item", {"type": "message", "role": "assistant", "id": "msg_1", "content": [{"type": "output_text", "text": "好了"}]}),
         done({"type": "CommandExecution", "id": "call_2", "command": "pwd", "aggregated_output": "/w", "exit_code": 0}, "t2")]
with open(dup_path, "w") as handle:
    for obj in lines:
        handle.write(json.dumps(obj, ensure_ascii=False) + "\n")
items, more, _ = W.read_history(dup_path, None, 50, W.CodexPlugin().normalizer_for(dup_path))

def check_codex_fork_history():
    folder = os.path.join(ROOT, "fork")
    logs = os.path.join(folder, "sessions")
    os.makedirs(logs)
    ids = ["00000000-0000-4000-8000-%012d" % i for i in range(3)]
    paths = [os.path.join(logs, i + ".jsonl") for i in ids]

    def write(n, kind, payload):
        with open(paths[n], "ab") as stream:
            stream.write((json.dumps(rollout_line(kind, payload)) + "\n").encode())

    def message(n, text, image=False):
        blocks = [{"type": "input_text", "text": text}]
        if image:
            blocks.append({"type": "input_image", "image_url": "data:image/png;base64,AAAA"})
        write(n, "response_item", {"type": "message", "role": "user", "content": blocks})

    def fork(n):
        write(n, "session_meta", {"id": ids[n], "history_mode": "paginated", "forked_from_id": ids[n - 1],
                                  "history_base": {"thread_id": ids[n - 1], "end_byte_offset": os.path.getsize(paths[n - 1])}})

    write(0, "session_meta", {"id": ids[0]})
    message(0, "原话", True)
    message(0, "第二句")
    fork(1)
    message(0, "分开以后原窗口里说的")
    write(1, "event_msg", {"type": "thread_settings_applied", "thread_settings": {
        "active_permission_profile": {"id": ":read-only"}, "model": "test-model",
        "collaboration_mode": {"settings": {"reasoning_effort": "high"}}}})
    db = sqlite3.connect(os.path.join(folder, "state_5.sqlite"))
    db.execute("CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT)")
    db.executemany("INSERT INTO threads VALUES (?,?)", zip(ids, paths))
    db.commit()
    db.close()
    with mock.patch.object(W, "CODEX_HOME", folder):
        first, more, end = W.codex_history(paths[1], None, 20)
        check("新副本只继承分叉以前的对话，增量位置仍按自己的文件",
              [i["text"] for i in first] == ["原话", "第二句"] and not more and end == os.path.getsize(paths[1]))
        check("新副本首轮前就显示标题、权限和强度", W.scan_codex_rollout(paths[1])["firstUser"] == "原话"
              and W.codex_turn_settings(paths[1]) == dict(model="test-model", mode="read-only", effort="high"))
        message(1, "副本独有")
        fork(2)
        message(1, "第二次分开以后的消息")
        message(2, "新话")
        items, more, _ = W.codex_history(paths[2], None, 20)
        check("连续复制时每段都遵守自己的分叉点", [i["text"] for i in items] == ["原话", "第二句", "副本独有", "新话"])
        check("副本可打开继承的图片", bool(items and items[0].get("images"))
              and W.codex_media(paths[2], items[0]["images"][0]["ref"])["data"] == "AAAA")
        cursor, seen = None, []
        for _ in range(7):
            page, more, _ = W.codex_history(paths[2], cursor, 1)
            seen = page + seen
            if not more or not page:
                break
            cursor = int(page[0]["id"].split(".")[0])
        check("副本跨分叉点逐条翻页，无遗漏、无重复", seen == items and len({i["id"] for i in seen}) == 4 and not more)
        with open(paths[0], "wb") as stream:
            stream.write(b"{}\n")
        check("原记录截断后保留副本自己的消息，拒绝读错记录",
              [i["text"] for i in W.codex_history(paths[2], None, 20)[0]] == ["副本独有", "新话"])


check_codex_fork_history()


def check_codex_past():
    home = os.path.join(ROOT, "cold")
    logs = os.path.join(home, "sessions")
    os.makedirs(logs)
    ids = ["01234567-89ab-4def-8123-%012d" % i for i in range(6)]
    db = sqlite3.connect(os.path.join(home, "state_5.sqlite"))
    db.execute("CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, cwd TEXT, updated_at INTEGER, "
               "archived INTEGER, name TEXT, source TEXT)")
    for n, sid in enumerate(ids):
        path = os.path.join(home if n == 4 else logs, "rollout-test-" + sid + ".jsonl")
        if n != 5:
            with open(path, "w", encoding="utf-8") as handle:
                for text in ("first message", "unique reply"):
                    entry = rollout_line("response_item", {"type": "message", "role": "user",
                                         "content": [{"type": "input_text", "text": text}]})
                    handle.write(json.dumps(entry) + "\n")
        db.execute("INSERT INTO threads VALUES (?,?,?,?,?,?,?)",
                   (sid, path, os.path.join(home, str(n)), 1000 + n, n == 2, "自定义标题" + str(n),
                    "subagent" if n == 3 else "cli"))
    db.commit()
    db.close()
    with mock.patch.object(W, "CODEX_HOME", home), mock.patch.object(W, "PROJECTS_DIR", os.path.join(home, "absent")):
        watcher = W.Watcher(W.AgentPlugins(plugins=[W.CodexPlugin()], external=[]))

        def request(cmd, **kwargs):
            return watcher.handle(dict(cmd=cmd, **kwargs))

        meta = request("session_info", sessionId=ids[0])["session"]
        check("重启后直接按 ID 找回 Codex，会话不变成在线", meta["agent"] == "codex" and meta["sessionId"] == ids[0]
              and meta["cwd"] == os.path.join(home, "0") and not watcher.live and not watcher.sessions)
        rows = request("sessions_list")["sessions"]
        check("无 Claude 目录也能列出 Codex，排除归档、子任务、越界与缺失记录",
              [m["sessionId"] for m in rows] == [ids[1], ids[0]] and rows[1] == meta)
        check("历史先筛项目和路径再截断", request("sessions_list", project="0", limit=1)["sessions"] == [meta]
              and request("sessions_list", cwd=meta["cwd"])["sessions"] == [meta]
              and request("sessions_list", limit=1)["sessions"] == rows[:1])
        page = request("history", sessionId=ids[0], limit=1)
        check("历史按 Codex 格式读和翻页", page["items"][0]["text"] == "unique reply" and page["hasMore"]
              and request("history", sessionId=ids[0], before=int(page["items"][0]["id"].split(".")[0]))["items"][0]["text"] == "first message")
        check("标题只在索引里也搜得到，正文支持全局和会话内搜索",
              request("search", q="自定义标题0")["results"][0]["sessionId"] == ids[0]
              and len(request("search", q="unique reply")["results"]) == 2
              and request("search", q="unique reply", sessionId=ids[0])["results"][0]["hits"][0]["t"] == "user")
        watcher = W.Watcher(W.AgentPlugins(plugins=[W.CodexPlugin()], external=[], off=["codex"]))
        check("关闭 Codex 后历史和搜索均不列", not request("sessions_list")["sessions"]
              and not request("search", q="unique reply")["results"])


check_codex_past()


# PATH 下的快捷路径也可能指向编辑器扩展精简版；独立安装版仍走后台服务。
for bundled, target in [(True, "openai.chatgpt-26.1215"), (False, "standalone")]:
    cli = os.path.join(ROOT, "bin", "codex")
    with mock.patch.object(W, "agent_command", return_value=cli), \
            mock.patch.object(os.path, "realpath", return_value=os.path.join(ROOT, target, "bin", "codex")):
        for resume in (None, "12345678"):
            argv = W.CodexPlugin().launch(ROOT, resume=resume)["argv"]
            expected = ([cli, "--no-daemon"] if bundled else ["codex"]) + (["resume", resume] if resume else [])
            check("Codex 快捷路径 %s %s" % (target, "恢复" if resume else "新建"), argv == expected, argv)

# 只读兜底（GitHub issue #7）：新版桌面版不再走 IPC 跟随、终端 --no-daemon 不进后台服务 → 从状态库 + rollout 只读列出
fb_db = os.path.join(ROOT, "fb_state_5.sqlite")
conn = sqlite3.connect(fb_db)
with mock.patch.object(W, "codex_state_db", return_value=fb_db), \
        mock.patch.object(W, "_codex_processes", return_value={"desktop": True, "cli": [], "vscode": False}), \
        mock.patch.object(W, "log") as startup_log:
    check("Codex 刚建库尚无 threads 表，暂不列会话且不报查询错误",
          W.codex_fallback_snapshots(set()) == [] and not startup_log.called, startup_log.call_args)
conn.execute("create table threads (id text, rollout_path text, created_at int, updated_at int, source text, cwd text, title text,"
             " archived int, originator text, thread_source text, first_user_message text)")
now_s = int(time.time())
for tid, src, orig, age in (("desk1", "vscode", "codex_work_desktop", 60), ("exec1", "exec", "codex_exec", 60),
                            ("cli1", "cli", "codex-tui", 30), ("old1", "vscode", "codex_work_desktop", 9 * 3600),
                            ("seen1", "vscode", "codex_work_desktop", 60)):
    conn.execute("insert into threads values (?,?,?,?,?,?,?,0,?,'user','第一句')", (tid, dup_path, now_s - age, now_s - age, src, "/w", tid, orig))
conn.commit()
conn.close()
real_db, real_ps = W.codex_state_db, W.process_list
W.codex_state_db = lambda: fb_db
try:
    W.process_list = lambda: [{"pid": 9, "cmd": "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT", "start": 1}]
    got = W.codex_fallback_snapshots({"seen1"})
    check("桌面版开着：6 小时内的桌面版会话只读列出（exec、太久没动的、已列出的不列；没有终端进程的终端会话不列）",
          [(s["sessionId"], s["entrypoint"], s["readOnly"]) for s in got] == [("desk1", "codex-desktop", True)]
          and "桌面版" in got[0]["readOnlyReason"], str([(s["sessionId"], s.get("entrypoint")) for s in got]))
    W.process_list = lambda: [{"pid": 7, "cmd": "/usr/local/bin/codex --no-daemon", "start": now_s - 100}]
    got = W.codex_fallback_snapshots(set())
    check("只有终端 codex 开着：只列它启动后动过的终端会话，说明是没用后台服务",
          [s["sessionId"] for s in got] == ["cli1"] and "后台服务" in got[0]["readOnlyReason"], str([s["sessionId"] for s in got]))
    W.process_list = lambda: [{"pid": 7, "cmd": "/usr/local/bin/codex app-server --listen unix://", "start": 1}]
    check("只有后台服务进程开着：不兜底", W.codex_fallback_snapshots(set()) == [])
    fbp = W.CodexPlugin()
    fbp.view_only = {"cli1": "只能查看"}
    try:
        fbp.send("cli1", "hi", [])
        check("只读兜底的会话：发消息被拦下，不交给后台服务", False)
    except RuntimeError as exc:
        check("只读兜底的会话：发消息被拦下，不交给后台服务", "只能查看" in str(exc), str(exc))
    check("只读兜底的会话不给关闭", fbp.closable({"sessionId": "cli1"}) is False)
finally:
    W.codex_state_db, W.process_list = real_db, real_ps

check("两种都记的只留一份，只有 item_completed 的照常显示",
      [(i["t"], i.get("text") or i.get("name")) for i in items]
      == [("user", "建文件"), ("tool", "Bash"), ("result", "ok"), ("text", "好了"), ("tool", "Bash"), ("result", "/w")], str(items))

# 只读兜底的会话在等批准（11-28，0.172 --no-daemon / 桌面版 26.1120 实测）：rollout 这一轮最后一个调用要提升权限、还没输出，
# 日志库里这之后没有审批结果 → 待确认；批准过（日志里有 <- response: …Approval）、普通命令、策略 never 的都不算
def ap_rollout(name, call, output=False, policy="on-request", ago=20):
    stamp = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() - ago))
    path = os.path.join(ROOT, name)
    rows = [rollout_line("event_msg", {"type": "task_started"}, stamp), rollout_line("turn_context", {"approval_policy": policy}, stamp),
            rollout_line("response_item", dict(call, call_id="c1"), stamp)]
    if output:
        rows.append(rollout_line("response_item", {"type": "function_call_output", "call_id": "c1", "output": "ok"}, stamp))
    with open(path, "w") as handle:
        handle.write("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows))
    return path, time.time() - ago
esc = {"type": "function_call", "name": "exec_command",
       "arguments": json.dumps({"cmd": "rm -rf build", "sandbox_permissions": "require_escalated", "justification": "要删构建目录"})}
p1, at1 = ap_rollout("ap1.jsonl", esc)
got = W.codex_rollout_pending_approval(p1)
check("要提升权限、还没输出 → 等批准（带命令和理由）", got and got["command"] == "rm -rf build" and got["justification"] == "要删构建目录"
      and got["kind"] == "command", got)
check("有输出了 → 不算", W.codex_rollout_pending_approval(ap_rollout("ap2.jsonl", esc, output=True)[0]) is None)
check("审批策略 never → 不算", W.codex_rollout_pending_approval(ap_rollout("ap3.jsonl", esc, policy="never")[0]) is None)
plain = {"type": "function_call", "name": "exec_command", "arguments": json.dumps({"cmd": "npm test"})}
check("普通命令跑得久 → 不算（照旧是正在工作）", W.codex_rollout_pending_approval(ap_rollout("ap4.jsonl", plain)[0]) is None)
patch = {"type": "custom_tool_call", "name": "apply_patch", "input": "*** Begin Patch"}
check("改文件挂着不动 → 等批准", (W.codex_rollout_pending_approval(ap_rollout("ap5.jsonl", patch)[0]) or {}).get("kind") == "patch")
check("改文件刚发出（3 秒内）→ 还不算", W.codex_rollout_pending_approval(ap_rollout("ap6.jsonl", patch, ago=1)[0]) is None)
logs = os.path.join(ROOT, "logs_2.sqlite")
conn = sqlite3.connect(logs)
conn.execute("create table logs (id integer primary key, ts int, ts_nanos int, level text, target text, feedback_log_body text)")
conn.execute("insert into logs (ts, ts_nanos, level, target, feedback_log_body) values (?, 0, 'INFO', 'x', 'app-server event: item/started')", (int(at1) + 1,))
conn.commit()
real_home = W.CODEX_HOME
W.CODEX_HOME = ROOT
try:
    check("日志库里调用之后没有审批结果 → 没答", W.codex_approval_answered_since(at1) is False)
    conn.execute("insert into logs (ts, ts_nanos, level, target, feedback_log_body) values (?, 0, 'INFO', 'x', ?)",
                 (int(at1) - 30, "<- response: CommandExecutionRequestApproval { decision: Accept }"))
    conn.commit()
    check("更早的审批结果不算（那是上一条命令的）", W.codex_approval_answered_since(at1) is False)
    conn.execute("insert into logs (ts, ts_nanos, level, target, feedback_log_body) values (?, 0, 'INFO', 'x', ?)",
                 (int(at1) + 2, "<- response: CommandExecutionRequestApproval { request_id: Integer(0), response: … Accept }"))
    conn.commit()
    check("调用之后有审批结果 → 已答（命令在跑，算忙）", W.codex_approval_answered_since(at1) is True)
    W.CODEX_HOME = os.path.join(ROOT, "no-such-codex-home")
    check("读不到日志库 → 不知道（不猜）", W.codex_approval_answered_since(at1) is None)
finally:
    W.CODEX_HOME = real_home
    conn.close()

# Windows 上 Codex 报的目录带扩展长度前缀（11-28 实测 0.172）：去掉，不然项目按目录归类时拆成两个
check("目录去掉 \\\\?\\ 前缀（普通盘符 / UNC），别的路径不动",
      [W.codex_plain_path(x) for x in ("\\\\?\\C:\\w\\p", "\\\\?\\UNC\\srv\\share", "/tmp/a", "C:\\a", "")]
      == ["C:\\w\\p", "\\\\srv\\share", "/tmp/a", "C:\\a", ""])

# 后台运行的 Codex 会话（快照没有进程号）：按会话编号 / 工作目录 + 时间认出是哪个托管会话起的
hs = W.HostedSessions()
now_ms = int(time.time() * 1000)
e_new = {"id": "h1", "agent": "codex", "cwd": ROOT, "sessionId": "", "startedAt": now_ms - 60000}
e_old = {"id": "h0", "agent": "codex", "cwd": ROOT, "sessionId": "", "startedAt": now_ms - 600000}
e_res = {"id": "h2", "agent": "codex", "cwd": "/elsewhere", "sessionId": "thr-res", "startedAt": now_ms - 5000}
check("新开的：同目录、它启动后才建的会话 → 认给启动得最晚的那个",
      (hs.loose_owner({"sessionId": "thr-new", "cwd": ROOT, "startedAt": now_ms - 50000}, [e_old, e_new, e_res]) or {}).get("id") == "h1")
check("认过的会话下次直接对上", (hs.loose_owner({"sessionId": "thr-new", "cwd": "/moved", "startedAt": 0}, [e_new]) or {}).get("id") == "h1")
check("恢复的：登记里有会话编号 → 按编号对上", (hs.loose_owner({"sessionId": "thr-res", "cwd": "/x", "startedAt": 1}, [e_res]) or {}).get("id") == "h2")
check("会话比托管会话启动得还早（用户自己开的）→ 不认",
      hs.loose_owner({"sessionId": "thr-mine", "cwd": ROOT, "startedAt": now_ms - 900000}, [e_old]) is None)
check("目录不同 → 不认", W.HostedSessions().loose_owner({"sessionId": "t", "cwd": "/other", "startedAt": now_ms}, [e_new]) is None)

# ---------------------------------------------------------------------------
print("== OpenCode 消息解析")

messages = [
    {"info": {"id": "m1", "role": "user", "time": {"created": 1000}},
     "parts": [{"type": "text", "text": "跑一下"}, {"type": "text", "text": "系统提示", "synthetic": True},
               {"type": "file", "mime": "image/png", "url": "file:///tmp/a.png"}]},
    {"info": {"id": "m2", "role": "assistant", "time": {"created": 2000}, "tokens": {"input": 10, "output": 5, "cache": {"read": 100, "write": 0}},
              "modelID": "qwen"},
     "parts": [{"type": "step-start"}, {"type": "reasoning", "text": "想想", "time": {"start": 2001}},
               {"type": "tool", "callID": "k1", "tool": "edit", "state": {"status": "completed", "input": {"filePath": "/w/a.py", "oldString": "1", "newString": "2"},
                                                                         "output": "ok", "time": {"start": 2002, "end": 2003}}},
               {"type": "tool", "callID": "k2", "tool": "bash", "state": {"status": "running", "input": {"command": "make"}, "time": {"start": 2004}}},
               {"type": "text", "text": "改好了", "time": {"start": 2005}}]},
    {"info": {"id": "m3", "role": "assistant", "time": {"created": 3000}, "error": {"name": "MessageAbortedError", "data": {}}}, "parts": []},
]
items = W.opencode_items(messages)
kinds = [(i["t"], i.get("name")) for i in items]
check("OpenCode：用户的话（不含系统注入）+ 图片", items[0]["t"] == "user" and items[0]["text"] == "跑一下"
      and items[0]["images"] == [{"ref": "f:/tmp/a.png", "mime": "image/png"}], str(items[0]))
check("OpenCode：edit → Edit（字段名对上），完成的有结果，在跑的没有", ("tool", "Edit") in kinds and ("tool", "Bash") in kinds
      and sum(1 for i in items if i["t"] == "result") == 1
      and next(i for i in items if i.get("name") == "Edit")["input"]["old_string"] == "1", str(kinds))
check("OpenCode：id 是「消息毫秒.序号」，能排序、翻页", all(i["id"].split(".")[0].isdigit() for i in items) and items[0]["id"] == "1000.0")
check("OpenCode：中断记成事件", items[-1]["t"] == "event" and items[-1]["text"] == "已中断", str(items[-1]))
name, args = W.opencode_tool("question", {"questions": [{"question": "选哪个", "header": "h", "options": [{"label": "A", "description": ""}], "multiple": True}]})
check("OpenCode：提问 → AskUserQuestion（多选）", name == "AskUserQuestion" and args["questions"][0]["multiSelect"] is True)


# ---------------------------------------------------------------------------
print("== 假的 Codex 守护进程")

GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


class FakeCodex:
    """Unix socket 上的 WebSocket 服务端，回 Kiteline 用到的几个方法，记下收到的请求和回复"""

    def __init__(self, path):
        if os.path.exists(path):
            os.remove(path)
        self.server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.server.bind(path)
        self.server.listen(4)
        self.conn = None
        self.requests = []      # (method, params)
        self.replies = []       # 客户端对 server request 的回复
        self.status = {"type": "idle"}
        self.turn_status = "completed"
        self.lock = threading.Lock()
        threading.Thread(target=self.accept, daemon=True).start()

    def accept(self):
        while True:
            try:
                conn, _ = self.server.accept()
            except OSError:
                return
            threading.Thread(target=self.serve, args=(conn,), daemon=True).start()

    def frame(self, data):
        size = len(data)
        head = bytes([0x81, size]) if size < 126 else (bytes([0x81, 126]) + struct.pack(">H", size) if size < 65536
                                                         else bytes([0x81, 127]) + struct.pack(">Q", size))
        return head + data

    def send(self, obj):
        with self.lock:
            self.conn.sendall(self.frame(json.dumps(obj).encode()))

    def serve(self, conn):
        head = b""
        while b"\r\n\r\n" not in head:
            head += conn.recv(1)
        key = [l.split(b":", 1)[1].strip() for l in head.split(b"\r\n") if l.lower().startswith(b"sec-websocket-key")][0]
        accept = base64.b64encode(hashlib.sha1(key + GUID.encode()).digest())
        conn.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + b"\r\n\r\n")
        self.conn = conn

        def exact(n):
            buf = b""
            while len(buf) < n:
                chunk = conn.recv(n - len(buf))
                if not chunk:
                    raise EOFError
                buf += chunk
            return buf
        try:
            while True:
                first, second = exact(2)
                size = second & 0x7F
                if size == 126:
                    size = struct.unpack(">H", exact(2))[0]
                elif size == 127:
                    size = struct.unpack(">Q", exact(8))[0]
                mask = exact(4)
                data = bytes(b ^ mask[i % 4] for i, b in enumerate(exact(size)))
                if first & 0x0F == 8:
                    return
                self.handle(json.loads(data))
        except (EOFError, OSError):
            return

    def thread(self):
        return {"id": "t1", "cwd": "/w/项目", "path": path, "name": "修首页", "createdAt": 1792700000, "updatedAt": 1792700100,
                "status": self.status, "model": "gpt-6", "cliVersion": "0.162.0", "source": "cli"}

    def handle(self, message):
        method = message.get("method")
        if method is None:
            self.replies.append(message)
            return
        self.requests.append((method, message.get("params") or {}))
        if "id" not in message:
            return
        result = {}
        if method == "initialize":
            result = {"userAgent": "fake"}
        elif method == "thread/loaded/list":
            result = {"data": ["t1"], "nextCursor": None}
        elif method in ("thread/read", "thread/resume"):
            result = {"thread": self.thread()}
        elif method == "thread/turns/list":
            result = {"data": [{"id": "turn-9", "status": self.turn_status}]}
        self.send({"id": message["id"], "result": result})
        if method == "thread/resume" and self.status.get("activeFlags"):
            # 等确认时附着：补发待答的请求
            self.send({"id": 900, "method": "item/commandExecution/requestApproval",
                       "params": {"threadId": "t1", "turnId": "turn-9", "itemId": "c9", "command": ["/bin/zsh", "-lc", "rm -rf build"],
                                  "reason": "要删掉 build 目录"}})

    def set_status(self, status):
        self.status = status
        self.send({"method": "thread/status/changed", "params": {"threadId": "t1", "status": status}})


if not hasattr(socket, "AF_UNIX") or os.name == "nt":
    print("  （跳过：这台机器不支持 Unix socket）")
else:
    # 照 Codex 的样子：真 socket 放在短路径上，CODEX_HOME 里是指向它的链接（macOS 的临时目录太长，直接放会超长）
    real_sock = "/tmp/kl-agents-%d.sock" % os.getpid()
    sock_path = os.path.join(ROOT, "codex", "app-server-control", "app-server-control.sock")
    fake = FakeCodex(real_sock)
    os.makedirs(os.path.dirname(sock_path), exist_ok=True)
    os.symlink(real_sock, sock_path)
    W.CODEX_SOCKET = sock_path
    link = W.CodexLink()
    link.IDLE_UNSUBSCRIBE = 0.5
    link.start()
    snap = wait(lambda: next(iter(link.snapshots()), None))
    check("Codex：连上后列出已加载的会话", snap and snap["sessionId"] == "t1" and snap["agent"] == "codex" and snap["title"] == "修首页"
          and snap["activity"] == "idle" and snap["message"] == "收到", str(snap))
    initialize = next((p for m, p in fake.requests if m == "initialize"), {})
    check("Codex：初始化时退订用不上的逐字增量", "item/agentMessage/delta" in ((initialize.get("capabilities") or {}).get("optOutNotificationMethods") or []))
    check("Codex：只看状态时不附着", not any(m == "thread/resume" for m, _ in fake.requests))
    fake.set_status({"type": "active", "activeFlags": []})
    snap = wait(lambda: next((s for s in link.snapshots() if s["activity"] == "busy"), None))
    check("Codex：状态广播 → 正在工作，状态行是还在跑的工具", snap and snap["activityText"] == "Bash: ls", str(snap))
    fake.set_status({"type": "active", "activeFlags": ["waitingOnApproval"]})
    snap = wait(lambda: next((s for s in link.snapshots() if s["activity"] == "waiting" and s["pendingId"] == "900"), None))
    check("Codex：等确认时自动附着，收到补发的请求", snap and snap["pendingTool"] == "Bash" and snap["waitingFor"] == "要删掉 build 目录"
          and any(m == "thread/resume" for m, _ in fake.requests), str(snap))
    message = link.key("t1", "esc")
    reply = wait(lambda: next((r for r in fake.replies if r.get("id") == 900), None))
    check("Codex：Esc → 拒绝并停下（cancel）", reply and reply["result"] == {"decision": "cancel"} and message == "已选择", str(reply))
    check("Codex：答完就不再算待确认", not link.pending.get("t1"))
    fake.send({"id": 901, "method": "item/commandExecution/requestApproval", "params": {"threadId": "t1", "command": "ls"}})
    wait(lambda: link.pending.get("t1"))
    link.key("t1", "2")
    reply = wait(lambda: next((r for r in fake.replies if r.get("id") == 901), None))
    check("Codex：2 → 本会话都允许", reply and reply["result"] == {"decision": "acceptForSession"}, str(reply))
    fake.send({"id": 902, "method": "item/tool/requestUserInput", "params": {"threadId": "t1", "questions": [
        {"id": "q1", "header": "方案", "question": "用哪个？", "options": [{"label": "A", "description": ""}, {"label": "B", "description": ""}]}]}})
    wait(lambda: link.pending.get("t1"))
    link.answer("t1", [{"question": "用哪个？", "picked": ["B"], "other": "再快点"}])
    reply = wait(lambda: next((r for r in fake.replies if r.get("id") == 902), None))
    check("Codex：回答提问（按题目对上 id，自己写的也带上）", reply and reply["result"] == {"answers": {"q1": {"answers": ["B", "再快点"]}}}, str(reply))
    fake.turn_status = "inProgress"
    fake.set_status({"type": "active", "activeFlags": []})
    wait(lambda: any(s["activity"] == "busy" for s in link.snapshots()))
    link.send("t1", "顺便看下日志", [])
    steer = wait(lambda: next((p for m, p in fake.requests if m == "turn/steer"), None))
    check("Codex：忙时发消息 → 插进这一轮（turn/steer）", steer and steer["expectedTurnId"] == "turn-9"
          and steer["input"] == [{"type": "text", "text": "顺便看下日志"}], str(steer))
    link.key("t1", "esc")
    interrupt = wait(lambda: next((p for m, p in fake.requests if m == "turn/interrupt"), None))
    check("Codex：没有待确认时 Esc → 中断", interrupt and interrupt["turnId"] == "turn-9", str(interrupt))
    fake.turn_status = "completed"
    fake.set_status({"type": "idle"})
    wait(lambda: all(s["activity"] == "idle" for s in link.snapshots()))
    cplugin = W.CodexPlugin()   # 走插件分派：会话在后台服务里 → 交给 CodexLink
    cplugin.daemon, cplugin.ipc = link, W.CodexIpcLink()
    W.AgentPlugins([cplugin]).handle("codex", {"cmd": "agent_send", "sessionId": "t1", "text": " 再跑一遍\n", "images": ["/tmp/a.png", 3]})
    start = wait(lambda: next((p for m, p in fake.requests if m == "turn/start"), None))
    check("Codex：空闲时发消息 → turn/start（图片按本地图片给）", start and start["input"] == [
        {"type": "text", "text": "再跑一遍"}, {"type": "localImage", "path": "/tmp/a.png"}], str(start))
    unsubscribed = wait(lambda: any(m == "thread/unsubscribe" for m, _ in fake.requests), timeout=6)
    check("Codex：空闲一阵后退订（会话能正常卸载）", unsubscribed)
    try:
        link.key("t1", "1")
        check("Codex：没有待确认时按 1 给出明确提示", False)
    except RuntimeError as exc:
        check("Codex：没有待确认时按 1 给出明确提示", "没有待确认" in str(exc), str(exc))
    fake.send({"method": "thread/closed", "params": {"threadId": "t1"}})
    check("Codex：会话关闭后从列表消失", wait(lambda: link.snapshots() == []))


# ---------------------------------------------------------------------------
print("== 补丁与审批选项")

state = {"requests": [], "threadRuntimeStatus": {"type": "idle"}, "list": [1, 2, 3]}
W.apply_patches(state, [{"op": "replace", "path": ["threadRuntimeStatus"], "value": {"type": "active", "activeFlags": []}},
                        {"op": "add", "path": ["requests", 0], "value": {"id": 7}},
                        {"op": "remove", "path": ["list", 1]},
                        {"op": "replace", "path": ["turnHistory", "x"], "value": 1}], fields=("threadRuntimeStatus", "requests", "list"))
check("immer 补丁：替换、数组插入、删除；不关心的字段跳过", state == {"requests": [{"id": 7}], "threadRuntimeStatus": {"type": "active", "activeFlags": []},
                                                        "list": [1, 3]}, str(state))
amend = {"acceptWithExecpolicyAmendment": {"execpolicy_amendment": ["ls"]}}
check("审批选项：没有「本会话都允许」时退到「这类命令以后不再问」", W._pick_decision("acceptForSession", ["accept", amend, "cancel"]) == amend)
check("审批选项：都没有时退到「允许」", W._pick_decision("acceptForSession", ["accept", "cancel"]) == "accept")
check("审批选项：没有 cancel 时拒绝用 decline", W._pick_decision("cancel", ["accept", "decline"]) == "decline")
check("审批选项：没给选项时照原样", W._pick_decision("acceptForSession", None) == "acceptForSession")


# ---------------------------------------------------------------------------
print("== 假的 Codex IPC 总线（桌面版 / VS Code 扩展）")


class FakeIpc:
    """扮演 IPC 路由 + 会话 c1 的所有者（owner-1）"""

    def __init__(self, path):
        if os.path.exists(path):
            os.remove(path)
        self.server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.server.bind(path)
        self.server.listen(2)
        self.conn = None
        self.requests = []       # (method, params, targetClientId)
        self.discovery = []      # Kiteline 对 client-discovery-request 的回答
        self.revision = 1
        self.state = {"id": "c1", "title": "修登录页", "cwd": "/w/vs", "rolloutPath": path_rollout, "createdAt": 1792700000000,
                      "updatedAt": 1792700100000, "threadRuntimeStatus": {"type": "idle"}, "requests": [], "originator": "codex_vscode",
                      "latestModel": "gpt-6", "latestTokenUsageInfo": {"last": {"inputTokens": 900, "outputTokens": 100},
                                                                       "total": {"inputTokens": 5000, "outputTokens": 300}, "modelContextWindow": 10000},
                      "turnHistory": {"big": "x" * 1000}}
        self.lock = threading.Lock()
        threading.Thread(target=self.accept, daemon=True).start()

    def accept(self):
        while True:
            try:
                conn, _ = self.server.accept()
            except OSError:
                return
            self.conn = conn
            threading.Thread(target=self.serve, args=(conn,), daemon=True).start()

    def push(self, obj):
        data = json.dumps(obj).encode()
        with self.lock:
            self.conn.sendall(struct.pack("<I", len(data)) + data)

    def reply(self, msg, ok=True, result=None, handled="owner-1", error=None):
        out = {"type": "response", "requestId": msg["requestId"], "resultType": "success" if ok else "error", "method": msg["method"]}
        if ok:
            out.update(handledByClientId=handled, result=result if result is not None else {"ok": True})
        else:
            out["error"] = error
        self.push(out)

    def snapshot(self):
        self.push({"type": "broadcast", "method": "thread-stream-state-changed", "sourceClientId": "owner-1", "version": 11,
                   "params": {"conversationId": "c1", "hostId": "local", "change": {"type": "snapshot", "revision": self.revision,
                                                                                    "conversationState": self.state}}})

    def patch(self, patches, base=None):
        base = self.revision if base is None else base
        self.revision += 1
        self.push({"type": "broadcast", "method": "thread-stream-state-changed", "sourceClientId": "owner-1", "version": 11,
                   "params": {"conversationId": "c1", "hostId": "local", "change": {"type": "patches", "baseRevision": base,
                                                                                    "revision": self.revision, "patches": patches}}})

    def serve(self, conn):
        def exact(n):
            buf = b""
            while len(buf) < n:
                chunk = conn.recv(n - len(buf))
                if not chunk:
                    raise EOFError
                buf += chunk
            return buf
        try:
            while True:
                msg = json.loads(exact(struct.unpack("<I", exact(4))[0]))
                kind, method = msg.get("type"), msg.get("method")
                if kind == "client-discovery-response":
                    self.discovery.append(msg)
                elif kind == "request" and method == "initialize":
                    self.reply(msg, result={"clientId": "kl"}, handled="kl")
                elif kind == "request" and method == "thread-owner-discovery":
                    if msg["params"]["conversationId"] == "c1":
                        self.reply(msg, result={"supportsUntrustedAppInput": True})
                    else:
                        self.reply(msg, ok=False, error="no-client-found")
                elif kind == "request":
                    self.requests.append((method, msg.get("params"), msg.get("targetClientId"), msg.get("version")))
                    self.reply(msg)
                elif kind == "broadcast" and method == "thread-stream-following-changed":
                    self.requests.append((method, msg.get("params"), msg.get("targetClientIds"), msg.get("version")))
                    if msg["params"]["following"]:
                        self.snapshot()
        except (EOFError, OSError):
            return


if not hasattr(socket, "AF_UNIX") or os.name == "nt":
    print("  （跳过：这台机器不支持 Unix socket）")
else:
    W.CODEX_HOME = os.path.join(ROOT, "codex")
    path_rollout = os.path.join(ROOT, "rollout.jsonl")
    os.makedirs(os.path.join(W.CODEX_HOME, "ipc"), exist_ok=True)
    real_ipc = "/tmp/kl-ipc-%d.sock" % os.getpid()
    fake_ipc = FakeIpc(real_ipc)
    if not os.path.lexists(os.path.join(W.CODEX_HOME, "ipc", "ipc.sock")):
        os.symlink(real_ipc, os.path.join(W.CODEX_HOME, "ipc", "ipc.sock"))
    import sqlite3 as _sqlite3
    db = _sqlite3.connect(os.path.join(W.CODEX_HOME, "state_5.sqlite"))
    db.execute("create table threads (id text, updated_at integer, archived integer)")
    db.executemany("insert into threads values (?, ?, 0)", [("c1", int(time.time())), ("c2", int(time.time()) - 60)])
    db.commit()
    db.close()
    ipc = W.CodexIpcLink()
    ipc.PROBE_EVERY = 0.3
    ipc.start()
    snap = wait(lambda: next(iter(ipc.snapshots(set())), None), timeout=8)
    check("IPC：找到 VS Code 里开着的会话并跟随（没所有者的 c2 不列）", snap and [s["sessionId"] for s in ipc.snapshots(set())] == ["c1"]
          and snap["entrypoint"] == "codex-vscode" and snap["title"] == "修登录页" and snap["agent"] == "codex"
          and snap["usage"]["context"] == 1000 and snap["transcriptPath"] == path_rollout, str(snap)[:300])
    check("IPC：只记用得着的字段（不存整段对话历史）", "turnHistory" not in ipc.states["c1"]["state"])
    follow = next((r for r in fake_ipc.requests if r[0] == "thread-stream-following-changed"), None)
    check("IPC：跟随广播只发给所有者", follow and follow[2] == ["owner-1"] and follow[1]["following"] is True, str(follow))
    fake_ipc.push({"type": "client-discovery-request", "requestId": "d1", "request": {"method": "thread-owner-discovery"}})
    answer = wait(lambda: next((d for d in fake_ipc.discovery if d["requestId"] == "d1"), None), timeout=3)
    check("IPC：路由问「能处理吗」马上回答不能（不拖慢别人）", answer and answer["response"] == {"canHandle": False}, str(answer))
    check("IPC：和共享后台服务去重", ipc.snapshots({"c1"}) == [])
    fake_ipc.patch([{"op": "replace", "path": ["threadRuntimeStatus"], "value": {"type": "active", "activeFlags": ["waitingOnApproval"]}},
                    {"op": "replace", "path": ["requests"], "value": [{"method": "item/commandExecution/requestApproval", "id": 3, "params": {
                        "threadId": "c1", "command": "rm -rf dist", "reason": "清理旧产物",
                        "availableDecisions": ["accept", {"acceptWithExecpolicyAmendment": {"execpolicy_amendment": ["rm"]}}, "cancel"]}}]}])
    snap = wait(lambda: next((s for s in ipc.snapshots(set()) if s["activity"] == "waiting"), None), timeout=4)
    check("IPC：补丁 → 等确认（工具、原因）", snap and snap["pendingTool"] == "Bash" and snap["waitingFor"] == "清理旧产物", str(snap)[:200])
    ipc.key("c1", "2")
    decided = wait(lambda: next((r for r in fake_ipc.requests if r[0] == "thread-follower-command-approval-decision"), None), timeout=3)
    check("IPC：2 → 交给所有者（按可用选项换成「这类命令不再问」，发给所有者）", decided and decided[1]["requestId"] == 3
          and decided[1]["decision"] == {"acceptWithExecpolicyAmendment": {"execpolicy_amendment": ["rm"]}}
          and decided[2] == "owner-1" and decided[1]["conversationId"] == "c1", str(decided))
    fake_ipc.patch([{"op": "replace", "path": ["requests"], "value": []},
                    {"op": "replace", "path": ["threadRuntimeStatus"], "value": {"type": "active", "activeFlags": []}}])
    wait(lambda: any(s["activity"] == "busy" for s in ipc.snapshots(set())), timeout=3)
    ipc.send_message("c1", "顺便看下日志", [])
    steer = wait(lambda: next((r for r in fake_ipc.requests if r[0] == "thread-follower-steer-turn"), None), timeout=3)
    check("IPC：忙时发消息 → steer-turn", steer and steer[1]["input"][0]["text"] == "顺便看下日志", str(steer)[:200])
    ipc_plugin = W.CodexPlugin()
    ipc_plugin.daemon, ipc_plugin.ipc = W.CodexLink(), ipc
    ipc_plugins = W.AgentPlugins([ipc_plugin])
    ipc_plugins.handle("codex", {"cmd": "agent_key", "sessionId": "c1", "key": "Escape"})
    stop = wait(lambda: next((r for r in fake_ipc.requests if r[0] == "thread-follower-interrupt-turn"), None), timeout=3)
    check("IPC：没有待确认时 Esc → 中断（user-stop）", stop and stop[1]["mode"] == "user-stop", str(stop))
    fake_ipc.patch([{"op": "replace", "path": ["threadRuntimeStatus"], "value": {"type": "idle"}}], base=999)
    # 等「重新跟随」发出去、且重新拿到的快照已经处理完：对方是收到请求后才回快照，只等请求的话修订号可能还没更新（偶发失败）
    resync = wait(lambda: sum(1 for r in fake_ipc.requests if r[0] == "thread-stream-following-changed") >= 2
                  and ipc.states["c1"]["revision"] == fake_ipc.revision, timeout=6)
    check("IPC：补丁漏了（修订号对不上）→ 重新要快照", resync and ipc.states["c1"]["revision"] == fake_ipc.revision,
          (ipc.states["c1"]["revision"], fake_ipc.revision))
    fake_ipc.state["threadRuntimeStatus"] = {"type": "idle"}
    fake_ipc.snapshot()
    wait(lambda: all(s["activity"] == "idle" for s in ipc.snapshots(set())), timeout=3)
    ipc_plugins.handle("codex", {"cmd": "agent_send", "sessionId": "c1", "text": "再跑一遍", "images": ["/tmp/x.png"]})
    start = wait(lambda: next((r for r in fake_ipc.requests if r[0] == "thread-follower-start-turn"), None), timeout=3)
    check("IPC：空闲时发消息 → start-turn（turnStart.request 带会话 id 和图片）", start and start[1]["turnStart"]["request"]["threadId"] == "c1"
          and start[1]["turnStart"]["request"]["input"][1] == {"type": "localImage", "path": "/tmp/x.png"} and start[3] == 2, str(start)[:300])
    fake_ipc.patch([{"op": "replace", "path": ["requests"], "value": [{"method": "item/tool/requestUserInput", "id": 9, "params": {
        "threadId": "c1", "questions": [{"id": "q1", "question": "用哪个？", "header": "h", "options": [{"label": "A", "description": ""}]}]}}]}])
    wait(lambda: any(s["activity"] == "waiting" for s in ipc.snapshots(set())), timeout=3)
    ipc.answer("c1", [{"question": "用哪个？", "picked": ["A"]}])
    submitted = wait(lambda: next((r for r in fake_ipc.requests if r[0] == "thread-follower-submit-user-input"), None), timeout=3)
    check("IPC：回答提问 → submit-user-input", submitted and submitted[1]["response"] == {"answers": {"q1": {"answers": ["A"]}}}, str(submitted))
    fake_ipc.push({"type": "broadcast", "method": "client-status-changed", "sourceClientId": "owner-1", "version": 1,
                   "params": {"clientId": "owner-1", "clientType": "vscode", "status": "disconnected"}})
    check("IPC：所有者断开后会话消失", wait(lambda: ipc.snapshots(set()) == [], timeout=3))
    ipc_plugin.daemon.threads["c1"] = {"id": "c1"}
    check("插件分派：同一会话后台服务里也有时，以后台服务为准", ipc_plugin.via_ipc("c1") is False)
    os.remove(real_ipc)


# ---------------------------------------------------------------------------
print("== 假的 OpenCode 插件桥")

TOKEN = "secret-token"


class FakeOpenCode(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self):
        super().__init__(("127.0.0.1", 0), FakeHandler)
        self.events = queue.Queue()
        self.stopped = False      # 模拟进程退出：事件流也断开
        self.calls = []
        self.status = {}
        self.permissions = []
        self.questions = []
        now = int(time.time() * 1000)
        self.sessions = [{"id": "ses_1", "title": "加导出", "directory": "/w/oc", "time": {"created": now - 5000, "updated": now}},
                         {"id": "ses_old", "title": "很久以前", "directory": "/w/oc", "time": {"created": 1000, "updated": 2000}},
                         {"id": "ses_child", "parentID": "ses_1", "title": "子任务", "directory": "/w/oc", "time": {"created": now, "updated": now}}]
        self.messages = messages


class FakeHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, obj, status=200):
        data = json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def authorized(self):
        if self.headers.get("Authorization") != "Bearer " + TOKEN:
            self.reply({"error": "forbidden"}, 403)
            return False
        return True

    def do_GET(self):
        if not self.authorized():
            return
        server = self.server
        route = self.path.split("?")[0]
        if route == "/event":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            while not server.stopped:
                try:
                    event = server.events.get(timeout=1)
                except queue.Empty:
                    event = {"type": "server.heartbeat", "properties": {}}
                try:
                    self.wfile.write(("data: %s\n\n" % json.dumps(event)).encode())
                    self.wfile.flush()
                except OSError:
                    return
        elif route == "/session":
            self.reply(server.sessions)
        elif route == "/session/status":
            self.reply(server.status)
        elif route == "/permission":
            self.reply(server.permissions)
        elif route == "/question":
            self.reply(server.questions)
        elif route.startswith("/session/") and route.endswith("/message"):
            server.calls.append(("GET", self.path))
            self.reply(server.messages)
        else:
            self.reply({"error": "not found"}, 404)

    def do_POST(self):
        if not self.authorized():
            return
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"null")
        self.server.calls.append(("POST", self.path, body))
        self.reply(True)


oc = FakeOpenCode()
threading.Thread(target=oc.serve_forever, daemon=True).start()
bridges = os.path.join(ROOT, "data", "opencode")
os.makedirs(bridges, exist_ok=True)
W.OPENCODE_BRIDGES = bridges
registration = os.path.join(bridges, "%d-abc.json" % os.getpid())
with open(os.path.join(bridges, "999999-dead.json"), "w") as handle:
    json.dump({"pid": 999999, "port": 1, "token": "x", "directory": "/w"}, handle)
with open(registration, "w") as handle:
    json.dump({"pid": os.getpid(), "port": oc.server_address[1], "token": TOKEN, "directory": "/w/oc",
               "started": int(time.time() * 1000)}, handle)   # 真的 OpenCode：插件登记时进程早已启动（登记早于进程启动 = pid 被复用）
oclink = W.OpenCodeLink()
snap = wait(lambda: next(iter(oclink.snapshots()), None))
check("OpenCode：发现登记的桥，列出这个进程里用过的会话（旧会话、子任务不算）", snap and [s["sessionId"] for s in oclink.snapshots()] == ["ses_1"]
      and snap["agent"] == "opencode" and snap["title"] == "加导出" and snap["subagents"] == 1, str(oclink.snapshots()))
check("OpenCode：进程已经不在的登记文件被清掉", not os.path.exists(os.path.join(bridges, "999999-dead.json")))
with open(os.path.join(bridges, "%d-reused.json" % os.getpid()), "w") as handle:   # 重启前留下的登记，pid 现在被本进程复用
    json.dump({"pid": os.getpid(), "port": 1, "token": "x", "directory": "/w/old", "started": 1000}, handle)
oclink.last_scan = 0
oclink.snapshots()
check("OpenCode：重启后 pid 被别的进程复用的残留登记不认、并清掉", not os.path.exists(os.path.join(bridges, "%d-reused.json" % os.getpid())))
check("中台：登记早于进程启动判为 pid 复用、晚于判活", not W.pid_alive_since(os.getpid(), 1000) and W.pid_alive_since(os.getpid(), int(time.time() * 1000))
      and not W.pid_alive_since(999999, int(time.time() * 1000)))
bridge = oclink.owner("ses_1")
wait(lambda: bridge.connected)
pumped = wait(lambda: oclink.pump())
check("OpenCode：连上后推一遍最近的对话项（子任务的不推）", pumped and [sid for sid, _ in pumped] == ["ses_1"]
      and any(i["t"] == "text" for i in pumped[0][1]), str(pumped)[:200])
check("OpenCode：快照带最后一句回复、用量", wait(lambda: (next(iter(oclink.snapshots()), {}) or {}).get("message") == "改好了")
      and next(iter(oclink.snapshots()))["usage"]["context"] == 115)
oc.events.put({"type": "session.status", "properties": {"sessionID": "ses_1", "status": {"type": "busy"}}})
snap = wait(lambda: next((s for s in oclink.snapshots() if s["activity"] == "busy"), None))
check("OpenCode：事件流 → 正在工作", snap and snap["activityText"] == "Bash: make", str(snap))
oc.events.put({"type": "permission.asked", "properties": {"id": "per_1", "sessionID": "ses_1", "permission": "bash",
                                                          "patterns": ["rm -rf dist"], "metadata": {}, "always": []}})
snap = wait(lambda: next((s for s in oclink.snapshots() if s["activity"] == "waiting"), None))
check("OpenCode：权限请求 → 等确认", snap and snap["pendingTool"] == "Bash" and "rm -rf dist" in snap["waitingFor"], str(snap))
bridge.key("ses_1", "1")
check("OpenCode：1 → 允许一次", ("POST", "/permission/per_1/reply", {"reply": "once"}) in oc.calls, str(oc.calls[-1:]))
check("OpenCode：答完不再算待确认", wait(lambda: all(s["activity"] != "waiting" for s in oclink.snapshots())))
oplugin = W.OpenCodePlugin.__new__(W.OpenCodePlugin)   # 走插件分派：按会话找到所在的桥
oplugin.link = oclink
W.AgentPlugins([oplugin]).handle("opencode", {"cmd": "agent_send", "sessionId": "ses_1", "text": "加个测试", "images": ["/tmp/b.png"]})
sent = next((c for c in oc.calls if c[1] == "/session/ses_1/prompt_async"), None)
check("OpenCode：发消息 → prompt_async（图片按文件给）", sent and sent[2]["parts"][0] == {"type": "text", "text": "加个测试"}
      and sent[2]["parts"][1]["url"] == "file:///tmp/b.png", str(sent))
bridge.key("ses_1", "esc")
check("OpenCode：忙时 Esc → 中断", any(c[1] == "/session/ses_1/abort" for c in oc.calls))
oc.events.put({"type": "question.asked", "properties": {"id": "que_1", "sessionID": "ses_1",
                                                        "questions": [{"question": "选哪个", "header": "h", "options": [{"label": "A"}]}]}})
wait(lambda: bridge.questions)
bridge.answer("ses_1", [{"question": "选哪个", "picked": ["A"]}])
check("OpenCode：回答提问", ("POST", "/question/que_1/reply", {"answers": [["A"]]}) in oc.calls, str(oc.calls[-1:]))
before = len([c for c in oc.calls if c[0] == "GET"])
oc.events.put({"type": "message.part.updated", "properties": {"part": {"sessionID": "ses_1", "type": "text"}}})
check("OpenCode：消息有变 → 重新取最近几条", wait(lambda: oclink.pump() is not None and len([c for c in oc.calls if c[0] == "GET"]) > before))
items, more = bridge.history("ses_1", 3000, 80)
check("OpenCode：历史翻页按「消息毫秒」往前取", items and all(int(i["id"].split(".")[0]) < 3000 for i in items) and not more, str(items)[:200])
oc.stopped = True
oc.shutdown()
oc.server_close()
check("OpenCode：进程退出（端口没人听）后会话消失、登记文件删掉",
      wait(lambda: oclink.snapshots() == [] and not os.path.exists(registration), timeout=15), str(oclink.snapshots())[:200])


# ---------------------------------------------------------------------------
print("== OpenCode 插件安装 / 删除")

target = os.path.join(ROOT, "xdg-config", "opencode", "plugin", "kiteline.js")
real_home, W.HOME = W.HOME, ROOT   # 别去看这台机器上真装没装
os.makedirs(os.path.join(ROOT, "xdg-data", "opencode", "log"))
os.makedirs(os.path.join(ROOT, "xdg-config", "opencode", "plugin"))
check("只有空的数据目录、空的插件目录（卸载或别的程序留下的）不算装了 OpenCode", W.install_opencode_plugin() is None
      or shutil.which("opencode") is not None)
open(os.path.join(ROOT, "xdg-data", "opencode", "opencode.db"), "w").close()
check("用过 OpenCode（有数据库）才装插件", W.install_opencode_plugin() == target and open(target).read() == W.OPENCODE_PLUGIN)
W.HOME = real_home
check("插件只监听本机、带令牌、出错不影响 OpenCode", '"127.0.0.1"' in W.OPENCODE_PLUGIN and "Bearer" in W.OPENCODE_PLUGIN
      and "} catch {}" in W.OPENCODE_PLUGIN)
W.remove_opencode_plugin()
check("关掉时删掉自己装的", not os.path.exists(target))
with open(target, "w") as handle:
    handle.write("// 用户自己的插件\n")
W.remove_opencode_plugin()
check("别人的同名文件不碰", os.path.exists(target))


# ---------------------------------------------------------------------------
print("== DeepSeek Harness：签名密钥与 cookie")

import hmac   # noqa: E402

DSH_SECRET = os.urandom(32)
os.makedirs(os.environ["DSH_HOME"])
with open(os.path.join(os.environ["DSH_HOME"], ".credentials.yaml"), "w") as handle:
    handle.write("version: 1\nrecords:\n  deepseek-account/session:\n    kind: grant\n    payload:\n      secret: not-this-one\n"
                 "  \"client-connection/browser-session\":\n    kind: grant\n    payload:\n      version: 1\n"
                 "      secret: '%s'\n  other/thing:\n    kind: token\n" % W._b64url(DSH_SECRET))
check("只取 client-connection/browser-session 这一条（别的凭据不碰，带引号也认）", W.dsh_secret() == DSH_SECRET)
check("没装 DSH：没有密钥", W.dsh_secret(os.path.join(ROOT, "nope")) is None)

# read_image 的结果：说明文字 + 图片附件（照 DSH 落盘的格式）→ 只给图，像 Claude 的 Read 读图
read_events = [
    {"seq": 5, "type": "assistant/message", "data": {"message": {"content": [
        {"type": "tool-call", "id": "c1", "name": "read_image", "arguments": json.dumps({"file_path": "/tmp/shot.png"})}]}}},
    {"seq": 6, "type": "tool/result", "data": {"message": {"toolCallId": "c1", "content": [
        {"type": "text", "text": "<path>/private/tmp/shot.png</path>\n<type>image</type>\n<content>\nimage/png image, 1600x900 px, 1495164 bytes\n</content>"},
        {"type": "image", "attachment": {"attachmentId": "sha256:ab", "mediaType": "image/png", "bytes": 1495164, "name": "shot.png"}}]}}},
    {"seq": 7, "type": "tool/result", "data": {"message": {"toolCallId": "c2", "content": [
        {"type": "text", "text": "截图已保存"}, {"type": "image", "attachment": {"attachmentId": "sha256:cd", "mediaType": "image/jpeg"}}]}}},
]
items = W.dsh_items(read_events)
check("DSH read_image → Read，结果只有图（ref 带 r，取图时到结果里找）",
      items[0]["name"] == "Read" and items[1]["text"] == "" and items[1]["images"] == [{"ref": "d6.r1", "mime": "image/png"}], str(items))
check("DSH 工具结果里别的文字照留，图也带上", items[2]["text"] == "截图已保存" and items[2]["images"][0]["ref"] == "d7.r1", str(items[2]))


def dsh_verify(cookie_header, authority, secret=None):
    """照 DSH 的 BrowserAuth.authenticate 验一遍"""
    name = "dsh-auth-" + W._b64url(hashlib.sha256(authority.encode()).digest())
    for part in (cookie_header or "").split(";"):
        key, _, value = part.strip().partition("=")
        if key != name:
            continue
        version, body, sig = value.split(".")
        expected = hmac.new(secret or DSH_SECRET, body.encode(), hashlib.sha256).digest()
        payload = json.loads(W._b64url_decode(body))
        now = time.time() * 1000
        return (version == "v1" and hmac.compare_digest(W._b64url_decode(sig), expected) and payload["authority"] == authority
                and payload["issuedAt"] <= now < payload["expiresAt"] and payload["expiresAt"] - payload["issuedAt"] <= 86400000)
    return False


cookie = W.dsh_cookie(DSH_SECRET, "127.0.0.1:3080")
check("cookie 按 DSH 的格式签：名字带 authority 摘要、HMAC、时效不超过 1 天", dsh_verify(cookie, "127.0.0.1:3080"))
check("换个端口不认", not dsh_verify(cookie, "127.0.0.1:3081"))
check("签发时间往前放（两边的钟差一点也不会被当成「未来」的 cookie）",
      json.loads(W._b64url_decode(cookie.split("=", 1)[1].split(".")[1]))["issuedAt"] < time.time() * 1000 - 60000)


# ---------------------------------------------------------------------------
print("== 假的 DeepSeek Harness 网页服务")

SID = "session-aaaa"


def dsh_event(seq, kind, data):
    return {"type": kind, "seq": seq, "time": 1792800000000 + seq, "data": data}


DSH_LOG = [
    dsh_event(0, "permission/preset", {"value": "workspace-write"}),
    dsh_event(3, "turn/start", {"turn": 1}),
    dsh_event(8, "user/message", {"content": [{"type": "text", "text": "跑一下测试"}], "source": {"kind": "user", "rpcId": "r1"}, "role": "user", "id": "u1"}),
    dsh_event(9, "user/message", {"content": [{"type": "text", "text": "Current runtime context."}], "source": {"kind": "runtime-context"}, "role": "user", "id": "u2"}),
    dsh_event(11, "request/header", {"header": {"tools": []}}),
    dsh_event(16, "assistant/message", {"turn": 1, "step": 1, "message": {"role": "assistant", "content": [
        {"type": "reasoning", "text": "先看看"},
        {"type": "tool-call", "id": "call_1", "name": "bash", "arguments": json.dumps({"command": "npm test", "description": "跑测试", "timeoutMs": 5000})},
        {"type": "tool-call", "id": "call_2", "name": "edit", "arguments": json.dumps({"file_path": "/w/a.js", "old_string": "a", "new_string": "b"})}]}}),
    dsh_event(22, "tool/result", {"turn": 1, "step": 1, "message": {"role": "tool", "toolCallId": "call_1", "content": [{"type": "text", "text": "3 passed"}], "isError": False}}),
    dsh_event(23, "tool/result", {"turn": 1, "step": 1, "message": {"role": "tool", "toolCallId": "call_2", "content": [{"type": "text", "text": "no match"}], "isError": True}}),
    dsh_event(26, "assistant/message", {"turn": 1, "step": 2, "message": {"role": "assistant", "content": [{"type": "text", "text": "测试都过了"}]}}),
    dsh_event(28, "turn/end", {"turn": 1, "reason": {"kind": "completed"}}),
]


class FakeDsh(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, secret=DSH_SECRET):
        super().__init__(("127.0.0.1", 0), FakeDshHandler)
        self.secret = secret
        self.calls = []          # (方法, 参数)
        self.opened = []         # (流端点, 参数)
        self.sockets = []
        self.client_id = "client-1"
        self.running = False
        self.balance = None      # account/getBalance 回什么（None = 没登录 DeepSeek 账号；"error" = 老版本没有这个方法）
        threading.Thread(target=self.serve_forever, daemon=True).start()

    @property
    def authority(self):
        return "127.0.0.1:%d" % self.server_address[1]

    def push(self, endpoint, value):
        """往打开了这个端点的流推一条"""
        for conn, streams, lock in list(self.sockets):
            for stream, name in list(streams.items()):
                if name == endpoint:
                    data = json.dumps({"type": "item", "streamId": stream, "value": value}).encode()
                    size = len(data)
                    head = bytes([0x81, size]) if size < 126 else (bytes([0x81, 126]) + struct.pack(">H", size) if size < 65536
                                                                     else bytes([0x81, 127]) + struct.pack(">Q", size))
                    try:
                        with lock:
                            conn.sendall(head + data)
                    except OSError:
                        pass


class FakeDshHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def reply(self, status, body, ctype="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def authed(self):
        return self.headers.get("Host") == self.server.authority and dsh_verify(self.headers.get("Cookie"), self.server.authority, self.server.secret)

    def do_GET(self):
        if self.path == "/api/remote.mux" and self.authed():
            return self.mux()
        self.reply(401, b"dsh web authentication required; reopen the URL printed by dsh web.\n", "text/plain; charset=utf-8")

    def do_POST(self):
        size = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(size) or b"{}")
        if not self.authed():
            return self.reply(401, b"dsh web authentication required\n", "text/plain")
        method = self.path[len("/api/"):]
        args = (body.get("payload") or {}).get("args")
        self.server.calls.append((method, args))
        value, ok = None, True
        if method == "session/list":
            value = {"items": [
                {"sessionId": SID, "updatedAt": 1792800000028, "agentAvailable": True, "running": self.server.running, "blank": False,
                 "cwd": "/w/项目", "projections": {"kind": "sequenced", "asOfSeq": 28, "values": {"title": "缓存的标题"}}},
                {"sessionId": "session-cold", "agentAvailable": False, "running": False, "blank": False, "cwd": "/w/旧"},
                {"sessionId": "session-blank", "agentAvailable": True, "running": False, "blank": True, "cwd": "/w"}]}
        elif method == "session/page":
            request = args["request"]
            through, before = request["throughSeq"], request.get("beforeSeq", 10 ** 9)
            records = [{"type": "event", "event": e} for e in DSH_LOG if e["seq"] <= through and e["seq"] < before]
            value = {"records": records[-request.get("maxMessages", 50):], "hasMore": False}
        elif method in ("session/prompt", "session/cancel", "$events/result"):
            value = {"accepted": True} if method != "$events/result" else None
        elif method.startswith("goals/"):
            # 一个会话一个目标：{id, revision, objective, phase, roundsStarted, createdAt, updatedAt}，改一次 revision +1；ref 对不上报错
            goal = getattr(self.server, "goal", None)
            if method not in ("goals/get", "goals/create") and (not goal or args.get("ref") != {"id": goal["id"], "revision": goal["revision"]}):
                ok = False
            elif method == "goals/get":
                value = goal
            elif method == "goals/create":
                self.server.goal = {"id": "goal-1", "revision": 1, "objective": args["request"]["objective"], "phase": "active",
                                    "roundsStarted": 0, "createdAt": 1000, "updatedAt": 1000}
                value = {"ref": {"id": "goal-1", "revision": 1}}
            elif method == "goals/clear":
                self.server.goal, value = None, {"id": goal["id"], "revision": goal["revision"] + 1}
            else:
                goal["revision"] += 1
                if method == "goals/edit":
                    goal["objective"] = args["request"]["objective"]
                else:
                    goal["phase"] = {"goals/pause": "paused", "goals/resume": "active"}[method]
                value = dict(goal)
        elif method == "account/getBalance" and self.server.balance != "error":
            value = self.server.balance
        else:
            ok = False
        self.reply(200, {"type": "server-response", "rpcId": body.get("rpcId"),
                         "result": {"ok": True, "value": value} if ok else {"ok": False, "error": {"code": "gateway/not-found", "message": method, "details": {}}}})

    def mux(self):
        key = self.headers.get("Sec-WebSocket-Key").encode()
        accept = base64.b64encode(hashlib.sha1(key + GUID.encode()).digest()).decode()
        self.wfile.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                          "Sec-WebSocket-Accept: %s\r\n\r\n" % accept).encode())
        self.wfile.flush()
        conn, streams, lock = self.connection, {}, threading.Lock()
        entry = (conn, streams, lock)
        self.server.sockets.append(entry)
        self.close_connection = True

        def exact(n):
            buf = b""
            while len(buf) < n:
                chunk = conn.recv(n - len(buf))
                if not chunk:
                    raise EOFError
                buf += chunk
            return buf
        try:
            while True:
                first, second = exact(2)
                size = second & 0x7F
                if size == 126:
                    size = struct.unpack(">H", exact(2))[0]
                elif size == 127:
                    size = struct.unpack(">Q", exact(8))[0]
                mask = exact(4)
                data = bytes(b ^ mask[i % 4] for i, b in enumerate(exact(size)))
                if first & 0x0F == 8:
                    return
                frame = json.loads(data)
                if frame["type"] == "open":
                    streams[frame["streamId"]] = frame["endpoint"]
                    self.server.opened.append((frame["endpoint"], frame["payload"]["args"]))
                    if frame["endpoint"] == "$events":
                        self.server.push("$events", {"type": "ready", "clientId": self.server.client_id, "host": {"home": "/Users/x"}})
                    elif frame["endpoint"] == "session/control":
                        self.server.push("session/control", {"type": "baseline", "value": {"projections": {SID: {"asOfSeq": 28, "values": {
                            "title": "修测试", "tokenUsage": {"uncachedInputTokens": 1200, "outputTokens": 300, "cacheReadTokens": 5000, "cacheWriteTokens": 0},
                            "contextPressure": {"pressureTokens": 6500, "contextWindow": 1000000},
                            "modelSelection": {"lastUsed": {"provider": "deepseek-official", "model": "deepseek-flash"}}}}}}})
                    elif frame["endpoint"] == "session/follow":
                        self.server.push("session/follow", {"type": "snapshot", "header": {"id": SID}, "cursor": 28,
                                                            "records": [{"type": "event", "event": e} for e in DSH_LOG]})
                elif frame["type"] == "cancel":
                    streams.pop(frame["streamId"], None)
        except (EOFError, OSError, ValueError):
            return
        finally:
            if entry in self.server.sockets:
                self.server.sockets.remove(entry)


dsh = FakeDsh()
port = dsh.server_address[1]
check("探测：DSH 的网页服务（不带 cookie 回 401 和固定提示）认得出", W.dsh_probe(port))
check("探测：端口没人听 → 不是 DSH", not W.dsh_probe(1))


class _Dsh03Page(http.server.BaseHTTPRequestHandler):
    """DSH 0.3 起不带 cookie 访问首页回的是登录网页，提示词在 8 KB 之后"""
    def log_message(self, *args):
        pass

    def do_GET(self):
        body = (b"<!doctype html><html><head><title>Connect to this Host</title><style>" + b"x" * 8000 +
                b"</style></head><body><dsh-device-pairing></dsh-device-pairing></body></html>")
        self.send_response(401)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


_page = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _Dsh03Page)
threading.Thread(target=_page.serve_forever, daemon=True).start()
check("探测：DSH 0.3 的登录网页（401 + <dsh-device-pairing>）也认得出", W.dsh_probe(_page.server_address[1]))
_page.shutdown()
check("进程候选：桌面版后台、npm 装的 dsh（包路径或 PATH 里的 dsh 命令）都算，别的不算",
      all(W.DSH_PROCESS.search(c) for c in (
          "/Applications/DeepSeek Harness.app/Contents/MacOS/DeepSeek Harness --expose-internals /x/app.asar/dsh/node_modules/@deepseek-ai/dsh-desktop-host/lib/index.js",
          "node /usr/local/bin/dsh --profile web", "node C:\\npm\\node_modules\\@deepseek-ai\\dsh\\lib\\bin.js --profile web"))
      and not any(W.DSH_PROCESS.search(c) for c in ("/usr/sbin/sshd -D", "vim dsh-notes.md", "bash ./dsh-start.sh")))
if os.path.isdir("/proc/self/fd"):
    check("Linux：从 /proc 认出进程在 127.0.0.1 上监听的端口", (os.getpid(), port) in W._linux_listeners({os.getpid()}))
real_listeners = W.dsh_listeners
W.dsh_listeners = lambda: [(os.getpid(), port)]
dlink = W.DshLink()
snap = wait(lambda: (dlink.snapshots() or [None])[0], timeout=10)
check("连上：只列载入过、说过话的会话（冷的、空白的不列）", snap and [s["sessionId"] for s in dlink.snapshots()] == [SID], str(dlink.snapshots())[:300])
check("快照：标题（control 流）、目录、agent、用量、上下文窗口", snap and snap["title"] == "修测试" and snap["cwd"] == "/w/项目"
      and snap["agent"] == "deepseek-harness" and snap["usage"]["context"] == 6500 and snap["usage"]["window"] == 1000000
      and snap["usage"]["cacheRead"] == 5000 and snap["usage"]["model"] == "deepseek-flash", str(snap)[:400])
check("快照：最后一句回复", snap and snap["message"] == "测试都过了" and snap["activity"] == "idle", str(snap)[:300])
check("跟着这个会话：session/follow 带地址和窗口", any(e == "session/follow" and a["request"]["address"] == {"kind": "session", "sessionId": SID}
                                                   and a["request"]["maxMessages"] for e, a in dsh.opened), str(dsh.opened)[:300])
pumped = wait(lambda: dlink.pump())
items = pumped[0][1] if pumped else []
kinds = [(i["t"], i.get("name")) for i in items]
check("对话项：只要用户自己的话（运行环境那些不算）", [i["text"] for i in items if i["t"] == "user"] == ["跑一下测试"], str(items)[:300])
check("对话项：bash → Bash、edit → Edit，思考、结果、出错", kinds == [("user", None), ("thinking", None), ("tool", "Bash"), ("tool", "Edit"),
                                                          ("result", None), ("result", None), ("text", None)], str(kinds))
bash_item = next(i for i in items if i.get("name") == "Bash")
check("对话项：id 是「事件序号.块序号」、工具字段对上 Claude（timeoutMs → timeout）", bash_item["id"] == "16.1" and bash_item["input"]["timeout"] == 5000
      and bash_item["brief"] == "Bash: npm test", str(bash_item))
check("对话项：工具出错标成失败", [i["isError"] for i in items if i["t"] == "result"] == [False, True])
check("没变化不重复推", dlink.pump() == [])

host = dlink.owner(SID)
dsh.push("$events", {"type": "waterfall", "event": "approval/request", "eventId": "ev-1", "agentId": SID,
                     "request": {"toolName": "bash", "callId": "call_3", "reason": "escalate sandbox",
                                 "displayReason": {"en": "Allow this operation", "zh": "允许本次操作使用 danger-full-access 权限：要装依赖"}}})
snap = wait(lambda: next((s for s in dlink.snapshots() if s["activity"] == "waiting"), None))
check("审批请求 → 等确认，说明用中文那句", snap and snap["pendingTool"] == "Bash" and snap["waitingFor"] == "允许本次操作使用 danger-full-access 权限：要装依赖"
      and snap["pendingId"] == "ev-1", str(snap)[:300])
dplugin = W.DshPlugin.__new__(W.DshPlugin)   # 用上面这个 dlink，不另起一个
dplugin.link = dlink
plugins = W.AgentPlugins([dplugin], on={"deepseek-harness"})   # 只要 DSH 这一路：走插件注册表的分发；DSH 默认不接，当作用户打开了
plugins.handle("deepseek-harness", {"cmd": "agent_key", "sessionId": SID, "key": "1"})
check("按 1 → $events/result 回 allowed-once，带这一代的 clientId",
      ("$events/result", {"clientId": "client-1", "eventId": "ev-1", "outcome": {"kind": "result", "value": "allowed-once"}}) in dsh.calls, str(dsh.calls[-1:]))
check("答完不再算待确认", wait(lambda: all(s["activity"] != "waiting" for s in dlink.snapshots())))
dsh.push("$events", {"type": "waterfall", "event": "approval/request", "eventId": "ev-2", "agentId": SID, "request": {"toolName": "write", "reason": "x"}})
wait(lambda: host.request_for(SID))
plugins.handle("deepseek-harness", {"cmd": "agent_key", "sessionId": SID, "key": "escape"})
check("Esc → rejected（DSH 没有「本会话都允许」，2 也按允许一次）",
      dsh.calls[-1][1]["outcome"]["value"] == "rejected" and W.DSH_DECISIONS["2"] == "allowed-once", str(dsh.calls[-1:]))
dsh.push("$events", {"type": "waterfall", "event": "approval/request", "eventId": "ev-3", "agentId": SID, "request": {"toolName": "bash"}})
wait(lambda: host.request_for(SID))
dsh.push("$events", {"type": "cancel", "eventId": "ev-3"})
check("桌面窗口先答了（收到撤销）→ 不再算待确认", wait(lambda: host.request_for(SID) is None))

dsh.push("$events", {"type": "waterfall", "event": "user-questions/request", "eventId": "ev-4", "agentId": SID, "request": {"questions": [
    {"id": "q1", "question": "部署到哪", "header": "环境", "options": [{"label": "预发"}, {"label": "正式"}]},
    {"id": "q2", "question": "要通知谁", "options": [{"label": "群里"}]}]}})
snap = wait(lambda: next((s for s in dlink.snapshots() if s["activity"] == "waiting"), None))
check("提问 → 等你回答", snap and snap["pendingTool"] == "AskUserQuestion" and snap["waitingFor"] == "部署到哪", str(snap)[:200])
plugins.handle("deepseek-harness", {"cmd": "agent_answer", "sessionId": SID,
                                  "answers": [{"question": "部署到哪", "picked": ["预发"]}, {"question": "要通知谁", "picked": [], "other": "张三"}]})
check("回答：选项进 selected，自己写的进 custom，每题带 id",
      dsh.calls[-1] == ("$events/result", {"clientId": "client-1", "eventId": "ev-4", "outcome": {"kind": "result", "value": {"answers": [
          {"id": "q1", "selected": ["预发"]}, {"id": "q2", "selected": [], "custom": "张三"}]}}}), str(dsh.calls[-1:]))

plugins.handle("deepseek-harness", {"cmd": "agent_send", "sessionId": SID, "text": "再加个测试"})
prompt = dsh.calls[-1]
check("空闲时发消息 → session/prompt（queue，开新一轮）", prompt[0] == "session/prompt" and prompt[1]["request"]["mode"] == "queue"
      and prompt[1]["request"]["content"] == [{"type": "text", "text": "再加个测试"}] and prompt[1]["request"]["requestId"], str(prompt)[:300])
# 目标（/goal）：交给 DSH 的 goals/*，不当成一句话发给模型
check("快照的 caps 带目标（设定、暂停）", {"goal", "goal-pause"} <= set(plugins.sessions()[0].get("caps") or []) if plugins.sessions() else False,
      str([s.get("caps") for s in plugins.sessions()]))
said = plugins.handle("deepseek-harness", {"cmd": "agent_send", "sessionId": SID, "text": "/goal 把测试补齐"})
check("/goal <目标> → goals/create（不发 session/prompt）", dsh.calls[-1] == ("goals/create", {"agentId": SID, "request": {"objective": "把测试补齐"}}), str(dsh.calls[-2:]))
said = plugins.handle("deepseek-harness", {"cmd": "agent_send", "sessionId": SID, "text": "/goal pause"})
check("/goal pause → goals/pause 带当前 ref", dsh.calls[-1] == ("goals/pause", {"agentId": SID, "ref": {"id": "goal-1", "revision": 1}}) and dsh.goal["phase"] == "paused", str(dsh.calls[-1:]))
plugins.handle("deepseek-harness", {"cmd": "agent_send", "sessionId": SID, "text": "/goal resume"})
check("/goal resume → goals/resume", dsh.calls[-1][0] == "goals/resume" and dsh.goal["phase"] == "active", str(dsh.calls[-1:]))
plugins.handle("deepseek-harness", {"cmd": "agent_send", "sessionId": SID, "text": "/goal 换成只补单元测试"})
check("已有没做完的目标再设定 → goals/edit 改目标", dsh.calls[-1][0] == "goals/edit" and dsh.goal["objective"] == "换成只补单元测试", str(dsh.calls[-1:]))
dsh.push("session/control", {"type": "projection", "sessionId": SID, "seq": 40, "changes": [{"key": "goal", "val": {
    "goal": {"id": "goal-1", "revision": 4, "objective": "换成只补单元测试", "phase": "blocked", "maxGoalRounds": 30,
             "blockedReason": {"code": "model-reported", "message": "缺测试账号"}}, "roundsStarted": 3, "createdAt": 1000, "updatedAt": 5000}}]})
snap = wait(lambda: next((s for s in plugins.sessions() if (s.get("goal") or {}).get("state") == "blocked"), None))
check("投影里的目标 → 快照 goal（受阻带原因、轮数）", snap and snap["goal"]["text"] == "换成只补单元测试" and snap["goal"]["note"] == "缺测试账号"
      and snap["goal"]["turns"] == 3, str(snap and snap.get("goal")))
plugins.handle("deepseek-harness", {"cmd": "agent_send", "sessionId": SID, "text": "/goal clear"})
check("/goal clear → goals/clear", dsh.calls[-1][0] == "goals/clear" and dsh.goal is None, str(dsh.calls[-1:]))
items = W.dsh_items([
    {"seq": 50, "type": "goal/change", "time": 1, "data": {"kind": "goal/change", "operation": "create", "goal": {"objective": "补测试", "phase": "active"}}},
    {"seq": 51, "type": "user/message", "time": 2, "data": {"content": [{"type": "text", "text": "<goal_round>\nObjective: \"补测试\"\nRound: 2/30\n…"}], "source": {"kind": "goal"}}},
    {"seq": 52, "type": "goal/change", "time": 3, "data": {"kind": "goal/change", "operation": "complete", "goal": {"objective": "补测试", "phase": "complete"},
                                                          "roundsStarted": 2, "createdAt": 1000, "updatedAt": 61000}}])
check("对话里：设定 / 每轮续做 / 达成写成目标提示（续做那句不当成你说的话）",
      [(i["t"], i.get("goal"), i["text"]) for i in items] == [("event", "set", "已设定目标"), ("event", "check", "继续推进目标 · 第 2 轮"), ("event", "met", "目标已达成")]
      and items[2]["goalStats"] == {"turns": 2, "durationMs": 60000}, str(items))
dsh.push("$events", {"type": "emit", "event": "api-session/status", "args": [SID, True]})
snap = wait(lambda: next((s for s in dlink.snapshots() if s["activity"] == "busy"), None))
check("忙闲广播 → 正在工作", snap is not None)
image = os.path.join(ROOT, "shot.png")
with open(image, "wb") as handle:
    handle.write(b"\x89PNG\r\n\x1a\nfake")
plugins.handle("deepseek-harness", {"cmd": "agent_send", "sessionId": SID, "text": "看这张图", "images": [image]})
request = dsh.calls[-1][1]["request"]
check("忙时发消息 → steer（插进这一轮）；图片按 base64 给", request["mode"] == "steer" and request["content"][1]["type"] == "image"
      and base64.b64decode(request["content"][1]["data"]) == b"\x89PNG\r\n\x1a\nfake" and request["content"][1]["mediaType"] == "image/png", str(request)[:300])
plugins.handle("deepseek-harness", {"cmd": "agent_key", "sessionId": SID, "key": "esc"})
check("忙时 Esc（没有待确认）→ session/cancel", dsh.calls[-1] == ("session/cancel", {"request": {"sessionId": SID}}), str(dsh.calls[-1:]))
dsh.push("session/follow", {"type": "event", "event": dsh_event(40, "user/message", {"content": [{"type": "text", "text": "再加个测试"}], "source": {"kind": "user"}})})
dsh.push("session/follow", {"type": "event", "event": dsh_event(45, "turn/end", {"turn": 2, "reason": {"kind": "cancelled"}})})
got = []
wait(lambda: got.extend(i for _, batch in dlink.pump() for i in batch) or len(got) >= 2)
check("增量：新事件推过来；中断记成「已中断」", [(i["t"], i["text"]) for i in got] == [("user", "再加个测试"), ("event", "已中断")], str(got))
items, more = dlink.owner(SID).history(SID, 16, 80)
check("翻历史：session/page 带 throughSeq（已知最新序号）和 beforeSeq", dsh.calls[-1][0] == "session/page"
      and dsh.calls[-1][1]["request"]["throughSeq"] == 45 and dsh.calls[-1][1]["request"]["beforeSeq"] == 16
      and [i["id"] for i in items] == ["8.0"] and more is False, str(dsh.calls[-1:]) + str(items)[:200])
try:
    plugins.handle("deepseek-harness", {"cmd": "agent_key", "sessionId": SID, "key": "1"})
    check("没有待确认时按 1 → 报错", False)
except RuntimeError:
    check("没有待确认时按 1 → 报错", True)
dsh.push("$events", {"type": "emit", "event": "api-session/removed", "args": [SID]})
dsh.push("$events", {"type": "emit", "event": "api-session/added", "args": [
    {"sessionId": "session-new", "agentAvailable": True, "running": False, "blank": True, "cwd": "/w/新"}]})
check("新建的空白会话不列", wait(lambda: host.rows.get("session-new")) and "session-new" not in [s["sessionId"] for s in dlink.snapshots()])
dsh.push("session/control", {"type": "projection", "sessionId": "session-new", "key": "sessionListMetadata", "value": {"blank": False, "lastPromptAt": 1}, "seq": 4})
check("说过话以后（DSH 只更新投影里的 blank，不再推列表行）→ 列出来",
      wait(lambda: "session-new" in [s["sessionId"] for s in dlink.snapshots()]), str(host.projections.get("session-new")))
# 0.2.2 起投影帧是 {seq, changes: [{key, val}]}：连上以后新建的会话标题从这里来
dsh.push("session/control", {"type": "projection", "sessionId": "session-new", "seq": 5,
                             "changes": [{"key": "title", "val": "新格式标题"}, {"key": "sessionListMetadata", "val": {"blank": False, "lastPromptAt": 2}}]})
check("新格式投影（changes 列表）→ 标题跟上",
      wait(lambda: [s["name"] for s in dlink.snapshots() if s["sessionId"] == "session-new"] == ["新格式标题"]), str(host.projections.get("session-new")))
host.moved["session-new"] = 9_000_000_000_000
check("最近动静取对话事件时间（列表行 updatedAt 只在发话时变）",
      [s["transcriptUpdatedAt"] for s in dlink.snapshots() if s["sessionId"] == "session-new"] == [9_000_000_000_000])
dsh.push("$events", {"type": "emit", "event": "api-session/removed", "args": ["session-new"]})
check("会话删了 → 不再列", wait(lambda: dlink.snapshots() == []))

# 余额（account/getBalance）：DeepSeek 按量付费，没有 5 小时 / 每周额度，卡片上给余额
check("没登录 DeepSeek 账号（用 API Key）→ 不报额度", plugins.limits() == [] and dsh.calls[-1][0] == "account/getBalance", str(dsh.calls[-1:]))
client = dsh.calls[-1][1]["client"]
check("问余额带 client（版本、语言、时区秒数）", client["version"].startswith("kiteline-") and client["locale"] == "zh-CN"
      and isinstance(client["timezoneOffsetSeconds"], int), str(client))
asked = len(dsh.calls)
plugins.limits()
check("没读到：3 分钟内不再问", len(dsh.calls) == asked)
dsh.balance = {"status": "ready", "value": [{"currency": "CNY", "balance": "18.52"}],
               "bonusWallets": [{"currency": "CNY", "balance": "5.00"}, {"currency": "USD", "balance": "0.00"}]}
host.balance_read = (0.0, None)
got = plugins.limits()
check("登录了 → 余额（充值的、赠送的；赠送 0 的不列），没有窗口",
      len(got) == 1 and got[0]["agent"] == "deepseek-harness" and got[0]["windows"] == [] and got[0]["at"] > 0
      and got[0]["balances"] == [{"currency": "CNY", "amount": "18.52", "kind": "main"}, {"currency": "CNY", "amount": "5.00", "kind": "bonus"}], str(got))
dsh.balance = {"status": "failed"}
host.balance_read = (0.0, host.balance_read[1])
check("平台一时出错 → 照样给上次的读数", plugins.limits() == got)
dsh.balance = None
host.balance_read = (0.0, host.balance_read[1])
check("退出了 DeepSeek 账号 → 不再给", plugins.limits() == [])
dsh.balance = "error"
host.balance_read = (0.0, None)
check("老版本 DSH 没有这个方法 → 不报、不出错", plugins.limits() == [])
dsh.balance = {"status": "ready", "value": [{"currency": "CNY", "balance": "18.52"}], "bonusWallets": []}
host.balance_read = (0.0, None)
limits = W.read_limits([], plugins)["agents"]
check("read_limits 带上插件报的", [a["agent"] for a in limits][-1:] == ["deepseek-harness"], str(limits))

bad = FakeDsh(secret=os.urandom(32))   # 用的是另一份 DSH_HOME
bad_key = (os.getpid(), bad.server_address[1])
W.dsh_listeners = lambda: [bad_key]


def given_up():
    dlink.last_scan = 0
    dlink.snapshots()
    return dlink.checked.get(bad_key) is False and bad_key not in dlink.hosts


check("密钥对不上（别的 DSH_HOME）→ 放弃、不反复重连", wait(given_up, timeout=10), str(dlink.checked))
calls_before = len(bad.calls)
given_up()
check("放弃之后不再去连", len(bad.calls) == calls_before)
W.dsh_listeners = lambda: []
dlink.last_scan = 0
dlink.snapshots()
check("进程退出（端口不在了）→ 断开", not dlink.hosts)
W.dsh_listeners = real_listeners
for server in (dsh, bad):
    server.shutdown()
    server.server_close()


# ---------------------------------------------------------------------------
print("== Proma")

PROMA = os.environ["CCPULSE_PROMA_DIR"]
os.makedirs(os.path.join(PROMA, "agent-sessions"))
now_ms = int(time.time() * 1000)


def proma_line(obj):
    return json.dumps(obj, ensure_ascii=False) + "\n"


user_line = {"type": "user", "uuid": "u1", "message": {"content": [{"type": "text", "text": "整理一下周报"}]}, "parent_tool_use_id": None, "_createdAt": now_ms - 60000}
assistant_tool = {"type": "assistant", "message": {"content": [{"type": "thinking", "thinking": "看看文件"},
                                                               {"type": "tool_use", "id": "tu1", "name": "Read", "input": {"file_path": "/w/周报.md"}}],
                                                   "usage": {"input_tokens": 900, "output_tokens": 40, "cache_read_input_tokens": 3000}, "model": "glm-5"},
                  "_createdAt": now_ms - 50000, "_channelModelId": "glm-5"}
tool_result = {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "tu1", "content": "第 1 周……"}]}, "_createdAt": now_ms - 40000}
assistant_text = {"type": "assistant", "message": {"content": [{"type": "text", "text": "周报整理好了"}], "usage": {"input_tokens": 1000, "output_tokens": 80}}, "_createdAt": now_ms - 30000}
result_ok = {"type": "result", "subtype": "success", "_createdAt": now_ms - 30000, "_durationMs": 30000}
items = []
for offset, entry in enumerate([user_line, assistant_tool, tool_result, assistant_text, result_ok]):
    items.extend(W.normalize_proma_line(offset * 100, entry))
check("Proma 规整：用户、思考、Read、结果、回复（result 不出项）", [(i["t"], i.get("name")) for i in items] ==
      [("user", None), ("thinking", None), ("tool", "Read"), ("result", None), ("text", None)], str(items)[:300])
check("Proma 规整：时间取 _createdAt（毫秒）", items[0]["ts"] == now_ms - 60000, str(items[0]))
err = W.normalize_proma_line(7, {"type": "result", "subtype": "error_during_execution", "errors": ["渠道余额不足"], "_createdAt": now_ms})
check("Proma 规整：一轮出错 → 红色提示", err and err[0]["level"] == "error" and "渠道余额不足" in err[0]["text"], str(err))
legacy = W.normalize_proma_line(9, {"role": "assistant", "content": "旧版的回复", "createdAt": now_ms})
check("Proma 规整：很早的 {role, content} 格式也认", legacy and legacy[0]["t"] == "text" and legacy[0]["text"] == "旧版的回复", str(legacy))


def proma_write(sid, entries):
    with open(os.path.join(PROMA, "agent-sessions", sid + ".jsonl"), "w") as handle:
        handle.write("".join(proma_line(e) for e in entries))


proma_write("done", [user_line, assistant_tool, tool_result, assistant_text, result_ok])
proma_write("running", [user_line])
proma_write("old", [user_line, assistant_text, result_ok])
os.utime(os.path.join(PROMA, "agent-sessions", "old.jsonl"), (time.time() - 86400, time.time() - 86400))
proma_write("failed", [user_line, {"type": "result", "subtype": "error_max_turns", "_createdAt": now_ms}])
for sid in ("child", "draft", "archived"):
    proma_write(sid, [user_line])
with open(os.path.join(PROMA, "agent-sessions.json"), "w") as handle:
    json.dump({"version": 1, "sessions": [
        {"id": "done", "title": "周报", "workspaceId": "w1", "agentCwdMode": "project", "createdAt": now_ms - 70000, "updatedAt": now_ms - 30000},
        {"id": "running", "title": "跑数据", "workspaceId": "w2", "createdAt": now_ms - 60000, "updatedAt": now_ms - 60000},
        {"id": "old", "title": "上周的", "workspaceId": "w1", "createdAt": now_ms - 90000000, "updatedAt": now_ms - 86400000},
        {"id": "failed", "title": "失败的", "workspaceId": "w1", "createdAt": now_ms, "updatedAt": now_ms},
        {"id": "child", "title": "子会话", "parentSessionId": "done", "createdAt": now_ms, "updatedAt": now_ms},
        {"id": "draft", "title": "草稿", "isDraft": True, "createdAt": now_ms, "updatedAt": now_ms},
        {"id": "archived", "title": "归档", "archived": True, "createdAt": now_ms, "updatedAt": now_ms}]}, handle)
with open(os.path.join(PROMA, "agent-workspaces.json"), "w") as handle:
    json.dump({"version": 1, "workspaces": [{"id": "w1", "name": "工作", "slug": "work", "projectRootPath": "/Users/x/项目"},
                                            {"id": "w2", "name": "默认", "slug": "default"}]}, handle)
real_running = W.proma_running
W.proma_running = lambda: False
plink = W.PromaLink()
check("Proma 没开着：一个都不列", plink.snapshots() == [])
W.proma_running = lambda: True
plink.checked = 0
psnaps = {s["sessionId"]: s for s in plink.snapshots()}
check("Proma 开着：列最近动过的（太久没动的、子会话、草稿、归档不列）", sorted(psnaps) == ["done", "failed", "running"], str(sorted(psnaps)))
done = psnaps.get("done") or {}
check("做完的：空闲、最后一句回复、用量（含缓存）、模型、子会话数", done.get("activity") == "idle" and done.get("message") == "周报整理好了"
      and done.get("usage", {}).get("input") == 1000 and done.get("subagents") == 1 and done.get("agent") == "proma", str(done)[:400])
check("只写了用户那句、还没结果 → 正在工作", (psnaps.get("running") or {}).get("activity") == "busy")
check("一轮出错 → 带错误", "error_max_turns" in (((psnaps.get("failed") or {}).get("error") or {}).get("text") or ""), str(psnaps.get("failed"))[:300])
check("工作目录：project 模式用项目目录，默认用会话自己的工作台目录", done.get("cwd") == "/Users/x/项目"
      and (psnaps.get("running") or {}).get("cwd") == os.path.join(PROMA, "agent-workspaces", "default", "running"))
check("只读（Proma 没有对外接口），带对话文件给 watcher 跟", done.get("readOnly") is True and done.get("transcriptPath", "").endswith("done.jsonl"))
with open(os.path.join(PROMA, "agent-sessions", "running.jsonl"), "a") as handle:
    handle.write(proma_line(assistant_text) + proma_line(result_ok))
check("这一轮写盘了 → 空闲", next(s for s in plink.snapshots() if s["sessionId"] == "running")["activity"] == "idle")
pplugin = W.PromaPlugin.__new__(W.PromaPlugin)
pplugin.link = plink
plugins = W.AgentPlugins([dplugin, pplugin], on={"deepseek-harness"})
try:
    plugins.handle("proma", {"cmd": "agent_send", "sessionId": "done", "text": "hi"})
    check("Proma 不能远程回复：说清楚", False)
except RuntimeError as exc:
    check("Proma 不能远程回复：说清楚", "Proma" in str(exc) and "只能查看" in str(exc), str(exc))
watcher = W.Watcher(plugins=plugins)
# 没有对话文件的会话（DeepSeek Harness 订阅推过来的，transcriptPath 为空）：发件箱也要轮询（GitHub issue #4）
watcher.track([{"sessionId": "dsh-x", "transcriptPath": None, "agent": "deepseek-harness"}])
W.append_outbox("dsh-x", {"kind": "group", "action": "say", "text": "群里说一句"})
outbox_emitted, real_emit = [], W.emit
W.emit = outbox_emitted.append
try:
    watcher.pump()
finally:
    W.emit = real_emit
check("没有对话文件的会话：发件箱照样发出去",
      any(e.get("event") == "entries" and e.get("sessionId") == "dsh-x" for e in outbox_emitted), str(outbox_emitted)[:300])
watcher.track([done])
check("会话不在了，发件箱的跟踪也去掉", "dsh-x" not in watcher.outboxes)
# Windows 上 watcher 正读着时追加偶发 PermissionError：重试后写进去，只写一行
import builtins
real_open, fails = builtins.open, [2]


def flaky_open(path, *args, **kwargs):
    if str(path).endswith("dsh-y.jsonl") and args and args[0] == "a" and fails[0] > 0:
        fails[0] -= 1
        raise PermissionError(13, "被占用")
    return real_open(path, *args, **kwargs)


builtins.open = flaky_open
try:
    W.append_outbox("dsh-y", {"kind": "group", "action": "say", "text": "重试后发出"})
finally:
    builtins.open = real_open
with open(W.outbox_path("dsh-y"), encoding="utf-8") as handle:
    rows = [json.loads(line) for line in handle if line.strip()]
check("发件箱写入被占用时退避重试，写进去一行", fails[0] == 0 and [r["text"] for r in rows] == ["重试后发出"], str(rows))
check("watcher 用 Proma 的规整函数跟对话文件", watcher.normalizer("done") is not W.normalize_line
      and [i["t"] for i in watcher.normalizer("done")(0, user_line)] == ["user"])
hist = watcher.handle({"cmd": "history", "sessionId": "done", "limit": 80})
check("翻历史走对话文件", [i["t"] for i in hist["items"]] == ["user", "thinking", "tool", "result", "text"], str(hist)[:300])
found = watcher.handle({"cmd": "search", "sessionId": "done", "q": "周报"})
check("会话内搜索", len(found["results"][0]["hits"]) == 2, str(found)[:300])

# 照真实 Proma 0.19.58 写出的样子（kl-ubuntu 实测）：定时任务的话带标记；助手消息记的是这一轮开始的时间（比用户那句还早），
# 工具结果、结尾记的是写盘时间（比后面那句回复还晚）
t0 = now_ms - 5000
proma_write("real", [
    {"type": "user", "uuid": "r1", "message": {"content": [{"type": "text", "text": "run: echo ok\n<!--PROMA_SCHEDULED_RUN-->"}]}, "parent_tool_use_id": None, "_createdAt": t0 + 4},
    {"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "b1", "name": "Bash", "input": {"command": "echo ok"}}]}, "_createdAt": t0, "session_id": "s"},
    {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "b1", "content": "ok"}]}, "_createdAt": t0 + 1838, "session_id": "s"},
    {"type": "assistant", "message": {"content": [{"type": "text", "text": "好了"}]}, "_createdAt": t0, "session_id": "s"},
    {"type": "result", "subtype": "success", "_createdAt": t0 + 1840, "usage": {"input_tokens": 200, "output_tokens": 40}, "total_cost_usd": 0}])
real = {"sessionId": "real", "transcriptPath": os.path.join(PROMA, "agent-sessions", "real.jsonl"), "agent": "proma"}
watcher.track([done, real])
live = []
with open(real["transcriptPath"], "rb") as handle:
    offset = 0
    for raw in handle:
        entry = W.parse_line(raw)
        live.extend(watcher.normalizer("real")(offset, entry))
        offset += len(raw)
check("定时任务的话去掉 Proma 的内部标记", live[0]["t"] == "user" and live[0]["text"] == "run: echo ok", repr(live[0].get("text")))
check("时间修成不倒退：按时间排和按文件顺序一致（手机先按时间排）",
      [i["t"] for i in sorted(live, key=lambda i: (i["ts"], int(i["id"].split(".")[0]), int(i["id"].split(".")[1])))] == ["user", "tool", "result", "text"],
      str([(i["t"], i["ts"]) for i in live]))
page = watcher.handle({"cmd": "history", "sessionId": "real", "limit": 80})["items"]
check("翻历史（倒着读）拿到的时间和实时推的一样", [(i["id"], i["ts"]) for i in page] == [(i["id"], i["ts"]) for i in live], str(page)[:300])
W.proma_running = real_running

print("\n== 插件注册表")
builtin = W.AgentPlugins(on={"deepseek-harness"})   # 只建不 start：不连 socket、不装 OpenCode 插件；DSH 当作用户打开了
check("内置插件：Codex、OpenCode、DSH、Proma，都启用", [p.id for p in builtin.all] == ["codex", "opencode", "deepseek-harness", "proma"],
      str([p.id for p in builtin.all]))
check("用户没打开时 DSH 不接（默认不接），其余照常", [p.id for p in W.AgentPlugins().all] == ["codex", "opencode", "proma"])
check("内置插件用到的中台能力都在登记表里", all(cap in W.HOST_CAPS for p in builtin.all for cap in p.needs))
check("落文件的插件带规整函数，watcher 原样拿来用", builtin.get("codex").normalize is W.normalize_codex_line
      and builtin.get("proma").normalize is W.normalize_proma_line and builtin.get("opencode").normalize is None)


class FakePlugin(W.AgentPlugin):
    id, name = "fake", "Fake"

    def sessions(self):
        return [{"sessionId": "f1", "agent": "fake"}]


class BrokenPlugin(W.AgentPlugin):
    id, name = "broken", "Broken"

    def sessions(self):
        raise RuntimeError("坏了")

    def pump(self):
        raise RuntimeError("坏了")


class NeedsMore(W.AgentPlugin):
    id, name, needs = "future", "Future", ("fs.read", "net.quic")


reg = W.AgentPlugins([BrokenPlugin(), FakePlugin(), NeedsMore()])
check("用到登记表里没有的能力：不启用", reg.get("future") is None and [p.id for p in reg.all] == ["broken", "fake"])
_fake_rows = reg.sessions()
check("一个插件出错不影响别家（快照、取对话）",
      [{k: s.get(k) for k in ("sessionId", "agent", "caps")} for s in _fake_rows] == [{"sessionId": "f1", "agent": "fake", "caps": []}] and reg.pump() == [])
check("插件漏了电脑端解析时必填的字段（name、cwd、cwdShort、activity）：中台补上，不让整条会话被丢掉",
      _fake_rows and all(isinstance(_fake_rows[0].get(k), str) for k in ("name", "cwd", "cwdShort", "activity"))
      and _fake_rows[0]["activity"] == "idle", _fake_rows)
try:
    reg.handle("nobody", {"cmd": "agent_send", "sessionId": "x", "text": "hi"})
    check("没有对应插件：说不支持", False)
except RuntimeError as exc:
    check("没有对应插件：说不支持", "不支持的 agent" in str(exc), str(exc))
try:
    reg.handle("fake", {"cmd": "agent_send", "sessionId": "f1", "text": "hi"})
    check("插件没实现发消息：说明不支持", False)
except RuntimeError as exc:
    check("插件没实现发消息：说明不支持", "Fake" in str(exc) and "不支持" in str(exc), str(exc))
fw = W.Watcher(plugins=reg)
fw.track(reg.sessions())
check("插件会话记下所属 agent", fw.agents.get("f1") == "fake")
check("插件会话：Claude 专属的请求（子 agent、测试）回空", fw.handle({"cmd": "agents", "sessionId": "f1"}) == {"agents": [], "tasks": []}
      and fw.handle({"cmd": "tests", "sessionId": "f1"}) == {"runs": []})
try:
    fw.handle({"cmd": "history", "sessionId": "f1"})
    check("没有记录文件、也没实现历史：说清楚", False)
except RuntimeError as exc:
    check("没有记录文件、也没实现历史：说清楚", "没有历史记录" in str(exc), str(exc))
check("能力：能看能回复能审批 / 只读的只能看", builtin.get("codex").abilities() == ["view", "reply", "approve", "answer"]
      and builtin.get("proma").abilities() == ["view"])

print("\n== 标准字段（caps、待确认的按钮、只读说明：手机只认这些，不认 agent 名字）")


class AskingPlugin(W.AgentPlugin):
    id, name = "asking", "Asking"

    def __init__(self, tool="Bash"):
        self.tool = tool

    def sessions(self):
        return [{"sessionId": "a1", "agent": self.id, "activity": "waiting", "pendingTool": self.tool},
                {"sessionId": "a2", "agent": self.id, "activity": "busy"}]

    def key(self, sid, key):
        return key


snaps = W.AgentPlugins([AskingPlugin()]).sessions()
check("插件会话都带 caps（没有额外功能就是空的）", all(s.get("caps") == [] for s in snaps), str(snaps))


class MixedCapsPlugin(W.AgentPlugin):
    id, name, caps = "mixed", "Mixed", "compact"

    def close(self, sid):
        return True

    def sessions(self):
        shared = ["model"]
        return [{"sessionId": "a", "caps": shared}, {"sessionId": "b", "caps": shared, "readOnly": True},
                {"sessionId": "c", "caps": None}, {"sessionId": "d", "caps": ("goal", "goal", None, {}, "future")},
                {"sessionId": "e"}, {"sessionId": "f", "caps": []}]


mixed = W.AgentPlugins([MixedCapsPlugin()])
mixed_caps = {s["sessionId"]: s["caps"] for s in mixed.sessions()}
check("同一插件复用列表：可关闭和只读会话互不影响",
      mixed_caps.get("a") == ["model", "close"] and mixed_caps.get("b") == ["model"], mixed_caps)
check("单个会话的能力为空或含异常值，其他会话仍可用，保留新能力",
      mixed_caps.get("c") == ["close"] and mixed_caps.get("d") == ["goal", "future", "close"], mixed_caps)
check("设置页和会话识别单个能力名，显式空列表不继承默认值",
      mixed.describe()[0]["caps"] == ["compact"] and mixed_caps.get("e") == ["compact", "close"]
      and mixed_caps.get("f") == ["close"], mixed_caps)
check("等确认：默认给拒绝 / 允许 / 本会话都允许，按键和以前手机发的一样",
      [(o["key"], o["style"]) for o in snaps[0].get("pendingOptions") or []] == [("esc", "destructive"), ("1", "primary"), ("2", "normal")], str(snaps[0]))
check("不在等确认：不带按钮", "pendingOptions" not in snaps[1])
snaps[0]["pendingOptions"][0]["label"] = "改过"
check("每个会话拿到的是一份副本：改了不影响下一次", W.AgentPlugins([AskingPlugin()]).sessions()[0]["pendingOptions"][0]["label"] == "拒绝")
check("提问、计划：不给按钮（客户端有专门的卡片）", all("pendingOptions" not in W.AgentPlugins([AskingPlugin(tool)]).sessions()[0]
                                                    for tool in ("AskUserQuestion", "ExitPlanMode")))
check("没实现按键的插件：不给按钮", "pendingOptions" not in FakePlugin().standardize({"activity": "waiting", "pendingTool": "Bash"}))
check("DeepSeek Harness：只有拒绝 / 允许这一次", [o["key"] for o in builtin.get("deepseek-harness").pending_options(
    {"activity": "waiting", "pendingTool": "Bash"})] == ["esc", "1"])
proma_snap = builtin.get("proma").standardize({"sessionId": "p", "readOnly": True, "activity": "waiting", "pendingTool": "Bash"})
check("只读的：带只读说明、不带按钮", proma_snap.get("readOnlyReason") == builtin.get("proma").read_only
      and "pendingOptions" not in proma_snap, str(proma_snap))
own = AskingPlugin().standardize({"activity": "waiting", "pendingTool": "Bash", "caps": ["compact"],
                                  "pendingOptions": [{"key": "y", "label": "是"}], "readOnly": True, "readOnlyReason": "自己说"})
check("插件自己给的 caps、按钮、只读说明不被覆盖", own["caps"] == ["compact"] and own["pendingOptions"] == [{"key": "y", "label": "是"}]
      and own["readOnlyReason"] == "自己说")
row = next(r for r in W.AgentPlugins([AskingPlugin()]).describe() if r["id"] == "asking")
check("设置页的插件信息带 caps；没标志、没称呼的不带这两项", row.get("caps") == [] and "mark" not in row and "speaker" not in row, str(row))

print("\n== 外部插件")
PDIR = os.path.join(ROOT, "plugins")


def make_plugin(pid, version, code, needs=("fs.read",), name=None, **manifest):
    folder = os.path.join(PDIR, pid)
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "plugin.json"), "w") as handle:
        json.dump(dict({"id": pid, "name": name or pid, "version": version, "needs": list(needs)}, **manifest), handle)
    with open(os.path.join(folder, "plugin.py"), "w") as handle:
        handle.write(code)


make_plugin("newagent", "1.2.0", '''
def create(kl):
    class P(kl.AgentPlugin):
        def sessions(self):
            return [{"sessionId": "n1", "agent": self.id, "activity": "idle"}]
        def send(self, sid, text, images):
            return "已发给新 agent：" + text
    return P()
''', name="新 Agent", mark=[{"d": "M0 0h24v24H0z", "opacity": 1}], speaker="新", caps=["compact"], minApp={"ios": "1.3"})
make_plugin("proma", "9.0.0", '''
def create(kl):
    class P(kl.PromaPlugin):
        def sessions(self):
            return [{"sessionId": "p-ext", "agent": "proma"}]
    return P()
''')
make_plugin("codex", "0.0.1", "def create(kl):\n    return kl.CodexPlugin()\n")
make_plugin("broken", "1.0.0", "def create(kl) oops\n")
make_plugin("opencode", "5.0.0", "def create(kl):\n    return kl.OpenCodePlugin()\n", needs=("net.quic",))
make_plugin("deepseek-harness", "3.0.0", '''
def create(kl):
    class P(kl.AgentPlugin):
        name = "坏掉的 DSH"
        def sessions(self):
            raise ValueError("协议变了")
    return P()
''')
external, broken_plugins = W.load_external_plugins(PDIR)
check("外部插件：读得出清单和代码，坏的单独列出", sorted(p.id for p in external) == ["codex", "deepseek-harness", "newagent", "opencode", "proma"]
      and [b["id"] for b in broken_plugins] == ["broken"] and "SyntaxError" in broken_plugins[0]["error"], str(broken_plugins))
emitted = []
real_emit = W.emit
W.emit = emitted.append


def idle_builtin(cls):
    """内置插件的替身：不连任何东西，快照、对话都是空的"""
    plugin = cls.__new__(cls)
    plugin.sessions = lambda: []
    plugin.pump = lambda: []
    return plugin


reg = W.AgentPlugins([idle_builtin(c) for c in (W.CodexPlugin, W.OpenCodePlugin, W.DshPlugin, W.PromaPlugin)],
                     external=external, off=(), on={"deepseek-harness"})
check("新 agent 的插件直接启用（不用发版）", reg.get("newagent") is not None and reg.get("newagent").source == "external"
      and reg.get("newagent").name == "新 Agent")
check("同 id 更新的外部版本顶替内置的", reg.get("proma").version == "9.0.0" and reg.get("proma").source == "external")
check("不比内置新的外部版本不用", reg.get("codex").source == "builtin")
check("外部版本要的中台能力没有：先用内置的，标「需要更新」", reg.get("opencode").source == "builtin"
      and reg.status["opencode"]["status"] == "incompatible" and reg.status["opencode"]["missing"] == ["net.quic"]
      and reg.status["opencode"]["wanted"] == "5.0.0")
check("经插件分派到新 agent", reg.handle("newagent", {"cmd": "agent_send", "sessionId": "n1", "text": "hi"})["message"] == "已发给新 agent：hi")
newagent_row = next(r for r in reg.describe() if r["id"] == "newagent")
check("清单里的标志、称呼、caps：设置页信息带上（电脑端转给手机画标志），快照里的 caps 照清单",
      newagent_row.get("mark") == [{"d": "M0 0h24v24H0z", "opacity": 1}] and newagent_row.get("speaker") == "新"
      and newagent_row.get("caps") == ["compact"] and newagent_row.get("minApp") == {"ios": "1.3"}
      and next(s for s in reg.sessions() if s["sessionId"] == "n1")["caps"] == ["compact"], str(newagent_row)[:300])
for _ in range(W.PLUGIN_FAIL_LIMIT):
    sessions = reg.sessions()
check("外部插件出错：只报一次给电脑端（弹窗问要不要报告）", len([e for e in emitted if e["event"] == "plugin_error"]) == 1
      and emitted[0]["id"] == "deepseek-harness" and "协议变了" in emitted[0]["error"] and emitted[0]["version"] == "3.0.0", str(emitted[:1])[:300])
retired = next((e for e in emitted if e["event"] == "plugin_retired"), None)
check("连续出错 %d 轮：停用，换回内置版本，通知电脑端退回文件" % W.PLUGIN_FAIL_LIMIT, retired and retired["fallback"] == "1.0.0"
      and reg.get("deepseek-harness").source == "builtin" and reg.status["deepseek-harness"]["status"] == "retired", str(retired))
check("别的插件照常出快照", any(s["sessionId"] == "n1" for s in sessions) and any(s["sessionId"] == "p-ext" for s in sessions))
rows = {r["id"]: r for r in reg.describe()}
check("设置页的列表：每家一行，带版本、来源、状态、能力", sorted(rows) == ["codex", "deepseek-harness", "newagent", "opencode", "proma"]
      and rows["newagent"]["version"] == "1.2.0" and rows["newagent"]["abilities"] == ["view", "reply"]
      and rows["deepseek-harness"]["status"] == "retired" and rows["proma"]["status"] == "ok", str(rows)[:400])
off_called = []
quiet = W.OpenCodePlugin.__new__(W.OpenCodePlugin)
quiet.disable = lambda: off_called.append("opencode")
reg2 = W.AgentPlugins([quiet], external=[], off={"opencode"})
reg2.start()
check("设置里关掉的：不启用，并把装进 agent 的东西删掉", reg2.get("opencode") is None and off_called == ["opencode"]
      and reg2.describe()[0]["status"] == "off")
dsh_row = W.AgentPlugins([idle_builtin(W.DshPlugin)], external=[], off=()).describe()[0]
check("DeepSeek Harness 默认不接（不是它开放的接入方式），设置页带上开启前要看的说明",
      dsh_row["status"] == "off" and "browser-session" in dsh_row.get("optIn", ""), str(dsh_row)[:300])
check("用户在设置里打开了才接", W.AgentPlugins([idle_builtin(W.DshPlugin)], external=[], off=(), on={"deepseek-harness"}).get("deepseek-harness") is not None)
check("打开过又关掉：以关掉为准", W.AgentPlugins([idle_builtin(W.DshPlugin)], external=[], off={"deepseek-harness"},
                                         on={"deepseek-harness"}).get("deepseek-harness") is None)
shy_dir = os.path.join(ROOT, "plugins-optin", "shy")
os.makedirs(shy_dir)
with open(os.path.join(shy_dir, "plugin.json"), "w") as handle:
    json.dump({"id": "shy", "name": "Shy", "version": "1.0.0", "needs": ["fs.read"], "optIn": "要读它的密钥", "optInEn": "Reads its key"}, handle)
with open(os.path.join(shy_dir, "plugin.py"), "w") as handle:
    handle.write("def create(kl):\n    return kl.AgentPlugin()\n")
shy_row = W.AgentPlugins([], external=W.load_external_plugins(os.path.dirname(shy_dir))[0], off=()).describe()[0]
check("外部插件清单写了 optIn：同样默认不接，中英文说明带给设置页",
      shy_row["status"] == "off" and shy_row.get("optIn") == "要读它的密钥" and shy_row.get("optInEn") == "Reads its key", str(shy_row)[:300])


class FlakyDsh(W.AgentPlugin):
    id, name, version, source = "deepseek-harness", "坏掉的 DSH", "3.0.0", "external"

    def sessions(self):
        raise ValueError("协议变了")


reg4 = W.AgentPlugins([idle_builtin(W.DshPlugin)], external=[FlakyDsh()], off=())
for _ in range(W.PLUGIN_FAIL_LIMIT):
    reg4.sessions()
check("外部版本连续出错停用时：内置的是默认不接、用户没打开的，不擅自换上",
      reg4.get("deepseek-harness") is None and reg4.status["deepseek-harness"]["status"] == "retired", str(reg4.status))
fw2 = W.Watcher(plugins=reg)
listed = fw2.handle({"cmd": "plugins"})
check("watcher 的 plugins 请求：插件列表 + 中台能力", "newagent" in [r["id"] for r in listed["plugins"]] and "fs.read" in listed["hostCaps"]
      and listed["hostApi"] == W.HOST_API)
W.emit = real_emit

print("\n== Qwen Code 插件（plugins/qwen-code：单独下发，不随 Kiteline 发版）")
QHOME = os.path.join(ROOT, "qwen")
QCWD = "/tmp/qwen-proj"
QCHATS = os.path.join(QHOME, "projects", "".join(c if c.isalnum() else "-" for c in QCWD), "chats")
os.makedirs(os.path.join(QHOME, "sessions"))
os.makedirs(QCHATS)
with open(os.path.join(QHOME, "sessions", "%d.json" % os.getpid()), "w") as handle:
    json.dump({"pid": os.getpid(), "sessionId": "q-1", "cwd": QCWD, "startedAt": 1}, handle)
with open(os.path.join(QCHATS, "q-1.jsonl"), "w") as handle:
    for entry in ({"type": "user", "timestamp": "2026-10-24T08:00:00Z", "message": {"role": "user", "parts": [{"text": "跑一下测试"}]}},
                  {"type": "assistant", "uuid": "a1", "timestamp": "2026-10-24T08:00:01Z", "message": {"role": "model", "parts": [
                      {"text": "想一想", "thought": True}, {"text": "好的，先跑测试。"},
                      {"functionCall": {"id": "c1", "name": "run_shell_command", "args": {"command": "npm test"}}}]}}):
        handle.write(json.dumps(entry, ensure_ascii=False) + "\n")
os.environ["QWEN_HOME"] = QHOME
qwen = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "qwen-code")
qsnap = W.AgentPlugins([], external=[qwen], off=()).sessions()
check("Qwen：开着的会话、等确认（最后一个工具调用还没结果）、工具名换成手机认得的", len(qsnap) == 1 and qsnap[0]["sessionId"] == "q-1"
      and qsnap[0]["activity"] == "waiting" and qsnap[0]["pendingTool"] == "Bash" and qsnap[0]["agent"] == "qwen-code", str(qsnap)[:300])
check("Qwen：不在 tmux 里只读、说明原因；在 tmux 里给确认按钮（两者只会有一个）",
      (qsnap[0]["readOnly"] and "tmux" in (qsnap[0].get("readOnlyReason") or "") and "pendingOptions" not in qsnap[0])
      or (not qsnap[0]["readOnly"] and qsnap[0].get("readOnlyReason") is None and len(qsnap[0].get("pendingOptions") or []) == 3), str(qsnap)[:400])
qitems = [i for line, entry in enumerate(open(os.path.join(QCHATS, "q-1.jsonl"))) for i in qwen.normalize(line, json.loads(entry))]
check("Qwen：对话记录规整成统一格式（user / thinking / text / tool）", [(i["t"], i.get("name")) for i in qitems]
      == [("user", None), ("thinking", None), ("text", None), ("tool", "Bash")] and qitems[-1]["input"].get("command") == "npm test", str(qitems)[:300])
del os.environ["QWEN_HOME"]

print("\n== Kimi Code 插件（plugins/kimi-code：wire.jsonl 事件流 + tmux；单独下发）")
KHOME = os.path.join(ROOT, "kimi")
KDIR = os.path.join(KHOME, "sessions", "wd_proj_0123456789ab", "session_k-1")
KWIRE = os.path.join(KDIR, "agents", "main", "wire.jsonl")
os.makedirs(os.path.dirname(KWIRE))
os.makedirs(os.path.join(KHOME, "locks", "sessions"))
with open(os.path.join(KHOME, "session_index.jsonl"), "w") as handle:
    handle.write(json.dumps({"sessionId": "session_k-1", "sessionDir": KDIR, "workDir": "/tmp/kimi-proj"}) + "\n")
with open(os.path.join(KDIR, "state.json"), "w") as handle:
    json.dump({"id": "session_k-1", "cwd": "/tmp/kimi-proj", "title": "跑测试", "createdAt": 1, "updatedAt": 2}, handle)
with open(os.path.join(KHOME, "locks", "sessions", "session_k-1.lock"), "w") as handle:   # 一轮进行中才有的锁文件
    json.dump({"pid": os.getpid(), "startedAt": 1, "clientIdentity": "kimi_code_cli"}, handle)


def kwire(*entries):
    with open(KWIRE, "a") as handle:
        for entry in entries:
            handle.write(json.dumps(dict({"agentId": "main", "time": 1793806576000}, **entry), ensure_ascii=False) + "\n")


def kloop(event):
    return {"type": "context.append_loop_event", "event": event}


kwire({"type": "turn.prompt", "input": [{"type": "text", "text": "跑一下测试"}], "origin": {"kind": "user"}},
      {"type": "llm.request", "model": "kimi-k3"},
      {"type": "usage.record", "model": "k3", "usage": {"inputOther": 100, "output": 20, "inputCacheRead": 50, "inputCacheCreation": 5}},
      kloop({"type": "content.part", "uuid": "u1", "part": {"type": "think", "think": "想一想"}}),
      kloop({"type": "content.part", "uuid": "u2", "part": {"type": "text", "text": "好的，先跑测试。"}}),
      {"type": "interaction.request", "id": "approval_1", "kind": "approval", "toolCallId": "kc1",
       "request": {"toolName": "Bash", "display": {"kind": "command", "command": "npm test"}}})
os.environ["KIMI_CODE_HOME"] = KHOME
kimi = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "kimi-code")
ksnap = W.AgentPlugins([], external=[kimi], off=()).sessions()
check("Kimi：锁文件认出开着的会话、等审批（interaction.request）、标题取 state.json", len(ksnap) == 1 and ksnap[0]["sessionId"] == "session_k-1"
      and ksnap[0]["activity"] == "waiting" and ksnap[0]["pendingTool"] == "Bash" and ksnap[0]["pendingId"] == "kc1"
      and ksnap[0]["title"] == "跑测试" and ksnap[0]["agent"] == "kimi-code", str(ksnap)[:300])
check("Kimi：不在 tmux 里只读；在 tmux 里给 拒绝 3 / 允许 1 / 本会话 2",
      (ksnap[0]["readOnly"] and "tmux" in (ksnap[0].get("readOnlyReason") or ""))
      or [o["key"] for o in ksnap[0].get("pendingOptions") or []] == ["3", "1", "2"], str(ksnap)[:400])
kwire({"type": "interaction.resolved", "id": "approval_1", "response": {"decision": "approved"}},
      kloop({"type": "tool.call", "toolCallId": "kc1", "name": "Bash", "args": {"command": "npm test"}}),
      kloop({"type": "tool.result", "toolCallId": "kc1", "result": {"output": "ok\n"}}),
      kloop({"type": "tool.call", "toolCallId": "kc2", "name": "Edit", "args": {"path": "/tmp/kimi-proj/a.py", "old_string": "a", "new_string": "b"}}),
      kloop({"type": "tool.result", "toolCallId": "kc2", "result": {"output": "", "isError": True}}),
      {"type": "turn.ended", "reason": "completed"},
      {"type": "turn.prompt", "input": [{"type": "text", "text": "再来"}], "origin": {"kind": "user"}},
      {"type": "turn.ended", "reason": "cancelled"})
knorm = kimi.normalizer_for(KWIRE)
kitems = [i for line, entry in enumerate(open(KWIRE)) for i in knorm(line, json.loads(entry))]
check("Kimi：记录规整（审批时出工具项、批准后的 tool.call 不重复；path → file_path；中断出提示）",
      [(i["t"], i.get("name")) for i in kitems] == [("user", None), ("thinking", None), ("text", None), ("tool", "Bash"), ("result", None),
                                                    ("tool", "Edit"), ("result", None), ("user", None), ("event", None)]
      and kitems[5]["input"].get("file_path") == "/tmp/kimi-proj/a.py" and kitems[6]["isError"] and kitems[-1]["text"] == "已中断", str(kitems)[:500])
ksnap = W.AgentPlugins([], external=[kimi], off=()).sessions()
check("Kimi：答完、这一轮被中断后是空闲", ksnap and ksnap[0]["activity"] == "idle" and not ksnap[0]["pendingTool"], str(ksnap)[:300])
kuse = kimi.usage(0)
check("Kimi：token 用量取 usage.record（模型名取 llm.request 的，不记花费）", len(kuse) == 1 and kuse[0]["model"] == "kimi-k3"
      and (kuse[0]["input"], kuse[0]["output"], kuse[0]["cacheRead"], kuse[0]["cacheWrite"]) == (100, 20, 50, 5) and kuse[0]["cost"] is None, kuse)
klim = kimi.parse_limits({"usages": {"limit_5h": {"used_ratio": 0.42, "reset_time": "2026-11-04T20:00:00Z"}, "limit_7d": {"used_ratio": "0.61"}},
                          "boosterWallet": {"balance": {"type": "BOOSTER", "amount": 5000000000, "amountLeft": 1852000000},
                                            "monthlyUsed": {"priceInCents": 1, "currency": "CNY"}}})
check("Kimi：额度接口 /usages 换成 5 小时、本周和加油包余额", [(w["kind"], w["percent"]) for w in klim["windows"]] == [("five_hour", 42.0), ("seven_day", 61.0)]
      and klim["balances"] == [{"currency": "CNY", "amount": "18.52", "kind": "main"}], klim)
check("Kimi：额度默认不查（单项开关没开）", kimi.limits() is None)

# 2.8 起：记录里没有 llm.request，模型名在 turn.ended 的 replyModel；VS Code 扩展（0.6 起 SDK 跑在扩展进程里）锁文件 clientIdentity=kimi_code_vscode
K2DIR = os.path.join(KHOME, "sessions", "wd_proj_0123456789ab", "session_k-2")
K2WIRE = os.path.join(K2DIR, "agents", "main", "wire.jsonl")
os.makedirs(os.path.dirname(K2WIRE))
with open(os.path.join(KHOME, "session_index.jsonl"), "a") as handle:
    handle.write(json.dumps({"sessionId": "session_k-2", "sessionDir": K2DIR, "workDir": "/tmp/kimi-proj"}) + "\n")
with open(os.path.join(K2DIR, "state.json"), "w") as handle:
    json.dump({"id": "session_k-2", "cwd": "/tmp/kimi-proj", "title": "VS Code 里问", "createdAt": 1, "updatedAt": 2}, handle)
with open(os.path.join(KHOME, "locks", "sessions", "session_k-2.lock"), "w") as handle:
    json.dump({"pid": os.getpid(), "startedAt": 1, "clientIdentity": "kimi_code_vscode", "clientDisplayName": "Kimi Code for VS Code"}, handle)
with open(K2WIRE, "w") as handle:
    for entry in ({"type": "profile.bind", "modelAlias": "k3"},
                  {"type": "turn.prompt", "input": [{"type": "text", "text": "你好"}], "origin": {"kind": "user"}},
                  {"type": "usage.record", "model": "k3", "usage": {"inputOther": 10, "output": 2}},
                  {"type": "turn.ended", "reason": "completed", "replyModel": {"provider": "kimi", "model": "kimi-k3"}}):
        handle.write(json.dumps(dict({"agentId": "main", "time": 1793806576000}, **entry), ensure_ascii=False) + "\n")
k2 = next((s for s in W.AgentPlugins([], external=[kimi], off=()).sessions() if s["sessionId"] == "session_k-2"), None)
check("Kimi 2.8：没有 llm.request 时模型名取 turn.ended 的 replyModel", k2 is not None and k2["model"] == "kimi-k3", str(k2)[:300])
check("Kimi VS Code 扩展：锁文件认出会话、入口记成 kimi-vscode、只读提示说明是 VS Code 扩展",
      k2 is not None and k2["entrypoint"] == "kimi-vscode" and k2["readOnly"] and "VS Code" in (k2.get("readOnlyReason") or ""), str(k2)[:400])
os.remove(os.path.join(KHOME, "locks", "sessions", "session_k-2.lock"))
# VS Code 的 Kimi 面板空闲时不持锁：配套扩展的心跳 + state.json 的 VS Code 标记认出「面板里当前那个对话」，可以发消息、不能确认
with open(os.path.join(K2DIR, "state.json"), "w") as handle:
    json.dump({"id": "session_k-2", "cwd": "/tmp/kimi-proj", "title": "VS Code 里问", "createdAt": 1, "updatedAt": 2000,
               "custom": {"vscode_legacy_approval": {"yolo": False}}}, handle)
KBOX = os.path.join(W.DATA_DIR, "kimi-code", "vscode")
os.makedirs(KBOX, exist_ok=True)
with open(os.path.join(KBOX, "win-%d.json" % os.getppid()), "w") as handle:   # 另一个进程号：VS Code 的扩展进程
    json.dump({"pid": os.getppid(), "ts": int(time.time() * 1000), "started": 1000, "folders": ["/tmp/kimi-proj"], "kimi": True,
               "remote": None, "ctrlEnter": False}, handle)
kplug = W.AgentPlugins([], external=[kimi], off=())
k3 = next((s for s in kplug.sessions() if s["sessionId"] == "session_k-2"), None)
check("Kimi VS Code 面板：空闲时靠配套扩展心跳认出当前对话，可发消息", k3 is not None and k3["entrypoint"] == "kimi-vscode" and not k3["readOnly"]
      and "鼠标" in (k3.get("readOnlyReason") or ""), str(k3)[:400])
check("Kimi VS Code 面板：不用终端命令关闭", k3 and "close" not in k3.get("caps", []))
kimi.host_ui = ("keys",)
kres = kimi.send("session_k-2", "手机上的话", [])
check("Kimi VS Code 面板：发消息回动作单（切 VS Code 窗口 → 填字 → 粘贴 → 回车）",
      isinstance(kres, dict) and [a.get("do") for a in kres["ui"]] == ["focus", "plugin", "key", "key"]
      and kres["ui"][0] == {"do": "focus", "app": "vscode", "folder": "/tmp/kimi-proj"} and kres["ui"][2]["name"] == "paste"
      and kres["ui"][3]["name"] == "enter", str(kres))
try:
    kimi.key("session_k-2", "1")
    kerr = None
except RuntimeError as exc:
    kerr = str(exc)
check("Kimi VS Code 面板：确认、中断说明要在电脑上点", kerr is not None and "电脑上" in kerr, kerr)
with open(os.path.join(K2DIR, "state.json"), "w") as handle:   # 本窗口启动前的对话（VS Code 重启后面板是新对话）：不算开着的
    json.dump({"id": "session_k-2", "cwd": "/tmp/kimi-proj", "title": "VS Code 里问", "createdAt": 1, "updatedAt": 500,
               "custom": {"vscode_legacy_approval": {"yolo": False}}}, handle)
check("Kimi VS Code 面板：本窗口启动前的对话不算面板里当前那个", not any(s["sessionId"] == "session_k-2" for s in kplug.sessions()))
os.remove(os.path.join(KBOX, "win-%d.json" % os.getppid()))
del os.environ["KIMI_CODE_HOME"]

print("\n== Hermes 插件（plugins/hermes：state.db + tmux；单独下发）")
HHOME = os.path.join(ROOT, "hermes")
os.makedirs(HHOME)
hdb = sqlite3.connect(os.path.join(HHOME, "state.db"))
hdb.executescript("""
create table sessions (id text primary key, source text, cwd text, model text, title text, started_at real, ended_at real);
create table messages (id integer primary key autoincrement, session_id text, role text, content text, tool_call_id text,
  tool_calls text, tool_name text, timestamp real, reasoning text, reasoning_content text, active integer default 1);
create table session_model_usage (session_id text, model text, billing_provider text default '', billing_base_url text default '',
  billing_mode text default '', task text default '', api_call_count integer, input_tokens integer, output_tokens integer,
  cache_read_tokens integer, cache_write_tokens integer, estimated_cost_usd real, actual_cost_usd real, cost_status text, last_seen real);
""")
hdb.execute("insert into sessions values ('h-1', 'cli', '/tmp/h-proj', 'hermes-4', '测试会话', 1793800000, null)")


def hcall(cid, name, args):
    return json.dumps([{"id": cid, "type": "function", "function": {"name": name, "arguments": json.dumps(args, ensure_ascii=False)}}])


for row in (("user", "跑一下测试", None, None, None), ("assistant", "", None, hcall("hc1", "terminal", {"command": "npm test"}), None),
            ("tool", '{"output": "ok", "exit_code": 0, "error": null}', "hc1", None, "terminal"),
            ("assistant", "", None, hcall("hc2", "clarify", {"question": "选哪个", "choices": ["甲", "乙"]}), None),
            ("tool", '{"question": "选哪个", "user_response": "乙"}', None, None, "clarify"),   # clarify 的结果不带 tool_call_id
            ("assistant", "改好了", None, None, None)):
    hdb.execute("insert into messages (session_id, role, content, tool_call_id, tool_calls, tool_name, timestamp) values ('h-1', ?, ?, ?, ?, ?, 1793800001)", row)
hdb.execute("insert into session_model_usage (session_id, model, api_call_count, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, "
            "estimated_cost_usd, actual_cost_usd, cost_status, last_seen) values ('h-1', 'hermes-4', 3, 300, 60, 10, 0, 0.02, 0, 'estimated', 1793800002)")
hdb.commit()
os.environ["HERMES_HOME"] = HHOME
hermes = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "hermes")
hitems, hmore = hermes.history("h-1", None, 100)
check("Hermes：记录规整（terminal → Bash、clarify → 提问卡片、结果按顺序配上没 id 的 clarify）",
      [(i["t"], i.get("name")) for i in hitems] == [("user", None), ("tool", "Bash"), ("result", None), ("tool", "AskUserQuestion"),
                                                    ("result", None), ("text", None)]
      and hitems[4]["toolId"] == "hc2" and hitems[3]["input"]["questions"][0]["options"][1]["label"] == "乙" and not hmore, str(hitems)[:500])
older, more = hermes.history("h-1", hitems[3]["id"].split(".")[0], 4)
check("Hermes：往上翻历史（before 是消息 id）", [i["t"] for i in older] == ["tool", "result"] and more, str(older)[:300])
huse = hermes.usage(0)
check("Hermes：用量按累计值记账（花费取 Hermes 自己估的）", len(huse) == 1 and huse[0]["input"] == 300 and huse[0]["requests"] == 3
      and abs(huse[0]["cost"] - 0.02) < 1e-9, huse)
hdb.execute("update session_model_usage set input_tokens = 500, output_tokens = 90, api_call_count = 5, estimated_cost_usd = 0.03, last_seen = 1793803600")
hdb.commit()
huse = hermes.usage(0)
check("Hermes：累计值涨了只记增长的部分", len(huse) == 2 and (huse[1]["input"], huse[1]["output"], huse[1]["requests"]) == (200, 30, 2)
      and abs(huse[1]["cost"] - 0.01) < 1e-9, huse)
check("Hermes：没有 hermes 进程就没有开着的会话", hermes.sessions() == [])
# 0.23：官方启动器是 python -I -c "…run_module('hermes_cli.main'…)"，会话 id local-…、source local，profile 有自己的库，clarify 改成 questions 列表
os.makedirs(os.path.join(HHOME, "profiles", "work"))
pdb = sqlite3.connect(os.path.join(HHOME, "profiles", "work", "state.db"))
pdb.executescript(hdb.execute("select group_concat(sql, ';') from sqlite_master where type = 'table' and name not like 'sqlite_%'").fetchone()[0])
H23 = "local-" + "3ef115ae" * 8
pdb.execute("insert into sessions values (?, 'local', ?, 'fake-model', '新版会话', 1795399550, null)", (H23, os.getcwd()))
pdb.execute("insert into messages (session_id, role, content, tool_call_id, tool_calls, tool_name, timestamp) values (?, 'assistant', '', null, ?, null, 1795399551)",
            (H23, hcall("hq", "clarify", {"questions": [{"question": "选哪个", "choices": ["继续", "取消"]}]})))
pdb.commit()
real_list = getattr(W, "process_list", None)
H23_CMD = ("/Users/x/.hermes/runtime/python/bin/python3.14 -I -c import os, sys, runpy; sys.path.insert(0, '/Users/x/.hermes/hermes-agent'); "
           "import hermes_bootstrap; runpy.run_module('hermes_cli.main', run_name='__main__', alter_sys=True)")
W.process_list = lambda: [{"pid": os.getpid(), "cmd": H23_CMD},
                          {"pid": os.getppid(), "cmd": "/Users/x/.hermes/runtime/python/bin/python3.14 -m hermes_cli.main --profile default gateway run --quiet"}]
# 插件拿到的是载入时全局名字的副本：先换 process_list 再载入一份
hermes23 = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "hermes")
h23snap = hermes23.sessions()
check("Hermes 0.23：认出新启动器的进程（不认网关子进程）、source local 的会话、profile 里的库",
      [s["sessionId"] for s in h23snap] == [H23] and h23snap[0]["title"] == "新版会话", h23snap)
hq, _ = hermes23.history(H23, None, 10)
check("Hermes 0.23：clarify 的 questions 列表 → 提问卡片的选项", hq and hq[0]["input"]["questions"][0]["options"][1]["label"] == "取消", hq)
# 自检：hermes 在跑却认不出会话（这里是一个工作目录下没有会话的进程），过了宽限期提示一次，带 Hermes 版本（install-stamp.json）
STAMP_ROOT = os.path.join(ROOT, "hermes-src")
os.makedirs(STAMP_ROOT)
with open(os.path.join(STAMP_ROOT, "install-stamp.json"), "w") as handle:
    json.dump({"displayVersion": "9.9.9", "baseVersion": "9.9.9"}, handle)
W.process_list = lambda: [{"pid": 1, "cmd": H23_CMD.replace("/Users/x/.hermes/hermes-agent", STAMP_ROOT)}]
emitted, real_emit = [], W.emit
W.emit = lambda obj: emitted.append(obj)
hermes_sc = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "hermes")
hermes_sc.sessions()
check("Hermes 自检：刚发现认不出的进程先不提示（有宽限期）", hermes_sc.unmatched and not emitted, (hermes_sc.unmatched, emitted))
hermes_sc.unmatched_since -= 999
hermes_sc.sessions()
hermes_sc.unmatched_since -= 999
hermes_sc.sessions()
check("Hermes 自检：一直认不出就经 plugin_error 提示一次，带 Hermes 版本，不重复",
      len(emitted) == 1 and emitted[0]["event"] == "plugin_error" and "9.9.9" in emitted[0]["error"] and "agentVersion=9.9.9" in emitted[0]["trace"], emitted)
# 下载 / 安装 hermes-agent 的进程（git 的 remote-https 参数是以 hermes-agent 结尾的网址）不是 Hermes（12-08 宿主机装 1.0 时误报出错）
W.process_list = lambda: [
    {"pid": 1, "cmd": "/usr/lib/git-core/git remote-https https://github.com/NousResearch/hermes-agent https://github.com/NousResearch/hermes-agent"},
    {"pid": 2, "cmd": "/usr/lib/git-core/git-remote-https https://github.com/NousResearch/hermes-agent https://github.com/NousResearch/hermes-agent"},
    {"pid": 3, "cmd": "/home/x/.local/bin/uv pip install -q hermes-agent @ git+https://github.com/NousResearch/hermes-agent@v1.0.0"},
    {"pid": 4, "cmd": "vim /home/x/notes/hermes"}]
emitted.clear()
hermes_git = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "hermes")
hermes_git.sessions()
hermes_git.unmatched_since = (hermes_git.unmatched_since or 0) - 999
hermes_git.sessions()
check("Hermes：git / uv 下载 hermes-agent、编辑器打开名叫 hermes 的文件，都不当成 Hermes 进程、不报出错",
      not hermes_git.unmatched and not emitted, (hermes_git.unmatched, emitted))
W.emit = real_emit
if real_list:
    W.process_list = real_list
else:
    del W.process_list
pdb.close()
hdb.close()
del os.environ["HERMES_HOME"]

print("\n== Grok Build 插件（plugins/grok：updates.jsonl + events.jsonl + tmux；单独下发）")
GHOME = os.path.join(ROOT, "grok")
GDIR = os.path.join(GHOME, "sessions", "%2Ftmp%2Fgrok-proj", "01a1a753-0000-7000-8000-000000000001")
os.makedirs(GDIR)
with open(os.path.join(GDIR, "summary.json"), "w") as handle:
    json.dump({"info": {"cwd": "/tmp/grok-proj"}, "generated_title": "跑测试", "current_model_id": "grok-4.5"}, handle)


def gupdate(kind, ms=1793808600000, **fields):
    return {"timestamp": ms // 1000, "method": "session/update",
            "params": {"sessionId": "g-1", "update": dict(fields, sessionUpdate=kind), "_meta": {"agentTimestampMs": ms}}}


GUPD = [gupdate("user_message_chunk", content={"type": "text", "text": "跑一下测试"}),
        gupdate("agent_thought_chunk", content={"type": "text", "text": "想一想"}),
        gupdate("agent_message_chunk", content={"type": "text", "text": "好的"}),
        gupdate("tool_call", toolCallId="g1", title="run_terminal_command", rawInput={"command": "npm test"},
                _meta={"x.ai/tool": {"name": "run_terminal_command"}}),
        gupdate("tool_call_update", toolCallId="g1", status="completed", content=[{"type": "content", "content": {"type": "text", "text": "ok"}}]),
        gupdate("tool_call", toolCallId="g2", title="read_file", rawInput={"target_file": "/tmp/grok-proj/a.py"}),
        gupdate("tool_call_update", toolCallId="g2", status="failed", content=[{"type": "content", "content": {"type": "text", "text": "没有这个文件"}}]),
        gupdate("plan", entries=[{"content": "改文件", "status": "in_progress"}]),
        {"timestamp": 1793808601, "method": "_x.ai/session/update", "params": {"update": {"sessionUpdate": "turn_completed", "stop_reason": "end_turn",
         "usage": {"modelUsage": {"grok-4.5": {"inputTokens": 100, "outputTokens": 20, "cachedReadTokens": 30, "cacheCreationTokens": 0, "modelCalls": 2}}}}}},
        {"timestamp": 1793808602, "method": "_x.ai/session/update", "params": {"update": {"sessionUpdate": "turn_completed", "stop_reason": "cancelled"}}}]
with open(os.path.join(GDIR, "updates.jsonl"), "w") as handle:
    for entry in GUPD:
        handle.write(json.dumps(entry, ensure_ascii=False) + "\n")
os.environ["GROK_HOME"] = GHOME
grok = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "grok")
gitems = [i for line, entry in enumerate(GUPD) for i in grok.normalize(line, entry)]
check("Grok：记录规整（工具名、target_file → file_path、失败的结果、计划 → 任务清单、被拒 / 中断出提示）",
      [(i["t"], i.get("name")) for i in gitems] == [("user", None), ("thinking", None), ("text", None), ("tool", "Bash"), ("result", None),
                                                    ("tool", "Read"), ("result", None), ("tool", "TodoWrite"), ("result", None), ("event", None)]
      and gitems[5]["input"].get("file_path") == "/tmp/grok-proj/a.py" and gitems[6]["isError"]
      and gitems[7]["input"]["todos"][0]["content"] == "改文件", str(gitems)[:500])
guse = grok.usage(0)
check("Grok：token 用量按 turn_completed 的 modelUsage，输入减掉读缓存（Grok 的 inputTokens 含缓存）", len(guse) == 1
      and (guse[0]["model"], guse[0]["input"], guse[0]["output"], guse[0]["cacheRead"], guse[0]["requests"]) == ("grok-4.5", 70, 20, 30, 2), guse)
check("Grok：没有 grok 进程就没有开着的会话", grok.sessions() == [])
# 2.0（unified 通道，agent-host）：agent-host/sessions/<id>/session.sqlite，消息按内容 sha256 存 blob，根 blob 字段 1 按顺序列哈希；
# 等确认 / 等回答时那次调用嵌在更新的状态 blob 里（字段 4 的 JSON），还没单独存（12-08 对 2.0.15 实测）
import hashlib as _gh, sqlite3 as _gsql
UDIR = os.path.join(GHOME, "agent-host", "sessions", "bd6a36fc-0000-4000-8000-000000000001")
os.makedirs(UDIR, exist_ok=True)
def _gblob(obj): return json.dumps(obj, ensure_ascii=False).encode()
def _gvarint(n):
    out = b""
    while True:
        out += bytes([(n & 0x7F) | (0x80 if n > 0x7F else 0)])
        n >>= 7
        if not n: return out
def _gfield(num, payload): return bytes([num << 3 | 2]) + _gvarint(len(payload)) + payload
umsgs = [{"role": "system", "content": "sys"},
         {"role": "user", "content": "<user_info>\nOS Version: darwin\n</user_info>"},
         {"role": "user", "content": [{"type": "text", "text": "<user_query>\n跑一下测试\n</user_query>"}]},
         {"role": "assistant", "content": [{"type": "reasoning", "text": "想一想"}, {"type": "tool-call", "toolCallId": "c1", "toolName": "Shell", "args": {"command": "make test"}}], "id": "msg-1"},
         {"role": "tool", "content": [{"type": "tool-result", "toolCallId": "c1", "toolName": "Shell", "result": "exit: 0\nok\n"}]},
         {"role": "assistant", "content": [{"type": "text", "text": "测试都过了"}], "id": "msg-2"}]
ublobs = [_gblob(m) for m in umsgs]
uhash = [_gh.sha256(b).digest() for b in ublobs]
root = b"".join(_gfield(1, h) for h in uhash) + bytes([0x2a, 0])
asking = {"role": "assistant", "content": [{"type": "tool-call", "toolCallId": "c2", "toolName": "AskQuestion",
          "args": {"questions": [{"id": "q1", "prompt": "选哪个", "options": [{"id": "a", "label": "甲"}, {"id": "b", "label": "乙"}]}]}}]}
state = root + _gfield(4, _gblob(asking))   # 更新的状态：以根为前缀、嵌着进行中的调用
db = _gsql.connect(os.path.join(UDIR, "session.sqlite"))
db.execute("create table ItemTable (key text unique on conflict replace, value blob)")
db.execute("create table cursorDiskKV (key text unique on conflict replace, value blob)")
rid = _gh.sha256(root).hexdigest()
db.execute("insert into ItemTable values (?, ?)", ("agentHost:sessionManifest", json.dumps({"latestRootBlobIdHex": rid})))
for b in ublobs + [root, state]:
    db.execute("insert into cursorDiskKV values (?, ?)", ("agentKv:blob:" + _gh.sha256(b).hexdigest(), b))
db.commit(); db.close()
with open(os.path.join(UDIR, "meta.json"), "w") as handle:
    json.dump({"sessionId": os.path.basename(UDIR), "title": "跑测试", "workspacePaths": ["/tmp/grok-proj"], "latestRootBlobIdHex": rid}, handle)
with open(os.path.join(UDIR, "usage.json"), "w") as handle:
    json.dump({"sessionId": os.path.basename(UDIR), "turns": [{"endedAt": "2026-12-08T11:11:09.118221+00:00", "modelUsage": {
        "grok-5": {"inputTokens": 200, "outputTokens": 40, "cachedReadTokens": 50, "cacheCreationTokens": 0, "modelCalls": 2}}}]}, handle)
umsg = grok.unified_messages(UDIR)
check("Grok 2.0：按根 blob 的顺序读出消息，进行中嵌在状态里的那条调用也读到（系统提示不算）",
      [m.get("role") for _, m in umsg] == ["user", "user", "assistant", "tool", "assistant", "assistant"]
      and umsg[-1][1]["content"][0]["toolName"] == "AskQuestion", [m.get("role") for _, m in umsg])
uitems = [i for n, (h, m) in enumerate(umsg) for i in grok.normalize(n, {"kl": "grok-unified", "h": h, "ts": 1, "message": m})]
check("Grok 2.0：规整（环境说明不算用户的话、<user_query> 取正文、Shell → Bash、AskQuestion 换成客户端的提问格式）",
      [i["t"] for i in uitems] == ["user", "thinking", "tool", "result", "text", "tool"]
      and uitems[0]["text"] == "跑一下测试" and uitems[2]["name"] == "Bash" and uitems[2]["input"] == {"command": "make test"}
      and uitems[5]["name"] == "AskUserQuestion" and uitems[5]["input"]["questions"][0]["question"] == "选哪个"
      and [o["label"] for o in uitems[5]["input"]["questions"][0]["options"]] == ["甲", "乙"], uitems)
# 2.0 的确认框有两种、编号不同（12-08 Win11 实测：写死 3 = 允许时，在 auto-review 拦下的框上按成了拒绝）：按屏幕上的实际数字按
box_agent = ("  ┃  ›  Allow `rm`?\n  ┃  1 (○) Always allow: rm -f /x/zz\n  ┃  3 (●) Yes, proceed\n"
             "  ┃  4 (○) No, reject (type to add feedback)\n  ┃  5 (○) Never allow: rm -f\n"
             "  ┃    (○) Yes, and don't ask again for anything (always-approve mode)")
box_review = ("Allow `echo`? … Auto-review blocked this action.\n 2 (•) Yes, proceed\n 3 (○) No, reject (type to add feedback)\n"
              " 4 (○) Never allow: echo\n   (○) Yes, and don't ask again for anything (always-approve mode)")
check("Grok 2.0：逐条询问的确认框按实际编号认（1 总是允许 / 3 允许 / 4 拒绝）",
      grok.approval_menu(box_agent) == {"allow": "3", "reject": "4", "always": "1"}, grok.approval_menu(box_agent))
check("Grok 2.0：auto-review 拦下的确认框编号不同（2 允许 / 3 拒绝），没编号的「总是允许」不算",
      grok.approval_menu(box_review) == {"allow": "2", "reject": "3", "always": None}, grok.approval_menu(box_review))
grok.unified.add("grok-box"); grok.menus["grok-box"] = grok.approval_menu(box_review)
check("Grok 2.0：框上没有「总是允许」时不给这个按钮",
      [o["key"] for o in grok.pending_options({"sessionId": "grok-box", "pendingTool": "Bash"})] == ["4", "1"],
      grok.pending_options({"sessionId": "grok-box", "pendingTool": "Bash"}))
grok.menus["grok-box"] = grok.approval_menu(box_agent)
check("Grok 2.0：框上有「总是允许」时三个按钮都给",
      [o["key"] for o in grok.pending_options({"sessionId": "grok-box", "pendingTool": "Bash"})] == ["4", "1", "2"])
# 旧通道实测：第 1 项是全局自动批准，2 允许、3 拒绝、4 永不允许。按钮编号与终端编号不能混用。
box_legacy = ("┃  1 (○) Yes, and don't ask again for anything (always-approve mode)\n"
              "┃  2 (●) Yes, proceed\n┃  3 (○) No, reject (type to add feedback)\n┃  4 (○) Never allow: echo")
with mock.patch.dict(sys.modules, {W.__name__: W}), mock.patch.object(W, "term_screen", return_value=box_legacy) as shown, \
        mock.patch.object(W, "tmux_send") as sent:
    menu_test = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "grok")
    menu_test.menus["old"] = menu_test.approval_menu(box_legacy)
    check("Grok 旧通道：没有单条放行选项时隐藏总是允许",
          [o["key"] for o in menu_test.pending_options({"sessionId": "old", "pendingTool": "Bash"})] == ["4", "3"])
    with mock.patch.object(menu_test, "_pid", return_value=(42, "pane")):
        menu_test.key("old", "3")
        menu_test.key("old", "4")
        check("Grok 旧通道：允许和拒绝按当前菜单发送 2 和 3",
              sent.call_args_list == [mock.call(42, "", ["2"], False), mock.call(42, "", ["3"], False)])
        sent.reset_mock()
        for button, text in [("2", box_legacy), ("3", "ready")]:
            shown.return_value = text
            try:
                menu_test.key("old", button)
                blocked = False
            except RuntimeError:
                blocked = True
            check("Grok 旧通道：选项不存在或确认已结束就不发送 " + button, blocked and not sent.called)
        shown.return_value = box_agent
        menu_test.key("old", "3")
        menu_test.key("old", "2")
        check("Grok 旧通道：菜单变化后按新编号选择允许和总是允许",
              sent.call_args_list == [mock.call(42, "", ["3"], False), mock.call(42, "", ["1"], False)])
guse2 = [r for r in grok.usage(0) if r.get("model") == "grok-5"]
check("Grok 2.0：用量按 usage.json 每轮的 modelUsage，输入减掉读缓存", len(guse2) == 1
      and (guse2[0]["input"], guse2[0]["output"], guse2[0]["cacheRead"], guse2[0]["requests"]) == (150, 40, 50, 2), guse2)
del os.environ["GROK_HOME"]

print("\n== CodeBuddy / WorkBuddy 插件（plugins/codebuddy：sessions/<pid>.json + projects/*.jsonl + tmux；单独下发）")
CBHOME = os.path.join(ROOT, "codebuddy")
CBCHAT = os.path.join(CBHOME, "projects", "tmp-cb-proj", "cb-1.jsonl")
os.makedirs(os.path.dirname(CBCHAT))
os.makedirs(os.path.join(CBHOME, "sessions"))
with open(os.path.join(CBHOME, "sessions", "%d.json" % os.getpid()), "w") as handle:
    json.dump({"pid": os.getpid(), "sessionId": "cb-1", "cwd": "/tmp/cb-proj", "startedAt": 1, "kind": "interactive", "version": "2.179.3"}, handle)
CBLINES = [
    {"id": "u1", "timestamp": 1793822555000, "type": "message", "role": "user", "content": [{"type": "input_text", "text": "跑一下测试"}]},
    {"id": "a1", "timestamp": 1793822555100, "type": "message", "role": "assistant", "content": [{"type": "output_text", "text": "好的"}],
     "providerData": {"messageId": "m1", "requestModelName": "Auto", "usage": {"inputTokens": 100, "outputTokens": 20, "inputTokensDetails": [{"cached_tokens": 30}]}}},
    {"id": "f1", "timestamp": 1793822555200, "type": "function_call", "callId": "c1", "name": "Bash", "arguments": "{\"command\": \"npm test\"}",
     "providerData": {"messageId": "m1", "usage": {"inputTokens": 100, "outputTokens": 20, "inputTokensDetails": [{"cached_tokens": 30}]}}},
    {"id": "ai", "timestamp": 1793822555300, "type": "ai-title", "aiTitle": "跑测试"}]
with open(CBCHAT, "w") as handle:
    for entry in CBLINES:
        handle.write(json.dumps(entry, ensure_ascii=False) + "\n")
os.environ["CODEBUDDY_CONFIG_DIR"] = CBHOME
# 插件除了环境变量指的目录，还会看 ~/.codebuddy、~/.workbuddy：别读到这台机器上真装的 CodeBuddy / WorkBuddy 的记录（插件载入时拷一份 HOME，所以载入前换）
real_home, W.HOME = W.HOME, ROOT
cb = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "codebuddy")
cbsnap = W.AgentPlugins([], external=[cb], off=()).sessions()
check("CodeBuddy：sessions/<pid>.json 认出开着的会话、标题取 ai-title、有没结果的工具调用算忙", len(cbsnap) == 1
      and cbsnap[0]["sessionId"] == "cb-1" and cbsnap[0]["title"] == "跑测试" and cbsnap[0]["activity"] in ("busy", "waiting")
      and cbsnap[0]["agent"] == "codebuddy", str(cbsnap)[:300])
with open(CBCHAT, "a") as handle:
    for entry in ({"id": "r1", "timestamp": 1793822556000, "type": "function_call_result", "callId": "c1", "status": "completed",
                   "output": {"type": "text", "text": "ok"}},
                  {"id": "a2", "timestamp": 1793822556100, "type": "message", "role": "assistant", "status": "incomplete",
                   "content": [{"type": "output_text", "text": "Interrupted by user"}]}):
        handle.write(json.dumps(entry, ensure_ascii=False) + "\n")
cbitems = [i for line, entry in enumerate(open(CBCHAT)) for i in cb.normalize(line, json.loads(entry))]
check("CodeBuddy：记录规整（user / text / tool / result / 中断提示）",
      [(i["t"], i.get("name")) for i in cbitems] == [("user", None), ("text", None), ("tool", "Bash"), ("result", None), ("event", None)]
      and cbitems[2]["input"].get("command") == "npm test", str(cbitems)[:400])
cbsnap = W.AgentPlugins([], external=[cb], off=()).sessions()
check("CodeBuddy：被中断后是空闲", cbsnap and cbsnap[0]["activity"] == "idle", str(cbsnap)[:200])
cbuse = cb.usage(0)
check("CodeBuddy：token 同一次请求只算一次（messageId），输入减读缓存", len(cbuse) == 1
      and (cbuse[0]["input"], cbuse[0]["output"], cbuse[0]["cacheRead"], cbuse[0]["requests"]) == (70, 20, 30, 1), cbuse)
del os.environ["CODEBUDDY_CONFIG_DIR"]

# WorkBuddy 桌面版（11-13 用户 Mac 上 WorkBuddy 5.9.3 实测的布局）：任务在 workbuddy.db，sessions/<pid>.json 平时是预热的工作进程
WBHOME = os.path.join(ROOT, "workbuddy")
os.makedirs(os.path.join(WBHOME, "sessions"))
os.makedirs(os.path.join(WBHOME, "projects", "Users-u-WorkBuddy-t1"))
with open(os.path.join(WBHOME, "sessions", "%d.json" % os.getpid()), "w") as handle:
    json.dump({"pid": os.getpid(), "sessionId": "prewarm-wb-pool-1", "cwd": "/", "kind": "prewarm", "startedAt": 1}, handle)
wbnow = int(time.time() * 1000)
wbdb = sqlite3.connect(os.path.join(WBHOME, "workbuddy.db"))
wbdb.executescript("""
create table sessions (id text primary key, cwd text not null, user_id text not null, title text, custom_title text, status text,
  created_at integer, updated_at integer, last_activity_at integer, deleted_at integer, transport text default 'local',
  is_background_automation integer);
""")
for row in (("wb-1", "/Users/u/WorkBuddy/t1", "写周报", None, "working", wbnow - 5000, wbnow, wbnow, None, "local", 0),
            ("wb-2", "/Users/u/WorkBuddy/t2", "旧标题", "我改的标题", "completed", wbnow - 9000, wbnow - 8000, wbnow - 8000, None, "local", 0),
            ("wb-old", "/Users/u/WorkBuddy/t3", "三天前", None, "completed", 1, 2, 2, None, "local", 0),
            ("wb-del", "/Users/u/WorkBuddy/t4", "删掉的", None, "completed", wbnow, wbnow, wbnow, wbnow, "local", 0),
            ("wb-cloud", "/Users/u/WorkBuddy/t5", "云端的", None, "completed", wbnow, wbnow, wbnow, -1, "cloud", 0),
            ("wb-auto", "/Users/u/WorkBuddy/t6", "自动化", None, "completed", wbnow, wbnow, wbnow, None, "local", 1)):
    wbdb.execute("insert into sessions values (?, ?, 'u', ?, ?, ?, ?, ?, ?, ?, ?, ?)", row)
wbdb.commit()
wbdb.close()
with open(os.path.join(WBHOME, "projects", "Users-u-WorkBuddy-t1", "wb-1.jsonl"), "w") as handle:
    for entry in ({"id": "u1", "timestamp": wbnow - 4000, "type": "message", "role": "user", "content": [{"type": "input_text", "text":
                   '<system-reminder data-role="user-context">\n<user_info>OS Version: darwin</user_info>\n</system-reminder>\n<user_query>帮我写本周周报</user_query>'}]},
                  {"id": "a1", "timestamp": wbnow - 3000, "type": "message", "role": "assistant", "content": [{"type": "output_text", "text": "好的，先看看本周的记录"}]}):
        handle.write(json.dumps(entry, ensure_ascii=False) + "\n")
os.environ["WORKBUDDY_HOME"] = WBHOME
wb = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "codebuddy")
wb.desktop_running = lambda: True
wbsnap = {s["sessionId"]: s for s in W.AgentPlugins([], external=[wb], off=()).sessions()}
check("WorkBuddy：预热的工作进程不算会话；桌面版任务按 workbuddy.db 列（最近 24 小时、没删、本机的、不是自动化的）",
      set(wbsnap) == {"wb-1", "wb-2"}, sorted(wbsnap))
wb_send = sys.platform == "darwin"   # 插件的 DESKTOP_SEND：Mac 上桌面版任务能发消息，别的系统只读
check("WorkBuddy：状态 working 算忙，completed 空闲；标题优先用户改的；Mac 上能发消息、别的系统只读并写明桌面版的原因；带对话记录路径",
      wbsnap.get("wb-1", {}).get("activity") == "busy" and wbsnap.get("wb-2", {}).get("activity") == "idle"
      and wbsnap.get("wb-2", {}).get("title") == "我改的标题" and wbsnap["wb-1"]["readOnly"] is (not wb_send)
      and (wb_send or "桌面版" in (wbsnap["wb-1"].get("readOnlyReason") or "")) and (wbsnap["wb-1"].get("transcriptPath") or "").endswith("wb-1.jsonl")
      and wbsnap["wb-1"]["entrypoint"] == "workbuddy-desktop", str(wbsnap)[:500])
wbitems = [i for n, line in enumerate(open(wbsnap["wb-1"]["transcriptPath"])) for i in wb.normalize(n, json.loads(line))]
check("WorkBuddy：用户的话去掉带属性的系统提示块、只留 <user_query> 里的", [(i["t"], i.get("text")) for i in wbitems]
      == [("user", "帮我写本周周报"), ("text", "好的，先看看本周的记录")], wbitems)
try:
    wb.send("wb-1", "你好", [])
    wb_err = ""
except RuntimeError as exc:
    wb_err = str(exc)
check("WorkBuddy 桌面版的任务发消息：这台电脑做不了时报桌面版的原因（不是让人开 tmux）", "WorkBuddy" in wb_err and "tmux" not in wb_err, wb_err)
# Mac 上（电脑端声明能做 open / paste / keys）：回动作单——深链接打开这个任务、粘贴、回车；正在跑的不发；新建任务走 task 深链接
wb_globals = wb.send_desktop.__globals__
wb_globals["DESKTOP_SEND"] = True
wb.host_ui = ("keys", "open", "paste")
wb.busy = set()
wbui = wb.send("wb-2", "接着写", [])
check("WorkBuddy 发消息（Mac）：动作单 = 打开 workbuddy://chat/<任务> → 粘贴 → 回车 → 核对它收到了",
      [a.get("do") for a in wbui.get("ui", [])] == ["open", "paste", "key", "plugin"] and wbui["ui"][0]["url"] == "workbuddy://chat/wb-2"
      and wbui["ui"][0]["app"] == "workbuddy" and wbui["ui"][1]["text"] == "接着写" and wbui["ui"][3]["step"] == "verify:wb-2", wbui)
# 核对这一步：记录里多了一句用户的话 = 收到；没多 = 报没收到（不当成发出去了）
os.environ["WORKBUDDY_HOME"] = WBHOME
wb_chat = os.path.join(WBHOME, "projects", "Users-u-WorkBuddy-t1", "wb-2.jsonl")
with open(wb_chat, "w") as handle:
    handle.write(json.dumps({"id": "u0", "type": "message", "role": "user", "content": [{"type": "input_text", "text": "旧的一句"}]}) + "\n")
wb.sent["wb-2"] = ("接着写", wb.user_count("wb-2"))
threading.Timer(0.8, lambda: open(wb_chat, "a").write(json.dumps({"id": "u1", "type": "message", "role": "user",
                                                                  "content": [{"type": "input_text", "text": "接着写"}]}) + "\n")).start()
check("核对收到：记录里多了这句 → 收到", wb.ui_step("wb-2", "verify:wb-2") == "WorkBuddy 已收到")
wb.busy = {"wb-2"}
try:
    wb.send("wb-2", "接着写", [])
    busy_err = ""
except RuntimeError as exc:
    busy_err = str(exc)
check("WorkBuddy 正在跑这个任务：不发（等它做完）", "正在处理" in busy_err, busy_err)
wb.busy = set()
wb.host_ui = ("keys",)
try:
    wb.send("wb-2", "接着写", [])
    old_err = ""
except RuntimeError as exc:
    old_err = str(exc)
check("电脑端是老版本（不会 open / paste）：不回动作单，报更新", "更新" in old_err, old_err)
wb.host_ui = ("keys", "open", "paste")
wbnew = wb.new_task("workbuddy", ROOT, "写一份周报")
check("WorkBuddy 新建任务：动作单 = 打开 workbuddy://task?action=start&prompt=…&cwd=…（填好）→ 回车",
      [a.get("do") for a in wbnew.get("ui", [])] == ["open", "key"] and wbnew["ui"][0]["url"].startswith("workbuddy://task?action=start&prompt=")
      and "cwd=" in wbnew["ui"][0]["url"] and wbnew["ui"][0].get("fills") is True, wbnew)
wb.desktop_running = lambda: True
check("新任务列表里的 WorkBuddy：插件 id:变体、经界面新建",
      wb.new_task_targets() == [{"variant": "workbuddy", "name": "WorkBuddy"}], wb.new_task_targets())
try:
    wb.new_task("workbuddy", ROOT, "长" * 8001)
    long_err = ""
except RuntimeError as exc:
    long_err = str(exc)
check("WorkBuddy 新建任务超过 8000 字：报错（它的深链接放不下，不悄悄截断）", "8000" in long_err, long_err)
wb_globals["DESKTOP_SEND"] = False
wb.host_ui = ()
# 数据库一时读不了（被锁）：沿用上一次的任务列表，别让手机上的任务一闪就没了
os.environ["WORKBUDDY_HOME"] = WBHOME
wb.desktop_running = lambda: True
first = {s["sessionId"] for s in wb.sessions()}
real_tasks = wb.desktop_tasks
wb.desktop_tasks = lambda home, listed, now: None
second = {s["sessionId"] for s in wb.sessions()}
wb.desktop_tasks = real_tasks
check("WorkBuddy 数据库读不了：沿用上一次的任务列表", first == second == {"wb-1", "wb-2"}, (first, second))
# 判断 WorkBuddy 开着没有：只认程序本体，参数里带 ~/WorkBuddy 目录的进程不算
del wb.desktop_running
# 插件拿到的中台是 create(kl) 时的那个对象（测试里是 globals 的快照），从方法的闭包里取出来换掉它的 process_list
wb_kl = dict(zip(type(wb).desktop_running.__code__.co_freevars, type(wb).desktop_running.__closure__))["kl"].cell_contents
real_plist = wb_kl.process_list
for cmds, want, what in ((["ls /Users/u/WorkBuddy", "codebuddy --add-dir /Users/u/WorkBuddy"], False, "参数里带 WorkBuddy 目录"),
                         (["/Applications/WorkBuddy.app/Contents/MacOS/Electron --remote-debugging-port=1"], True, "Mac 上的程序本体"),
                         (['"C:\\Program Files\\WorkBuddy\\WorkBuddy.exe" --type=renderer'], True, "Windows 上的程序本体")):
    wb_kl.process_list = lambda cmds=cmds: [{"pid": 100 + i, "cmd": c} for i, c in enumerate(cmds)]
    wb._desktop = (0.0, False)
    check("判断 WorkBuddy 开着没有：%s → %s" % (what, "算" if want else "不算"), wb.desktop_running() is want, cmds)
wb_kl.process_list = real_plist
wb.desktop_running = lambda: False
check("WorkBuddy 没开着：桌面版任务不列（进历史）", not [s for s in W.AgentPlugins([], external=[wb], off=()).sessions()
                                                    if s["sessionId"].startswith("wb-")])
del os.environ["WORKBUDDY_HOME"]
W.HOME = real_home

print("\n== ZCode 插件（plugins/zcode：~/.zcode/cli/db/db.sqlite，只读；单独下发）")
ZHOME = os.path.join(ROOT, "zcode")
os.makedirs(os.path.join(ZHOME, "cli", "db"))
zdb = sqlite3.connect(os.path.join(ZHOME, "cli", "db", "db.sqlite"))
zdb.executescript("""
create table session (id text primary key, parent_id text, directory text, title text, version text, time_created integer,
  time_updated integer, time_archived integer, time_deleted integer);
create table message (id text primary key, session_id text, time_created integer, time_updated integer, data text, sequence integer);
create table part (id text primary key, message_id text, session_id text, time_created integer, time_updated integer, data text, sequence integer);
create table model_usage (id integer primary key, session_id text, model_id text, started_at integer, input_tokens integer,
  output_tokens integer, cache_read_input_tokens integer, cache_creation_input_tokens integer);
""")
zdb.execute("insert into session values ('sess_1', null, '/tmp/z-proj', '跑测试', '3.17.2', 1000, 2000, null, null)")
for mid, ts, data in (("m1", 1000, {"role": "user", "time": {"created": 1000}}),
                      ("m2", 1001, {"role": "user", "time": {"created": 1001}, "metadata": {"visibility": "model-only"}}),
                      ("m3", 1002, {"role": "assistant", "time": {"created": 1002, "completed": 1003}, "modelId": "glm-5.3"})):
    zdb.execute("insert into message values (?, 'sess_1', ?, ?, ?, 0)", (mid, ts, ts, json.dumps(data)))
for pid, mid, data in (("p1", "m1", {"type": "text", "text": "跑一下测试"}), ("p2", "m2", {"type": "text", "text": "# Environment"}),
                       ("p3", "m3", {"type": "tool", "callID": "t1", "tool": "Bash", "state": {"status": "completed", "input": {"command": "npm test"}, "output": "ok"}}),
                       ("p4", "m3", {"type": "text", "text": "测试通过"})):
    zdb.execute("insert into part values (?, ?, 'sess_1', 0, 0, ?, 0)", (pid, mid, json.dumps(data, ensure_ascii=False)))
zdb.execute("insert into model_usage values (1, 'sess_1', 'glm-5.3', 1793822555000, 100, 20, 30, 0)")
zdb.commit()
os.environ["ZCODE_HOME"] = ZHOME
zc = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "zcode")
zitems, zmore = zc.history("sess_1", None, 60)
check("ZCode：记录规整（去掉只给模型看的系统消息，工具调用和结果、回复）",
      [(i["t"], i.get("name")) for i in zitems] == [("user", None), ("tool", "Bash"), ("result", None), ("text", None)] and not zmore,
      str(zitems)[:400])
zuse = zc.usage(0)
check("ZCode：token 按 model_usage，输入减读缓存", len(zuse) == 1 and (zuse[0]["input"], zuse[0]["output"], zuse[0]["cacheRead"]) == (70, 20, 30)
      and zuse[0]["model"] == "glm-5.3", zuse)
check("ZCode：没开 ZCode 时不列会话；有发消息、确认、回答（经它的后台服务）", zc.sessions() == []
      and {"reply", "approve", "answer"} <= set(zc.abilities()))
# 插件内部的 SERVER / ServerError / server_command 是 create() 里的局部变量：从闭包里拿
_zcells = lambda f: dict(zip(f.__code__.co_freevars, [c.cell_contents for c in (f.__closure__ or ())]))
zS, zErr = _zcells(type(zc).send)["SERVER"], _zcells(type(zc).send)["ServerError"]
zcmd = _zcells(type(zS).start)["server_command"]
_zrunning = _zcells(type(zc).sessions)["running"]
_zhost = _zcells(_zcells(_zrunning)["ps_text"])["kl"]
with mock.patch.object(_zhost, "process_list", return_value=[{"pid": 42, "cmd": "zcode-cli"}]):
    check("ZCode：CLI 启动后只显示进程名仍能识别", _zrunning())
with mock.patch.object(_zhost, "process_list", return_value=[{"pid": 43, "cmd": "vim zcode-cli"}]):
    check("ZCode：别的命令参数里的 zcode-cli 不算运行中", not _zrunning())
zapp = os.path.join(ROOT, "zlocal", "Programs", "ZCode")
for rel in ("ZCode.exe", "resources/glm/zcode.cjs", "resources/config/provider/zcode-builtin.json"):
    os.makedirs(os.path.dirname(os.path.join(zapp, rel)), exist_ok=True)
    open(os.path.join(zapp, rel), "w").close()
_zold = {k: os.environ.pop(k, None) for k in ("ZCODE_BIN", "LOCALAPPDATA", "PATH")}
os.environ["LOCALAPPDATA"], os.environ["PATH"] = os.path.join(ROOT, "zlocal"), ""
# 模拟 Windows 的安装位置：本机真装了 ZCode（/Applications/ZCode.app）时插件会先找到它，测试时把本机的位置屏蔽掉，
# 只认测试目录里造的文件（不然在装了 ZCode 的 Mac 上这一项永远失败）
_zisfile = os.path.isfile
os.path.isfile = lambda path: str(path).startswith(ROOT) and _zisfile(path)
try:
    zc_cmd, zc_env = zcmd()
    # Mac 版：程序在 ZCode.app/Contents/MacOS/，脚本和内置服务商配置在 Contents/Resources/ 下
    zmac = os.path.join(ROOT, "zmac", "ZCode.app")
    for rel in ("Contents/MacOS/ZCode", "Contents/Resources/glm/zcode.cjs", "Contents/Resources/config/provider/zcode-builtin.json"):
        os.makedirs(os.path.dirname(os.path.join(zmac, rel)), exist_ok=True)
        open(os.path.join(zmac, rel), "w").close()
    os.environ["LOCALAPPDATA"] = os.path.join(ROOT, "nowhere")
    _zps = _zcells(zcmd).get("ps_text")
    zmac_cmd, zmac_env = None, {}
    if _zps is not None:
        _zcell = dict(zip(zcmd.__code__.co_freevars, zcmd.__closure__))["ps_text"]
        _zcell.cell_contents = lambda: "4242 %s/Contents/MacOS/ZCode --type=main" % zmac
        try:
            zmac_cmd, zmac_env = zcmd()
        finally:
            _zcell.cell_contents = _zps
finally:
    os.path.isfile = _zisfile
for k, v in _zold.items():
    os.environ.pop(k, None)
    if v is not None:
        os.environ[k] = v
check("ZCode：用桌面版自带的命令行时指给它内置服务商配置（否则正式安装的版本起不来）",
      zc_cmd == [os.path.join(zapp, "ZCode.exe"), os.path.join(zapp, "resources", "glm", "zcode.cjs")]
      and zc_env.get("ZCODE_BIN") is None and zc_env.get("ELECTRON_RUN_AS_NODE") == "1"
      and zc_env.get("ZCODE_BUILTIN_PROVIDER_CONFIG_FILE") == os.path.join(zapp, "resources", "config", "provider", "zcode-builtin.json"),
      (zc_cmd, zc_env))
check("ZCode：Mac 版（ZCode.app）也找得到自带的命令行和内置服务商配置",
      zmac_cmd == [os.path.join(zmac, "Contents", "MacOS", "ZCode"), os.path.join(zmac, "Contents", "Resources", "glm", "zcode.cjs")]
      and zmac_env.get("ZCODE_BUILTIN_PROVIDER_CONFIG_FILE") == os.path.join(zmac, "Contents", "Resources", "config", "provider", "zcode-builtin.json"),
      (zmac_cmd, zmac_env))
_zjoin, _zreq = zS.join, zS.request
zS.join = lambda sid, cwd: None
def _zbusy(method, params, timeout=30):
    raise zErr({"code": -32010, "message": "A prompt is already running for this session"})
zS.request = _zbusy
zmsgs = []
for own in (True, False):
    (zS.own.add if own else zS.own.discard)("sess_busy")
    try:
        zc.send("sess_busy", "hi", [])
    except RuntimeError as exc:
        zmsgs.append(str(exc))
zS.own.discard("sess_busy")
zS.join, zS.request = _zjoin, _zreq
check("ZCode：这一轮还没结束时再发，按是手机还是电脑发起的给中文提示",
      len(zmsgs) == 2 and "上一轮还没结束" in zmsgs[0] and "电脑上发起" in zmsgs[1], zmsgs)
# 账号登录的模型（providerId account:…）：后台服务拿不到登录状态，只读、不发
_znow = int(time.time() * 1000)
zdb.execute("insert into session values ('sess_acct', null, '/tmp/z-acct', '账号模型', '3.17.2', ?, ?, null, null)", (_znow - 5000, _znow - 1000))
zdb.execute("insert into message values ('a1', 'sess_acct', ?, ?, ?, 0)", (_znow - 4000, _znow - 4000, json.dumps(
    {"role": "user", "time": {"created": _znow - 4000}, "model": {"providerID": "account:bigmodel-start-plan", "modelID": "GLM-5.3"}})))
zdb.execute("insert into message values ('a2', 'sess_acct', ?, ?, ?, 0)", (_znow - 3000, _znow - 3000, json.dumps(
    {"role": "assistant", "time": {"created": _znow - 3000, "completed": _znow - 2000}, "providerId": "account:bigmodel-start-plan", "modelId": "GLM-5.3"})))
zdb.commit()
zS.own.add("sess_other")   # 让 sessions() 不因为没开 ZCode 返回空
os.environ["ZCODE_BIN"] = sys.executable   # 假装找得到命令行程序，只看账号模型这一条
zrows = {s["sessionId"]: s for s in zc.sessions()}
del os.environ["ZCODE_BIN"]
zS.own.discard("sess_other")
try:
    zc.send("sess_acct", "hi", [])
    zsent = "发出去了"
except RuntimeError as exc:
    zsent = str(exc)
check("ZCode：账号登录模型的会话只读并说明原因，发消息被拒",
      zrows.get("sess_acct", {}).get("readOnly") is True and "账号登录的模型" in (zrows["sess_acct"].get("readOnlyReason") or "")
      and "account" in (zrows["sess_acct"].get("readOnlyReasonEn") or "") and "账号登录的模型" in zsent, (zrows.get("sess_acct"), zsent))
# 从手机发起的那一轮失败（如模型起不来）：turn.failed 记下原因，推成灰色小提示
class _ZProc:
    stdout = [json.dumps({"method": "session/event", "params": {"sessionId": "sess_1", "type": "turn.failed",
                          "payload": {"error": {"message": "Select a model before continuing"}}}}) + "\n"]
zS.own.add("sess_1")
zS._read(_ZProc())
zfail = [i["text"] for sid, items in zc.pump() if sid == "sess_1" for i in items if i.get("t") == "event"]
check("ZCode：从手机发起的那一轮失败时对话里提示原因", "sess_1" not in zS.own and any("没能完成" in t and "Select a model" in t for t in zfail), zfail)
# 回归（12-12 出错邮件 unable to open database file）：ZCode 的库是 WAL 模式，它退出后没有 -wal / -shm，
# macOS 27 自带的 SQLite 只读方式打不开 → 按不可变的读（老系统、Linux 上只读本来就能开，这条在 Mac 上才真起作用）
zdb.execute("pragma journal_mode=wal")
zdb.commit()
zdb.close()
_zfile = os.path.join(ZHOME, "cli", "db", "db.sqlite")
for _side in ("-wal", "-shm"):
    if os.path.exists(_zfile + _side):
        os.remove(_zfile + _side)
with open(_zfile, "rb") as _zf:
    _zwal = _zf.read(20)[18:20] == b"\x02\x02"
try:
    _zagain = [i["t"] for i in zc.history("sess_1", None, 60)[0]]
except sqlite3.Error as _zerror:
    _zagain = repr(_zerror)
check("ZCode：WAL 库在 ZCode 退出后（没有 -wal / -shm）照样读得出记录", _zwal and _zagain == ["user", "tool", "result", "text"], (_zwal, _zagain))
try:
    _zro = W.sqlite_ro(_zfile)
    _zcount = _zro.execute("select count(*) from session").fetchone()[0]
    _zro.close()
except sqlite3.Error as _zerror:
    _zcount = repr(_zerror)
check("中台 sqlite_ro：同样的库（Codex、OpenCode 的库也是这种）读得出", _zcount == 2, _zcount)
del os.environ["ZCODE_HOME"]

print("\n== Antigravity 插件（plugins/antigravity：~/.gemini/antigravity-cli 的会话库 + transcript_full.jsonl + tmux；单独下发）")
AGHOME = os.path.join(ROOT, "gemini")
AGCLI = os.path.join(AGHOME, "antigravity-cli")
AGCID = "ac643bd1-c6f0-4585-a16f-6d1d936e1bf4"
AGLOG = os.path.join(AGCLI, "brain", AGCID, ".system_generated", "logs")
os.makedirs(AGLOG)
os.makedirs(os.path.join(AGCLI, "conversations"))
os.makedirs(os.path.join(AGCLI, "presence"))
open(os.path.join(AGCLI, "presence", AGCID + ".lock"), "w").close()   # 退出后残留的锁：没有进程开着它，不列
sdb = sqlite3.connect(os.path.join(AGCLI, "conversation_summaries.db"))
sdb.execute("create table conversation_summaries (conversation_id text primary key, title text, workspace_uris text, status text, "
            "last_modified_time text, parent_conversation_id text)")
sdb.execute("insert into conversation_summaries values (?,?,?,?,?,?)", (AGCID, "测试会话", '["file:///tmp/agy-proj"]',
            "CASCADE_RUN_STATUS_IDLE", "2026-11-04 23:36:14.643429181+00:00", ""))
sdb.commit(); sdb.close()
cdb = sqlite3.connect(os.path.join(AGCLI, "conversations", AGCID + ".db"))
cdb.execute("create table steps (idx integer, step_type integer, status integer)")
cdb.execute("create table gen_metadata (idx integer, data blob, size integer)")
cdb.execute("insert into gen_metadata values (0, ?, 0)", (b"\x12\x1d\ngemini-3.1-flash-lite-preview\x9a\x01\x16gemini-3.1-pro-preview\x08",))
cdb.commit(); cdb.close()
AGLINES = [
    {"step_index": 0, "source": "USER_EXPLICIT", "type": "USER_INPUT", "status": "DONE", "created_at": "2026-11-04T23:34:58Z",
     "content": "<USER_REQUEST>\nrun: echo hi\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is: x\n</ADDITIONAL_METADATA>"},
    {"step_index": 1, "source": "MODEL", "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": "2026-11-04T23:34:58Z",
     "input_tokens": 70, "cache_read_tokens": 30, "output_tokens": 20,
     "tool_calls": [{"name": "run_command", "args": {"CommandLine": "echo hi", "WaitMsBeforeAsync": 30}}]},
    {"step_index": 2, "source": "MODEL", "type": "GENERIC", "status": "DONE", "created_at": "2026-11-04T23:35:27Z", "content": "hi"},
    {"step_index": 3, "source": "MODEL", "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": "2026-11-04T23:35:27Z",
     "input_tokens": 100, "cache_read_tokens": 0, "output_tokens": 20,
     "tool_calls": [{"name": "view_file", "args": {"AbsolutePath": "/tmp/agy-proj/a.py"}}]},
    {"step_index": 4, "source": "MODEL", "type": "GENERIC", "status": "ERROR", "created_at": "2026-11-04T23:35:30Z", "error": "user denied permission"},
    {"step_index": 5, "source": "MODEL", "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": "2026-11-04T23:35:31Z",
     "input_tokens": 100, "cache_read_tokens": 0, "output_tokens": 20, "content": "做完了"},
]
with open(os.path.join(AGLOG, "transcript_full.jsonl"), "w") as handle:
    handle.write("".join(json.dumps(e, ensure_ascii=False) + "\n" for e in AGLINES))
os.environ["ANTIGRAVITY_GEMINI_DIR"] = AGHOME
agy = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "antigravity")
aitems = [i for line, entry in enumerate(AGLINES) for i in agy.normalize(line, entry)]
check("Antigravity：记录规整（只取 USER_REQUEST 里的话、run_command → Bash、AbsolutePath → file_path、结果按步号配对、出错的结果）",
      [i["t"] for i in aitems] == ["user", "tool", "result", "tool", "result", "text"] and aitems[0]["text"] == "run: echo hi"
      and aitems[1]["name"] == "Bash" and aitems[1]["input"]["command"] == "echo hi" and aitems[1]["toolId"] == aitems[2]["toolId"] == "s2"
      and aitems[3]["input"].get("file_path") == "/tmp/agy-proj/a.py" and aitems[4]["isError"] and aitems[5]["text"] == "做完了", aitems)
ause = agy.usage(0)
check("Antigravity：token 按每次规划，input_tokens 本来就不含读缓存；模型取这次请求的（不是起标题的 flash-lite）",
      len(ause) == 1 and (ause[0]["model"], ause[0]["input"], ause[0]["output"], ause[0]["cacheRead"], ause[0]["requests"], ause[0]["cwd"])
      == ("gemini-3.1-pro-preview", 270, 60, 30, 3, "/tmp/agy-proj"), ause)
check("Antigravity：锁文件残留、没有 agy 进程开着它时不列会话", agy.sessions() == [])
del os.environ["ANTIGRAVITY_GEMINI_DIR"]

print("\n== Muse Code 插件（plugins/muse-code：~/.local/share/muse 的 session.jsonl + tmux；单独下发）")
MDATA = os.path.join(ROOT, "muse")
MSID = "01a1a8f3-4afb-7491-807a-0dd34c8539dd"
MDIR = os.path.join(MDATA, "sessions", "2026", "11", "04", MSID)
os.makedirs(MDIR)
os.makedirs(os.path.join(MDATA, "runtime", "muse", "sessions"))
with open(os.path.join(MDATA, "runtime", "muse", "sessions", MSID + ".json"), "w") as handle:
    json.dump({"schema_version": 1, "session_id": MSID, "process_generation_hint": "pid=999999"}, handle)   # 进程已经退了


def mline(seq, payload_type, payload, us=1793835909620966):
    return {"schema_version": 1, "sequence": seq, "recorded_at": us + seq * 1000, "record_type": "event",
            "payload_type": payload_type, "payload": payload}


def mrun(seq, **event):
    return mline(seq, "runtime.session", {"kind": "run", "run_id": "r1", "event": event})


MLINES = [
    mline(3, "runtime.session.metadata", {"kind": "metadata", "record": {"provider_id": "meta"}}),
    mline(4, "runtime.session.route_facts", {"kind": "route_facts", "record": {"cwd": "/tmp/muse-proj"}}),
    mline(19, "session.name.changed", {"new_name": "hazel-comet"}),
    mrun(26, kind="started", prompt="你好 muse"),
    mrun(57, kind="model_completed", model="muse-spark-1.2", usage={"cached_tokens": 30, "input_tokens": 100, "output_tokens": 20}),
    mrun(59, kind="reasoning_committed", text="想一想"),
    mrun(60, kind="assistant_message_committed", message_id="m1", text="echo: 你好 muse"),
    mrun(81, kind="terminal", terminal="completed"),
    mrun(86, kind="started", prompt="第二句"),
    mrun(122, kind="terminal", terminal="cancelled", reason="cancelled during model step"),
]
with open(os.path.join(MDIR, "session.jsonl"), "w") as handle:
    handle.write(json.dumps({"retained_frame": "session_permission_transaction", "children": []}) + "\n")
    handle.write("".join(json.dumps(e, ensure_ascii=False) + "\n" for e in MLINES))
os.environ["MUSE_DATA_DIR"] = MDATA
real_home, W.HOME = W.HOME, ROOT   # 别把这台机器上真装的 Muse 记录也算进来
os.environ.pop("XDG_DATA_HOME", None)
muse = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "muse-code")
mitems = [i for line, entry in enumerate(MLINES) for i in muse.normalize(line, entry)]
check("Muse Code：记录规整（started 的 prompt 是用户的话、思考、回复、中断出提示，其余事件不出）",
      [(i["t"], i.get("text")) for i in mitems] == [("user", "你好 muse"), ("thinking", "想一想"), ("text", "echo: 你好 muse"),
                                                     ("user", "第二句"), ("event", "已中断")], mitems)
muse_use = muse.usage(0)
check("Muse Code：token 按 model_completed，输入减读缓存", len(muse_use) == 1
      and (muse_use[0]["model"], muse_use[0]["input"], muse_use[0]["output"], muse_use[0]["cacheRead"], muse_use[0]["cwd"])
      == ("muse-spark-1.2", 70, 20, 30, "/tmp/muse-proj"), muse_use)
check("Muse Code：登记的进程已经退了就不列会话", muse.sessions() == [])
W.HOME = real_home
mrow = next(r for r in W.AgentPlugins([], external=[muse], off=()).describe() if r["id"] == "muse-code")
check("插件清单的功能缺口（gaps）原样带到设置页：做不到 / 未实测各有说明；Muse 能从手机确认、回答",
      {g["kind"] for g in mrow.get("gaps", [])} <= {"unsupported", "untested"} and all(g.get("text") and g.get("textEn") for g in mrow.get("gaps", []))
      and "approve" in mrow["abilities"] and "answer" in mrow["abilities"], mrow)
# 1.4.25 的工具调用一批一条、结果一批一条；bash 结果是 JSON，只显示输出，失败带原因（12-02 接假模型实测的样子）
MTOOLS = [
    mrun(130, kind="started", prompt="run: curl -sI https://example.com"),
    mrun(140, kind="assistant_tool_calls_committed", tool_calls=[
        {"id": "fc_1", "call_id": "call_1", "name": "bash", "args": json.dumps({"command": "curl -sI https://example.com"})},
        {"id": "fc_2", "call_id": "call_2", "name": "request_user_input", "args": json.dumps({"questions": [
            {"id": "q1", "header": "确认", "question": "选哪个？", "options": [{"label": "继续"}, {"label": "取消"}]}]})}]),
    mrun(150, kind="tool_result_batch_committed", results=[
        {"tool_call_index": 0, "tool_call_id": "call_1", "text": json.dumps({"command": "curl", "exit_code": 56, "terminal_status": "failed",
                                                                               "terminal_reason": "user denied network access", "output": "HTTP/1.1 403\r\n"})},
        {"tool_call_index": 1, "tool_call_id": "call_2", "text": '{"status":"answered","answers":[{"id":"q1","selected_label":"取消"}]}'}]),
]
mt = [i for line, entry in enumerate(MTOOLS) for i in muse.normalize(line, entry)]
check("Muse Code 1.4.25：一批工具调用逐个列出（bash → Bash、request_user_input → AskUserQuestion），结果按 call_id 对上",
      [(i["t"], i.get("name"), i.get("toolId")) for i in mt] == [("user", None, None), ("tool", "Bash", "call_1"), ("tool", "AskUserQuestion", "call_2"),
                                                                 ("result", None, "call_1"), ("result", None, "call_2")]
      and mt[2]["input"]["questions"][0]["question"] == "选哪个？", mt)
check("Muse Code：bash 结果只显示输出，退出码非 0 标出错并带原因", mt[3]["isError"] and mt[3]["text"].startswith("HTTP/1.1 403")
      and "user denied network access" in mt[3]["text"] and not mt[4]["isError"], mt[3:])
MSCREEN = "\n".join([
    "❯ run: curl -sI https://example.com", "◇ Calling tools (8s · esc to interrupt)",
    "Would you like to allow this network access?", "  requested by:", "  $ curl -sI https://example.com",
    "  1. Yes, proceed (y)", "⟩ 2. Yes, don't ask again this session (p)  example.com:443 (https)",
    "  3. Always allow this network destination  example.com:443 (https)", "  4. No, and tell Muse Code what to do differently (esc)",
    "Change approval defaults in /permissions"])
mbox = muse.parse_approval(MSCREEN)
mcards = muse.approval_cards(mbox)
check("Muse Code：确认框读出种类、当前项、选项（快捷键去掉、地址另放）",
      mbox["tool"] == "WebFetch" and mbox["current"] == "2" and [c["key"] for c in mcards] == ["1", "2", "3", "4"]
      and mcards[0]["style"] == "primary" and mcards[1]["label"] == "允许，且本会话不再询问：example.com:443 (https)"
      and mcards[1]["labelEn"] == "Yes, don't ask again this session: example.com:443 (https)" and mcards[3]["style"] == "destructive", mcards)
mcmd = muse.parse_approval("Would you like to run the following command?\n  $ echo hi > a.txt\n  Stage 1/1\n⟩ 1. Allow this stage once (y)\n  2. Abort the entire command (esc)")
check("Muse Code：命令确认（Allow this stage once / Abort）→ Bash，允许为主按钮、中止为拒绝样式",
      mcmd["tool"] == "Bash" and [(c["key"], c["label"], c["style"]) for c in muse.approval_cards(mcmd)]
      == [("1", "允许这一步", "primary"), ("2", "拒绝，停下整条命令", "destructive")], mcmd)
# 下面两个屏幕是 12-02 实测 1.4.25 时照抄的（Windows 控制台当前项是 >）
mfile = muse.parse_approval("Would you like to allow this file access?\n  write path: \\\\?\\C:\\klterm\\museproj\\.agents\\memory\\kl-w1.md\n"
                            "> 1. Yes, proceed (y)\n  2. No, and tell Muse Code what to do differently (esc)\nChange approval defaults in /permissions")
check("Muse Code：文件确认（写 .agents/memory 这类受保护路径）→ Write，允许 / 拒绝两项",
      mfile["tool"] == "Write" and mfile["current"] == "1" and [(c["key"], c["style"]) for c in muse.approval_cards(mfile)]
      == [("1", "primary"), ("2", "destructive")], mfile)
mtool = muse.parse_approval("Would you like to allow this tool action?\n  kl_echo(kl-tool) · kl\n⟩ 1. Yes, proceed (y)\n"
                            "  2. Yes, don't ask again this session (p)  tool `mcp__kl__kl_echo`\n"
                            "  3. Always allow this MCP tool  tool `mcp__kl__kl_echo`\n  4. No, and tell Muse Code what to do differently (esc)")
mtc = muse.approval_cards(mtool)
check("Muse Code：MCP 工具确认 → Tool，四项（本会话不再询问 / 一直允许这个 MCP 工具带工具名）",
      mtool["tool"] == "Tool" and [c["key"] for c in mtc] == ["1", "2", "3", "4"]
      and mtc[2]["label"] == "一直允许这个 MCP 工具：tool `mcp__kl__kl_echo`" and mtc[3]["style"] == "destructive", mtc)
mmem = muse.parse_approval("Would you like to allow this memory write?\n⟩ 1. Yes, proceed (y)\n  2. No, and tell Muse Code what to do differently (esc)")
check("Muse Code：写记忆确认 → Memory（实测没能触发，按同一套界面认）", mmem["tool"] == "Memory" and len(muse.approval_cards(mmem)) == 2, mmem)
check("Muse Code：老版本的确认框（Allow once / Reject，没有标题）认得出、没有选项（只读，请在电脑上确认）；没确认框时为 None",
      muse.parse_approval("Allow once   Reject")["options"] == [] and muse.approval_cards(muse.parse_approval("Allow once   Reject")) is None
      and muse.parse_approval("❯ 你好\n◆ 收到") is None)
del os.environ["MUSE_DATA_DIR"]

print("\n== trae-agent 插件（plugins/trae-agent：trajectories/*.json 整个重写 + tmux；单独下发）")
trae = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "trae-agent")
TRAJ = {"task": "run: echo hi", "start_time": "2026-11-04T19:30:00.100000", "end_time": "2026-11-04T19:21:59.000000",
        "provider": "openai", "model": "gpt-x",
        "llm_interactions": [{"timestamp": "2026-11-04T19:30:01.000000", "model": "gpt-x",
                              "response": {"usage": {"input_tokens": 100, "output_tokens": 20, "cache_read_input_tokens": 30}}}],
        "agent_steps": [{"step_number": 1, "timestamp": "2026-11-04T19:30:01.000000",
                         "llm_response": {"content": "先跑一下", "tool_calls": [{"call_id": "c1", "name": "bash", "arguments": {"command": "echo hi"}}]},
                         "tool_calls": [{"call_id": "c1", "name": "bash", "arguments": {"command": "echo hi"}}],
                         "tool_results": [{"call_id": "c1", "success": False, "result": "", "error": "boom"}], "error": None}]}
TDIR = os.path.join(ROOT, "trae-proj", "trajectories")
os.makedirs(TDIR)
TPATH = os.path.join(TDIR, "trajectory_20261104_192135.json")
with open(TPATH, "w") as handle:
    json.dump(TRAJ, handle)
trae.live = {"trae-1": (1, TPATH)}
titems = trae.history("trae-1", None, 50)[0]
check("trae-agent：轨迹规整（任务是用户的话、回复、bash → Bash、工具调用在 tool_calls 和 llm_response 里只出一次、失败的结果带 error）",
      [i["t"] for i in titems] == ["user", "text", "tool", "result"] and titems[2]["name"] == "Bash"
      and titems[3]["isError"] and titems[3]["text"] == "boom", titems)
os.makedirs(os.path.join(os.environ["CCPULSE_DATA_DIR"], "plugins", "trae-agent"), exist_ok=True)
with open(os.path.join(os.environ["CCPULSE_DATA_DIR"], "plugins", "trae-agent", "folders.json"), "w") as handle:
    json.dump([TDIR], handle)
tuse = trae.usage(0)
check("trae-agent：token 按 llm_interactions（OpenAI 等的输入含读缓存，减掉）；本地时间按本地算；进程退出后照样算得到",
      len(tuse) == 1 and (tuse[0]["model"], tuse[0]["input"], tuse[0]["output"], tuse[0]["cacheRead"]) == ("gpt-x", 70, 20, 30)
      and tuse[0]["ts"] == int(time.mktime(time.strptime("2026-11-04T19:00:00", "%Y-%m-%dT%H:%M:%S")) * 1000), tuse)
trow = next(r for r in W.AgentPlugins([], external=[trae], off=()).describe() if r["id"] == "trae-agent")
check("trae-agent：做不到的（审批、提问、中断、忙时插话、Trae IDE）都在 gaps 里写明原因", trow["abilities"] == ["view", "reply"]
      and sum(1 for g in trow["gaps"] if g["kind"] == "unsupported") >= 5, trow.get("gaps"))

print("\n== pi 插件（plugins/pi：~/.pi/agent/sessions 的会话 jsonl + tmux；单独下发）")
PIDIR = os.path.join(ROOT, "pi-agent")
PICWD = "/tmp/pi-proj"
PISESS = os.path.join(PIDIR, "sessions", "--tmp-pi-proj--")
os.makedirs(PISESS)
PIMSG = lambda mid, ms, **m: {"type": "message", "id": mid, "parentId": None, "timestamp": "2026-11-09T01:26:27.000Z", "message": dict(m, timestamp=ms)}
PIUSE = {"input": 70, "output": 20, "cacheRead": 30, "cacheWrite": 5, "totalTokens": 125,
         "cost": {"input": 0.1, "output": 0.2, "cacheRead": 0, "cacheWrite": 0, "total": 0.3}}
PILINES = [{"type": "session", "version": 3, "id": "pi-sess-1", "timestamp": "2026-11-09T01:26:17.163Z", "cwd": PICWD},
           {"type": "model_change", "id": "m1", "parentId": None, "timestamp": "2026-11-09T01:26:17.173Z", "provider": "anthropic", "modelId": "m-a"},
           PIMSG("u1", 1794187587375, role="user", content=[{"type": "text", "text": "看看这张图"}, {"type": "image", "data": "aGVsbG8=", "mimeType": "image/png"}]),
           PIMSG("a1", 1794187587400, role="assistant", model="m-b", stopReason="toolUse", usage=PIUSE,
                 content=[{"type": "thinking", "thinking": "想一下"}, {"type": "text", "text": "先读文件"},
                          {"type": "toolCall", "id": "t1", "name": "read", "arguments": {"path": "a.py"}},
                          {"type": "toolCall", "id": "t2", "name": "edit", "arguments": {"path": "a.py", "edits": [{"oldText": "x", "newText": "y"}, {"oldText": "p", "newText": "q"}]}}]),
           PIMSG("r1", 1794187587500, role="toolResult", toolCallId="t1", toolName="read", isError=False, content=[{"type": "text", "text": "print(1)"}]),
           PIMSG("r2", 1794187587600, role="toolResult", toolCallId="t2", toolName="edit", isError=True, content=[{"type": "text", "text": "没找到"}]),
           PIMSG("a2", 1794187587700, role="assistant", model="m-b", stopReason="aborted", usage=dict(PIUSE, cost=dict(PIUSE["cost"], total=0)), content=[]),
           PIMSG("a4", 1794187587750, role="assistant", model="m-b", stopReason="aborted", content=[],
                 usage={"input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0, "cost": {"total": 0}}),
           PIMSG("b1", 1794187587800, role="bashExecution", command="ls", output="a.py", exitCode=0),
           {"type": "compaction", "id": "c1", "parentId": None, "timestamp": "2026-11-09T01:27:00.000Z", "summary": "……", "firstKeptEntryId": "u1"},
           {"type": "session_info", "id": "n1", "parentId": None, "timestamp": "2026-11-09T01:27:01.000Z", "name": "整理代码"},
           PIMSG("a3", 1794187587900, role="assistant", model="m-b", stopReason="error", errorMessage="429 限流", usage=PIUSE, content=[])]
PIPATH = os.path.join(PISESS, "2026-11-09T01-26-17-163Z_pi-sess-1.jsonl")
with open(PIPATH, "w") as handle:
    for entry in PILINES:
        handle.write(json.dumps(entry, ensure_ascii=False) + "\n")
os.environ["PI_CODING_AGENT_DIR"] = PIDIR
pi = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "pi")
pitems, offset = [], 0
with open(PIPATH, "rb") as handle:
    for raw in handle:
        pitems += [dict(i, _off=offset) for i in pi.normalize(offset, json.loads(raw))]
        offset += len(raw)
check("pi：记录规整（图片引用、思考、read / edit → Read / MultiEdit 带 file_path、失败的结果、中断、! 命令、压缩、出错都出提示）",
      [(i["t"], i.get("name")) for i in pitems] == [("user", None), ("thinking", None), ("text", None), ("tool", "Read"), ("tool", "MultiEdit"),
                                                    ("result", None), ("result", None), ("event", None), ("event", None), ("tool", "Bash"), ("result", None),
                                                    ("event", None), ("event", None)]
      and pitems[0]["images"][0]["mime"] == "image/png" and pitems[3]["input"]["file_path"] == "a.py"
      and pitems[4]["input"]["edits"][1]["new_string"] == "q" and pitems[6]["isError"] and pitems[7]["text"] == "已中断"
      and "429" in pitems[12]["text"], str(pitems)[:600])
check("pi：图片按「行偏移.序号」从记录里取出", pi.media("pi-sess-1", pitems[0]["images"][0]["ref"], PIPATH) == {"mime": "image/png", "data": "aGVsbG8="})
puse = sorted(pi.usage(0), key=lambda r: r["requests"])
check("pi：token 按每条回复的 usage（input 不含读缓存）、花费用 pi 记的 cost.total（记 0 的当作没有花费）、全 0 的（没出字就中断）不算请求",
      len(puse) == 1 and (puse[0]["model"], puse[0]["input"], puse[0]["output"], puse[0]["cacheRead"], puse[0]["cacheWrite"], puse[0]["requests"])
      == ("m-b", 210, 60, 90, 15, 3) and abs(puse[0]["cost"] - 0.6) < 1e-9 and puse[0]["cwd"] == PICWD and puse[0]["session"] == "pi-sess-1", puse)
check("pi：没有 pi 进程就没有开着的会话", pi.sessions() == [])
prow = next(r for r in W.AgentPlugins([], external=[pi], off=()).describe() if r["id"] == "pi")
check("pi：能力是查看、回复、中断（没有确认框），做不到的写进 gaps", prow["abilities"] == ["view", "reply", "interrupt"]
      and sum(1 for g in prow["gaps"] if g["kind"] == "unsupported") >= 2, prow.get("abilities"))
del os.environ["PI_CODING_AGENT_DIR"]

print("\n== oh-my-pi：默认目录和会话归属")
omp_home = os.path.join(ROOT, "omp-home")
omp_cwds = {91: os.path.join(omp_home, "work", "a[b]"), 92: os.path.join(ROOT, "tmp-project"),
            93: os.path.join(ROOT, "old-project")}
for path in omp_cwds.values():
    os.makedirs(path)
old_home, old_processes, old_cwd = W.HOME, W.process_list, W.process_cwd
try:
    W.HOME = omp_home
    W.process_list = lambda: [{"pid": pid, "cmd": "omp", "start": 1} for pid in omp_cwds]
    W.process_cwd = omp_cwds.get
    omp = next(p for p in W.load_external_plugins(os.path.join(HERE, "..", "plugins"))[0] if p.id == "oh-my-pi")
finally:
    W.HOME, W.process_list, W.process_cwd = old_home, old_processes, old_cwd


def omp_record(folder, sid, cwd, newer=False):
    directory = os.path.join(omp_home, ".omp", "agent", "sessions", folder)
    os.makedirs(directory, exist_ok=True)
    path = os.path.join(directory, sid + ".jsonl")
    with open(path, "w", encoding="utf-8") as handle:
        handle.write('{"type":"title","title":"test"}\n')
        handle.write(json.dumps({"type": "session", "cwd": cwd, "id": sid}) + "\n")
    if newer:
        os.utime(path, (time.time() + 5,) * 2)


omp_record("-work-a[b]", "home-id", omp_cwds[91])
omp_record("-work-a[b]", "different-id", os.path.join(omp_home, "work-a[b]"), newer=True)
omp_record("-tmp-" + os.path.basename(ROOT) + "-tmp-project", "temp-id", omp_cwds[92])
legacy_omp = os.path.realpath(omp_cwds[93]).lstrip("/\\").replace("/", "-").replace("\\", "-").replace(":", "-")
omp_record("--" + legacy_omp + "--", "legacy-id", omp_cwds[93])
omp_live = {v[0]: sid for sid, v in omp.live().items()}
check("oh-my-pi：家目录的相对路径，重名时核对原工作目录", omp_live.get(91) == "home-id", omp_live)
check("oh-my-pi：临时目录的相对路径", omp_live.get(92) == "temp-id", omp_live)
check("oh-my-pi：旧版绝对路径仍能认出", omp_live.get(93) == "legacy-id", omp_live)

print("\n== Cursor 插件（plugins/cursor：hooks 记录 + 配套扩展 + tmux；单独下发）")
CHOME = os.path.join(ROOT, "cursor-home")
CSTATE = os.path.join(os.environ["CCPULSE_DATA_DIR"], "cursor")
CHOOK = os.path.join(os.path.dirname(WATCHER), "..", "plugins", "cursor", "assets", "hook.py")
CTRANS = os.path.join(CHOME, ".cursor", "projects", "p-proj", "agent-transcripts", "cur-1", "cur-1.jsonl")
os.makedirs(os.path.join(CHOME, ".cursor", "extensions"))
with open(os.path.join(CHOME, ".cursor", "hooks.json"), "w") as handle:   # 用户自己的 hook：插件只加自己的，不动这些
    json.dump({"version": 1, "hooks": {"afterFileEdit": [{"command": "./format.sh"}], "stop": [{"command": "./audit.sh"}]}}, handle)
with open(os.path.join(CHOME, ".cursor", "extensions", "extensions.json"), "w") as handle:
    json.dump([{"identifier": {"id": "someone.else"}, "version": "1.0.0"}], handle)


def chook(event, cid="cur-1", **fields):
    """像 Cursor 那样调起 hook.py：JSON 从标准输入进，回的 JSON 从标准输出出"""
    data = dict(fields, hook_event_name=event, conversation_id=cid, workspace_roots=["/p/proj"], cursor_version="3.27.22")
    out = subprocess.run([sys.executable, CHOOK, CSTATE], input=json.dumps(data).encode(), capture_output=True, timeout=20,
                         env=dict(os.environ, HOME=CHOME))
    return json.loads(out.stdout.decode() or "null")


def ctranscript(*entries):
    os.makedirs(os.path.dirname(CTRANS), exist_ok=True)
    with open(CTRANS, "a") as handle:
        for entry in entries:
            handle.write(json.dumps(entry, ensure_ascii=False) + "\n")


def assistant(*parts):
    return {"role": "assistant", "message": {"content": list(parts)}}


chook("sessionStart", composer_mode="agent")
check("hook：beforeSubmitPrompt 回 continue（不拦）", chook("beforeSubmitPrompt", prompt="改一下 notes.md") == {"continue": True})
chook("afterAgentThought", text="先看看")
chook("afterAgentThought", text="先看看")   # Cursor 同一段思考报两次
check("hook：要表态的一律回 allow（Cursor 只认 deny / ask，allow 不改变用户的审批设置）",
      chook("preToolUse", tool_name="Shell", tool_use_id="t1", tool_input={"command": "ls", "cwd": ""}) == {"permission": "allow"})
ctranscript({"role": "user", "message": {"content": [{"type": "text", "text": "<timestamp>Sunday</timestamp>\n<user_query>\n改一下 notes.md\n</user_query>"}]}},
            assistant({"type": "text", "text": "我先列一下文件"}, {"type": "tool_use", "name": "Shell", "input": {"command": "ls", "description": "列文件"}}))
chook("postToolUse", tool_name="Shell", tool_use_id="t1", tool_output=json.dumps({"output": "a.txt\n", "exitCode": 0}),
      transcript_path=CTRANS)
chook("preToolUse", tool_name="Write", tool_use_id="t2", tool_input={"file_path": "/p/proj/notes.md", "content": "beta\n"})
ctranscript(assistant({"type": "tool_use", "name": "StrReplace", "input": {"path": "/p/proj/notes.md", "old_string": "alpha", "new_string": "beta"}},
                      {"type": "tool_use", "name": "CallDynamicTool", "input": {"namespace": "cursor", "toolName": "TodoWrite", "arguments": {
                          "merge": False, "todos": [{"id": "1", "content": "改文件", "status": "in_progress"}]}}}))
chook("postToolUse", tool_name="Write", tool_use_id="t2", tool_output=json.dumps({"file_path": "/p/proj/notes.md", "success": True}))
ctranscript(assistant({"type": "tool_use", "name": "CallDynamicTool", "input": {"namespace": "cursor", "toolName": "TodoWrite",
                                                                               "arguments": {"merge": True, "todos": [{"id": "1", "status": "completed"}]}}}),
            assistant({"type": "text", "text": "改好了"}), {"type": "turn_ended", "status": "success"})
os.makedirs(os.path.join(CSTATE, "queue"), exist_ok=True)
with open(os.path.join(CSTATE, "queue", "cur-1.json"), "w") as handle:
    json.dump([{"text": "再跑一下测试", "ts": 1}], handle)
chook("afterAgentResponse", text="我先列一下文件改好了")
stopped = chook("stop", status="completed", loop_count=0)
check("hook：这一轮结束时把手机排队的消息作为 followup_message 交给 Cursor，并清掉队列",
      stopped == {"followup_message": "再跑一下测试"} and not os.path.exists(os.path.join(CSTATE, "queue", "cur-1.json")), stopped)

if W.IS_WINDOWS:
    os.environ["APPDATA"] = os.path.join(ROOT, "appdata")  # Cursor 编辑器、命令行均读这里
W.HOME = CHOME   # 插件按中台的 HOME 找 ~/.cursor（create 时取）
cursor = next(p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0] if p.id == "cursor")
W.HOME = os.path.expanduser("~")
cevents = os.path.join(CSTATE, "events", "cur-1.jsonl")
citems = [i for offset, entry in ((o, json.loads(l)) for o, l in enumerate(open(cevents))) for i in cursor.normalize(offset, entry)]
check("Cursor：记录规整成统一格式——对话记录里的文字、工具和 hook 报的结果按 id 配上，思考不重复",
      [(i["t"], i.get("name")) for i in citems] == [("user", None), ("thinking", None), ("text", None), ("tool", "Bash"), ("result", None),
                                                   ("tool", "Edit"), ("tool", "TodoWrite"), ("result", None), ("tool", "TodoWrite"), ("text", None)],
      [(i["t"], i.get("name")) for i in citems])
check("Cursor：工具结果跟着 id 走（Bash 的输出、改文件的结果）",
      citems[3]["toolId"] == citems[4]["toolId"] == "t1" and citems[4]["text"] == "a.txt\n" and citems[5]["toolId"] == citems[7]["toolId"] == "t2",
      citems[3:8])
check("Cursor：改文件用对话记录里的 StrReplace（手机画得出改动对比），待办合成完整清单",
      citems[5]["input"].get("file_path") == "/p/proj/notes.md" and citems[5]["input"].get("old_string") == "alpha"
      and citems[8]["input"]["todos"] == [{"content": "改文件", "status": "completed"}], (citems[5], citems[8]))
check("Cursor：用户的话不带 Cursor 加的 <timestamp> / <user_query>，只出现一次",
      [i["text"] for i in citems if i["t"] == "user"] == ["改一下 notes.md"], [i for i in citems if i["t"] == "user"])

cursor.start()
chooks = json.load(open(os.path.join(CHOME, ".cursor", "hooks.json")))["hooks"]
ours = [e for entries in chooks.values() for e in entries if "kiteline" in e.get("command", "")]
check("Cursor：hooks.json 里加上自己的几条，用户原来的原样保留",
      {"command": "./format.sh"} in chooks["afterFileEdit"] and {"command": "./audit.sh"} in chooks["stop"]
      and len(ours) == 9 and all(CSTATE in e["command"] for e in ours), chooks)
check("Cursor：stop 的 followup 不限次数（loop_limit 为空），hook 文件装好了",
      [e for e in chooks["stop"] if "kiteline" in e["command"]][0].get("loop_limit", "x") is None
      and os.path.isfile(os.path.join(CHOME, ".cursor", "hooks", "kiteline", "hook.py")), chooks["stop"])
CEXT_VERSION = json.load(open(os.path.join(os.path.dirname(CHOOK), "cursor-link", "package.json")))["version"]
cext = os.path.join(CHOME, ".cursor", "extensions", "kiteline.kiteline-cursor-link-" + CEXT_VERSION)
cregistry = json.load(open(os.path.join(CHOME, ".cursor", "extensions", "extensions.json")))
check("Cursor：配套扩展装进扩展目录、登记进 extensions.json（别人的保留），信箱目录写好",
      os.path.isfile(os.path.join(cext, "extension.js")) and json.load(open(os.path.join(cext, "kiteline.json")))["dir"] == os.path.join(CSTATE, "ide")
      and [e["identifier"]["id"] for e in cregistry] == ["someone.else", "kiteline.kiteline-cursor-link"], cregistry)
before = open(os.path.join(CHOME, ".cursor", "hooks.json")).read()
cursor.installed = 0
cursor.ensure()
check("Cursor：再装一遍不重复加", open(os.path.join(CHOME, ".cursor", "hooks.json")).read() == before)

# 插件目录正被换成新版本（远端同步时旧代码还在跑）：扩展文件读不到 → 这轮不装，不写 -0 目录、不删正在用的扩展（12-01 宿主机报错）
chalf = tempfile.mkdtemp()
shutil.copytree(os.path.join(os.path.dirname(WATCHER), "..", "plugins", "cursor"), os.path.join(chalf, "cursor"),
                ignore=shutil.ignore_patterns("__pycache__"))
shutil.rmtree(os.path.join(chalf, "cursor", "assets", "cursor-link"))
chalf_plugin = next(p for p in W.load_external_plugins(chalf)[0] if p.id == "cursor")
chalf_plugin.installed = 0
chalf_err = None
try:
    chalf_plugin.ensure()
except Exception as e:
    chalf_err = e
check("Cursor：扩展文件读不全时这轮不装，正在用的扩展还在、不出 -0 目录",
      chalf_err is None and os.path.isfile(os.path.join(cext, "extension.js"))
      and not os.path.exists(os.path.join(CHOME, ".cursor", "extensions", "kiteline.kiteline-cursor-link-0")), chalf_err)
shutil.rmtree(chalf, ignore_errors=True)

csnaps = {s["sessionId"]: s for s in W.AgentPlugins([], external=[cursor], off=()).sessions()}
cs = csnaps.get("cur-1") or {}
check("Cursor：列出编辑器里的对话（空闲、标题取第一句、最后一句回复、记录文件）",
      cs.get("activity") == "idle" and cs.get("title") == "改一下 notes.md" and cs.get("message") == "改好了"
      and cs.get("transcriptPath") == cevents and cs.get("entrypoint") == "cursor-ide" and cs.get("agent") == "cursor", cs)
check("Cursor：编辑器扩展还没生效（装好后没重启过 Cursor）→ 只读，提示重启 Cursor",
      cs.get("readOnly") and "重启" in (cs.get("readOnlyReason") or "") and cs.get("readOnlyReasonEn"), cs)
try:
    cursor.send("cur-1", "hi", [])
    refused = ""
except RuntimeError as exc:
    refused = str(exc)
check("Cursor：这时从手机发消息 → 同样说明要重启 Cursor", "重启" in refused, refused)

os.makedirs(os.path.join(CSTATE, "ide"), exist_ok=True)


def cbeat(opened, folders=("/p/proj",), name=None):
    """扮演编辑器窗口里扩展的心跳：开着哪些对话、打开了哪些项目（name：新版扩展报的工作区名）"""
    beat = {"pid": 4242, "ts": int(time.time() * 1000), "open": list(opened), "folders": list(folders)}
    if name is not None:
        beat["name"] = name
    with open(os.path.join(CSTATE, "ide", "win-4242.json"), "w") as handle:
        json.dump(beat, handle)


def csnap(sid="cur-1"):
    cursor.log.scanned = 0
    return {s["sessionId"]: s for s in W.AgentPlugins([], external=[cursor], off=()).sessions()}.get(sid) or {}


APP = os.path.join(CHOME, "Library", "Application Support", "Cursor") if sys.platform == "darwin" else os.path.join(ROOT, "xdg-config", "Cursor")
if W.IS_WINDOWS:
    APP = os.path.join(os.environ["APPDATA"], "Cursor")
CLOG = os.path.join(APP, "logs", "20261101T000000", "window1", "exthost", "anysphere.cursor-agent-host", "Cursor Agent Host.log")
os.makedirs(os.path.dirname(CLOG))


def clog(message, **data):
    now = time.time()
    with open(CLOG, "a") as handle:
        handle.write("%s.%03d [info] %s %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(now)), int(now % 1 * 1000), message,
                                                  json.dumps(dict(data, module_version="x"))))


seen_reqs, ext_stop = [], []


def fake_extension():
    """扮演 Cursor 里的 Kiteline 扩展：收请求、回执；「允许」后像 Cursor 那样在 Agent Host 日志里记一行放行"""
    box = os.path.join(CSTATE, "ide")
    while not ext_stop:
        for name in os.listdir(box):
            if name.startswith("req-") and name.endswith(".json") and name not in [r["_name"] for r in seen_reqs]:
                try:
                    req = dict(json.load(open(os.path.join(box, name))), _name=name)
                except (OSError, ValueError):
                    continue
                seen_reqs.append(req)
                if req["cmd"] == "approve":
                    clog("Shell stream: approval gate allowed command", toolCallId="call-9")
                with open(os.path.join(box, "ack.tmp"), "w") as handle:   # 同真扩展：先写临时文件再改名
                    json.dump({"ok": True, "pid": 4242}, handle)
                os.replace(os.path.join(box, "ack.tmp"), os.path.join(box, "ack-%s-4242.json" % req["id"]))
        time.sleep(0.05)


threading.Thread(target=fake_extension, daemon=True).start()
cbeat([])   # 编辑器窗口打开了这个项目，但还没开这个对话（比如它在 Agents 窗口里）
cs = csnap()
check("Cursor：项目在编辑器窗口里开着 → 空闲时也能从手机发消息（电脑端会按回车）", not cs.get("readOnly"), cs)
hub_cursor = W.AgentPlugins([], external=[cursor], off=())
hub_cursor.sessions()
before_reqs = len(seen_reqs)
sent = hub_cursor.handle("cursor", {"cmd": "agent_send", "sessionId": "cur-1", "text": "再跑一遍测试", "ui": ["keys"]})
check("Cursor：空闲时发消息 → 回动作单（切到 Cursor 里这个项目的窗口 → 请插件填字 → 按回车），这时还不碰 Cursor",
      sent.get("ui") == [{"do": "focus", "app": "cursor", "folder": "/p/proj"}, {"do": "plugin", "step": "fill"},
                         {"do": "key", "name": "enter"}] and len(seen_reqs) == before_reqs, (sent, seen_reqs[before_reqs:]))
filled = hub_cursor.handle("cursor", {"cmd": "agent_ui", "sessionId": "cur-1", "step": "fill"})
check("Cursor：电脑端切好窗口后回头请插件填字 → 扩展在那个窗口里打开对话、填进去",
      filled == {"message": "已填入"} and seen_reqs[-1]["cmd"] == "send" and seen_reqs[-1]["text"] == "再跑一遍测试"
      and seen_reqs[-1]["pids"] == [4242], (filled, seen_reqs[-1:]))
try:
    hub_cursor.handle("cursor", {"cmd": "agent_ui", "sessionId": "cur-1", "step": "fill"})
    refused = ""
except RuntimeError as exc:
    refused = str(exc)
check("Cursor：同一份内容不会填第二次", "过期" in refused, refused)
real_emit = W.emit
W.emit = lambda event: None
cwatch = W.Watcher(plugins=hub_cursor)
cwatch.track(hub_cursor.sessions())
plan = cwatch.handle({"cmd": "agent_send", "sessionId": "cur-1", "text": "经 watcher 发", "ui": ["keys"]})
step = cwatch.handle({"cmd": "agent_ui", "sessionId": "cur-1", "step": "fill"})
W.emit = real_emit
check("Cursor：经 watcher 的请求分派同样走得通（agent_send 回动作单、agent_ui 填字）",
      [a["do"] for a in plan.get("ui") or []] == ["focus", "plugin", "key"] and step == {"message": "已填入"}
      and seen_reqs[-1]["text"] == "经 watcher 发", (plan, step))
try:
    hub_cursor.handle("cursor", {"cmd": "agent_send", "sessionId": "cur-1", "text": "旧电脑端"})
    refused = ""
except RuntimeError as exc:
    refused = str(exc)
check("Cursor：电脑端不会按键（旧版本）→ 提示更新 Kiteline，不往 Cursor 里填字", "更新" in refused and seen_reqs[-1]["text"] != "旧电脑端", refused)
cbeat([], folders=("/q/other", "/p/proj"), name="Untitled (Workspace)")   # 多根工作区：窗口标题里只有工作区名
multi = hub_cursor.handle("cursor", {"cmd": "agent_send", "sessionId": "cur-1", "text": "多根工作区", "ui": ["keys"]})
hub_cursor.handle("cursor", {"cmd": "agent_ui", "sessionId": "cur-1", "step": "fill"})
check("Cursor：多根工作区（标题「Untitled (Workspace)」没有目录名）→ 切窗口这一步带上扩展报的工作区名，电脑端按它找窗口",
      (multi.get("ui") or [{}])[0] == {"do": "focus", "app": "cursor", "folder": "/p/proj", "title": "Untitled (Workspace)"}, multi)
check("Cursor：只有这一个窗口 → 填字时不要求扩展核对前台（Linux / Windows 上前台状态晚一会儿才变，一律核对会把能发的拦下）",
      seen_reqs[-1].get("needFocus") is False, seen_reqs[-1])
twin_path = os.path.join(CSTATE, "ide", "win-4343.json")
with open(twin_path, "w") as handle:   # 另一个同名的多根工作区窗口：电脑端按标题切前台可能切错
    json.dump({"pid": 4343, "ts": int(time.time() * 1000), "open": [], "folders": ["/z/elsewhere"], "name": "Untitled (Workspace)"}, handle)
hub_cursor.handle("cursor", {"cmd": "agent_send", "sessionId": "cur-1", "text": "同名窗口", "ui": ["keys"]})
hub_cursor.handle("cursor", {"cmd": "agent_ui", "sessionId": "cur-1", "step": "fill"})
check("Cursor：另有同名窗口 → 填字前让扩展核对自己的窗口在前台（切错了不填，不会按进别的窗口）",
      seen_reqs[-1].get("needFocus") is True and seen_reqs[-1]["text"] == "同名窗口", seen_reqs[-1])
os.remove(twin_path)
cbeat([], folders=("/somewhere/else",))
cs = csnap()
check("Cursor：项目没在任何编辑器窗口里开着（如只用 Agents 窗口）→ 只读，提示点「IDE」切到编辑器窗口",
      cs.get("readOnly") and "IDE" in (cs.get("readOnlyReason") or "") and "IDE" in (cs.get("readOnlyReasonEn") or ""), cs)

# 新一轮：等确认（编辑器的 Agent Host 日志里「prompting」）
chook("beforeSubmitPrompt", prompt="清理一下")
chook("preToolUse", tool_name="Shell", tool_use_id="t3", tool_input={"command": "rm -rf build"})
time.sleep(0.05)
clog("Smart Mode shell preflight state", toolCallId="call-9", conversationId="cur-1", toolName="SHELL")
clog("Shell stream: approval gate reached", toolCallId="call-9", skipApproval=False)
clog("Shell permissions: prompting for empty allowlist", toolCallId="call-9", approvalMode="allowlist")
cs = csnap()
check("Cursor：编辑器在等确认（看它的 Agent Host 日志），工具是 Bash", cs.get("activity") == "waiting" and cs.get("pendingTool") == "Bash"
      and "rm -rf build" in (cs.get("reason") or "") and "rm -rf build" in (cs.get("waitingFor") or ""), cs)
check("Cursor：这一轮不在装了扩展的编辑器窗口里（Agents 窗口）→ 不给按钮，说明去电脑上确认、以后切到编辑器窗口",
      cs.get("readOnly") and "Agents" in (cs.get("readOnlyReason") or "") and not cs.get("pendingOptions"), cs)
cbeat(["cur-1"])
cs = csnap()
check("Cursor：编辑器窗口里开着 → 允许 / 拒绝两个按钮（带英文）",
      not cs.get("readOnly") and [o["key"] for o in cs.get("pendingOptions") or []] == ["esc", "1"]
      and all(o.get("labelEn") for o in cs["pendingOptions"]), cs)
check("Cursor：按 1 → 让开着这个对话的窗口执行「允许」，并核对 Cursor 真的放行了", cursor.key("cur-1", "1") == "已允许"
      and seen_reqs[-1]["cmd"] == "approve" and seen_reqs[-1]["composerId"] == "cur-1" and seen_reqs[-1]["pids"] == [4242], seen_reqs[-1:])
check("Cursor：等确认时按 Esc → 拒绝", cursor.key("cur-1", "esc") == "已拒绝" and seen_reqs[-1]["cmd"] == "reject", seen_reqs[-1:])
check("Cursor：忙时发消息 → 排队，这一轮结束后自动发出", "结束后自动发出" in cursor.send("cur-1", "顺便看下日志", [])
      and json.load(open(os.path.join(CSTATE, "queue", "cur-1.json")))[0]["text"] == "顺便看下日志")
chook("postToolUse", tool_name="Shell", tool_use_id="t3", tool_output=json.dumps({"output": ""}))
cbeat(["cur-1"])
cs = csnap()
check("Cursor：放行 / 拒绝之后 hook 又来了 → 不再算等确认（还在忙）", cs.get("activity") == "busy", cs)
check("Cursor：忙着（不在等确认）时按 Esc → 中断", cursor.key("cur-1", "esc") == "已中断" and seen_reqs[-1]["cmd"] == "cancel", seen_reqs[-1:])
check("Cursor：stop 时把排队的消息交出去", chook("stop", status="aborted") == {"followup_message": "顺便看下日志"})
citems = [i for offset, line in enumerate(open(cevents)) for i in cursor.normalize(offset, json.loads(line))]
check("Cursor：被中断的一轮记一行「已中断」", citems[-1]["t"] == "event" and citems[-1]["text"] == "已中断", citems[-2:])
ext_stop.append(True)

# 远程工作区（Remote-SSH）里的对话：hook 带 CURSOR_CODE_REMOTE=true
os.environ["CURSOR_CODE_REMOTE"] = "true"
chook("sessionStart", cid="cur-remote")
chook("beforeSubmitPrompt", cid="cur-remote", prompt="远程项目里改个文件")
chook("stop", cid="cur-remote", status="completed")
del os.environ["CURSOR_CODE_REMOTE"]
cs = csnap("cur-remote")
check("Cursor：Remote-SSH 里的对话 → 只读，说明无法从手机编辑", cs.get("readOnly") and "无法从手机编辑" in (cs.get("readOnlyReason") or "")
      and cs.get("readOnlyReasonEn"), cs)
chook("sessionEnd", reason="user_close")
check("Cursor：会话关了就不再列出", "cur-1" not in {s["sessionId"] for s in W.AgentPlugins([], external=[cursor], off=()).sessions()})

cursor.disable()
chooks = json.load(open(os.path.join(CHOME, ".cursor", "hooks.json")))["hooks"]
check("Cursor：关掉插件 → 只删自己的 hook，用户的留着", chooks == {"afterFileEdit": [{"command": "./format.sh"}], "stop": [{"command": "./audit.sh"}]}
      and not os.path.exists(os.path.join(CHOME, ".cursor", "hooks", "kiteline")), chooks)
check("Cursor：关掉插件 → 扩展删掉、登记去掉（别人的留着）", not os.path.exists(cext)
      and [e["identifier"]["id"] for e in json.load(open(os.path.join(CHOME, ".cursor", "extensions", "extensions.json")))] == ["someone.else"])
check("Cursor 插件只在 tmux 里的命令行会话给 close", not cursor.closable({"tmuxPane": None}) and cursor.closable({"tmuxPane": "%1"}))

# 月用量：清单 options 里的「显示本月用量」，默认关；打开后读 Cursor 存在本机的登录令牌问它的服务器（这里换成假服务器）
usage_calls = []


class FakeCursorApi(http.server.BaseHTTPRequestHandler):
    status = 200
    percent = 19

    def log_message(self, *args):
        pass

    events = []

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
        usage_calls.append((self.path, self.headers.get("Authorization"), self.headers.get("Connect-Protocol-Version")))
        if self.path.endswith("/GetFilteredUsageEvents"):
            hit = [e for e in FakeCursorApi.events if int(body["startDate"]) <= int(e["timestamp"]) <= int(body["endDate"])]
            size, page = int(body["pageSize"]), int(body["page"])
            body = {"totalUsageEventsCount": len(hit), "usageEventsDisplay": hit[(page - 1) * size:page * size]}
        elif self.path.endswith("/GetCurrentPeriodUsage"):
            body = {"billingCycleStart": "1791432413775", "billingCycleEnd": "1894110813775",
                    "planUsage": {"totalSpend": 38, "autoPercentUsed": 38, "apiPercentUsed": 0, "totalPercentUsed": FakeCursorApi.percent}}
        else:
            body = {"planInfo": {"planName": "Pro", "billingCycleEnd": "1894110813775"}}
        data = json.dumps(body).encode()
        self.send_response(FakeCursorApi.status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


capi = http.server.ThreadingHTTPServer(("127.0.0.1", 0), FakeCursorApi)
threading.Thread(target=capi.serve_forever, daemon=True).start()
cglobals = type(cursor).limits.__globals__
real_backend = cglobals["USAGE_BACKEND"]
cglobals["USAGE_BACKEND"] = "http://127.0.0.1:%d" % capi.server_address[1]
cdb_path = os.path.join(APP, "User", "globalStorage", "state.vscdb")
# 命令行令牌：Mac 在 ~/.cursor，Linux 在 $XDG_CONFIG_HOME/cursor（跟插件一样按系统分）
cli_auth = os.path.join(CHOME, ".cursor", "auth.json") if sys.platform == "darwin" else os.path.join(os.environ["XDG_CONFIG_HOME"], "cursor", "auth.json")
if W.IS_WINDOWS:
    cli_auth = os.path.join(APP, "auth.json")
os.makedirs(os.path.dirname(cdb_path), exist_ok=True)
cdb = sqlite3.connect(cdb_path)
cdb.execute("create table ItemTable (key text unique on conflict replace, value blob)")
cdb.execute("insert into ItemTable values ('cursorAuth/accessToken', 'tok-ide')")
cdb.commit()
cdb.close()
crow = next(r for r in W.AgentPlugins([], external=[cursor], off=()).describe() if r["id"] == "cursor")
check("Cursor：设置页列出「显示本月用量」单项开关（默认关、带打开前的说明）和额度说明",
      [(o["id"], o["on"]) for o in crow.get("options", [])] == [("usage", False)] and "凭证" in crow["options"][0]["optIn"]
      and crow["options"][0]["optInEn"] and crow.get("limitsNote") and crow.get("limitsNoteEn"), str(crow.get("options"))[:200])
check("Cursor：没打开「显示本月用量」→ 不查（不碰令牌、不连服务器）", cursor.limits() is None and usage_calls == [])
W.PLUGIN_OPTIONS_ON.add("cursor.usage")
got = W.AgentPlugins([], external=[cursor], off=()).limits()
check("Cursor：打开后 → 本月用量（按账单月，带重置时间）和套餐名；令牌用编辑器的",
      got == [{"agent": "cursor", "at": got[0]["at"], "plan": "Pro", "windows": [{"kind": "month", "percent": 19.0, "resetsAt": 1894110813775}]}]
      and usage_calls[0] == ("/aiserver.v1.DashboardService/GetCurrentPeriodUsage", "Bearer tok-ide", "1"), str(got) + str(usage_calls))
calls_before = len(usage_calls)
cursor.limits()
check("Cursor：10 分钟内不再问", len(usage_calls) == calls_before)
FakeCursorApi.status = 500
cursor.month = (0.0, cursor.month[1])
check("Cursor：服务器一时出错 → 照样给上次的读数", cursor.limits() == {k: v for k, v in got[0].items() if k != "agent"})
FakeCursorApi.status = 401
cursor.month = (0.0, cursor.month[1])
check("Cursor：令牌过期（401）→ 不给旧读数", cursor.limits() is None)
FakeCursorApi.status = 200
# 每次请求的用量（用量报表）：同一个开关；对话 id 对上 hook 记的项目目录；一页不够翻页；10 分钟内不再问
now_ev = int(time.time() * 1000)
os.makedirs(os.path.join(CSTATE, "meta"), exist_ok=True)
with open(os.path.join(CSTATE, "meta", "ev-1.json"), "w") as handle:
    json.dump({"roots": ["/proj/cursor-app"]}, handle)
FakeCursorApi.events = [{"timestamp": str(now_ev - i * 60000), "model": "cursor-grok-4.6-medium", "conversationId": "ev-1" if i % 2 else "ev-x",
                         "usageEventId": "e%d" % i, "tokenUsage": {"inputTokens": 1000, "outputTokens": 50, "cacheReadTokens": 400, "totalCents": 2.5}}
                        for i in range(150)]
W.PLUGIN_OPTIONS_ON.discard("cursor.usage")
check("Cursor 用量明细：没打开开关 → 不问", cursor.usage(now_ev - 86400000) == [])
W.PLUGIN_OPTIONS_ON.add("cursor.usage")
calls_before = len(usage_calls)
evs = cursor.usage(now_ev - 86400000)
check("Cursor 用量明细：翻页拿全（150 条）、token 和花费、对话对上项目目录",
      len(evs) == 150 and len(usage_calls) - calls_before == 2 and evs[1]["cwd"] == "/proj/cursor-app" and evs[0]["cwd"] is None
      and evs[0]["input"] == 1000 and evs[0]["cacheRead"] == 400 and abs(evs[0]["cost"] - 0.025) < 1e-9 and evs[0]["session"] == "ev-x",
      str(evs[:2]) + str(len(usage_calls) - calls_before))
calls_before = len(usage_calls)
check("Cursor 用量明细：10 分钟内不再问", len(cursor.usage(now_ev - 86400000)) == 150 and len(usage_calls) == calls_before)
cursor.events_at, cursor.events_tried = 0.0, 0.0
FakeCursorApi.events.append({"timestamp": str(now_ev - 500), "model": "gpt-6", "conversationId": "ev-1", "usageEventId": "new",
                             "tokenUsage": {"inputTokens": 7, "outputTokens": 3}})
evs = cursor.usage(now_ev - 86400000)
check("Cursor 用量明细：过了 10 分钟只补新的（不重复记）", len(evs) == 151 and [e for e in evs if e["model"] == "gpt-6"][0]["cost"] is None, len(evs))
os.remove(cdb_path)
os.makedirs(os.path.dirname(cli_auth), exist_ok=True)
with open(cli_auth, "w") as handle:
    json.dump({"accessToken": "tok-cli", "refreshToken": "r"}, handle)
cursor.month = (0.0, None)
check("Cursor：只装了命令行 → 用命令行 auth.json 里的令牌", cursor.limits() and usage_calls[-2][1] == "Bearer tok-cli", str(usage_calls[-2:]))
os.remove(cli_auth)
cursor.month = (0.0, None)
check("Cursor：没登录 → 不报", cursor.limits() is None)
W.PLUGIN_OPTIONS_ON.discard("cursor.usage")
cglobals["USAGE_BACKEND"] = real_backend
capi.shutdown()
capi.server_close()

print("\n== 关闭会话（插件实现了 close 才给 caps close，见 guide/plugin-development.md 4.4）")


class CloserDemo(W.AgentPlugin):
    id, name = "closer-demo", "Closer"

    def sessions(self):
        return [{"sessionId": "c-1", "agent": "closer-demo", "activity": "idle"},
                {"sessionId": "c-2", "agent": "closer-demo", "activity": "idle", "readOnly": True}]

    def close(self, sid):
        return "已关闭 %s" % sid


class PlainDemo(W.AgentPlugin):
    id, name = "plain-demo", "Plain"

    def sessions(self):
        return [{"sessionId": "p-1", "agent": "plain-demo", "activity": "idle"}]


hub = W.AgentPlugins([CloserDemo(), PlainDemo()], external=[], off=())
csnaps = {s["sessionId"]: s for s in hub.sessions()}
check("实现了 close 的插件：会话 caps 带 close", "close" in (csnaps.get("c-1") or {}).get("caps", []), csnaps.get("c-1"))
check("只读的会话不给 close", "close" not in (csnaps.get("c-2") or {}).get("caps", ["close"]), csnaps.get("c-2"))
check("没实现 close 的插件：不给", "close" not in (csnaps.get("p-1") or {}).get("caps", ["close"]), csnaps.get("p-1"))
check("agent_close 交给插件的 close", hub.handle("closer-demo", {"cmd": "agent_close", "sessionId": "c-1"}) == {"message": "已关闭 c-1"})
try:
    hub.handle("plain-demo", {"cmd": "agent_close", "sessionId": "p-1"})
    refused = ""
except RuntimeError as exc:
    refused = str(exc)
check("没实现 close 的插件：关闭时报不支持", "不支持远程关闭" in refused, refused)
check("Qwen 插件实现了 close（tmux 里发 /quit）", type(qwen).close is not W.AgentPlugin.close)

print("\n== 别家 agent 的 token 用量（AgentPlugin.usage → 用量报表，见 guide/plugin-development.md 4.6）")
u_now = int(time.time() * 1000)
u_iso = lambda ms: time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(ms / 1000)) + ".%03dZ" % (ms % 1000)

# Codex：照 0.162 真实记录的样子；token_count 会重复记（只更新额度时），累计值逐次相减
UCODEX = os.path.join(ROOT, "codex-usage")
os.makedirs(os.path.join(UCODEX, "sessions", "2026", "11", "02"))
os.makedirs(os.path.join(UCODEX, "archived_sessions"))
tc = lambda ms, total, last: {"timestamp": u_iso(ms), "type": "event_msg", "payload": {"type": "token_count", "info": {
    "total_token_usage": total, "last_token_usage": last, "model_context_window": 258400}, "rate_limits": {}}}
tok = lambda i, c, o: {"input_tokens": i, "cached_input_tokens": c, "cache_write_input_tokens": 0, "output_tokens": o, "reasoning_output_tokens": 0, "total_tokens": i + o}
with open(os.path.join(UCODEX, "sessions", "2026", "11", "02", "rollout-2026-11-02T08-00-00-cx1.jsonl"), "w") as handle:
    for entry in ({"timestamp": u_iso(u_now - 9000), "type": "session_meta", "payload": {"id": "cx1", "cwd": "/proj/codex-app", "model_provider": "openai"}},
                  {"timestamp": u_iso(u_now - 8000), "type": "turn_context", "payload": {"model": "gpt-6-luna", "cwd": "/proj/codex-app"}},
                  tc(u_now - 7000, tok(24250, 19200, 72), tok(24250, 19200, 72)),
                  tc(u_now - 6000, tok(24250, 19200, 72), tok(24250, 19200, 72)),          # 重复的
                  {"timestamp": u_iso(u_now - 6500), "type": "event_msg", "payload": {"type": "token_count", "info": None, "rate_limits": {}}},
                  tc(u_now - 5000, tok(48588, 42496, 173), tok(24338, 23296, 101))):
        handle.write(json.dumps(entry) + "\n")
with open(os.path.join(UCODEX, "archived_sessions", "rollout-2026-11-01T08-00-00-cx0.jsonl"), "w") as handle:
    for entry in ({"timestamp": u_iso(u_now - 4000), "type": "turn_context", "payload": {"model": "gpt-6-mini", "cwd": "/proj/old"}},
                  tc(u_now - 3000, tok(500, 0, 20), tok(500, 0, 20))):
        handle.write(json.dumps(entry) + "\n")
cx = W.codex_token_usage(u_now - 86400000, UCODEX)
cx_main = [r for r in cx if r["model"] == "gpt-6-luna"]
check("Codex 用量：累计值相减（重复的不算）、输入拆出缓存、带项目和会话",
      len(cx_main) == 1 and cx_main[0]["requests"] == 2 and cx_main[0]["input"] == (24250 - 19200) + (24338 - 23296)
      and cx_main[0]["cacheRead"] == 19200 + 23296 and cx_main[0]["output"] == 173 and cx_main[0]["cwd"] == "/proj/codex-app"
      and cx_main[0]["session"] == "cx1" and cx_main[0]["cost"] is None, str(cx))
check("Codex 用量：归档的会话也算", [r["model"] for r in cx if r["cwd"] == "/proj/old"] == ["gpt-6-mini"], str(cx))
check("Codex 用量：时间段外的不给", W.codex_token_usage(u_now + 7200000, UCODEX) == [])

# Proma：每轮结尾的 result；有 modelUsage 按模型分、带各自花费
proma_write("usage-p", [
    {"type": "assistant", "message": {"content": [{"type": "text", "text": "好"}], "model": "glm-5"}, "_createdAt": u_now - 5000},
    {"type": "result", "subtype": "success", "_createdAt": u_now - 4000, "num_turns": 3, "total_cost_usd": 0.42,
     "usage": {"input_tokens": 300, "output_tokens": 50, "cache_read_input_tokens": 1000, "cache_creation_input_tokens": 200}},
    {"type": "result", "subtype": "success", "_createdAt": u_now - 2000, "num_turns": 2, "total_cost_usd": 0.3,
     "modelUsage": {"glm-5": {"inputTokens": 100, "outputTokens": 10, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.2},
                    "glm-5-air": {"inputTokens": 40, "outputTokens": 4, "costUSD": 0.1}}}])
pu = W.proma_usage_scan(os.path.join(PROMA, "agent-sessions", "usage-p.jsonl"))
glm = [r for r in pu if r["model"] == "glm-5"]
check("Proma 用量：每轮结尾的汇总、花费；modelUsage 按模型分",
      len(glm) == 1 and glm[0]["input"] == 400 and glm[0]["cacheRead"] == 1000 and glm[0]["cacheWrite"] == 200 and glm[0]["requests"] == 5
      and abs(glm[0]["cost"] - 0.62) < 1e-9 and [r["cost"] for r in pu if r["model"] == "glm-5-air"] == [0.1], str(pu))

# DSH：投影缓存里只有累计值 → 记账，涨了多少记多少；文件没变不重复记
UDSH = os.path.join(ROOT, "dsh-usage")
dsh_cache = os.path.join(UDSH, "storages", "session_projcache", "sessions")
os.makedirs(dsh_cache)
ledger = os.path.join(ROOT, "data", "dsh-usage-test.json")


def dsh_proj(sid, totals, steps, when, mtime):
    path = os.path.join(dsh_cache, sid + ".json")
    rows = {"tokenUsage": {"ver": 2, "seq": 1, "val": {"totals": dict(zip(("uncachedInputTokens", "outputTokens", "cacheReadTokens", "cacheWriteTokens"), totals))}},
            "sessionStats": {"ver": 1, "seq": 1, "val": {"steps": steps}}, "timeContext": {"ver": 1, "seq": 1, "val": {"lastMessageTime": when}},
            "modelSelection": {"ver": 1, "seq": 1, "val": {"lastUsed": {"provider": "deepseek-account", "model": "deepseek-flash"}}}}
    with open(path, "w") as handle:
        json.dump({"record": {"identity": {"cwd": "/proj/dsh-app", "createdAt": when}, "rows": rows}}, handle)
    os.utime(path, (mtime, mtime))


dsh_proj("session-a", (1000, 200, 5000, 0), 4, u_now - 7200000, 1000)
first = W.dsh_usage(u_now - 86400000, UDSH, ledger)
check("DSH 用量：第一次看到 → 整段累计记在最后一条消息的时间", len(first) == 1 and first[0]["input"] == 1000 and first[0]["cacheRead"] == 5000
      and first[0]["requests"] == 4 and first[0]["ts"] == u_now - 7200000 and first[0]["model"] == "deepseek-flash" and first[0]["cwd"] == "/proj/dsh-app",
      str(first))
check("DSH 用量：文件没变 → 不重复记", len(W.dsh_usage(u_now - 86400000, UDSH, ledger)) == 1)
dsh_proj("session-a", (1500, 260, 9000, 0), 6, u_now - 60000, 2000)
grown = W.dsh_usage(u_now - 86400000, UDSH, ledger)
check("DSH 用量：涨了 → 只记涨的那部分", len(grown) == 2 and grown[1]["input"] == 500 and grown[1]["output"] == 60 and grown[1]["cacheRead"] == 4000
      and grown[1]["requests"] == 2 and grown[1]["ts"] == u_now - 60000, str(grown))

# OpenCode：数据库 part 表 step-finish 那条；输出 = output + reasoning；只补新的、按 part id 不重复
UOC = os.path.join(ROOT, "oc-usage.db")
odb = sqlite3.connect(UOC)
odb.executescript("create table session (id text primary key, directory text);"
                  "create table message (id text primary key, session_id text, time_created integer, data text);"
                  "create table part (id text primary key, message_id text, session_id text, time_created integer, data text);")
odb.execute("insert into session values ('ses1', '/proj/oc-app')")
odb.execute("insert into message values ('msg1', 'ses1', ?, ?)", (u_now - 9000, json.dumps({"role": "assistant", "modelID": "kimi-k3", "providerID": "moonshot",
                                                                                           "tokens": {"input": 1, "output": 1}, "cost": 0.05})))
step = lambda pid, ms, i, o, r, cr, cost: ("insert into part values (?, 'msg1', 'ses1', ?, ?)", (pid, ms, json.dumps(
    {"type": "step-finish", "sessionID": "ses1", "tokens": {"input": i, "output": o, "reasoning": r, "cache": {"read": cr, "write": 0}}, "cost": cost})))
odb.execute(*step("p1", u_now - 8000, 800, 60, 20, 3000, 0.02))
odb.execute(*step("p2", u_now - 7000, 900, 40, 0, 3500, 0.03))
odb.execute("insert into part values ('p3', 'msg1', 'ses1', ?, ?)", (u_now - 6500, json.dumps({"type": "text", "text": "step-finish 只是一段字"})))
odb.commit()
oc = W.opencode_usage(u_now - 86400000, UOC)
check("OpenCode 用量：每一步一条（不用消息上的）、输出含推理、花费、项目目录",
      sorted((r["input"], r["output"], r["cacheRead"]) for r in oc) == [(800, 80, 3000), (900, 40, 3500)]
      and abs(sum(r["cost"] for r in oc) - 0.05) < 1e-9 and {r["cwd"] for r in oc} == {"/proj/oc-app"} and {r["model"] for r in oc} == {"kimi-k3"}, str(oc))
odb.execute(*step("p4", u_now - 1000, 100, 10, 0, 0, 0))
odb.commit()
odb.close()
oc = W.opencode_usage(u_now - 86400000, UOC)
check("OpenCode 用量：只补新的、不重复", len(oc) == 3 and [r["input"] for r in oc if r["ts"] == u_now - 1000] == [100], str(oc))

# Qwen Code：每次请求一条助手记录；输入含缓存要拆；/branch 抄过来的（forkedFrom）不算
with open(os.path.join(QCHATS, "q-usage.jsonl"), "w") as handle:
    for entry in ({"type": "assistant", "uuid": "qa1", "sessionId": "q-usage", "timestamp": u_iso(u_now - 5000), "cwd": QCWD, "model": "qwen3.6-coder",
                   "usageMetadata": {"promptTokenCount": 5000, "cachedContentTokenCount": 4000, "candidatesTokenCount": 120, "thoughtsTokenCount": 30, "totalTokenCount": 5150}},
                  {"type": "assistant", "uuid": "qa2", "sessionId": "q-usage", "timestamp": u_iso(u_now - 4000), "cwd": QCWD, "model": "qwen3.6-coder",
                   "usageMetadata": {"promptTokenCount": 6000, "candidatesTokenCount": 200, "thoughtsTokenCount": 50, "totalTokenCount": 6200}},
                  {"type": "assistant", "uuid": "qa0", "sessionId": "q-usage", "timestamp": u_iso(u_now - 3000), "cwd": QCWD, "model": "qwen3.6-coder",
                   "forkedFrom": {"sessionId": "q-old", "messageUuid": "qa0"}, "usageMetadata": {"promptTokenCount": 99999, "totalTokenCount": 99999}},
                  {"type": "system", "subtype": "ui_telemetry", "timestamp": u_iso(u_now - 3000), "usageMetadata": {"promptTokenCount": 88888}}):
        handle.write(json.dumps(entry) + "\n")
qu = [r for r in qwen.usage(u_now - 86400000) if r["session"] == "q-usage"]
check("Qwen 用量：输入拆出缓存、输出按 total - prompt（Gemini 思考另算 / OpenAI 含在里面都对）、抄过来的和界面统计不算",
      len(qu) == 1 and qu[0]["input"] == 1000 + 6000 and qu[0]["cacheRead"] == 4000 and qu[0]["output"] == 150 + 200 and qu[0]["requests"] == 2
      and qu[0]["cwd"] == QCWD and qu[0]["cost"] is None, str(qu))


# 合进用量报表：按天 / 模型 / 项目 / agent；agent 没记花费的模型列进「无费率」
class UsageDemo(W.AgentPlugin):
    id, name = "usage-demo", "Usage Demo"

    def usage(self, since_ms):
        return [{"ts": u_now - 1000, "model": "demo-pro", "cwd": "/proj/demo", "session": "d1", "input": 100, "output": 10, "cacheRead": 0,
                 "cacheWrite": 0, "requests": 1, "cost": 0.5},
                {"ts": u_now - 2000, "model": "demo-free", "cwd": "/proj/demo", "session": "d2", "input": 30, "output": 3, "requests": 1, "cost": None},
                {"ts": u_now - 5 * 86400000, "model": "demo-pro", "input": 999, "requests": 1, "cost": 9}]


class BrokenUsage(W.AgentPlugin):
    id, name = "broken-usage", "Broken"

    def usage(self, since_ms):
        raise RuntimeError("坏了")


report = W.usage_report(u_now - 86400000, None, 0, W.AgentPlugins([UsageDemo(), BrokenUsage()], external=[], off=()))
demo = [a for a in report["agents"] if a["agent"] == "usage-demo"]
check("用量报表：插件报的并进总数，按 agent 分（时间段外的不算）",
      demo and demo[0]["input"] == 130 and demo[0]["requests"] == 2 and abs(demo[0]["cost"] - 0.5) < 1e-9 and demo[0]["name"] == "Usage Demo"
      and report["totals"]["input"] >= 130, str(report["agents"]))
check("用量报表：按模型、按项目里有它；没记花费的模型列进「无费率」、会话数算上",
      {"demo-pro", "demo-free"} <= {m["model"] for m in report["models"]} and "/proj/demo" in [p["cwd"] for p in report["projects"]]
      and "demo-free" in report["unpriced"] and "demo-pro" not in report["unpriced"] and report["sessions"] >= 2, str(report)[:400])
check("用量报表：一个插件读用量出错不影响别的", any(a["agent"] == "usage-demo" for a in report["agents"]))


class TokensOnly(W.AgentPlugin):
    id, name = "tokens-only", "Tokens Only"

    def usage(self, since_ms):
        return [{"ts": u_now - 1000, "model": "free-model", "input": 5, "output": 1, "requests": 1, "cost": None}]


report = W.usage_report(u_now - 86400000, None, 0, W.AgentPlugins([UsageDemo(), TokensOnly()], external=[], off=()))
flags = {a["agent"]: a.get("unpriced") for a in report["agents"]}
check("用量报表：一条花费都没记的 agent 标「无费率」（界面写「仅 token」），记了的不标", flags.get("tokens-only") is True and flags.get("usage-demo") is False, str(flags))

# 后台启动配方（AgentPlugin.launch）：命令、恢复参数、字样都是 11-13 在宿主机上照真实画面实测的（见 guide/plugin-development.md 4.3）
print("== 后台启动配方")
recipes = {p.id: p for p in W.load_external_plugins(os.path.join(os.path.dirname(WATCHER), "..", "plugins"))[0]}
expect = {"pi": ("pi", "--session"), "kimi-code": ("kimi", "--session"), "grok": ("grok", "--resume"), "hermes": ("hermes", "--resume"),
          "muse-code": ("muse", "resume"), "antigravity": ("agy", "--conversation"), "codebuddy": ("codebuddy", "--resume"),
          "trae-agent": ("trae-cli", None), "qwen-code": ("qwen", "--resume")}
for pid, (command, flag) in expect.items():
    plugin = recipes.get(pid)
    fresh = plugin.launch("/tmp", None) if plugin else None
    resumed = plugin.launch("/tmp", "abc-123_x") if plugin else None
    check("配方 %s：新开 %s，有就绪字样%s" % (pid, command, "，恢复用 %s 编号" % flag if flag else "，不支持恢复（返回 None）"),
          isinstance(fresh, dict) and fresh["argv"][0] == command and fresh.get("ready")
          and all(isinstance(m, str) and m.strip() for m in fresh.get("ready"))
          and ((resumed is None) if flag is None else (isinstance(resumed, dict) and flag in resumed["argv"] and "abc-123_x" in resumed["argv"])),
          (fresh, resumed))
    if plugin and flag:
        check("配方 %s：恢复编号带空格、分号这类的不给配方（不拼进命令行）" % pid,
              plugin.launch("/tmp", "x; rm -rf /") is None and plugin.launch("/tmp", "a b") is None)
muse_setup = "> 1  Yes, set up the sandbox\n  2  No, exit".lower()
for resume in (None, "abc-123_x"):
    recipe = recipes["muse-code"].launch("/tmp", resume)
    check("Muse Code %s：Windows 沙箱设置要本人确认，不自动按键" % ("恢复" if resume else "新开"),
          any(mark.lower() in muse_setup for mark in recipe["needsUser"])
          and not any(answer["when"].lower() in muse_setup for answer in recipe["answers"]))
check("没给配方的插件（zcode）launch 返回 None", all(recipes[i].launch("/tmp", None) is None for i in ("zcode",) if i in recipes))
# Cursor 12-01 起有配方，但要本机装了 cursor-agent 命令行才给（没装返回 None）
if "cursor" in recipes:
    cfresh, cresumed = recipes["cursor"].launch("/tmp", None), recipes["cursor"].launch("/tmp", "abc-123_x")
    check("配方 cursor：装了命令行才给，恢复用 --resume 编号，编号带空格分号不给",
          (cfresh is None and cresumed is None)
          or (isinstance(cfresh, dict) and cfresh.get("ready") and "--resume" not in cfresh["argv"]
              and "abc-123_x" in cresumed["argv"] and recipes["cursor"].launch("/tmp", "x; rm -rf /") is None),
          (cfresh, cresumed))
if "grok" in recipes:
    # 12-08 Mac 真账号实测：Grok 停在确认框上时发消息，打字 + 回车选中了默认的「Yes, proceed」，被拦下的 rm 被放行。现在先拦住
    gp = recipes["grok"]
    # 插件拿到的 kl 是 create() 时给的对象（测试里是 watcher 全局的一份拷贝）：从 send 的闭包里取出来，换掉读屏、发字
    gk = dict(zip(type(gp).send.__code__.co_freevars, (c.cell_contents for c in type(gp).send.__closure__)))["kl"]
    g_old = (gk.term_screen, gk.tmux_send)
    g_sent = []
    try:
        gp._pid = lambda sid: (1, "pane")
        gk.tmux_send = lambda pid, text, keys, enter: g_sent.append(text)
        gk.term_screen = lambda pane, lines=None: "  2 (●) Yes, proceed\n  3 (○) No, reject (type to add feedback)\n"
        try:
            gp.send("g-1", "再回复一个字", [])
            g_msg = None
        except RuntimeError as exc:
            g_msg = str(exc)
        check("Grok：屏幕上是确认框时不发消息、提示先在确认卡片里选", g_msg and "确认" in g_msg and not g_sent, (g_msg, g_sent))
        gk.term_screen = lambda pane, lines=None: "  ❯ \n"
        gp.approving["g-1"] = True
        try:
            gp.send("g-1", "x", [])
            g_msg = None
        except RuntimeError as exc:
            g_msg = str(exc)
        check("Grok：列表认出在等确认时也不发", g_msg and not g_sent, (g_msg, g_sent))
        gp.approving["g-1"] = False
        check("Grok：不在等确认时照常发", gp.send("g-1", "你好", []) == "已发送" and g_sent == ["你好"], g_sent)
    finally:
        gk.term_screen, gk.tmux_send = g_old
        gp.__dict__.pop("_pid", None)
        gp.approving.pop("g-1", None)
if "cursor" in recipes:
    if os.name != "nt":
        # 12-08 Mac 实测：Cursor 命令行用着用着在后台换成 Grok Build 2.0，cursor-agent 链到 ~/.grok/bin/agent-host。这时起的是 Grok，Cursor 不再给配方（由 Grok 插件接手）
        cg_root = tempfile.mkdtemp(prefix="kl-cursor-grok-")
        cg_path = os.environ.get("PATH", "")
        try:
            os.makedirs(os.path.join(cg_root, ".grok", "bin")); os.makedirs(os.path.join(cg_root, "bin"))
            os.makedirs(os.path.join(cg_root, "cursor-agent", "versions"))
            for target in (os.path.join(cg_root, ".grok", "bin", "agent-host"), os.path.join(cg_root, "cursor-agent", "versions", "cursor-agent")):
                with open(target, "w") as handle:
                    handle.write("#!/bin/sh\n")
                os.chmod(target, 0o755)
            os.environ["PATH"] = os.path.join(cg_root, "bin") + os.pathsep + cg_path
            os.symlink(os.path.join(cg_root, ".grok", "bin", "agent-host"), os.path.join(cg_root, "bin", "cursor-agent"))
            check("配方 cursor：cursor-agent 已换成 Grok（链到 .grok/bin/agent-host）就不给配方", recipes["cursor"].launch("/tmp", None) is None)
            os.remove(os.path.join(cg_root, "bin", "cursor-agent"))
            os.symlink(os.path.join(cg_root, "cursor-agent", "versions", "cursor-agent"), os.path.join(cg_root, "bin", "cursor-agent"))
            real = recipes["cursor"].launch("/tmp", None)
            check("配方 cursor：还是 Cursor 自己的 cursor-agent 照常给", isinstance(real, dict) and real["argv"][0].endswith("cursor-agent"), real)
        finally:
            os.environ["PATH"] = cg_path
            shutil.rmtree(cg_root, ignore_errors=True)
    # Windows 的切换是换掉 cursor-agent.cmd 的内容（不是链接）：脚本里调 .grok\bin\agent-host.exe 就算已换成 Grok
    sw = type(recipes["cursor"]).launch.__code__.co_freevars
    sw_fn = dict(zip(sw, (c.cell_contents for c in type(recipes["cursor"]).launch.__closure__))).get("cli_command")
    sw_fn = dict(zip(sw_fn.__code__.co_freevars, (c.cell_contents for c in sw_fn.__closure__))).get("switched_to_grok") if sw_fn and sw_fn.__closure__ else None
    cw_root = tempfile.mkdtemp(prefix="kl-cursor-win-")
    try:
        with open(os.path.join(cw_root, "cursor-agent.cmd"), "w") as handle:
            handle.write('@echo off\r\nset "CURSOR_INVOKED_AS=%~nx0"\r\n"%~dp0versions\\2026.12.01\\node.exe" "%~dp0versions\\2026.12.01\\index.js" %*\r\n')
        with open(os.path.join(cw_root, "grok-launcher.cmd"), "w") as handle:
            handle.write('@echo off\r\n"%USERPROFILE%\\.grok\\bin\\agent-host.exe" %*\r\n')
        check("Cursor：Windows 启动脚本调 .grok\\bin\\agent-host.exe 算已换成 Grok，Cursor 自己的脚本不算",
              sw_fn is not None and sw_fn(os.path.join(cw_root, "grok-launcher.cmd")) is True
              and sw_fn(os.path.join(cw_root, "cursor-agent.cmd")) is False, sw_fn)
    finally:
        shutil.rmtree(cw_root, ignore_errors=True)

# Codex 排队消息发送（新版桌面版、--no-daemon 终端，见 agent-integration.md（内部文档） 第八节）：往 queue_N.sqlite 加一行，
# 持有会话的 Codex 取走就算发出。这里用一个线程冒充 Codex 取走
print("== Codex 排队消息发送")
os.makedirs(W.CODEX_HOME, exist_ok=True)
qpath = os.path.join(W.CODEX_HOME, "queue_1.sqlite")
qdb = sqlite3.connect(qpath)
qdb.execute("create table queued_items (id text primary key not null, thread_id text not null, payload_json text not null, "
            "queue_order integer not null, created_at_ms integer not null, updated_at_ms integer not null)")
qdb.commit()
qdb.close()
W.CODEX_QUEUE_WAIT = 3
check("排队库认得出（表和列都对）", W.codex_queue_db() == qpath)
taken = []


def codex_takes(after):
    time.sleep(after)
    db = sqlite3.connect(qpath)
    for row in db.execute("select id, thread_id, payload_json, queue_order from queued_items").fetchall():
        taken.append(row)
        db.execute("delete from queued_items where id = ?", (row[0],))
    db.commit()
    db.close()


threading.Thread(target=codex_takes, args=(1,), daemon=True).start()
msg = W.codex_queue_send("t-1", "你好", [], False)
check("空闲时被取走 → 已发送", msg == {"message": "已发送", "later": False}, msg)
payload = json.loads(taken[0][2]) if taken else {}
check("写进去的格式同 Codex 自己的（UserInput.content 里 text + text_elements，client_id）",
      taken and taken[0][1] == "t-1" and payload.get("UserInput", {}).get("content") == [{"type": "text", "text": "你好", "text_elements": []}]
      and payload["UserInput"].get("client_id", "").startswith("kiteline-"), taken)
img = os.path.join(ROOT, "q.png")
with open(img, "wb") as handle:
    handle.write(b"\x89PNG\r\n\x1a\nfake")
content = W.codex_queue_content("看图", [img])
check("图片转成 data: 地址（同 Codex 把 localImage 存进队列的样子）",
      content[1]["type"] == "image" and content[1]["image_url"].startswith("data:image/png;base64,"), content)
msg = W.codex_queue_send("t-2", "忙时发的", [], True)
left = sqlite3.connect(qpath).execute("select count(*) from queued_items where thread_id = 't-2'").fetchone()[0]
check("忙时不等，留在队里回「已排队」", msg["later"] and "已排队" in msg["message"] and left == 1, (msg, left))
rollout = os.path.join(ROOT, "rollout-q.jsonl")
with open(rollout, "w") as handle:
    handle.write('{"type":"event_msg","payload":{"type":"task_started"}}\n{"type":"event_msg","payload":{"type":"turn_aborted"}}\n')
msg = W.codex_queue_send("t-3", "中断后发的", [], False, rollout)
left = sqlite3.connect(qpath).execute("select count(*) from queued_items where thread_id = 't-3'").fetchone()[0]
check("上一轮被中断（排队暂停）：不撤回，如实说排队已暂停", msg["later"] and "暂停" in msg["message"] and left == 1, (msg, left))
with open(rollout, "w") as handle:
    handle.write('{"type":"event_msg","payload":{"type":"task_complete"}}\n{"type":"event_msg","payload":{"type":"task_started"}}\n')
check("一轮还没结束（不看多久没写）→ open", W.codex_rollout_turn_state(rollout) == "open")
with mock.patch.object(W, "CODEX_QUEUE_WAIT", 0):
    msg = W.codex_queue_send("t-stale", "列表还显示空闲", [], False, rollout)
    check("Codex 列表显示空闲但本轮未结束：客户端应收到排队标记", msg.get("later") is True, msg)
with open(rollout, "w") as handle:
    handle.write('{"type":"event_msg","payload":{"type":"task_started"}}\n{"type":"event_msg","payload":{"type":"task_complete"}}\n')
try:
    W.codex_queue_send("t-4", "没人收", [], False, rollout)
    check("没人取走（会话没在 Codex 里打开）→ 报错", False)
except RuntimeError as exc:
    left = sqlite3.connect(qpath).execute("select count(*) from queued_items where thread_id = 't-4'").fetchone()[0]
    check("没人取走（会话没在 Codex 里打开）→ 撤回这条、提示在 Codex 中打开一次", "打开这个会话" in str(exc) and left == 0, (exc, left))
plugin = W.CodexPlugin()
plugin.queued = {"t-5": {"activity": "idle", "transcriptPath": None}}
for name, call in (("按键（中断）", lambda: plugin.key("t-5", "esc")), ("回答提问", lambda: plugin.answer("t-5", [])),
                   ("关闭", lambda: plugin.close("t-5")), ("/goal", lambda: plugin.send("t-5", "/goal 做完", []))):
    try:
        call()
        check("排队发送的会话：%s 如实拒绝" % name, False)
    except RuntimeError as exc:
        check("排队发送的会话：%s 如实拒绝" % name, "Codex 中" in str(exc), str(exc))

# 同项目里两个独立终端 + VS Code。按进程认终端，编辑器只提供明确的副本入口。
from unittest.mock import patch

with patch.object(W, "_CODEX_CONSOLES", {}), patch.object(W, "_CODEX_CWDS", {}), \
        patch.object(W, "process_cwd", return_value=ROOT), patch.object(W, "term_pane", side_effect=lambda pid: "console:%d" % pid):
    consoles = [(71, 100), (72, 110)]
    one = dict(id="old", cwd=ROOT, created_at=101, updated_at=140)
    two = dict(id="new", cwd=ROOT, created_at=111, updated_at=120)
    check("Codex 同目录控制台：旧会话先更新，按建立时间认进程", W.codex_console_pid(consoles, one, set()) == 71
          and W.codex_console_pid(consoles, two, {71}) == 72)
    two["updated_at"] = 160
    check("Codex 同目录控制台：更新顺序颠倒后不交换", W.codex_console_pid(consoles, two, set()) == 72
          and W.codex_console_pid(consoles, one, {72}) == 71)

context_log = os.path.join(ROOT, "rollout-settings.jsonl")
def settings_line(model):
    return json.dumps({"type": "turn_context", "payload": {"model": model, "effort": "high",
                       "sandbox_policy": {"type": "read-only"}}}).encode() + b"\n"

large = (b'{"output":"' + b"x" * 4096 + b'"}\n') * 270
with open(context_log, "wb") as handle:
    handle.write(settings_line("first") + large)
check("Codex 冷启动：超过 1 MiB 的输出之后仍保留模型、模式和强度",
      W.codex_turn_settings(context_log) == {"model": "first", "effort": "high", "mode": "read-only"})
with open(context_log, "ab") as handle:
    handle.write(large + settings_line("second")[:42])
check("Codex 半条记录不丢掉上一轮设置", W.codex_turn_settings(context_log).get("model") == "first")
with open(context_log, "ab") as handle:
    handle.write(settings_line("second")[42:] + large)
check("Codex 拼回跨次写入的下一轮", W.codex_turn_settings(context_log).get("model") == "second")
with open(context_log, "wb") as handle:
    handle.write(b"{}\n")
check("Codex 记录截断后不沿用旧设置", W.codex_turn_settings(context_log) == {})
with open(context_log, "wb") as handle:
    handle.write(settings_line("model-a"))

editor = "11111111-1111-4111-8111-111111111111"
held = [dict(id="holder%d" % i, pid=81000+i, agent="codex", ready=True, sock="mock", cwd=ROOT, startedAt=10)
        for i in range(3)]
for screen, allowed in [("This conversation is open in another app", False), ("", False),
                        ("Yes, proceed. Press enter to confirm or esc to cancel", False),
                        ("───\n› /goal old draft\n───", False), ("› /goal previous\n───\n› Ask anything\n───", True)]:
    holder = dict(held[0], sessionId=editor, prompted=True)
    with patch.object(W, "read_json_file", return_value=holder), patch.object(W, "hosted_call", return_value={"text": screen}), patch.object(hs, "send") as sent:
        try:
            result = hs._join(holder["id"], editor, {"prompt": "test", "submit": True})
        except RuntimeError as error:
            check("Codex 恢复阻止误投 " + repr(screen), not allowed and not sent.called and "Codex" in str(error))
        else:
            check("Codex 正常恢复只发一次", allowed and result["submitted"] and sent.call_count == 1)

def sample_sessions(listed):
    return [dict(sessionId=sid, pid=pid, cwd=ROOT, startedAt=100, agent="codex", entrypoint=entry, activity="idle",
                 transcriptPath=context_log, readOnly=True, readOnlyReason="只能查看")
            for sid, pid, entry in [(editor, None, "codex-vscode"), ("second", 81001, "codex"), ("first", 81000, "codex")]]
with patch.object(W.HOSTED, "entries", return_value=held), patch.object(W.HOSTED, "bound", {}), \
        patch.object(W, "codex_fallback_snapshots", sample_sessions), patch.object(W, "codex_goals", return_value={}), \
        patch.object(W, "term_screen", return_value=""), patch.object(W, "codex_tui_setting", return_value="已切换"), \
        patch.object(W, "agent_command", return_value="/bin/codex"), patch.object(W, "IS_WINDOWS", False), \
        patch.object(W, "CODEX_TUNE_FILE", os.path.join(ROOT, "settings.json")):
    plugin = W.CodexPlugin()
    snaps = {s["sessionId"]: s for s in plugin.sessions()}
    check("Codex 同目录的两个终端顺序反过来，按进程各自对应，无队列也能控制",
          plugin.held == {"first": "holder0", "second": "holder1"} and all(
              {"model", "mode", "goal", "goal-pause"} <= set(snaps[k]["caps"]) and not snaps[k].get("readOnly")
              for k in ("first", "second")))
    check("Codex 扩展不会误认成同目录空闲终端", "hosted" not in snaps[editor] and snaps[editor]["caps"] == ["codex-fork"])
    argv = plugin.launch(ROOT, launch={"fork": editor, "mode": "full-access"})["argv"]
    check("Codex 后台副本按原编号分叉，从只读权限开始", argv[-2:] == ["fork", editor] and "read-only" in argv
          and "model-a" in argv and "model_reasoning_effort=high" in argv)
    try:
        plugin.launch(ROOT + "-other", launch={"fork": editor})
        check("Codex 拒绝跨目录的副本", False)
    except RuntimeError:
        check("Codex 拒绝跨目录的副本", True)
    with patch.object(W, "hosted_call", return_value={"ok": True}) as send:
        plugin.send("second", "second only", [])
        check("Codex 消息只投递到选中的终端", send.call_args[0][0]["id"] == "holder1")
        # 走真实上传和终端发送格式，再从两种 rollout 记录读回，纯图的本地占位靠 images 撤掉。
        watcher = W.Watcher({"codex": plugin})
        watcher.agents["second"] = "codex"
        with patch.object(W, "INBOX_DIR", os.path.join(ROOT, "测试 inbox")):
            photos = [watcher.handle({"cmd": "put_file", "name": name, "data": data})["path"]
                      for name, data in [("一.jpg", "YWJj"), ("二.png", "ZGVm")]]
            for caption, paths in [("", photos[:1]), ("", photos), ("对比\n这两张", photos),
                                   ("请查看我发来的图片：", photos)]:
                plugin.send("second", caption, paths)
                message = send.call_args[0][1]["text"]
                content = [{"type": "input_text", "text": message}]
                rows = [rollout_line("response_item", {"type": "message", "role": "user", "content": content}),
                        rollout_line("event_msg", {"type": "item_completed", "item": {"type": "UserMessage", "content": content}})]
                for row in rows:
                    users = W.normalize_codex_line(20, row)
                    check("Codex 终端回显 %s %s %d 张图" % (row["type"], repr(caption), len(paths)),
                          len(users) == 1 and users[0]["text"] == caption and
                          [img["ref"] for img in users[0].get("images", [])] == ["f:" + path for path in paths])
            check("Codex 终端回显的多张图片可按顺序打开",
                  [watcher.handle({"cmd": "media", "sessionId": "second", "ref": img["ref"]})["data"]
                   for img in users[0].get("images", [])] == ["YWJj", "ZGVm"])
            content[0]["text"] = "旧格式\n[附图] " + "\n[附图] ".join(photos)
            user = W.normalize_codex_line(21, rows[0])[0]
            check("Codex 仍能识别独立成行的附图", user["text"] == "旧格式" and
                  [img["ref"] for img in user.get("images", [])] == ["f:" + path for path in photos])
            for note in ("示例 [附图] /tmp/demo.jpg", "示例 [附图] " + photos[0] + " 只是示例",
                         "示例 [附图] " + os.path.join(W.INBOX_DIR, "..", "外部.jpg")):
                content[0]["text"] = note
                user = W.normalize_codex_line(21, rows[0])[0]
                check("Codex 保留正文中的标记和无效路径", user["text"] == note and not user.get("images"))
    with patch.object(W, "hosted_call", side_effect=RuntimeError("后台会话没有响应")):
        try:
            plugin.send("first", "/goal 不应保留", [])
            check("Codex 目标失败应报错", False)
        except RuntimeError as exc:
            check("Codex 目标失败应报错", "没有响应" in str(exc))
        snap = next(s for s in plugin.sessions() if s["sessionId"] == "first")
        check("Codex 目标投递失败还原强度，不保存虚假的目标", not snap.get("goal") and snap["agentOptions"]["effort"] == "high"
              and "goal:first" not in W._codex_overrides_load())
    with patch.object(W, "hosted_call", return_value={"ok": True}):
        plugin.send("first", "/goal 原目标", [])
    with patch.object(W, "hosted_call", return_value={"error": "发送失败"}):
        try:
            plugin.send("first", "/goal 新目标", [])
        except RuntimeError:
            pass
        check("Codex 替换目标失败时保留原目标", W._codex_overrides_load()["goal:first"]["text"] == "原目标")

with patch.object(W, "codex_state_db", return_value=fb_db), \
        patch.object(W, "_codex_processes", return_value={"cli": [(7, 1)], "desktop": False, "vscode": False}), \
        patch.object(W, "_codex_rollout_owners", return_value={"rollout-live.jsonl": {7}}):
    check("Codex 关闭后同目录还有别的终端，不把旧会话当成活跃会话", W.codex_fallback_snapshots(set()) == [])

old_sid = "11111111-1111-4111-8111-333333333333"
old_file = os.path.join(ROOT, "rollout-old-" + old_sid + ".jsonl")
shutil.copyfile(context_log, old_file)
with sqlite3.connect(fb_db) as db:
    db.execute("insert into threads values (?,?,?,?,?,?,?,0,?,'user','old')", (old_sid, old_file, 1, 2, "cli", ROOT, "old", "codex-tui"))
db.close()
with patch.object(W, "codex_state_db", return_value=fb_db), \
        patch.object(W, "_codex_processes", return_value={"cli": [(7, 1)], "desktop": False, "vscode": False}), \
        patch.object(W, "_codex_rollout_owners", return_value={os.path.basename(old_file): {7}}), patch.object(W, "IS_WINDOWS", False):
    check("Codex 仍打开的旧终端不受时间窗口限制", [s["sessionId"] for s in W.codex_fallback_snapshots(set())] == [old_sid])

shutil.rmtree(ROOT, ignore_errors=True)
if os.path.exists("/tmp/kl-agents-%d.sock" % os.getpid()):
    os.remove("/tmp/kl-agents-%d.sock" % os.getpid())
print("\nagents：%d 项通过，%d 项失败" % (PASS[0], len(FAIL)))
sys.exit(1 if FAIL else 0)
