"""这台电脑的 Kiteline Pro（多 agent 协作第三期，同 Mac 版 Sources/ProPass.swift）。

电脑自己不卖：在小程序或 iPhone 上买过就算。电脑有一个设备码（20 位小写字母数字，首次用到时随机生成，存配置目录），
已订阅的 iPhone / 小程序连着这台电脑时，凭 GET /api/pro 拿到设备码，替它在 Kiteline 服务器上绑定（relay/push/proapple.go、mpdevice.go）；
电脑再凭设备码 GET <服务器>/mp/pay/device?d= 取通行证，出示给中继的小程序通道（/mp/c/，中继验 Pro，见 peerrelay.py）。

用途：电脑之间连不上（不在同一网络、对方没有公网地址）时，经 Kiteline 中继连接（局域网 / 公网 IP / 自己的组网照旧免费）。
通行证 30 天有效，本机每 6 小时刷新一次；没开通时不刷那么勤（只在需要中继、或手机刚替它开通时查）。
"""

import json
import os
import re
import secrets
import string
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

from . import config, log

GATEWAY = (os.environ.get("KITELINE_PRO_GATEWAY")
           or (os.environ.get("CCPULSE_PAIR_GATEWAY") or "https://tars.betac.cn/pair").rsplit("/pair", 1)[0]
           or "https://tars.betac.cn").rstrip("/")
DEVICE_PATTERN = re.compile(r"^[a-z0-9]{20}$")
REFRESH_EVERY = 6 * 3600          # 开通了：每 6 小时取一次新的通行证
CHECK_EVERY = 24 * 3600           # 没开通：每天看一次（手机替它开通时会马上叫它刷新）
MIN_GAP = 60                      # 两次查询至少隔一分钟（要中继时会频繁问，别把服务器打满）


def _now():
    return time.time()


class Pro:
    def __init__(self):
        self._lock = threading.Lock()
        self._file = config.path("kiteline-pro.json")
        self._device_file = config.path("kiteline-pro-device")
        state = config.read_json(self._file, {})
        self._state = state if isinstance(state, dict) else {}
        self._last_try = 0
        self.on_change = None

    # MARK: 设备码

    @property
    def device(self):
        try:
            with open(self._device_file, encoding="utf-8") as fh:
                value = fh.read().strip()
                if DEVICE_PATTERN.match(value):
                    return value
        except OSError:
            pass
        alphabet = string.ascii_lowercase + string.digits
        value = "".join(secrets.choice(alphabet) for _ in range(20))
        config.write_private(self._device_file, value)
        return value

    # MARK: 状态

    def status(self):
        """给手机 / 客户端看的：{device, pro, until, bound, checked, error, gateway}"""
        with self._lock:
            s = dict(self._state)
        until = float(s.get("until") or 0)
        return {"device": self.device, "pro": bool(s.get("pass")) and until > _now(), "until": until,
                "bound": bool(s.get("bound")), "checked": s.get("checked") or 0, "error": s.get("error") or "",
                "gateway": GATEWAY}

    def pass_(self):
        """现在能出示给中继的通行证；没有 / 过期了返回 None（顺手在后台查一次）"""
        with self._lock:
            token, until = self._state.get("pass"), float(self._state.get("until") or 0)
        if token and until > _now():
            return token
        self.refresh_soon()
        return None

    def refresh_soon(self):
        if _now() - self._last_try >= MIN_GAP:
            threading.Thread(target=self.refresh, name="pro-refresh", daemon=True).start()

    def refresh(self, force=False):
        """向 Kiteline 服务器查这台电脑的订阅、取通行证。返回 status()"""
        with self._lock:
            if not force and _now() - self._last_try < MIN_GAP:
                return self.status()
            self._last_try = _now()
        url = "%s/mp/pay/device?%s" % (GATEWAY, urllib.parse.urlencode({"d": self.device}))
        request = urllib.request.Request(url, headers={"User-Agent": config.USER_AGENT})
        error = ""
        reply = None
        try:
            with urllib.request.urlopen(request, timeout=15) as response:
                reply = json.loads(response.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            error = "Kiteline 服务器返回 %d" % exc.code
        except (OSError, ValueError) as exc:
            error = "连不上 Kiteline 服务器（%s）" % (getattr(exc, "reason", None) or exc)
        before = self.status()
        with self._lock:
            if reply is not None:
                pro = bool(reply.get("pro"))
                self._state = {"pass": reply.get("pass") if pro else None, "until": float(reply.get("until") or 0),
                               "bound": bool(reply.get("bound")), "checked": _now(), "error": ""}
            else:
                self._state["error"] = error   # 查不到：保留上次的通行证（服务器临时连不上不影响已开通的）
                self._state["checked"] = _now()
            config.write_private(self._file, json.dumps(self._state).encode("utf-8"))
        after = self.status()
        if (before["pro"], before["until"], before["bound"]) != (after["pro"], after["until"], after["bound"]):
            log.write("Kiteline Pro（电脑之间经中继）：%s" % ("已开通，到 %s" % time.strftime("%Y-%m-%d", time.localtime(after["until"]))
                                                         if after["pro"] else "未开通"))
            if self.on_change:
                try:
                    self.on_change()
                except Exception:  # noqa: BLE001
                    pass
        return after

    def start(self):
        threading.Thread(target=self._loop, name="pro", daemon=True).start()

    def _loop(self):
        time.sleep(20)
        while True:
            s = self.status()
            age = _now() - float(s.get("checked") or 0)
            if age >= (REFRESH_EVERY if s["pro"] or s["bound"] else CHECK_EVERY):
                self.refresh(force=True)
            time.sleep(600)
