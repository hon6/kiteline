"""引导式添加 Remote-SSH 主机（同 Mac 版 Sources/SSHSetup.swift）：填用户名、IP、密码 → 用密码连上并检查远端有 python3 →
一键把本机公钥加进远端 authorized_keys（本机没有就生成一把 ed25519）→ 确认已能免密（BatchMode）再加成来源。
密码只经 SSH_ASKPASS 从环境变量交给 ssh 这一次，不写进任何文件、不保存（askpass 小脚本里只有「打印环境变量」）。"""
import os
import re
import shlex
import shutil
import socket
import subprocess
import tempfile
import uuid

from . import config

_NO_WINDOW = 0x08000000 if config.IS_WINDOWS else 0
COMMON = ["-o", "ConnectTimeout=8", "-o", "StrictHostKeyChecking=accept-new", "-o", "ServerAliveInterval=5"]
# 只用密码 / 键盘交互：本机钥匙有口令时 askpass 会被问口令，答成登录密码就错了
PASSWORD_OPTS = ["-o", "BatchMode=no", "-o", "PubkeyAuthentication=no",
                 "-o", "PreferredAuthentications=keyboard-interactive,password", "-o", "NumberOfPasswordPrompts=1"]
PROBE = "command -v python3 >/dev/null && echo KL_OK $(uname -s 2>/dev/null)"
NO_PYTHON = "远端未安装 python3，请先在这台主机上安装（如 sudo apt install python3）"


def target(user, host, port):
    """(ssh 写法, 端口或 None)。主机里带了 user@ 而用户名没填的拆开"""
    user, host = (user or "").strip(), (host or "").strip()
    if "@" in host and not user:
        user, host = host.rsplit("@", 1)
    if not re.match(r"^[A-Za-z0-9_.:%\[\]-]+$", host) or host.startswith("-"):
        raise ValueError("地址写法不对（如 192.168.1.20 或 my-server）")
    if user and (not re.match(r"^[A-Za-z0-9_.\\-]+$", user) or user.startswith("-")):
        raise ValueError("用户名写法不对")
    try:
        port = int(port) if str(port or "").strip() else None
    except ValueError:
        raise ValueError("端口应为数字")
    if port == 22:
        port = None
    return (user + "@" + host if user else host), port


def _ssh():
    return shutil.which("ssh") or "ssh"


def _run(args, password=None, stdin_text=None, timeout=40):
    env = None
    askpass = None
    if password is not None:
        env = dict(os.environ)
        folder = tempfile.gettempdir()
        if config.IS_WINDOWS:
            askpass = os.path.join(folder, "kiteline-askpass-%s.cmd" % uuid.uuid4().hex[:10])
            # 延迟展开：密码里的 & | ^ % 这类字符不会被 cmd 当成命令（!KITELINE_SSH_SECRET! 是在解析之后才换成值的）
            body = "@echo off\r\nsetlocal EnableDelayedExpansion\r\necho(!KITELINE_SSH_SECRET!\r\n"
        else:
            askpass = os.path.join(folder, "kiteline-askpass-%s.sh" % uuid.uuid4().hex[:10])
            body = '#!/bin/sh\nprintf \'%s\\n\' "$KITELINE_SSH_SECRET"\n'
        with open(askpass, "w", encoding="utf-8") as handle:
            handle.write(body)
        os.chmod(askpass, 0o700)
        env.update(SSH_ASKPASS=askpass, SSH_ASKPASS_REQUIRE="force", KITELINE_SSH_SECRET=password)
        env.setdefault("DISPLAY", "kiteline:0")   # 老版本 ssh 要有 DISPLAY 才用 askpass
    # 输出写临时文件不接管道：Windows 版 ssh（Win32-OpenSSH 10.4p1）stderr 是管道、或用了 askpass 时 stdout 是管道，都会卡住不退出（12-05 Win11 实测）
    # 要喂给远端的脚本（stdin）也一样，先写进临时文件再交给它
    err_file = tempfile.TemporaryFile()
    out_file = tempfile.TemporaryFile()
    in_file = tempfile.TemporaryFile()
    if stdin_text is not None:
        in_file.write(stdin_text.encode("utf-8"))
        in_file.seek(0)
    try:
        done = subprocess.run([_ssh()] + args, stdin=in_file if stdin_text is not None else subprocess.DEVNULL,
                              stdout=out_file, stderr=err_file,
                              timeout=timeout, env=env, creationflags=_NO_WINDOW,
                              start_new_session=not config.IS_WINDOWS)
        err_file.seek(0)
        out_file.seek(0)
        return done.returncode, out_file.read().decode("utf-8", "replace"), err_file.read().decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        return -2, "", "timed out"
    except OSError as exc:
        return -1, "", str(exc)
    finally:
        err_file.close()
        out_file.close()
        in_file.close()
        if askpass:
            try:
                os.remove(askpass)
            except OSError:
                pass


def _last(text):
    lines = [l.strip() for l in (text or "").splitlines() if l.strip() and not l.startswith("Warning: Permanently added")]
    return lines[-1] if lines else ""


def _reason(err, status, password_tried):
    text = (err or "").lower()
    if "could not resolve" in text:
        return "找不到这台主机，请检查 IP 或域名"
    if status == -2 or "timed out" in text or "no route" in text:
        return "连接超时：请确认 IP 正确、这台主机已开机，且与本机网络互通"
    if "connection refused" in text:
        return "对方拒绝连接：这台主机可能没有开启 SSH 服务，或端口不对"
    if "host key verification failed" in text or "identification has changed" in text:
        return "这台主机的身份标识与之前记录的不一致（可能重装过系统）。如确认无误，请在终端运行 ssh-keygen -R 主机地址 后重试"
    if "connection closed" in text or "connection reset" in text:
        # 新版 OpenSSH 输错密码后会按来源暂时拒绝连接（PerSourcePenalties），连接一上来就被关
        return "服务器暂时拒绝了连接（可能刚才尝试次数过多）。请稍等半分钟后重试"
    if "permission denied" in text:
        return "用户名或密码不正确" if password_tried else "需要密码：请填写这台主机的登录密码"
    return _last(err) or "ssh 退出码 %d" % status


def _base(port):
    return COMMON + (["-p", str(port)] if port else [])


def check(dest, port, password):
    """先试免密，不行且给了密码再用密码试 → ("keyless" | "password", None) 或 (None, 原因)"""
    status, out, err = _run(["-o", "BatchMode=yes"] + _base(port) + [dest, PROBE])
    if "KL_OK" in out:
        return "keyless", None
    if status not in (255, -1, -2):          # ssh 自己出错是 255；别的是远端命令的退出码：登上了、没有 python3
        return None, NO_PYTHON
    if not password:
        return None, _reason(err, status, False)
    status, out, err = _run(PASSWORD_OPTS + _base(port) + [dest, PROBE], password=password)
    if "KL_OK" in out:
        return "password", None
    if status not in (255, -1, -2):
        return None, "已登录，但" + NO_PYTHON
    return None, _reason(err, status, True)


def public_key():
    """本机公钥：ssh 默认会试的那几把里第一把有 .pub 的；都没有就生成 ~/.ssh/id_ed25519（无口令）"""
    folder = os.path.join(os.path.expanduser("~"), ".ssh")
    for name in ("id_ed25519", "id_ecdsa", "id_rsa"):
        private, public = os.path.join(folder, name), os.path.join(folder, name + ".pub")
        if os.path.isfile(private) and os.path.isfile(public):
            with open(public, encoding="utf-8") as handle:
                line = handle.readline().strip()
            if line:
                return line
    os.makedirs(folder, exist_ok=True)
    try:
        os.chmod(folder, 0o700)
    except OSError:
        pass
    path = os.path.join(folder, "id_ed25519")
    keygen = shutil.which("ssh-keygen") or "ssh-keygen"
    comment = "kiteline@" + re.sub(r"\s+", "-", socket.gethostname() or "pc")
    done = subprocess.run([keygen, "-q", "-t", "ed25519", "-N", "", "-C", comment, "-f", path], capture_output=True,
                          stdin=subprocess.DEVNULL, timeout=30, creationflags=_NO_WINDOW)
    if done.returncode != 0 or not os.path.isfile(path + ".pub"):
        raise RuntimeError("生成本机 SSH 密钥失败：%s" % _last(done.stderr.decode("utf-8", "replace")))
    with open(path + ".pub", encoding="utf-8") as handle:
        return handle.readline().strip()


def install_key(dest, port, password):
    """一键免密：公钥加进远端 ~/.ssh/authorized_keys，再确认 BatchMode 能登录。返回 None = 成功，否则原因"""
    try:
        key = public_key()
    except Exception as exc:  # noqa: BLE001
        return str(exc)
    script = "\n".join([
        "k=%s" % shlex.quote(key),
        "umask 077",
        'mkdir -p "$HOME/.ssh" && touch "$HOME/.ssh/authorized_keys" || exit 3',
        'chmod 700 "$HOME/.ssh"; chmod 600 "$HOME/.ssh/authorized_keys"',
        'f="$HOME/.ssh/authorized_keys"',
        'if ! grep -qxF "$k" "$f"; then',
        '  if [ -s "$f" ] && [ -n "$(tail -c 1 "$f")" ]; then echo >> "$f"; fi',
        "  printf '%s\\n' \"$k\" >> \"$f\" || exit 3",
        "fi",
        'command -v restorecon >/dev/null 2>&1 && restorecon -R "$HOME/.ssh" >/dev/null 2>&1',
        "echo KL_KEY_OK", ""])
    # 脚本当远端命令传（sh -c '…'），不经 stdin：Windows 版 ssh 用了 askpass 时读 stdin 会卡住（12-05 Win11 实测）
    status, out, err = _run(PASSWORD_OPTS + _base(port) + [dest, "sh -c " + shlex.quote(script)], password=password)
    if "KL_KEY_OK" not in out:
        return "未能写入远端的 authorized_keys：%s" % (_last(err) or "退出码 %d" % status)
    status, out, err = _run(["-o", "BatchMode=yes"] + _base(port) + [dest, PROBE])
    if "KL_OK" not in out:
        return ("公钥已加入远端，但仍无法免密登录（%s）。可能是本机私钥设置了口令，或远端 sshd 禁用了公钥登录。"
                % (_last(err) or "退出码 %d" % status))
    return None
