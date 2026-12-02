// Kiteline 的 Kimi Code 配套扩展（VS Code）：手机上给 VS Code 里的 Kimi Code 对话发消息时，由它把文字填进 Kimi 的输入框。
// Kimi Code 扩展（0.6 起 SDK 跑在扩展进程里）没有对外的接口，也不导出任何东西，能用的只有它注册的 kimi.focusInput：
//   fill：kimi.focusInput（打开 Kimi 面板、聚焦输入框）→ 文字放进剪贴板；电脑端核对前台后按粘贴键（VS Code 的粘贴命令进不了网页面板）
//   和回车（kimi.useCtrlEnterToSend 打开时按 Ctrl/⌘+回车），8 秒后还原剪贴板。
//   电脑端先把这个窗口切到前台才叫这一步：Wayland 上后台窗口写不了剪贴板，会粘出旧内容（同 Cursor 配套扩展）。
// 确认、中断在 Kimi 面板里只有鼠标按钮（网页里没有对应的按键），这里不做。
// 和 watcher 走文件信箱（不开端口）：目录在同目录的 kiteline.json 里，插件安装时写好。
//   req-<编号>.json  {id, cmd: "fill", text, pids?, ts}；pids 是要处理的窗口（本扩展进程号），不在里面的窗口不管；20 秒前的不管
//   ack-<编号>-<本进程>.json  {ok, error}
//   win-<本进程>.json  每 5 秒：本窗口还在、启动时间、打开的项目目录、在不在前台、装没装 Kimi Code、发送键是不是 Ctrl+Enter
'use strict';
const vscode = require('vscode');
const fs = require('fs');
const path = require('path');

const KIMI_ID = 'moonshot-ai.kimi-code';
let timers = [];
let dir = null;
const started = Date.now();   // 本窗口（扩展进程）启动的时间：Kimi 面板此后更新过的对话才算面板里当前那个

function writeJson(file, data) {
  const tmp = file + '.' + process.pid + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(data));
  fs.renameSync(tmp, file);
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function folders() {
  return (vscode.workspace.workspaceFolders || []).filter((f) => f.uri.scheme === 'file').map((f) => f.uri.fsPath);
}

function kimiInstalled() {
  return Boolean(vscode.extensions.getExtension(KIMI_ID));
}

async function fill(text) {
  const kimi = vscode.extensions.getExtension(KIMI_ID);
  if (!kimi) throw new Error('Kimi Code extension not installed');
  // Kimi 扩展按需激活：第一次 focusInput 时才启动，网页面板再过大半秒才加载好，那时发的「聚焦输入框」没人接（12-01 Mac 实测粘贴落空）。
  // 所以先确保它已激活，聚焦一次（打开面板），等面板加载好再聚焦一次
  const fresh = !kimi.isActive;
  if (fresh) await kimi.activate();
  await vscode.commands.executeCommand('kimi.focusInput');
  await sleep(fresh ? 2000 : 500);
  await vscode.commands.executeCommand('kimi.focusInput');
  await sleep(300);
  const saved = await vscode.env.clipboard.readText();
  await vscode.env.clipboard.writeText(text);
  if ((await vscode.env.clipboard.readText()) !== text) {
    await vscode.env.clipboard.writeText(saved);
    throw new Error('clipboard not writable');
  }
  // VS Code 的粘贴命令进不了 Kimi 的网页面板：由电脑端真按 Ctrl+V（Mac ⌘V），这里只负责事后还原剪贴板（期间被别人改了就不动）
  setTimeout(async () => {
    try {
      if ((await vscode.env.clipboard.readText()) === text) await vscode.env.clipboard.writeText(saved);
    } catch (e) { /* 不影响发送 */ }
  }, 8000);
}

async function beat() {
  try {
    const config = vscode.workspace.getConfiguration('kimi');
    writeJson(path.join(dir, 'win-' + process.pid + '.json'), {
      pid: process.pid, ts: Date.now(), started, folders: folders(), focused: vscode.window.state.focused,
      remote: vscode.env.remoteName || null, kimi: kimiInstalled(), ctrlEnter: Boolean(config.get('useCtrlEnterToSend')),
      version: vscode.version, app: vscode.env.appName});
  } catch (e) { /* 目录被删了：下次再写 */ }
}

const handled = new Set();
async function poll() {
  let names;
  try {
    names = fs.readdirSync(dir);
  } catch (e) {
    return;
  }
  for (const name of names) {
    if (!name.startsWith('req-') || !name.endsWith('.json') || handled.has(name)) continue;
    handled.add(name);
    let req;
    try {
      req = JSON.parse(fs.readFileSync(path.join(dir, name), 'utf8'));
    } catch (e) {
      continue;
    }
    if (!req || Date.now() - (req.ts || 0) > 20000) continue;
    if (Array.isArray(req.pids) && !req.pids.includes(process.pid)) continue;
    const ack = {ok: false, pid: process.pid, ts: Date.now()};
    if (req.cmd !== 'fill' || typeof req.text !== 'string') {
      ack.error = 'unknown request';
    } else {
      try {
        await fill(req.text);
        ack.ok = true;
      } catch (e) {
        ack.error = String(e && e.message || e);
      }
    }
    try {
      writeJson(path.join(dir, 'ack-' + req.id + '-' + process.pid + '.json'), ack);
    } catch (e) { /* watcher 会当成没回 */ }
  }
  if (handled.size > 500) handled.clear();
}

function activate(context) {
  try {
    dir = JSON.parse(fs.readFileSync(path.join(__dirname, 'kiteline.json'), 'utf8')).dir;
    fs.mkdirSync(dir, {recursive: true});
  } catch (e) {
    return;
  }
  beat();
  timers.push(setInterval(beat, 5000), setInterval(poll, 400));
  context.subscriptions.push({dispose: deactivate});
}

function deactivate() {
  timers.forEach(clearInterval);
  timers = [];
  if (dir) {
    try { fs.unlinkSync(path.join(dir, 'win-' + process.pid + '.json')); } catch (e) { /* 已经没了 */ }
  }
}

module.exports = {activate, deactivate};
