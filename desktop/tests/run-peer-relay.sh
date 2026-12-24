#!/bin/bash
# 电脑之间经中继（多 agent 协作第三期）：本地推送网关（中继的小程序通道 + Pro 校验）+ 两个隔离的电脑端后台（合成会话、dry-run）
#   KITELINE_PUSH_BIN=<relay/push 编出的本机可执行文件> bash desktop/tests/run-peer-relay.sh [python]
#   （编法：cd relay/push && GOOS=linux GOARCH=amd64 go build -o /tmp/tars-push .）
# 查：A 经一个可开关的转发口直连 B；断开后没 Pro 提示要 Pro；iPhone 订阅凭证（假苹果证书签）替 A 开通后 A 经中继连上 B、
#     会话回来、取历史、发消息；转发口恢复后换回直连；不带通行证连中继 402；不填地址凭验证码经中继添加。
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$(dirname "$HERE")")"
PY="${1:-${KITELINE_PYTHON:-python3}}"
BIN="${KITELINE_PUSH_BIN:?要用 KITELINE_PUSH_BIN 指向编好的 relay/push}"
TMP="$(mktemp -d /tmp/klrelay.XXXXXX)"
# Windows（Git Bash）：换成 C:/… 写法，Windows 版 Python 和配置文件里的路径才认得
command -v cygpath >/dev/null && TMP="$(cygpath -m "$TMP")"
PP=$((10000 + RANDOM % 9000)); PA=$((20000 + RANDOM % 9000)); PB=$((30000 + RANDOM % 9000)); FWD=$((40000 + RANDOM % 9000))
PIDS=()
# 测试实例启动时会释放 ~/.ccpulse/ccpulse-watch.py：开始前备份、结束后放回
WATCH="$HOME/.ccpulse/ccpulse-watch.py"
[ -f "$WATCH" ] && cp -p "$WATCH" "$TMP/watch.bak"
cleanup() {
  for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done
  if command -v taskkill >/dev/null; then   # Windows：合成会话的进程是 Windows 进程号，要用 taskkill（连同 venv 启动器的子进程）
    for p in $(cat "$TMP"/*/fake/pids 2>/dev/null); do taskkill //F //T //PID "$p" >/dev/null 2>&1; done
  else
    cat "$TMP"/*/fake/pids 2>/dev/null | xargs -r kill 2>/dev/null
  fi
  [ -f "$TMP/watch.bak" ] && cp -p "$TMP/watch.bak" "$WATCH"
  [ -n "${KEEP:-}" ] || rm -rf "$TMP"
}
trap cleanup EXIT

# 本地网关：测试用的 APNs 密钥（随手生成，不发推送）、假苹果根证书
"$PY" "$HERE/fake_apple.py" "$TMP" init
"$PY" - "$TMP/push.p8" <<'PYEOF'
import sys
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
open(sys.argv[1], "wb").write(ec.generate_private_key(ec.SECP256R1()).private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
PYEOF
TARS_PUSH_KEY="$TMP/push.p8" TARS_PUSH_KEY_ID=TEST TARS_PUSH_TEAM_ID=TEST TARS_PUSH_LISTEN="127.0.0.1:$PP" TARS_MP_REQUIRE_PRO=1 \
  TARS_MP_STATE="$TMP/mppay.json" TARS_APPLE_ROOT_FILE="$TMP/root.pem" "$BIN" > "$TMP/push.out" 2>&1 &
PIDS+=($!)
for _ in $(seq 1 40); do curl -s -o /dev/null "http://127.0.0.1:$PP/push/health" && break; sleep 0.25; done

start() {  # 名字 端口 小程序入口端口
  local D="$TMP/$1"; mkdir -p "$D/config"
  "$PY" "$ROOT/tests/fixture.py" "$D/fake" >/dev/null
  cat > "$D/config/config.json" <<JSON
{"sources":[{"id":"local","name":"本机","kind":"local","remoteWatcherPath":"$D/bin/ccpulse-watch.py"}],
 "mobile":{"enabled":true,"port":$2,"bindAddress":"127.0.0.1","token":"tok-$1","installAgentSkill":false,
           "remoteEnabled":true,"relayURL":"http://127.0.0.1:$PP","mpPort":$3}}
JSON
  ( cd "$ROOT/desktop" && CCPULSE_CONFIG_DIR="$D/config" CCPULSE_DRY_RUN=1 KITELINE_TEST_PEER_ALLOW=1 CCPULSE_FAKE_TRANSCRIPT="帮我看一下首页的按钮" \
    CCPULSE_SESSIONS_DIR="$D/fake/sessions" CCPULSE_DATA_DIR="$D/fake/data" CLAUDE_CONFIG_DIR="$D/fake/claude" CODEX_HOME="$D/codex" \
    CCPULSE_PAIR_GATEWAY="http://127.0.0.1:$PP/pair" KITELINE_PRO_GATEWAY="http://127.0.0.1:$PP" \
    CCPULSE_PLUGIN_INDEX="http://127.0.0.1:9/plugins/index.json" CCPULSE_BROWSER_PORT=$(($2 + 7)) \
    exec "$PY" -m kiteline --headless --no-tray > "$D/app.out" 2>&1 ) &
  PIDS+=($!)
  for _ in $(seq 1 60); do curl -s -o /dev/null "http://127.0.0.1:$2/" && break; sleep 0.25; done
}
start a "$PA" $((PA + 5)); start b "$PB" $((PB + 5)); sleep 4

"$PY" - "$PA" "$PB" "$PP" "$FWD" "$TMP" "$HERE" <<'PYEOF'
import base64, hashlib, json, os, socket, subprocess, sys, threading, time, urllib.parse, urllib.request, urllib.error
pa, pb, pp, fwd, tmp, here = sys.argv[1:7]
fails = []
def call(port, tok, path, body=None, timeout=120, method=None):
    req = urllib.request.Request("http://127.0.0.1:%s%s" % (port, path), data=json.dumps(body).encode() if body is not None else None,
                                 method=method or ("POST" if body is not None else "GET"))
    if tok: req.add_header("X-CCP-Token", tok)
    req.add_header("Content-Type", "application/json")
    try:
        return json.loads(urllib.request.urlopen(req, timeout=timeout).read() or b"{}")
    except urllib.error.HTTPError as err:
        try: return dict(json.loads(err.read() or b"{}"), _code=err.code)
        except ValueError: return {"_code": err.code}
A = lambda path, body=None, **kw: call(pa, "tok-a", path, body, **kw)
B = lambda path, body=None, **kw: call(pb, "tok-b", path, body, **kw)
G = lambda path, body=None: call(pp, None, path, body)
def check(name, ok, detail=""):
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok else "  ← " + str(detail)[:500]))
    if not ok: fails.append(name)
def wait(fn, secs=90, step=1.0):
    end = time.time() + secs
    while time.time() < end:
        value = fn()
        if value: return value
        time.sleep(step)
    return fn()

# 可开关的转发口：A 经它连 B 的 HTTPS（关掉 = 「不在同一网络」）
class Forwarder:
    def __init__(self, port, target):
        self.port, self.target, self.sock, self.conns = port, target, None, []
    def on(self):
        self.sock = socket.socket(); self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.sock.bind(("127.0.0.1", self.port)); self.sock.listen(16)
        threading.Thread(target=self._accept, args=(self.sock,), daemon=True).start()
    def off(self):
        s, self.sock = self.sock, None
        if s: s.close()
        for c in self.conns:
            try: c.shutdown(socket.SHUT_RDWR); c.close()
            except OSError: pass
        self.conns = []
    def _accept(self, s):
        while self.sock is s:
            try: c, _ = s.accept()
            except OSError: return
            try: u = socket.create_connection(("127.0.0.1", self.target))
            except OSError: c.close(); continue
            self.conns += [c, u]
            for x, y in ((c, u), (u, c)):
                threading.Thread(target=self._pipe, args=(x, y), daemon=True).start()
    def _pipe(self, x, y):
        try:
            while True:
                d = x.recv(65536)
                if not d: break
                y.sendall(d)
        except OSError: pass
        for z in (x, y):
            try: z.close()
            except OSError: pass
fw = Forwarder(int(fwd), int(pb) + 1); fw.on()

def peers_of(name):
    return json.load(open(os.path.join(tmp, name, "config", "peers.json")))
def peer_row():
    rows = A("/api/desktop/sources").get("peers") or []
    return rows[0] if rows else {}
def kl_sessions():
    return [s for s in A("/api/state").get("sessions", []) if s["key"].startswith("kl:")]

# 1. 先直连互联
code = B("/api/desktop/pairing", {"renew": True}).get("code")
added = A("/api/desktop/sources/peer/add", {"address": "127.0.0.1:%s" % fwd, "code": code})
check("A 经转发口添加 B（直连）", added.get("ok") is True, added)
check("A 看得到 B 的会话（直连）", bool(wait(kl_sessions, 30)), A("/api/state").get("sessions"))
peer = (peers_of("a") or [{}])[0]
check("A 记下了 B 的通道公钥和中继", len(peer.get("mk") or "") >= 43 and peer.get("relay") == "http://127.0.0.1:%s" % pp, peer)
bpeer = (peers_of("b") or [{}])[0]
check("B 也记下了 A 的通道公钥和中继", len(bpeer.get("mk") or "") >= 43 and bpeer.get("relay") == "http://127.0.0.1:%s" % pp, bpeer)
bind = json.load(open(os.path.join(tmp, "b", "config", "mp-bind.json")))
mk_a = base64.urlsafe_b64decode(bpeer["mk"] + "=" * (-len(bpeer["mk"]) % 4)).hex()
check("B 把 A 的令牌和 A 的通道公钥绑上了", mk_a in bind.values(), bind)

# 2. 断开：没有 Pro → 提示要 Pro
fw.off()
row = wait(lambda: (lambda r: r if "Pro" in str(r.get("problem")) else None)(peer_row()), 90)
check("断开后没 Pro：来源页写明经中继要 Kiteline Pro", "Pro" in str((row or {}).get("problem")), peer_row())

# 3. 不带通行证直接连中继：402
host_id = base64.urlsafe_b64encode(hashlib.sha256(base64.urlsafe_b64decode(peer["mk"] + "=" * (-len(peer["mk"]) % 4))).digest()[:12]).decode().rstrip("=")
s = socket.create_connection(("127.0.0.1", int(pp)))
s.sendall(("GET /mp/c/%s HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n" % host_id).encode())
check("不带通行证连 B 的中继通道：402", b" 402 " in s.recv(200)); s.close()

# 4. iPhone 用订阅凭证替 A 开通
pro = A("/api/pro")
check("A 有设备码、未开通", len(pro.get("device") or "") == 20 and pro.get("pro") is False, pro)
check("互联的电脑拿不到设备码", call(pb, json.load(open(os.path.join(tmp, "a", "config", "peers.json")))[0]["token"], "/api/pro").get("_code") == 403)
expired = subprocess.check_output([sys.executable, os.path.join(here, "fake_apple.py"), tmp, "sign", "-1"]).decode().strip()
check("过期的订阅凭证被拒", G("/mp/pay/apple", {"device": pro["device"], "jws": expired}).get("_code") == 402)
jws = subprocess.check_output([sys.executable, os.path.join(here, "fake_apple.py"), tmp, "sign", "30"]).decode().strip()
bound = G("/mp/pay/apple", {"device": pro["device"], "jws": jws, "platform": "computer"})
check("网关验过订阅凭证、绑定 A", bound.get("pro") is True and bound.get("bound") is True, bound)
after = A("/api/desktop/pro/refresh", {})
check("A 刷新后已开通、有小程序码地址", after.get("pro") is True and "bindcode?d=" in (after.get("bindcode") or ""), after)
row = wait(lambda: (lambda r: r if r.get("via") == "relay" and not r.get("problem") else None)(peer_row()), 90)
check("A 改经中继连上 B", bool(row), peer_row())
sessions = wait(kl_sessions, 60)
check("经中继：B 的会话回到 A 的列表", bool(sessions), A("/api/state").get("sessions"))
if sessions:
    key = sessions[0]["key"]
    hist = A("/api/history?key=" + urllib.parse.quote(key, safe=""))
    check("经中继：取 B 会话的历史", isinstance(hist, dict) and hist.get("_code") is None and ("items" in hist or "messages" in hist or "entries" in hist), str(hist)[:300])
    idle = next((x for x in sessions if x.get("activity") in ("idle", "done")), next((x for x in sessions if x.get("activity") != "waiting"), sessions[0]))
    sent = A("/api/send?key=" + urllib.parse.quote(idle["key"], safe=""), {"text": "经中继发的一句"})
    check("经中继：给 B 的会话发消息", sent.get("ok") is True or sent.get("queued") or sent.get("later"), sent)
    logb = open(os.path.join(tmp, "b", "app.out"), encoding="utf-8", errors="replace").read()
    check("B 上记了经中继来的请求", "经中继发的一句" in logb or "dry-run" in logb, logb[-400:])

# 5. 转发口恢复：换回直连
fw.on()
row = wait(lambda: (lambda r: r if r.get("via") == "direct" else None)(peer_row()), 90)
check("地址又通了：换回直连", bool(row), peer_row())
check("换回直连后会话仍在", bool(wait(kl_sessions, 60)))

# 6. 不填地址、凭验证码经中继添加
peer_id = peers_of("a")[0]["id"]
A("/api/desktop/sources/peer/remove", {"id": peer_id})
fw.off()
time.sleep(2)
code = B("/api/desktop/pairing", {"renew": True}).get("code")
import ssl
pem = open(os.path.join(tmp, "b", "config", "tls", "ca.pem")).read()
der = ssl.PEM_cert_to_DER_cert(pem)
ann = G("/pair/announce", {"key": hashlib.sha256(("kiteline-pair/%s" % code).encode()).hexdigest(), "id": "ab" * 32,
                           "relay": "http://127.0.0.1:%s" % pp, "fp": hashlib.sha256(der).hexdigest(), "mk": peer["mk"]})
# B 有点对点组件时自己已经报上去了（409 = 这个码已被它占着），没有时用这里模拟的
found = G("/pair/find?key=" + hashlib.sha256(("kiteline-pair/%s" % code).encode()).hexdigest())
check("B 显示验证码时报到服务器，带着通道公钥", (ann.get("ok") is True or ann.get("_code") == 409) and found.get("mk") == peer["mk"], (ann, found))
wrong_code = "000000" if str(code) != "000000" else "111111"
bad = A("/api/desktop/sources/peer/add", {"address": "", "code": wrong_code})
check("错的验证码：查不到", bad.get("ok") is False and any(
    msg in str(bad.get("error")) for msg in ("没找到这个验证码", "No computer found for this code")), bad)
added = A("/api/desktop/sources/peer/add", {"address": "", "code": code})
check("不填地址、凭验证码经中继添加 B", added.get("ok") is True, added)
check("经中继添加后 B 的会话出现在 A", bool(wait(kl_sessions, 60)), A("/api/state").get("sessions"))
row = peer_row()
check("经中继添加的显示走中继", row.get("via") == "relay", row)

loga = open(os.path.join(tmp, "a", "app.out"), encoding="utf-8", errors="replace").read()
print("\n".join(l for l in loga.splitlines() if "中继" in l or "Pro" in l)[-1500:])
print("\n结果：%d 项失败" % len(fails) if fails else "\n结果：全部通过")
sys.exit(1 if fails else 0)
PYEOF
RESULT=$?

# SHOTS=<目录> KITELINE_CLIENT=<客户端可执行文件>：离屏截客户端设置页（A 已开通、经中继连着 B；B 没开通，显示开通引导）
if [ -n "${SHOTS:-}" ] && [ -n "${KITELINE_CLIENT:-}" ]; then
  mkdir -p "$SHOTS"
  "$KITELINE_CLIENT" --render "$SHOTS/x.png" --server "http://127.0.0.1:$PA" --token tok-a --size 1120x760 \
    --steps "wait:3;settings:sources:900;wait:4;settingsshot:$SHOTS/client-a-sources.png;settings:remote:1100;wait:4;settingsshot:$SHOTS/client-a-remote.png" > "$TMP/client-a.out" 2>&1
  "$KITELINE_CLIENT" --render "$SHOTS/x.png" --server "http://127.0.0.1:$PB" --token tok-b --size 1120x760 \
    --steps "wait:3;settings:remote:1100;wait:5;settingsshot:$SHOTS/client-b-remote.png" > "$TMP/client-b.out" 2>&1
  ls -la "$SHOTS"
fi
exit $RESULT
