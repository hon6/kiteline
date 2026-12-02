#!/bin/bash
# 电脑互联 + 会话群席位：两个隔离的电脑端后台（合成会话、dry-run）互联，A 的群拉 B 上的 agent
#   bash desktop/tests/run-peer-seats.sh [python]     默认用 PATH 里的 python3（要装着 cryptography）
# 查：名单里出现 B 这台电脑（模型列表是 B 的）、B 上后台开会话并记成外来席位、A 的群里出现该成员、
#     两台电脑各自推给 watcher 的群名单分开存、不互相覆盖
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$(dirname "$HERE")")"
PY="${1:-${KITELINE_PYTHON:-python3}}"
TMP="$(mktemp -d /tmp/klgr-peer.XXXXXX)"
PA=$((20000 + RANDOM % 9000)); PB=$((30000 + RANDOM % 9000))
PIDS=()
cleanup() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done; cat "$TMP"/*/fake/pids 2>/dev/null | xargs -r kill 2>/dev/null; [ -n "${KEEP:-}" ] || rm -rf "$TMP"; }
trap cleanup EXIT
start() {  # 名字 端口
  local D="$TMP/$1"; mkdir -p "$D/config"
  "$PY" "$ROOT/tests/fixture.py" "$D/fake" >/dev/null
  cat > "$D/config/config.json" <<JSON
{"sources":[{"id":"local","name":"本机","kind":"local","remoteWatcherPath":"$D/bin/ccpulse-watch.py"}],
 "mobile":{"enabled":true,"port":$2,"bindAddress":"127.0.0.1","token":"tok-$1","installAgentSkill":false,"remoteEnabled":false}}
JSON
  ( cd "$ROOT/desktop" && CCPULSE_CONFIG_DIR="$D/config" CCPULSE_DRY_RUN=1 KITELINE_TEST_PEER_ALLOW=1 CCPULSE_FAKE_TRANSCRIPT="帮我看一下首页的按钮" \
    CCPULSE_SESSIONS_DIR="$D/fake/sessions" CCPULSE_DATA_DIR="$D/fake/data" CLAUDE_CONFIG_DIR="$D/fake/claude" CODEX_HOME="$D/codex" \
    CCPULSE_PLUGIN_INDEX="http://127.0.0.1:9/plugins/index.json" exec "$PY" -m kiteline --headless --no-tray > "$D/app.out" 2>&1 ) &
  PIDS+=($!)
  for _ in $(seq 1 60); do curl -s -o /dev/null "http://127.0.0.1:$2/" && break; sleep 0.25; done
}
start a "$PA"; start b "$PB"; sleep 3
"$PY" - "$PA" "$PB" "$TMP" <<'PYEOF'
import json, sys, time, urllib.request, os
pa, pb, tmp = sys.argv[1], sys.argv[2], sys.argv[3]
fails = []
def call(port, tok, path, body=None, timeout=120):
    req = urllib.request.Request("http://127.0.0.1:%s%s" % (port, path), data=json.dumps(body).encode() if body is not None else None, method="POST" if body is not None else "GET")
    req.add_header("X-CCP-Token", tok); req.add_header("Content-Type", "application/json")
    try:
        return json.loads(urllib.request.urlopen(req, timeout=timeout).read() or b"{}")
    except urllib.error.HTTPError as err:
        return json.loads(err.read() or b"{}")
A = lambda path, body=None: call(pa, "tok-a", path, body)
B = lambda path, body=None: call(pb, "tok-b", path, body)
def check(name, ok, detail=""):
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok else "  ← " + str(detail)[:400]))
    if not ok: fails.append(name)
code = B("/api/desktop/pairing", {"renew": True}).get("code")
added = A("/api/desktop/sources/peer/add", {"address": "127.0.0.1:%d" % (int(pb) + 1), "code": code})
check("A 添加电脑 B", added.get("ok") is True, added)
for _ in range(40):
    sessions = A("/api/state").get("sessions", [])
    if any(s["key"].startswith("kl:") for s in sessions): break
    time.sleep(0.5)
check("A 看得到 B 的会话", any(s["key"].startswith("kl:") for s in sessions), [s["key"] for s in sessions])
agents = A("/api/groups/agents")
claude = next((a for a in agents.get("agents", []) if a["id"] == "claude-code"), {"devices": []})
remote = next((d for d in claude["devices"] if str(d.get("sourceId", "")).startswith("kl:")), None)
check("名单里 Claude Code 下有 B 这台电脑", remote is not None, claude)
check("B 这台带它自己的模型列表、能不能开由它说了算", bool(remote) and isinstance(remote.get("models"), list) and len(remote["models"]) >= 4 and "ok" in remote, remote)
mine = [d for d in claude["devices"] if not str(d.get("sourceId", "")).startswith("kl:")]
check("A 自己的来源也在、没被重复列", len(mine) == 1 and len([d for d in claude["devices"] if str(d.get("sourceId", "")).startswith("kl:")]) == 1, claude["devices"])
back = B("/api/groups/agents")
check("B 自己问名单不出错（它没加 A，只列自己）", back.get("ok") is True and all(not str(d.get("sourceId", "")).startswith("kl:") for a in back["agents"] for d in a["devices"]), back)
own = [s for s in sessions if not s["key"].startswith("kl:")]
busy = next(s for s in own if s["title"] == "首页卡片间距"); plan = next(s for s in own if s["title"] == "订单导出功能")
gid = A("/api/groups/create", {"keys": [busy["key"], plan["key"]], "name": "跨电脑分工"})["group"]["id"]
A("/api/groups/member", {"id": gid, "key": busy["key"], "lead": True})
cwd = os.path.join(tmp, "b", "fake", "src", "admin")
os.makedirs(cwd, exist_ok=True)
if remote and not remote.get("ok"):
    print("    （B 上 Claude Code 不能后台开：%s）" % remote.get("reason"))
seat = A("/api/groups/seat", {"id": gid, "sourceId": remote["sourceId"] if remote else "", "agent": "claude-code", "cwd": cwd, "role": "测试", "duty": "跑回归", "model": "claude-haiku-5-5", "effort": "high"})
check("A 的群拉 B 上的 Claude Code：接口收下", seat.get("ok") is True, seat)
member = None
for _ in range(40):
    group = next(g for g in A("/api/groups")["items"] if g["id"] == gid)
    member = next((m for m in group["members"] if m.get("seat")), None)
    if member or not group.get("starting"): break
    time.sleep(0.5)
check("席位进群：key 是 B 的来源、带角色和模型", bool(member) and member["key"].startswith("kl:") and member.get("role") == "测试" and member.get("model") == "claude-haiku-5-5", group.get("members"))
logb = open(os.path.join(tmp, "b", "config", "ccpulse.log"), encoding="utf-8", errors="replace").read() if os.path.exists(os.path.join(tmp, "b", "config", "ccpulse.log")) else open(os.path.join(tmp, "b", "app.out"), encoding="utf-8", errors="replace").read()
check("B 上后台开了会话（dry-run 日志）、带群说明和模型", "[dry-run] 群席位" in logb and "跨电脑分工" in logb and "claude-haiku-5-5" in logb, logb[-600:])
check("B 记下这是别的电脑的群开的席位", "替别的电脑的群「跨电脑分工」" in logb, logb[-300:])
saved = json.load(open(os.path.join(tmp, "b", "config", "groups.json"), encoding="utf-8"))
check("B 的 groups.json 里有 guests、没有多出群", len(saved.get("guests") or []) == 1 and not saved.get("groups"), saved)
bad = A("/api/groups/seat", {"id": gid, "sourceId": remote["sourceId"] if remote else "", "agent": "claude-code", "cwd": ""})
check("没选项目：拒绝", bad.get("ok") is False and "项目" in str(bad.get("error")), bad)
bad = A("/api/groups/seat", {"id": gid, "sourceId": remote["sourceId"] if remote else "", "agent": "不存在的 agent!", "cwd": cwd})
check("agent 名不合法：拒绝", bad.get("ok") is False, bad)
time.sleep(3)
for name in ("a", "b"):
    path = os.path.join(tmp, name, "fake", "data", "groups.json")
    data = json.load(open(path, encoding="utf-8")) if os.path.exists(path) else {}
    owners = data.get("owners") or {}
    print("    %s 的 watcher 群名单：%s" % (name, {k[:8]: [g.get("name") for g in v.get("items", [])] for k, v in owners.items()}))
    if name == "b":
        check("B 的 watcher 存着两台电脑各自的名单，A 的群在里面", len(owners) == 2 and any(g.get("name") == "跨电脑分工" for v in owners.values() for g in v.get("items", [])), data)
    else:
        check("A 的 watcher 存着自己那份", any(g.get("name") == "跨电脑分工" for v in owners.values() for g in v.get("items", [])), data)
# B 自己建个群再清掉：不把 A 推来的那份盖掉
bs = [s for s in B("/api/state").get("sessions", []) if not s["key"].startswith("kl:")]
gb = B("/api/groups/create", {"keys": [bs[0]["key"], bs[1]["key"]], "name": "B 自己的群"})["group"]["id"]
time.sleep(3)
data = json.load(open(os.path.join(tmp, "b", "fake", "data", "groups.json"), encoding="utf-8"))
names = sorted(g.get("name") for v in data["owners"].values() for g in v.get("items", []))
check("B 建自己的群后，两份名单都在", names == ["B 自己的群", "跨电脑分工"], names)
sent = A("/api/groups/send", {"id": gid, "text": "回归跑一下", "to": [member["key"]] if member else []})
time.sleep(4)
logb = open(os.path.join(tmp, "b", "config", "ccpulse.log"), encoding="utf-8", errors="replace").read() if os.path.exists(os.path.join(tmp, "b", "config", "ccpulse.log")) else ""
print("    A 发给席位：", str(sent)[:160])
state_b = B("/api/state").get("sessions", [])
print("\n%s" % ("全部通过 ✓" if not fails else "有失败项 ✗：" + "；".join(fails)))
sys.exit(1 if fails else 0)
PYEOF
S=$?
[ $S -ne 0 ] && { echo "--- A"; tail -15 "$TMP/a/app.out"; echo "--- B"; tail -15 "$TMP/b/app.out"; }
exit $S
