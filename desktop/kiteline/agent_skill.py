"""给各家编程 agent 装技能：截图（screenshots）、网页测试报告（playwright）、待办与关键信息（todos）（同 Mac 版 Sources/AgentSkill.swift）。

技能正文和装到哪由 watcher 管（watcher/kiteline-watch.py 的 SKILLS_BUILTIN，是一份 JSON 数据，可经插件索引下发新版）：
每台电脑上的 watcher 自己装到这台电脑上各家 agent 的技能目录（Claude Code、Codex、DeepSeek Harness、Qwen Code；
OpenCode 读 Claude 的那份），带版本标记，关掉的按标记删。
这里只把设置里哪几个开着经环境变量 CCPULSE_SKILLS 带给 watcher（本机、Remote-SSH 远端都是）；开关一变，让在线的 watcher 当场照着装 / 删。
Windows 上技能正文里调 watcher 子命令的写法要用 Kiteline 自己跑（CCPULSE_SELF_COMMAND）：Claude Code 在 Git Bash 里执行，多半没有 python3。
"""

import os
import sys
import threading
import time

from . import config, log

# app 按配置设置（来源对象拿不到完整配置）：mobile.installAgentSkill / installTestSkill / installTodoSkill
ENABLED = True
TEST_ENABLED = True
TODO_ENABLED = True
STAGE_ENABLED = True
# Claude Code 的两个插件（后台送达 mod「kiteline」、额度记录 mod「kiteline-usage」）：12-08 起由用户勾选。
# 关了在技能列表里带 nobridge / nousage，watcher 按标记删掉（老版本电脑端不带标记 = 照旧装）
BRIDGE_MOD = True
USAGE_MOD = True
# 节省 token（设置里同名分组，都默认关）：图片先缩小再给 agent 看；上下文到多少 token 自动整理（0 = 不设）。
# 和技能同一条通道带给 watcher（images、compact:<N>，见 ccpulse-watch.py 的 sync_savers）
SHRINK_IMAGES = False
COMPACT_WINDOW = 0
GIT_AUTO = True   # 使用 Git 控制版本：随 CCPULSE_SKILLS 里的 git 带给 watcher
# 各项开关的修改时间（mobile.skillTimes，毫秒，没改过的不记）：几台电脑端连同一台电脑时以最后改的为准（同 Mac 版 SkillSettings）。
# 随技能带给 watcher（CCPULSE_SKILLS_AT），那台电脑上存一份每项最新的，装 / 删按它来；存的比这里新时 watcher 发 skill_settings，这里照着改
TIMES = {}
# 项名（同 watcher 的 SKILL_SETTING_KEYS）→ （配置里的键, 默认值）
FIELDS = {"skills": ("installAgentSkill", True), "playwright": ("installTestSkill", True), "todos": ("installTodoSkill", True),
          "stages": ("installStageSkill", True), "bridge": ("installBridgeMod", True), "usage": ("installUsageMod", True),
          "images": ("shrinkAgentImages", False), "compact": ("compactWindow", 0), "git": ("gitAuto", True)}
CONFIG_KEYS = {field for field, _ in FIELDS.values()}
APP = [None]   # app 启动时放进来：照电脑上的设置改完要存配置、再带给其他在线的电脑


def compact_window(value):
    """设置里的窗口大小：只认 20 万 / 30 万 / 40 万，别的都当不设"""
    try:
        value = int(value or 0)
    except (TypeError, ValueError):
        return 0
    return value if value in (200000, 300000, 400000) else 0


def _num(key, value):
    """项的值折成整数比较（开关 1 / 0，compact 是窗口大小）"""
    return compact_window(value) if key == "compact" else (1 if value else 0)


def values(mobile):
    return {key: _num(key, mobile.get(field, default)) for key, (field, default) in FIELDS.items()}


def apply_mobile(mobile):
    """按配置设这些开关（启动、改了设置、照别的电脑改了之后）"""
    global ENABLED, TEST_ENABLED, TODO_ENABLED, STAGE_ENABLED, BRIDGE_MOD, USAGE_MOD, SHRINK_IMAGES, COMPACT_WINDOW, GIT_AUTO, TIMES
    ENABLED = bool(mobile.get("installAgentSkill", True))
    TEST_ENABLED = bool(mobile.get("installTestSkill", True))
    TODO_ENABLED = bool(mobile.get("installTodoSkill", True))
    STAGE_ENABLED = bool(mobile.get("installStageSkill", True))
    BRIDGE_MOD = bool(mobile.get("installBridgeMod", True))
    USAGE_MOD = bool(mobile.get("installUsageMod", True))
    SHRINK_IMAGES = bool(mobile.get("shrinkAgentImages", False))
    COMPACT_WINDOW = compact_window(mobile.get("compactWindow"))
    GIT_AUTO = bool(mobile.get("gitAuto", True))
    times = mobile.get("skillTimes")
    TIMES = {k: v for k, v in (times.items() if isinstance(times, dict) else []) if k in FIELDS and isinstance(v, (int, float))}


def stamp(mobile, changes, now=None):
    """改设置前：changes 里值真的变了的项把修改时间记成现在（原地改 mobile["skillTimes"]）"""
    before = values(mobile)
    after = values(dict(mobile, **changes))
    times = dict(mobile.get("skillTimes")) if isinstance(mobile.get("skillTimes"), dict) else {}
    now = int(now if now is not None else time.time() * 1000)
    for key in FIELDS:
        if before[key] != after[key]:
            times[key] = now
    mobile["skillTimes"] = times


def migrate(mobile, now=None):
    """升级到带修改时间的版本：和默认值不一样的项是用户改过的，记成现在（比别的电脑端没改过的默认值新）。返回是否改了"""
    times = dict(mobile.get("skillTimes")) if isinstance(mobile.get("skillTimes"), dict) else {}
    now = int(now if now is not None else time.time() * 1000)
    changed = False
    for key, (field, default) in FIELDS.items():
        if _num(key, mobile.get(field, default)) != _num(key, default) and key not in times:
            times[key] = now
            changed = True
    mobile["skillTimes"] = times
    return changed


def adopt_into(mobile, items):
    """watcher 发来的 {项: {value, at}}：比我们记的不旧的项照着改（原地改 mobile）。返回改了哪些（项名 → 新值）"""
    changed = {}
    times = dict(mobile.get("skillTimes")) if isinstance(mobile.get("skillTimes"), dict) else {}
    current = values(mobile)
    for key, row in (items or {}).items():
        if key not in FIELDS or not isinstance(row, dict) or "value" not in row:
            continue
        value = _num(key, row["value"])
        at = row.get("at") if isinstance(row.get("at"), (int, float)) else 0
        if at < times.get(key, 0) or current[key] == value:
            continue
        field, default = FIELDS[key]
        mobile[field] = value if key == "compact" else bool(value)
        if at > 0:
            times[key] = int(at)
        else:
            times.pop(key, None)
        changed[key] = value
    mobile["skillTimes"] = times
    return changed


def adopt(items, source_name=""):
    """照某台电脑上存的技能设置改本机的、存盘，再带给其他在线的电脑（几台最后都是最新那份）"""
    app = APP[0]
    if app is None or not isinstance(items, dict) or not items:
        return {}
    probe = adopt_into(app.cfg.mobile, items)
    if not probe:
        return {}
    log.write("[%s] 技能设置按那台电脑上更晚改的同步：%s" % (source_name, " ".join("%s=%s" % kv for kv in sorted(probe.items()))))
    try:
        app.cfg.update(lambda data: adopt_into(data["mobile"], items))
    except OSError as exc:
        log.write("保存设置失败：%s" % exc)
        return {}
    apply_mobile(app.cfg.mobile)
    sync_live(app.store.sources.values())
    return probe


def encode_times():
    """带给 watcher 的写法：images:<毫秒>,git:<毫秒>（没改过的项不写）"""
    return ",".join("%s:%d" % (k, int(v)) for k, v in sorted(TIMES.items()) if v > 0)


_SAVERS = {"at": 0.0, "data": None, "thread": None}
# 客户端刚打开时好几个请求同时要电脑状态：不加锁时两个请求会各建一个线程、互相覆盖，
# 一个去等还没启动的线程（RuntimeError: cannot join thread before it is started），状态接口报错、新手引导不弹
_SAVERS_LOCK = threading.Lock()


def savers_summary(sources, wait=True):
    """设置页显示用：各台在线电脑上图片缩小省了多少（加起来）、哪几台没有能缩图的工具。
    要问每台的 watcher，结果留 20 秒；过期了在后台再问：有上一次的结果就直接给上一次的，从没问过才等（最多 4 秒）。
    app 的每分钟循环也会调一次（wait=False），打开设置时一般已经有结果"""
    with _SAVERS_LOCK:
        worker = _SAVERS["thread"]
        if time.time() - _SAVERS["at"] > 20 and not (worker and worker.is_alive()):
            worker = threading.Thread(target=_ask_savers, args=(list(sources),), name="savers-summary", daemon=True)
            _SAVERS["thread"] = worker
            worker.start()
    if wait and _SAVERS["data"] is None and worker:
        worker.join(4)
    return _SAVERS["data"]


def _ask_savers(sources):
    """后台线程：挨台问 watcher 图片缩小省了多少，汇总后记进 _SAVERS"""
    out = {"images": 0, "before": 0, "after": 0, "saved": 0, "unable": []}
    for source in sources:
        if not getattr(source, "live", False):
            continue
        try:
            reply = source.request({"cmd": "savers"}, timeout=8)
        except Exception:   # 老 watcher 不认这个请求、连接断了：这台不算
            continue
        lean = reply.get("lean") if isinstance(reply, dict) else None
        if not isinstance(lean, dict):
            continue
        for key in ("images", "before", "after", "saved"):
            out[key] += int(lean.get(key) or 0)
        if reply.get("claude") and not reply.get("canResize"):
            out["unable"].append(str(getattr(source, "name", "") or ""))
    _SAVERS.update(at=time.time(), data=out)


def _isolated():
    """测试实例（另指了数据目录、或 dry-run）不动用户的技能目录；测技能本身时用 KITELINE_SKILL_TEST=1 放开"""
    if os.environ.get("KITELINE_SKILL_TEST") == "1":
        return False
    return bool(os.environ.get("KITELINE_CONFIG_DIR")) or os.environ.get("KITELINE_DRY_RUN") == "1" or os.environ.get("CCPULSE_DRY_RUN") == "1"


def skill_ids():
    """开着的技能（id 同 watcher 的技能数据）"""
    # 在会话终端里跑命令（term run）、用 Kiteline 的浏览器（browser，也让 Playwright MCP 连它）跟着主技能开关：不另设开关
    return [name for name, on in (("screenshots", ENABLED), ("terminal", ENABLED), ("browser", ENABLED), ("playwright", TEST_ENABLED), ("todos", TODO_ENABLED),
                                                 ("stages", STAGE_ENABLED), ("images", SHRINK_IMAGES),
                                                 ("compact:%d" % COMPACT_WINDOW, COMPACT_WINDOW > 0), ("git", GIT_AUTO),
                                                 ("nobridge", not BRIDGE_MOD), ("nousage", not USAGE_MOD)) if on]


def _quote(path):
    """命令里的路径：没有空格就不加引号。Windows 上 Codex、Cursor 在 PowerShell 里跑技能命令，带引号的程序路径在 PowerShell 里
    只是个字符串（要前面加 & 才执行，Git Bash 又不认 &），不带引号 PowerShell、cmd、Git Bash 都认；有空格先换成 8.3 短路径"""
    if " " in path and config.IS_WINDOWS:
        try:
            import ctypes
            buffer = ctypes.create_unicode_buffer(1024)
            if ctypes.windll.kernel32.GetShortPathNameW(path, buffer, len(buffer)):
                path = buffer.value
        except (AttributeError, OSError):
            pass
    path = path.replace("\\", "/")
    return '"%s"' % path if " " in path else path


def local_command(watcher_path):
    """本机跑 watcher 子命令的写法：Linux 用系统的 python3；Windows 上 Claude Code 在 Git Bash 里执行，
    多半没有 python3，打包版用 Kiteline 自己跑（Kiteline.exe --run-script），源码版用当前的 Python"""
    script = _quote(watcher_path)
    if config.IS_WINDOWS:
        if getattr(sys, "frozen", False):
            return "%s --run-script %s" % (_quote(sys.executable), script)
        # 源码版常用 pythonw.exe 跑（没有控制台）：给 Claude 用同目录的 python.exe，命令的输出才看得到
        exe = sys.executable
        console = os.path.join(os.path.dirname(exe), "python.exe")
        if os.path.basename(exe).lower() == "pythonw.exe" and os.path.exists(console):
            exe = console
        return "%s %s" % (_quote(exe), script)
    return "python3 %s" % script


def local_env(watcher_path):
    """本机 watcher 的环境变量：开着的技能；Windows 另给技能正文里的命令写法。隔离的测试实例不带（watcher 就不装也不删）"""
    if _isolated():
        return {}
    # 修改时间可以是空的：空 = 都没改过，也要带（不带 = 老电脑端，watcher 照旧各装各的）
    env = {"CCPULSE_SKILLS": ",".join(skill_ids()), "CCPULSE_SKILLS_AT": encode_times()}
    if config.IS_WINDOWS:
        env["CCPULSE_SELF_COMMAND"] = local_command(watcher_path)
    return env


def remote_env(python):
    """Remote-SSH 远端 watcher 的环境变量（拼在远端命令前面，值里没有空格）：开着的技能；远端不是 python3 时告诉它"""
    if _isolated():
        return {}
    env = {"CCPULSE_SKILLS": ",".join(skill_ids()) or "''", "CCPULSE_SKILLS_AT": encode_times() or "''"}
    if python and python != "python3" and " " not in python:
        env["CCPULSE_PYTHON"] = python
    return env


def sync_live(sources):
    """设置里开关变了：在线的 watcher 马上照新开关装 / 删（不在线的下次连上时按环境变量来）。请求要等回复，放后台线程发"""
    if _isolated():
        return
    ids = skill_ids()
    at = {k: int(v) for k, v in TIMES.items()}

    def run():
        for source in list(sources):
            if not getattr(source, "live", False):
                continue
            try:
                reply = source.request({"cmd": "skills", "enabled": ids, "at": at}, timeout=20)
                if isinstance(reply, dict) and reply.get("settings"):   # 那台电脑上存的比我们新：照它改
                    adopt(reply["settings"], getattr(source, "name", ""))
            except Exception as exc:   # 一台出错不影响别的
                log.write("[%s] 同步技能失败：%s" % (getattr(source, "name", "?"), exc))

    threading.Thread(target=run, name="skills-sync", daemon=True).start()
