# Kiteline for Windows and Linux — Release Notes

## 1.0.86（2026-12-31）

### New Features

- Move an idle Codex conversation from VS Code to a terminal on the same computer with its history intact.

### Fixes

- Fixed an issue where skipped Codex questions could reappear after restarting Kiteline.
- Fixed pasting screenshots that include a file path on the clipboard.
- Fixed an issue that could interrupt updates or prevent text and images from reaching Codex when you continued a terminal conversation in VS Code.
- Restored Codex model choices when resuming a session and reduced loading time and memory use for long conversations.

## 1.0.85（2026-12-26）

### Improvements

- You can now follow recent Codex sessions started by Paseo in read-only mode. Reply and approve requests in Paseo.
- Browsing projects no longer creates files in your folders. If a handoff needs a new project ID, Kiteline shows the project folder and asks for permission first. Canceling leaves your project unchanged and stops the handoff.

### Bug Fixes

- Screenshots and images viewed by Codex now appear alongside the test steps when the session includes the image data.

## 1.0.84（2026-12-26）

### Bug Fixes

- Fixed missing image previews when multiple messages referenced the same image or you switched conversations while images were loading.

## 1.0.83（2026-12-26）

### Bug Fixes

- Fixed an issue where Codex conversations disappeared from history after restarting the computer. You can now find and reopen them from History.
- Search results now identify replies from Codex by name.

## 1.0.82（2026-12-24）

### Improvements

- When Codex asks a question while working, you can choose an option or type your own answer. The card closes once answered, and the question appears only once.

## 1.0.81（2026-12-24）

### Improvements

- When a session is busy, you can switch permissions now or after the current turn. In Codex, switching now interrupts the turn and resumes work with the new permissions.
- Codex replies to multiple questions now show each question with its answer.

### Bug Fixes

- Fixed an issue where clicking a dropdown in New Task and other dialogs could drag the window instead of opening the list.
- Retry now checks for updates again after a failed check. Checking again while an update is in progress no longer causes the window to stop responding.

## 1.0.80（2026-12-24）

### Improvements

- Fixed a problem where photos sent to Codex could appear as file paths and trigger a missing message warning after Codex had already replied.
- Fixed a problem where the Close action could appear in a read-only session when a plugin shared controls between sessions.
- Shortened agent instructions so agents share screenshots when useful. Kiteline now preserves other skills with the same name and keeps extra files when removing a skill.
- The new task window no longer says that background tasks will open VS Code.
- Codex background copies now show the conversation and images up to the time of copying, along with read-only permissions before the first message.
- Fixed starting and resuming sessions when a symbolic link points to the Codex executable bundled with an editor.
- The computer now closes disconnected or timed-out phone requests without repeatedly logging connection errors.
- When a batch includes both the original session and the session that took over, Kiteline now restarts the active session only once.
- Checking the version of GitHub Copilot CLI installed via npm no longer downloads its runtime on Windows.
- Fixed missing Claude Code details when using a custom configuration folder.
- On Windows, you can now request firewall access from the pairing screen. Fixed a false indication that access was allowed after changing ports.
- When a plugin repeatedly fails, Kiteline restores the previous working version. Late or repeated error notifications no longer remove the restored version.
- On Windows, the voice list remains available if the system is slow to respond.

- Kiteline cancels pending group messages before removing a member or disbanding a group. Group chats check delivery results when computers reconnect.
- Fixed issues where long Codex tasks could appear finished and group messages could appear delivered while still queued in Codex.
- Directed group messages stop if a recipient is no longer in the group, preventing accidental broadcasts.
- Group chats now show delivery results for messages queued in Kiteline. Wait for queued messages to be delivered or cancel them before handing off a session.
- Fixed an issue where new replies and steps could keep appearing above your most recent message.
- Kiteline now manages queued messages in Codex and other sessions. You can edit, delete, reorder, or prioritize them before they are sent.
- Codex sessions with limited controls now show their source, permissions, model, and reasoning effort. On supported computers, click the lock to create a separate background copy with the conversation history.
- When a command fails, the activity list no longer previews the last two lines of the error, keeping it tidier; tap it to see the full output.
- Codex sessions running in the background in Kiteline now show context usage and the number of running subagents, and you can set, pause and clear goals: once a goal is set, Codex keeps working in persistent mode until it is done.
- **Switch model, thinking effort and permission mode in Codex sessions**: When you start a Codex session, you can now choose its model, thinking effort and permission mode (Read-only, Ask for Approval, Auto-Approve, Full Access), just as with Claude Code. During a session, you can change them at any time from the session menu or the buttons below the input box; changes apply to that session only. The models and the efforts each one supports come from Codex on the computer. Most sessions switch immediately; a few (such as ones you started yourself in a terminal outside Kiteline) switch from the next message. Sessions opened in the Codex desktop app or an editor extension are not supported yet.
- **Codex in VS Code is enough**: If a computer has the Codex extension in VS Code (or a similar editor such as Cursor) but no separate Codex command-line install, Kiteline now uses the copy bundled with the extension. You can start Codex sessions from your phone, and "Install an Agent" shows the sign-in status correctly and can sign you in.

### Bug Fixes

- Kiteline now distinguishes a Claude Code account hold from revoked sign-in authorization and no longer suggests retrying when access is on hold.
- Kiteline now leaves running background sessions open when Claude Code updates. This prevents unexpected prompts to choose how to resume a conversation.
- A session that had been handed over to another agent did not receive group messages and could not tell it was in the group. The roster now follows the handoff and shows the current computer even when both sessions are online. You can address a member by the original session title, and handing off a session no longer creates a duplicate member.
- Fixed repeated errors when checking for sessions while Codex was starting for the first time.
- Fixed failures when sending SVG images and generating phone-sized test reports with the Snap version of Firefox.
- Fixed missing controls when several Codex sessions are open in the same project. Long replies no longer hide the current settings, and goals that fail to send no longer appear active.
- Activity in Codex sessions used to show only a string of "exec" and "wait" entries, with no hint of what was happening. It now shows the commands actually being run.
- The queue notice in Codex sessions used to say Claude would read the message after the current step; this is now corrected. Messages with images sent to Codex sessions running in the background in Kiteline no longer stay queued forever.
- When a Codex session running in the background in Kiteline stopped to ask for approval to run a command, it still showed as working on your phone and computer, with no approval buttons, and messages you sent never reached the conversation. It now shows as waiting for confirmation, and you can allow or deny it directly. Messages you send to these sessions are also no longer rejected with "Codex did not receive this message". While Codex is waiting for approval, sending a message or changing a setting now asks you to handle the confirmation first instead of answering it by accident, and the model, thinking effort and mode you chose are kept after Kiteline reopens.

## 1.0.79（2026-12-20）

### Improvements

- **Hand off to another agent**: When a session stops because of a usage limit, an expired sign-in, an API error or similar, a "Hand Off to Another Agent" button appears under the red notice in the conversation. Pick another agent installed on the same computer and it continues in the same project: it first reads handoff notes (only what you said and the previous agent's replies, without account details or session IDs), checks the project's current state and tests, and then finishes what you asked for. The conversation keeps going in the same session, with a line marking "… takes over from here" (tap it to see the instructions it was given); messages and confirmations you send afterwards go straight to the new agent. "Hand Off to Another Agent" in the usage-limit bar now works the same way. You can also hand off to an agent on another computer; both computers need to see the same project files, and different paths are matched automatically. The handoff notes now open with a summary of why the session stopped, the files changed, the task list and the project's current state, followed by the conversation.
- **Hand back and start a new session with content**: A session that has been handed off can now be handed back to the agent that worked on it before. That agent picks up its own earlier conversation, and the work other agents did in between is summarized into a handoff note for it. It checks the current files before continuing. In the session menu, "Start a New Session with Content" copies this session's content into a new session on an agent and computer you choose. The original session is not affected, and the new session explains what it understood and waits for your instructions before changing anything.
- **Smoother with several split panes open**: When several sessions were shown side by side and all producing output, every new message used to make each pane, the session list, and the tab bar lay themselves out again from scratch, so the window stuttered noticeably and typing and scrolling paused. Now only the messages and controls that changed are updated; in a test with 6 panes producing output at once, the time the window spent frozen dropped from over thirty seconds per minute to almost none.
- **Model replies appear in the conversation sooner**: Some models hand over a whole reply together with the next action at the moment they finish. Previously that reply only appeared on your phone and computer once Claude Code had written it to the conversation log, often several seconds to more than ten seconds later. It now appears as soon as the model hands it over; content that is already produced bit by bit (such as some models' thinking) keeps showing as it arrives, and the last piece is no longer missed. Other new messages, such as actions and their results, also show up up to almost a second sooner. Showing replies as they are generated applies to Claude Code sessions started or reopened after updating.
- **Large conversation histories no longer fill up memory**: The usage report, Today, achievements, and messages between sessions used to reread Claude Code's conversation logs from the beginning every time. With several gigabytes of logs, Kiteline could read twenty to thirty gigabytes right after starting, and the system kept what it read in memory; on a virtual machine this could fill the whole machine's memory. Kiteline now keeps the figures these features need in a small index on the computer (typically under one percent of the logs' size), reads each log only once, and afterwards reads only what has been added, without keeping what it read in memory. After updating, the first start builds the index gradually in the background, and every feature keeps working in the meantime.
- **Lower resource use when idle**: With many sessions open, Kiteline used to reread the end of every session's conversation log every second, even when nothing had changed. Logs that haven't changed are no longer reread, so with twenty idle sessions the background CPU use drops to about a quarter of what it was. On Linux, the background service and each session running in the background now also use about 30 MB of memory instead of over 100 MB.
- **Faster reconnection on the phone**: When the phone reconnects (coming back to the foreground, switching networks, or opening Kiteline after a long time), the computer used to resend the whole session list. Now the phone tells the computer what it already has, and the computer sends only the sessions that changed in the meantime; when nothing changed, that takes just a few hundred bytes. Both sides then check that they match and fall back to a full resync if they don't, so nothing is missed or mixed up. The computer and Kiteline's background service (including remote computers connected over SSH) now also exchange only the sessions that changed, which lowers traffic and resource use when idle and shows session changes sooner.
- **Session status shown as colored dots**: The status mark at the bottom-right of each avatar in the session list is now a dot, matching the phone app, with colors for each state: theme color when waiting for your confirmation, red after an error, and green while working; idle sessions show none.

### Bug Fixes

- **DeepSeek Harness sessions and balance not shown**: After DeepSeek Harness updated to 0.3, Kiteline no longer recognized it, so its open sessions were missing from the list and the DeepSeek account balance did not appear under Today's Usage. This is now fixed.
- **Couldn’t send to Grok Build (formerly Cursor) when the project was opened as a workspace**: if a project was opened in Grok Build as part of a multi-folder workspace (the window title shows “Untitled (Workspace)” or the workspace name), sending from your phone failed with “Couldn’t find a window open in Cursor”. Kiteline now finds these windows and sends the message. After the Grok Build plugin updates, restart Grok Build once. Messages now also refer to the app as Grok Build (Cursor).
- **Another session sometimes opened after creating a task**: After you create a task, the new session opens automatically; if the session list was not fully loaded yet, another existing session in the same project could occasionally open instead. Now only the session just created is opened. The same fix applies to sessions opened automatically for tickets.
- **Approving a plan from Kiteline had no effect**: With newer versions of Claude Code, tapping Approve on a plan in Kiteline on your phone or computer left the plan prompt open on the computer and Claude kept waiting. Approve now approves the plan, the same as choosing the first option on the computer, and the session returns to the mode it was in before planning. Applies to Claude Code sessions started or reopened after updating.
- **Plan prompts shown as questions**: In sessions running in the background, a plan prompt was sometimes shown as a question titled "Please choose", and picking an option rejected the plan and interrupted the current task. It now shows as a plan card.
- **Permission mode out of sync with VS Code**: After choosing a different mode while approving a plan in VS Code, or switching modes from its menu, Kiteline kept showing the previous mode. It now catches up the next time Claude performs an action. Applies to Claude Code sessions started or reopened after updating.
- **"Allow, and don't ask again this session" changed the permission mode**: For some commands, this button switched the session to Accept Edits mode, after which other commands stopped asking too. It now only allows the same kind of command (for example, commands starting with touch) and leaves the permission mode unchanged; for file edits it still matches choosing "allow all edits this session" on the computer. Applies to Claude Code sessions started or reopened after updating.
- **Skill settings follow the most recent change when several computers connect to the same one** (Windows, Linux): Previously, when two computers running Kiteline connected to the same computer with different skill or token-saving settings (for example, one had "Shrink images before the agent sees them" turned on and the other did not), the one with it off removed the plugin every time it connected and the other reinstalled it a few minutes later, over and over. Each time, every open Claude Code conversation on that computer showed two plugin-reload notices. Each setting now records when it was changed, and the latest change wins: change it on any computer and the connected computer follows; when another computer with older settings connects, its settings are updated to the latest instead of changing the connected computer.

## 1.0.78（2026-12-12）

### Improvements

- **No more guessed task progress when the Task Stages skill is off** (Windows, Linux): previously, with "Install Task Stage Skill" turned off in Settings, the session list and the conversation page still guessed stages such as "2/4 Developing" or "3/4 Testing" from what the agent was doing, and the guess was often wrong. With the skill off, stages are no longer shown and the task progress bar above the message box is hidden. The session list shows what the agent is doing right now instead: the tool it is calling followed by "ing" (for example "Bash ing", "Edit ing", "Read ing"), or "Running" the rest of the time. With the skill on, task progress is shown as before.

### Bug Fixes

- **Confirmation cards explain why the details can't be shown, and what to do** (Windows, Linux): in a few cases the details of a pending confirmation can't reach your phone (for example, when the background delivery plug-in is turned off, or the session started before the plug-in was installed). Previously the card only said "Input needed", with no hint about what to do. The card now explains the reason, suggests handling it on the computer running the session or turning on the background delivery plug-in in settings, and notes that tapping Confirm is the same as pressing Return on that computer.
- **Messages sent from your phone to VS Code no longer occasionally appear twice** (Windows, Linux): when the computer was slow to respond (for example over Remote Desktop, or while it was busy), a message sent from your phone to a Claude Code session in VS Code could occasionally show up repeated twice in the same message. Kiteline now waits a little longer and only fills the text in again after confirming it really did not reach the input box, so each message is sent once and Return is not pressed an extra time.
- **Questions and confirmations keep working when the background delivery plug-in is turned off mid-session** (Windows, Linux): previously, after turning off "Install background delivery plug-in" while a session was running, its question cards stopped appearing and messages from your phone took a few extra seconds to arrive. Kiteline now switches to other ways of recognizing and delivering them right away.
- **You can keep sending messages after answering a question** (Windows, Linux): with the background delivery plug-in turned off, after you answered a question in a background Claude Code session from your phone, later messages were sometimes wrongly rejected because "Claude Code on the computer is waiting on a selection". This is fixed.
- **Clearer commands on permission cards** (Windows, Linux): with newer versions of Claude Code, the command on a permission card no longer includes the description line and rows of dashes.
- **Agent skills install correctly with a custom Claude config folder** (Windows, Linux): when Claude Code uses a custom config folder (CLAUDE_CONFIG_DIR), skills such as screenshots, to-dos and task stages used to be installed in the default location, where Claude Code couldn't see them. They are now installed into the folder Claude Code actually uses.
- **Questions and permission requests can still be answered from your phone with the background delivery plug-in turned off** (Windows, Linux): Previously, after turning off "Install background delivery plug-in" in Settings, a Claude Code question or permission prompt only showed "Needs confirmation" — the conversation had no confirmation card, and messages sent from your phone were blocked because Claude was waiting, so there was no way to make a choice. Claude Code sessions running in the background or in a terminal now read the question or prompt straight from the screen and show the usual option card. Turning the plug-in off now asks you to confirm and explains that sessions in VS Code may not be answerable from your phone; while it's off, the same notice stays visible in Settings. In the session list, a session waiting for an answer now shows "Needs approval · Question", and one waiting for plan approval shows "Needs approval · Plan"; permission cards state the command to be run.
- **Other sessions no longer disappear when one session's folder is on an unresponsive network drive** (Windows, Linux): previously, if a session's folder was on a network drive that had stopped responding (for example an SSHFS or NFS mount that did not reconnect after the other computer restarted), every session on that computer vanished from the list, the computer showed as online with no sessions, and it kept reconnecting. Now only that one session temporarily stops updating its branch, while the others continue to appear and update as usual; everything returns to normal once the drive responds again.
- **Agents no longer see out-of-date to-dos** (Windows): previously on Windows, if a data file such as the to-do list or session groups was being read by another program (for example an agent checking its to-dos, or antivirus software scanning it) at the moment Kiteline updated it, that update was lost and the agent kept seeing the old content until the next change. Kiteline now retries automatically in this situation, and anything that was not delivered is sent again next time.
- **Usage reset time now shows on computers running Python 3.8** (Linux): When the computer running a session used Python 3.8, the reset time could not be worked out after Claude reached its usage limit, so it was not shown. It now appears as expected.

## 1.0.77（2026-12-10）

### Bug Fixes

- **Automatic updates no longer wait indefinitely** (Windows, Linux): After a new version is downloaded, Kiteline waits until the computer is idle to restart into it. Previously, a single session left waiting for confirmation, or a phone that checked in frequently, could keep it waiting forever, so some computers missed several versions. Now it waits at most one day; after that, it updates as soon as nobody is using the computer. Restarting doesn’t affect running sessions.
- **Settings save reliably on Windows PCs with security software** (Windows): Security software such as Huorong or Windows Security, and cloud sync apps, briefly open the settings file while scanning or syncing. If a change happened at that moment, it wasn’t saved and the switch reverted the next time Settings was opened. Kiteline now waits a moment and retries automatically, so changes save far more reliably.
- **More accurate Launch at Login status** (Windows): If you disable Kiteline under Startup apps in Task Manager, Settings now shows Launch at Login as off; turning it back on in Kiteline also re-enables it in Task Manager.
- **Settings now tell you when a change isn’t saved** (Windows, Linux): Previously, if a change in Settings (such as Agent skills or Launch at Login) failed to save, the switch stayed in its new position and only reverted when you reopened Settings. Now every change is checked after saving; if it didn’t save, the switch returns to its previous state and the Settings window explains why. If the settings file or the startup item was blocked by security software such as Huorong or 360, you’ll be asked to add Kiteline to its trusted list and try again.

## 1.0.76（2026-12-09）

### Improvements

- **Hermes 1.0 support**: creating, continuing, closing and resuming sessions verified on Windows and Linux.

### Bug Fixes

- **No more start-up failures on Windows when an agent is slow to start**: right after the computer starts, or the first time an agent runs, some agents take over a minute to start. Kiteline used to report that the agent hadn't finished starting, even though the session came up shortly afterwards. Your first message is now shown as queued and is sent automatically once the agent is ready.

## 1.0.75（2026-12-08）

### New Features

- **Choose a download source for one-click agent installation, with a speed test** (Windows, Linux): the one-click install panel has a new "Download source" option, where you can choose between the official source and the Alibaba Cloud, Tencent Cloud and Huawei Cloud mirrors. When you open the panel, Kiteline tests each source's speed on the computer you are installing to and marks the fastest; if the official source is slow it suggests a mirror, and you can test again at any time. The choice is saved on that computer: agents with npm packages, such as Claude Code, Codex, OpenCode, Qwen Code and Gemini CLI, are then downloaded from that mirror, and computers without Node.js get Node.js from the mirror too. Other agents are still installed the official way.

### Improvements

- **Reminders to upgrade outdated agents** (Windows, Linux): the one-click agent install panel now checks the version of each installed agent. If it is older than the minimum version Kiteline supports, the panel highlights the current version and the version you need, with an Upgrade button that reinstalls the latest release. When starting a new session, outdated agents explain why they can't be used and how to upgrade. DeepSeek Harness also tells you when it needs a newer Node.js, and the one-click install sets up the required Node.js version automatically.
- **Smoother session list** (Windows, Linux): when sessions message each other, the list no longer shows flying kites or dashed lines between sessions, so scrolling is lighter. Letters "To" or "From" another session still appear in conversations, and the Kite Messenger and kite line switches have been removed from Settings.
- **Long conversations no longer jump when opened** (Windows, Linux): When you come back after a while or reconnect, the missing part of a conversation is now filled in and shown in one step instead of making the conversation jump several times.
- **Confirm Codex on Windows from your phone** (Windows): when Codex running in a terminal window (including sessions started from Kiteline) asks you to confirm a command, your phone now shows a confirmation card so you can allow, deny or stop being asked for that command. You can also reply, close the session and continue earlier sessions from your phone. Previously this could only be done on the computer.
- **Clear reasons when an agent isn't signed in or fully installed** (Windows, Linux): when you start a session with an agent connected through ACP, such as Gemini CLI, GitHub Copilot CLI or Droid, and you aren't signed in yet, Kiteline now tells you which command to run to sign in. If the agent is incompletely installed or exits on startup, you see the reason the agent itself gives, instead of just "exited" or "Internal error". GitHub Copilot CLI, which starts slowly the first time on Windows, no longer reports that it didn't respond (update the ACP plugin as well).
- **Clearer message when a session can't be resumed** (Windows, Linux): if the agent you chose can't resume earlier sessions (for example, trae-agent), Kiteline now says so and suggests starting a new task, instead of a generic "can't run in the background" message.
- **Continue earlier Gemini CLI sessions and more** (Windows, Linux): Gemini CLI, GitHub Copilot CLI and other agents connected through ACP can now continue an earlier session from your phone or computer after it ended, with the previous conversation intact (requires the updated ACP plugin). If the agent itself can't resume sessions, Kiteline tells you why.
- **Create Claude Code sessions without VS Code** (Windows): on computers with only the Claude Code command-line tool and no VS Code, new Claude Code sessions from your phone or computer now run in a minimized terminal window, and you can reply and confirm from your phone. Computers with VS Code still open them in VS Code.
- **New sessions list every agent on the computer** (Windows, Linux): when you start a new session, the choices now match the agents actually installed on that computer. A computer without Claude Code no longer defaults to it; the first agent that can start a session is selected instead. Computers with only the Codex desktop app, and no separate command-line tool, can now start Codex sessions using the command-line tool bundled with the app. Agents that are installed but can't be started from Kiteline yet (for example, only the Antigravity desktop app) are still listed, marked "can't start", with the reason and how to fix it. Existing sessions can still be viewed and continued.
- **Start sessions with more agents on Windows** (Windows): agents such as Codex, OpenCode, Qwen Code, CodeBuddy, Cursor and Gemini CLI can start new sessions directly from Kiteline. They run in a new, minimized terminal window and the first message is sent automatically; if you need to sign in or confirm something, Kiteline tells you so. Newly installed command-line tools are recognized without restarting the computer.
- **Start DeepSeek Harness sessions from Kiteline** (Windows, Linux): once DeepSeek Harness is connected in Settings, you can choose it when starting a new session. Kiteline creates the session in DeepSeek Harness on the computer and sends the first message. If DeepSeek Harness isn't running, Kiteline says so.
- **Start OpenCode sessions from Kiteline** (Windows, Linux): you can now choose OpenCode when starting a new session. Kiteline runs it on the computer and sends the first message, and you can keep replying. Previously you could only view and reply to OpenCode sessions that were already open.
- **You decide whether skills are installed for your agents** (Windows, Linux): Getting Started has a new "Agent skills" step that explains what each skill and Claude Code plugin (background delivery, subscription usage tracking) does and what you lose without it, and you switch on only the ones you want. On a fresh install none are installed by default. Existing users keep their current settings, which can be changed any time in Settings.
- **Lighter and smoother** (Windows, Linux): the kite that kept flying at the top of the main window has been removed, and the window and sidebar no longer use acrylic, frosted-glass or other transparency effects. Solid backgrounds make dragging windows and scrolling lists smoother on computers with weaker graphics.
- **Security software guidance** (Windows): "Check Setup" in Getting Started and Settings → Privacy now explain how Kiteline works and which permissions it needs. If security software such as Huorong or 360 blocks it, follow the guidance to allow it, or copy the folder paths to add to the trusted list.
- **A tidier project row at the top** (Windows, Linux new layout): only projects with open sessions, or with session tabs currently open, are shown, so projects you are not using no longer take up space. Each project now always shows a close button; a closed project comes back automatically when it starts a new session or you open it again. The right-click menu can also close every project that has no running session in one step.
- **Install agents in one click from Getting Started** (Windows, Linux): in the first step, where Kiteline checks for agents, you can click "Install Agents" to install them the officially recommended way and be guided through signing in; agents are detected again automatically when you return to the window. The list always shows whether Claude Code is installed.
- **Augment CLI temporarily removed** (Windows, Linux): Augment CLI is no longer offered in one-click agent installation or when starting a new task for now. It will return once support is complete.

### Bug Fixes

- **No more error window when quitting from the tray** (Windows): quitting from the tray occasionally showed an "Unhandled exception in script" window. This is fixed.
- **New Claude Code sessions no longer get stuck at the trust prompt** (Windows, Linux): the first time you started a Claude Code session in a folder, confirming "trust this folder" occasionally didn't take effect and the session stayed on the prompt. Kiteline now retries automatically.
- **Installing Goose in one click works again** (Windows, Linux): installing Goose from your phone or in the background used to fail because its installer waited for setup questions in a terminal. It now installs correctly; set it up afterwards as prompted.
- **Agents that download tools on first run no longer fail to start** (Linux): pi and some other agents download the tools they need the first time they run, and on a slow network Kiteline used to report a failure after about a minute. The session is now created right away and your first message waits in the queue, then is sent automatically once the download finishes; you can edit or delete the queued message.
- **Clearer message when an agent isn't signed in** (Linux): when you start a session with Cursor or another agent that is still at its sign-in screen, Kiteline now says it isn't signed in and which command to run to sign in.
- **Start Gemini CLI and similar agents** (Windows, Linux): agents connected through ACP, such as Gemini CLI, GitHub Copilot CLI and Droid, used to fail with "can't run in the background" on Linux and weren't listed at all on Windows. These sessions now start normally and the first message is sent; if you aren't signed in to the agent's account, Kiteline says so.
- **Updates arrive on computers that sleep often** (Windows, Linux): The hourly check for new versions only counted time while the computer was awake, so a computer that often slept or hibernated could go days without finding a new version. Kiteline now checks every hour of real time, and within a minute of the computer waking up.
- **More accurate sign-in status in one-click agent installation** (Windows, Linux): Qwen Code and Gemini CLI now show "Signed in" after you sign in with a subscription account or an API key. Agents whose sign-in status can't be determined show "Installed" instead of a constant "Sign In" button; you can still sign in from the right-click menu. If the computer can't reach the installation source (such as GitHub), the installer now explains why within a minute or two instead of hanging silently, and Linux computers with VS Code no longer wrongly report GitHub Copilot CLI as installed. After the sign-in step, Kiteline checks again: if you are not signed in yet, it says so and offers to sign in again instead of showing "Ready". Stalled downloads now stop in time; if the official installer for Claude Code, Codex, OpenCode or GitHub Copilot CLI fails, Kiteline installs it from npm instead, and switches to a mirror in China when the default npm registry is unreachable. A failed download no longer reports "Installation complete"; Kimi Code is now recognized after installation; Kimi Code and GitHub Copilot CLI sign in with their own sign-in commands, and Kimi Code, Goose, Grok Build, Hermes and oh-my-pi now show whether you're signed in; trae-agent installs correctly.
- **Full-color interfaces in the install and sign-in terminal** (Windows, Linux): some agents use true color in their sign-in screens, which used to appear blank in the one-click install terminal. They now display and work normally.
- **The remote access item in the to-do checklist no longer shows an untranslated status** (Windows, Linux).
- **More reliable new sessions for Kimi Code, Hermes, Muse Code and other agents on Windows** (Windows): Muse Code, and Hermes when disk space is low, used to wait until timing out with a "didn't finish starting" error; Kimi Code and pi sessions created from Kiteline sometimes weren't recognized, or the same project appeared twice in the list; finished pi sessions sometimes still showed as working and couldn't be closed, and continuing an earlier pi session occasionally reported that it didn't finish starting; and trae-agent installed with one-click install on Windows wasn't recognized after starting a session. These are fixed (update the pi and trae-agent plugins as well).
- **Smoother one-click installation for more agents** (Linux): with a mirror in China selected, oh-my-pi is also installed from the mirror, and Kiteline falls back to the official source when the mirror hasn't fully synced yet. The uv and Python that trae-agent needs are downloaded from the mirror too, and trae-agent no longer fails to start after installation. When an agent such as pi needs to download tools the first time it runs, Kiteline waits a little longer when creating a session, and explains why if the download still isn't done.

## 1.0.74（2026-12-07）

### New Features

- **Collapse confirmation cards** (Mac, iPhone, iPad, Windows, Linux, WeChat Mini Program): When an agent asks a question or requests plan approval or permission, the card above the input box now has a collapse button in its top-right corner. Collapsed, it shrinks to a single title line so you can read the plans and explanations in the conversation first, then click the line to expand it and answer. Options you already picked are kept.
- **Drag files out of the conversation** (Windows, Linux): Image, video, audio, and document cards in a conversation can be dragged straight to the desktop, a folder, or another app such as WeChat or Mail to save or forward them, with no download step first. Files on another computer are fetched in the background when you point at the card.

### Bug Fixes

- **Background sessions switch to the new Claude Code automatically** (Linux): After Claude Code updated on a computer, sessions already running in the background kept using the old version, and questions it asked showed only as "Needs confirmation" on the phone and computer, with no options to choose from. Background sessions now move to the new version on their own while idle and continue the same conversation; work in progress, running commands, and scheduled wake-ups are not interrupted.
- **A /goal sent while the agent is busy no longer stays "Queued"** (Mac, iPhone, iPad, Windows, Linux, WeChat Mini Program): When a goal was sent while the agent was working, it took effect but the message kept showing "Queued". The conversation now shows "Goal set" once the goal is active and the queued label goes away.
- **Plan limits no longer stuck on an old reading** (Windows, Linux): After Claude Code updated itself on a computer, sessions running in the background could still start the previous version, which does not report plan limits, so the 5-hour and weekly limits in the status bar and Today's Usage stayed at the last reading. Background sessions now use the latest downloaded version, and limits update with every reply again.
- **Background task notices no longer appear as your messages** (Windows, Linux): When a subtask finished while the agent was still working, its system notice used to appear as a message from you, shown as a block of raw markup. It now appears as a short one-line notice, like other system notices.

## 1.0.73（2026-12-07）

### Bug Fixes

- **No more missing messages mid-conversation** (Windows, Linux): If the connection dropped while an agent kept working, reconnecting used to show only what was there before plus the newest messages; the replies in between were missing and could not be found by scrolling up. The missing messages are now filled in automatically; after a very long gap the newest part appears first, and scrolling up shows the complete history without gaps.
- **Ticket completion notice punctuation** (experimental; Windows, Linux): When the resolution is written in English, the completion notice now uses English punctuation.

## 1.0.72（2026-12-06）

### New Features

- **Getting-started guide** (Windows, Linux): When the session list is empty, the middle of the list shows the next step: "Add Computer / Agent" when no agent is installed or no computer has been added, and "Open Project" once an agent is ready but there are no projects yet. Adding computers and agents is now a step-by-step guide: choose what to add first, then follow the prompts.
- **One-click agent install** (Windows, Linux): In Settings › Sources, click "Install an Agent", tap the computer to install on, and see the agents Kiteline supports (Claude Code, Codex, and more), which ones are already installed, and which are already signed in. "Install" uses each agent's officially recommended method; command-line agents install in the built-in terminal so you can watch the progress, and required runtimes such as Node.js and uv are set up for you. After installing, Kiteline guides you through signing in, also in the terminal. Agents that can't be installed in one click link to their official download page.
- **Guided server setup** (Windows, Linux): Adding a Linux / Mac server is now a step-by-step guide: enter the user name, IP address, and password; once the connection checks out, one click adds this computer's SSH public key to the server for password-free sign-in and adds it as a source. The password is used only for this step and is never saved.
- **Git version control** (Windows, Linux): When an agent works in a project that doesn't use Git yet, Kiteline creates a local Git repository in the project folder and first commits the current files as an initial snapshot, so if the agent breaks something you can review and roll back under Changes and History. The repository stays on your computer and is not connected to any remote; projects without a .gitignore get common ignore rules (dependencies, build output, etc.). New projects and new tasks show a "Use Git version control" switch: it stays on and locked for projects that already use Git, and is on by default for the rest, where you can turn it off for that project. On the phone, project cards without Git get an "Enable Git" button. You can turn the whole feature off in Settings › Version Control.

- **Ticket mode** (experimental; Windows, Linux): Ticket mode is an experimental feature. Turn on Enable Tickets in Settings → Labs first; turning it off hides the ticket entry on every device. When you turn it on, a step-by-step guide explains how to connect a bot, set up Support, answer customers and handle tickets, and its last page takes you straight to setup; check Don't show again at the bottom left to stop it from opening automatically, or open it any time with the question mark next to Tickets in Labs or at the top right of the ticket window. Connect a WeCom smart bot or a Feishu custom app on your computer, and an AI support agent will answer customers in group and direct chats, with a separate conversation for each customer. Support only checks for problems internally, using your knowledge base and the order numbers or account details the customer provides, and never reveals the data it looks up. When it confirms a bug, it files a ticket in the customer's name and automatically opens a session to fix it based on your assignment rules. If that computer doesn't run sessions in the background, or the background session fails to start, the session opens in VS Code with the ticket details instead; you can also click Start session in the ticket details at any time to open a new handling session. Use the pin at the top right of the ticket window to keep it above other windows. Switching between the tabs at the top of the ticket window keeps your place in the conversation and any unsent text in the input bar. Once the session delivers the cause, the changes and a test report, the ticket moves to Awaiting release and you get a notification. After you ship, select the tickets and click Done, and Support tells each customer that the specific issue they reported earlier has been resolved, explaining in a sentence or two how it was handled, based on the result the handling session wrote when delivering. Tickets completed together for the same customer are combined into one message, and the ticket details show what the customer was told. When a customer asks for a new feature, Support first checks how things work today, then suggests a ticket: tap Create ticket in the conversation or the banner at the top to open the create window, where you can select the relevant messages, edit the title and add a note for the handling session; confirm to file the ticket and start a session automatically, or tap Ignore and reply yourself. When a customer reports more of the same problem on a ticket that is still open (for example, "still not working"), the button becomes Add to T-xxxx: the window that opens sends the new details and messages to that ticket's original handling session, so it continues with the existing context instead of opening a new ticket. The Tickets tab on the right lists all of this customer's tickets (the conversation list no longer shows each ticket number, so it stays tidy as tickets pile up); open one to see its details (tap All Tickets at the top to go back), or use Create ticket to select the relevant messages and file a new one. Tickets stay internal to your team, and Support never mentions tickets or ticket numbers to customers. Your team can step in at any time as Support, using the same input bar as in sessions, with quick replies or voice input. Your team can also send images and files as Support (choose a file, or paste a screenshot or drag files in). Images and files that customers send appear in the conversation, Support looks at screenshots while investigating, and screenshots are passed to the handling session along with the ticket (with Feishu, enable the "Read and upload images or files" permission for your app). Assignment rules can point straight to a project folder on a computer. Tickets in progress can be paused, resumed, reassigned to another assignment rule or marked done directly; after you add a message in the handling session, the ticket returns to Awaiting release once the session finishes replying; and when marking tickets done you can add a version number and edit the message sent to customers. Replies that fail the safety check are blocked and replaced with a fallback reply, and you are notified. After a customer sends a message, the chat shows what Support is doing in real time (thinking, checking the knowledge base, verifying details and so on), and the status is replaced by the reply once it's ready; if a reply fails to send, it is retried automatically, and any message that still isn't sent has a Resend button. Each bot can be linked to one or more projects: tickets record their project and are handled in a session opened in that project, and when a bot serves several projects, Support first confirms which one the issue belongs to. Before answering, Support checks the linked project's documents and project memory to confirm the answer (read-only; key and credential files are never read, and internal material is never mentioned in replies). You can set working hours (in a time zone you choose, or your computer's by default), an off-hours auto-reply and a welcome message. The conversation list puts what needs you at the top and shows what Support is doing right now and which project each issue belongs to; the panel beside a conversation shows the ticket's progress, handling session and test report. Open it from the Tickets tile in the sidebar, or below Projects in the new layout's icon bar, and view several customers' conversations side by side. On Windows computers, handling sessions open in VS Code. Bots connect directly, not through Kiteline's servers, and are free to use.

- **Multi-Agent Teams guide** (Windows, Linux): The first time you open Kiteline, an illustrated guide walks you through building a team in four steps: create a group, add agents, describe the task, and follow up on the results. You can open it again anytime from Settings › About or the welcome page.
- **Easier to create a team group** (Windows, Linux): "Create Multi-Agent Group" now sits at the top of the Groups list, so you can bring several sessions or agents together in one click.

- **Hide projects** (Windows, Linux): When several people share one computer, you can hide projects you don't need. Long-press a project in the project list (right-click on a computer), or choose Hide Project in the top-right corner of the project details. A hidden project's sessions no longer appear in the session list, history, or search; it sends no notifications; its activity and token usage are left out of Overview; and its items no longer appear in To-dos. Hidden projects are kept under Hidden at the bottom of the project list, where Unhide restores them. Hiding is saved only on your computer and doesn't affect anyone else's Kiteline.
- **Batch actions on sessions** (Windows, Linux): In the session list or a project's session list, Ctrl-click to select several sessions, or Shift-click to select a range. Right-click the selection: the first line shows how many sessions are selected, followed by every action that can be applied to all of them — Open Side by Side (one column per session at equal widths, wrapping into rows when they don't fit), Open in Tabs, Mark, Pin, Mute, Create a Group, Interrupt working sessions, Restart, Close (confirmed once), and Copy Session Name. Actions that only apply to some of the sessions show how many they affect. Click any session to clear the selection.

### Improvements

- **Memory is released sooner after voice transcription** (Windows, Linux): the on-device speech model is now unloaded after 3 minutes of inactivity (was 30). Sending several voice messages in a row still doesn't reload it.
- **Close a VS Code window after reconnecting fails** (Windows, Linux): When a remote VS Code window can't connect and the prompt comes back after you tap Try Reconnecting on your phone, Kiteline asks whether to close that window, and the button on the banner changes to Close Window. Once you confirm, the prompt and the VS Code window are closed so it stops popping up. Windows with unsaved changes are not closed.
- **Choose settings before reopening a closed session** (Windows, Linux): Closed sessions now show permission mode, model and thinking level, and goal below the input box, just like running sessions. Send a message and the session resumes with the settings you chose. If you set a goal, it is sent first, followed by your message.
- **Create a team group without any sessions** (Windows, Linux): The group panel is now organized by computer. Each computer lists its installed agents (such as Claude Code and Codex) first, followed by its running sessions. Tap an agent and choose a project, and Kiteline starts a new session there when the group is created; you can add the same agent in several projects. Pick any two sessions or agents in total to create a group, even if no sessions are running. Agents that can't start a session yet are listed too, with the reason; if background running is off on a computer, tap Turn On next to Claude Code to enable it.
- **Change notification and sending settings from your phone** (Windows, Linux): An iPhone or iPad connected to this computer can now change the daily summary and morning briefing times, and turn approval reminders, send method, and auto-close for idle sessions on or off, without going back to the computer.
- **Lower CPU usage while sessions produce output** (Windows, Linux): Open conversations no longer re-record their read state and rewrite the settings file on every session status update, so the computer uses fewer resources while sessions keep producing output.

### Fixes

- **Easier to tell the two QR codes apart** (Windows, Linux): The two QR codes on the computer's welcome screen are now labeled "For download" and "For pairing", and the pairing code has a highlighted border. With the latest Kiteline on your phone, scanning the download code by mistake now tells you to scan the pairing code instead.
- **Sent messages no longer appear twice in the conversation** (Windows, Linux): When the clocks of this computer and the connected computer differed by more than two minutes, a sent message could not be matched with its record, so the "sending" copy stayed next to the real one. Messages are now matched by their position in the conversation instead of by time.
- **You are told when a message doesn't reach the session** (Windows, Linux): In rare cases Claude Code accepted a message from your phone but never started working on it, and the message quietly disappeared. It is now marked as not delivered with the reason, and you can send it again with one tap (Kiteline checks first whether it already arrived, so nothing is duplicated) or reopen the session on the computer. Requires Kiteline on the computer to be updated to this version; sessions opened after the update catch this sooner.
- **Button menus** (Windows, Linux): Fixed menus opened from buttons such as "⋯" and "+" sometimes appearing empty.

### Removed

- **Tab groups replaced by projects** (Windows, Linux): Tab groups have been removed, and the session list now shows only the Sessions and Groups tabs. In the new layout, the project bar at the top keeps a separate set of tabs for each project, so switching projects switches the whole set, covering what tab groups were used for.

## 1.0.71（2026-12-03）

### New Features

- **Resume automatically after hitting the usage limit** (Windows, Linux): When a session stops because the subscription usage limit was reached, a strip above the input box shows "Usage Limit Reached" and the time it continues automatically after the reset, and Kiteline sends "Continue" once the limit resets. Click "⋯" to cancel the automatic resume, continue right away, or hand the work to another agent on the same computer: Kiteline prepares a handoff record (what you said and the previous agent's replies), and the new agent reads it, checks the project and tests, and then carries on without undoing existing changes. Sessions that stopped long ago are not woken up automatically.
- **Handle members' requests in the group** (Windows, Linux): When a group member stops to wait for you to approve a permission, approve a plan, or answer a question, the confirmation card now appears right above the group chat input box, so you no longer need to open that member's session. When several members are waiting, the card shows a tab for each of them.
- **Team templates** (Windows, Linux): Click "Save as Team Template" in the group member panel to save each member's computer, project, role, responsibilities, model, and other settings. When creating a group later, pick the template at the top to bring up the same team in one step.
- **Interrupt and redirect** (Windows, Linux): When you mention members in a group message, turn on "Interrupt and Redirect" in the recipient menu. The mentioned members stop what they are doing, receive your new instructions, check the current state of the project, and continue in the new direction without overwriting other members' changes.

### Improvements

- **Reviewers and researchers are read-only by default** (Windows, Linux): Members added with a review or research role are read-only by default: they read the code and report findings without modifying files. You can change this in member settings. Members brought in by the group lead never get more permissions than the lead.
- **Reassigned tasks pick up where they left off** (Windows, Linux): When a group task is sent back or reopened and assigned again, the member is reminded to check how far the earlier work got, the state of the project, and the latest group messages before continuing.

## 1.0.70（2026-12-03）

### New Features

- **Connect computers through the relay** (Windows, Linux): When two linked computers are not on the same network and neither has a public address, a computer with Kiteline Pro now connects to the other through the Kiteline relay (end-to-end encrypted; the relay cannot read the content), and switches back to a direct connection as soon as one is available. Local network, public IP, and your own mesh network remain free. Computers are not sold separately: after you subscribe on iPhone, iPad, or the WeChat Mini Program, the phone activates Pro for the computer it is connected to, or you can activate it by scanning the code in Settings › Remote Access on the computer. When adding a Kiteline computer whose address you don't know, leave the address blank and enter only the verification code to add it through the relay. The Sources page shows when a computer is connected through the relay.

### Improvements

- **Project blank page lists active sessions first** (Windows, Linux): In the new layout, when a project has no open tabs, sessions in this project that are still running but not open in a tab now appear above "History", with those awaiting confirmation first. Click one to open it.
- **Group members can no longer impersonate you** (Windows, Linux): Messages that agents post in a session group are now clearly marked as member messages, so other members will not mistake them for your requests even if they imitate the format of your messages. Before deleting data, pushing or publishing, or changing permissions, members check with you first.

### Fixes

- **Faster WeChat Mini Program connections through the relay** (Windows, Linux): Fixed an issue where the Mini Program sometimes took about 90 seconds to reach the computer through the relay; it now connects as soon as the computer is up.

## 1.0.69（2026-12-03）

### New Features

- **Group lead and roles** (Windows, Linux): appoint one member of a session group as the lead to break down the work, assign the other members, and review results. Each member can have a role (front end, back end, testing, or a custom one) and a one-sentence responsibility. With a lead in place, your messages go to the lead by default and members report back to the lead first; you can still address everyone or specific members.
- **Add agents to a group directly** (Windows, Linux): the members panel lists every agent available on your computers. Tick one and Kiteline starts a background session for it on the computer and project you choose, then adds it to the group. Agents on another computer linked to this one can join the same way; that computer starts the session with its own settings. These sessions stay inside the group instead of the session list, and you can open their progress from the member settings.
- **Group task board** (Windows, Linux): the lead breaks the work into tasks, notes who does each one and which tasks must finish first, assigns them in order, and reviews what members deliver. Agreements such as APIs and folders are recorded in the group and sent to members with their tasks. The top of the group page shows overall progress and any tasks awaiting review or blocked; tap it to open the task board, where you can also mark tasks as done, reopen them or cancel them. Plans from the lead come to you for approval first and are assigned only after you approve, or you can comment so the lead revises them; whenever the lead wants to add another agent to the group, it needs your permission. When everything is done you are notified and the lead reports the results to you.
- **@ mentions in groups** (Windows, Linux): type "@" in the group message box to list the members above it; tap one to send the message only to that member, or choose Everyone to send it to all members.
- **Model and thinking effort per member** (Windows, Linux): choose a model and thinking effort for each member in its settings; the model list follows the computer that member runs on. Changes apply after you select OK.
- **Group pages are easier to tell apart** (Windows, Linux): group pages and their tabs use a slightly warmer background, member avatars show each agent's logo, and a row at the top shows the lead and every member's role.
- **Files in conversations appear as cards** (Windows, Linux): files mentioned in replies and attachments you send now show as cards with the file name, size, modification time and location. Click one to open it in the matching app, or download it to your Downloads folder; images are shown directly. Cards appear only for files that actually exist on the computer, so a file name mentioned in a reply that can’t be found there no longer shows up as a card.
- **Play audio and video** (Windows, Linux): video cards show a poster, duration and dimensions. Audio and video open in a player window that starts playing while the file downloads, with progress, playback speed, rotation, full screen and download; large files download in parts so transfers are less likely to fail.
- **Show a file in its folder** (Windows, Linux): right-click a file card or a file in search results and choose “Show in Folder”. If the file is on this computer, its folder opens in File Explorer or your file manager with the file selected; if it’s on another computer, Kiteline lists that folder with the file selected, where you can open subfolders, go up a level and click other files to open them.
- **Find in chat history** (Windows, Linux): browse what has appeared in a conversation by category — images, files, video, audio, links, web pages and replies — with a count on each tab; filter by name, path, URL or text in the search field, and click any item to jump to it in the conversation.

### Improvements

- **Faster switching between projects and session groups** (Windows, Linux): with several columns open, the projects you viewed most recently stay ready and appear at once when you switch back to them from the top bar or from a session group. Opening another page such as Settings or Usage and coming back also keeps the columns as they were, with no need to lay them out again
- **The limits panel can be hovered and clicked** (Windows, Linux, new layout): the limits panel that appears when you rest the pointer on the usage area of the status bar now opens where the pointer is. You can move the pointer into the panel without it closing, and clicking it opens the usage report

### Fixes

- **Switching the model of a background session no longer gets stuck** (Linux): newer versions of Claude Code ask for confirmation when switching models, and with nobody at the computer to answer, later messages and effort changes could not be delivered. When you switch the model from your phone or in group member settings, Kiteline now confirms it for you; switches you make yourself in the terminal still ask as usual.
- **Blank conversation after reopening Kiteline** (Windows, Linux): if the computer hosting a session had not connected yet at launch, a restored conversation could stay blank. Kiteline now reloads it automatically, and shows an explanation with a Retry button when it still cannot be loaded

## 1.0.68（2026-12-02）

### New Features

- **Full plan limits from the status bar** (Windows, Linux, new layout): hover over the usage section of the status bar at the bottom of the window to see a full limits panel with today’s token usage and cost, plus every limit window, reset time, and balance for each agent on each computer. Clicking still opens the usage report.

## 1.0.67（2026-12-02）

### Improvements

- **Handled to-do reminders now clear themselves** (Windows, Linux): when an Agent has asked you to do something and you already took care of it in the conversation, or it is no longer needed, the Agent withdraws the reminder. It moves to Completed, noting which session confirmed it and why. After you reply in a session and when a task is finished, the Agent also reviews its own open to-dos, so the list no longer keeps growing.

## 1.0.66（2026-12-02）
### New Features

- **Send messages to Kimi Code in VS Code from your phone** (Windows, Linux): with the updated Kimi Code plugin, your phone shows the Kimi Code chat in VS Code, keeps it listed while idle, and lets you reply directly; confirming and stopping still happen on your computer.
- **Control more agents on Windows from your phone** (Windows): Kimi Code, Grok Build CLI, Qwen Code and trae-agent running in a terminal can now be replied to, confirmed and interrupted from your phone (with the updated plugins).

### Improvements

- **The project list opens faster** (Windows, Linux): after reopening Kiteline, the Projects sidebar shows the previous list right away and updates in the background instead of making you wait. Projects on computers that are still connecting stay visible rather than briefly disappearing, and projects on network drives no longer slow down the whole list.

### Bug Fixes

- **Messages are no longer sent to Claude twice when the connection is unstable or the computer is busy** (Windows, Linux): When the link between your computer and the device running the session was unstable, or that device was under heavy load, a message that had already been delivered could be sent again, and the queue could show the same message twice. Kiteline now waits for a definite delivery result; if none arrives, it first checks whether the message has already entered the conversation or is still queued, does not resend a delivered message, and tells you plainly when delivery cannot be confirmed. Queued messages are no longer mislabelled as "This message did not appear in the conversation", and Resend checks first as well.
- **The first message of a new task is no longer lost** (Windows, Linux): after a Claude Code update, a notice may appear when it starts. Previously, the first message of a task started in the background could fail to arrive because of it, leaving only later messages in the session. The message is now sent once the notice closes. If the notice stays open longer, the message appears in the queue above the input box, where you can edit, delete or send it right away, and it is sent automatically as soon as the notice closes. Kiteline also checks that the message actually reached the conversation and resends it once if it did not.
- **Voice messages are no longer sent to Claude repeatedly when the network changes** (Windows, Linux): a voice message resent automatically during a network switch is now recognized as the same recording and is transcribed and sent only once.
- **Messages sent while Claude is working now appear in the right place** (Windows, Linux): until Claude reads a message you sent while it was busy, the message is marked "Queued — Claude will read this after the current step". Once read, it appears after the steps Claude had already finished instead of above them, with the reply right below it.
- **The queue no longer loses or keeps stale images when you send several in a row** (Windows, Linux): when Claude is busy and you send several images, the ones still uploading or queued no longer disappear from the queue after the first is delivered. If a message already handed to Claude is still listed, deleting it or sending it now removes the row instead of repeatedly saying "This message has already been sent to Claude". Image-only messages show as "[Image]" while uploading, and pressing Return in an empty input box sends only messages already in the queue, skipping ones still uploading.
- **Updating plugins on a remote computer no longer occasionally shows a "Plugin error"** (Windows, Linux): plugins synced to a remote computer now have the new version put in place before the old one is removed, so the plugin still running no longer hits half-deleted files.
- **Confirmation buttons for other agents no longer say "unsupported key" on your phone** (Windows, Linux): buttons such as Allow, Allow for this session and Add to allowlist shown for Hermes, Antigravity, the Cursor CLI and others are now passed straight to the matching plugin.
- **Scroll button rows with a regular mouse** (Windows, Linux): when a horizontal row—the buttons below the input box, session tabs, file paths—doesn't fit, hover over it and turn the mouse wheel to scroll it sideways. Once the row reaches its end, the wheel scrolls the surrounding list again.
- **Easier horizontal rows** (Windows, Linux): when a row doesn't fit, the side with more content fades out and shows a gently pulsing arrow you can click to page over. Hover over the row to show its scroll bar and a left-right drag pointer, then drag the content or the scroll bar to browse—dragging never triggers a button by accident. After you pick a device, project or status, the selected item scrolls to the middle of the row.
- **Replies being written no longer flicker away** (Windows, Linux): when Claude finishes a passage and starts calling tools, the passage stays on screen instead of disappearing and reappearing a few seconds later along with the tool steps.
- **Queued messages no longer vanish from the list early** (Windows, Linux): when you send several messages while Claude is busy, they are now handed to Claude one at a time after the current turn, each handled on its own. Messages waiting their turn stay in the queue above the input box, where you can still reorder, edit, or delete them. Previously only the first stayed visible when the turn ended and the rest briefly disappeared.

## 1.0.65（2026-11-28）

### New Features

- **Permission mode and model chosen on the phone take effect right away** (Windows, Linux): when you start a session from iPhone, iPad, or the Mini Program, the permission mode, model, and thinking level you chose are applied from the very start.

### Improvements

- **Resend a message that didn't show up** (Windows, Linux): when a message you sent still hasn't appeared in the conversation after a while, a Resend button now appears next to the notice, so you can send it again without retyping it on the computer.
- **Get notified when Codex is waiting for approval** (Windows, Linux): with the new Codex desktop app, Codex in VS Code, or terminal Codex running without the background server, your phone now shows "Needs confirmation" and sends a notification when Codex stops for approval, instead of showing "Working" the whole time. Approve in Codex on the computer.
- **Reply to the new Codex in VS Code from your phone** (Windows, Linux): sessions in the new Codex for VS Code are no longer view-only. You can reply from your phone; if Codex is busy, your message is sent after the current turn.

### Bug Fixes

- **Closed background Codex sessions no longer linger** (Linux): Codex sessions started from your phone and run in the background on the computer are now marked "Background" and their terminal can be viewed. Closing the session also stops the background Codex, so it no longer stays in the session list or uses the computer's resources.
- **Finished sessions no longer show "Running"** (Windows, Linux): on the Projects page, the project sidebar, and session history, each session now shows its actual state: "In progress" while working, "Needs confirmation" when waiting for you, and a gray "Idle" when it is done but still open. Project cards are only labeled when a session is working or waiting. The "In progress" history filter is renamed "Open".
- **Sessions you haven't opened now close on schedule** (Windows, Linux): tabs restored automatically at launch or when switching projects and tab groups no longer count as "opened", so sessions not opened for 24 hours close on time. They count once you send a message there or open them again. The same applies to a conversation that was already on screen when the phone app returned to the foreground.
- **Codex sessions show the right project folder** (Windows): Codex sessions on Windows used to show a folder path starting with "\\?\" and appeared as a separate project in the project list. They now show the normal folder and are grouped under the right project.

## 1.0.64（2026-11-28）

### New Features

- **Automatic background updates** (Windows, Linux): When a new version is available, Kiteline downloads and installs it in the background, fetching only what has changed—usually just a few MB. Once the computer has been idle for a while, no session is running or waiting for confirmation, and no phone is viewing, Kiteline restarts to finish updating without interrupting ongoing sessions. You can turn this off in Settings → General → Updates; when off, you will be asked before updating.

### Bug Fixes

- **"Confirmation needed" appearing out of nowhere** (Windows, Linux): When a session that had not been viewed for a long time was closed automatically while commands were still running in its background, the agent asked to confirm exiting, which showed up on your phone as a "Confirmation needed" card that kept reappearing every few minutes. Sessions with commands still running in the background are no longer closed automatically, and automatic closing no longer retries repeatedly.

## 1.0.63（2026-11-27）

### Improvements

- **Cleaner steps in conversations** (Windows, Linux): each step an agent takes is one line with an icon, a plain action name (Read, Edit, Run command, Run tests…) and the file or command in a gray tag, followed right away by a check mark when it succeeds or a cross when it fails.
- **Share Stats opens faster** (Windows, Linux): past days are counted once and kept, and shortly after midnight the computer prepares yesterday's numbers, so opening Share Stats only needs to count today. Usage reports load faster too.
- **Separate branches no longer clutter the project list** (Windows, Linux): sessions running in a separate branch are listed under their original project. Once a branch is merged, has no uncommitted changes and its sessions have ended, the computer removes its folder automatically; branches with unmerged work are kept.

### Bug Fixes

- **Context usage after compacting** (Windows, Linux): after you compact the context, the percentage below the input box drops right away to the compacted size instead of keeping the old number, and Context Breakdown shows the total and each part before your next message instead of 0, with the context window size matching the current model.

## 1.0.62（2026-11-26）

### New Features

- **See each step more clearly** (Windows, Linux): when the agent edits code, the changed lines now appear right under that step, and when a command fails its last two lines of error output are shown, so you can tell what changed and what went wrong without opening anything.
- **Risky actions are flagged** (Windows, Linux): deleting files, rewriting Git history, running downloaded scripts, changing databases, admin privileges, pushing, installing software and similar actions are marked on the step and on confirmation cards; open the step to see why it deserves attention.
- **See what's filling your context** (Windows, Linux): tap the context percentage below the input box to see how much the system prompt, files read, command output, web pages, conversation and more each take up, and which items cost the most. The Compact Context button is there too.
- **Undo changes from a turn onward** (Windows, Linux): right-click one of your messages and choose "Undo changes from this turn on". Kiteline lists the files it will restore or delete first, then puts the files Claude changed back the way they were; you can restore them again with one tap. Currently supports Claude Code.
- **Agents can use the Android Emulator** (Windows, Linux): when an agent needs an emulator it requests one from Kiteline, and the session shows its live screen; you can take over directly. Kiteline limits how many run at once based on the computer's memory, queues further requests, and shuts idle ones down so memory doesn't fill up. Adjust the limit under Simulators in Settings.
- **Spot web page errors at a glance** (Windows, Linux): when the agent's browser hits script errors or failed requests, the browser preview shows the error count; open it to see exactly what went wrong.

### Fixes

- **Messages sent while Claude is busy no longer stay stuck at the bottom of the conversation** (Windows, Linux): if Claude kept working for a long time after receiving the message, reopening the conversation could leave it pinned at the bottom with Claude's later replies above it, as if it had never been sent. It now appears where it was actually delivered.
- **Starting a new session with "Work in a Separate Branch" no longer reports a network interruption or creates duplicates** (Windows, Linux): when the computer needs to create the branch and open a new window first, it now replies to the phone right away; if the network drops, the phone retries automatically and a single request only ever creates one session.

## 1.0.61（2026-11-25）

### Improvements

- **Files are collapsed by default in the new layout** (Windows, Linux): click the header to expand; your choice is remembered, and existing users see it collapsed once after updating.
- **Start a new Codex session from your phone** (Linux): choose Codex when creating a task, type the first message, and Kiteline launches Codex in the background so you can keep chatting from your phone; finished Codex sessions can also be continued. Windows computers are not supported yet.

### Fixes

- **Images, to-dos and similar no longer land in the wrong session when several sessions share one folder**: when the calling session can't be identified, Kiteline no longer guesses by folder and asks for an explicit session id; command output no longer includes the session name, so one session's content can't appear in another.

## 1.0.60 (2026-11-25)

### New

- **Use it from your phone's browser**: on your computer's Wi-Fi, scan the pairing QR code with your phone camera to use Kiteline in the browser without installing an app. Kiteline is also available as an Android app (download from the website).
- **Colleagues can ask to post**: people viewing a shared read-only link can ask to post a message; it reaches the session on your behalf, marked with who wrote it, only after you tap Allow in the share panel.
- **One-tap pull requests**: choose Create Pull Request in a branch's menu under Code to push the branch and create the PR, or open the new pull request page on the website.
- **More agents over ACP** (Linux): when starting a new task you can choose Gemini CLI, Goose, GitHub Copilot CLI, Augment or Factory Droid, and Kiteline runs it in the background.

### New

- **New Storage cleanup**: Settings → General → Storage shows how much space image cache, session browser data, images sent from your phone and old test reports take. Caches unused for more than 14 days (choose 7, 14, 30 or 60) are cleaned automatically every day, and you can click Clean Now at any time. Everything removed can be fetched again from the agent's session records; after session browser data is cleaned, websites need a new sign-in. Agent session records, to-dos, favorites and settings are never touched.

### Bug Fixes

- **An unrelated sentence occasionally flashed in the conversation**: With auto-translate on, an old translation could briefly appear at the end of the conversation while a reply was being written, then disappear a second or two later. Replies in progress are now shown as written and translated automatically once complete.
- **Stray symbols in translations**: Translations from MyMemory no longer include stray markup such as `<em>` or `&#39;`.

## 1.0.59 (2026-11-24)

### New Features

- **Replies appear as they are written** (Windows, Linux): Claude's reply now shows up in the conversation word by word, in step with the terminal on your computer, instead of appearing only after the whole passage is finished. Applies to Claude Code sessions started after this update.

### Bug Fixes

- Fixed the welcome guide sometimes not appearing on a newly installed computer: the first time you open Kiteline, the guide now shows up as expected and walks you through checking your agents and environment and connecting your phone.

## 1.0.58 (2026-11-24)

### Bug Fixes

- Fixed the session list getting reshuffled by messages between sessions: exchanges between sessions (such as a notice sent to several sessions at once) no longer update a session's last-activity time or appear in the list's message preview, so the list's times, order, and previews reflect only the conversations you take part in.
- Fixed the project filter disappearing and the filter bar collapsing right after you choose a device in the session filters: after choosing a device you can go on to choose a project, and the bar collapses once a project is chosen. The project filter also stays visible when that device has only one project.

## 1.0.57 (2026-11-23)

### New Features

- **New layout** (Windows, Linux): the same new layout as the Mac app. The classic layout stays the default, and you can switch anytime with the button in the top-right corner of the window. An icon bar on the far left switches between sessions, projects, to-dos, and favorites; Today and Usage open in windows you can move and resize. Select a project in the Projects sidebar to see its running and recent sessions, plus files, source control, branches and sessions, and commit history. A row across the top holds the projects you've opened, and switching projects switches the session tabs with them. Files, changes, and commit history open as tabs alongside sessions and can be split side by side or top and bottom. A status bar at the bottom shows sources, phones, Kiteline's CPU and memory, session counts, today's tokens, and plan limits for each computer. When you close a file with unsaved changes, you can save, discard, or cancel.
- **Send messages to the new Codex desktop app from your phone**: Starting with version 26.11, the Codex desktop app no longer supports the way Kiteline used to operate its sessions, so they were view-only on your phone. You can now reply from your phone to sessions in the new Codex desktop app, and to Codex sessions running in the terminal with --no-daemon. Messages are sent right away when Codex is idle, or queued and sent when the current turn ends; after you interrupt Codex, they're sent once you resume or send another message there. The session needs to have been opened in Codex; approvals, answering questions, and interrupting still happen in Codex.

### Bug Fixes

- When browsing files, if the project folder no longer exists or the computer isn't connected, the reason is shown instead of an endless loading state.

## 1.0.56 (2026-11-23)

### Fixes

- Editing a queued message: Return now saves (Shift+Return for a new line).

## 1.0.55 (2026-11-23)

### Improvements

- **Redesigned data flow board**: the camera now moves between close-ups, a full overview and an angled view, with motion blur during transitions. The card being worked on lights up and its connections glow in color; an operation in progress keeps its path lit and flowing until the result comes back. The four gauges at the bottom are redesigned and scroll in real time with each call.
- The buttons at the top of the image viewer now share one style: Done uses the same rounded glass look as the zoom and copy buttons, and each button group has even spacing on all sides so it no longer looks cramped.

### Bug Fixes

- Fixed sessions from newer versions of Codex (0.166 and later) showing only your own messages, without Codex's replies, the commands it ran or its reasoning.
- Fixed sessions from the new Codex desktop app (26.11 and later), and Codex terminal sessions running without the background server, not appearing in the list. The new Codex desktop app no longer lets other apps operate its sessions, so these sessions are now shown view-only: you can follow their status and full conversation, and reply in Codex.
- Fixed messages that DeepSeek Harness sessions sent in session groups, and images, pages and to-dos they sent to your phone, not being delivered.
- Fixed images, pages, to-dos and session group messages that agents send to your phone occasionally failing to send on Windows.

## 1.0.54 (2026-11-22)

### Bug Fixes

- Fixed sessions without a title (for example, ones whose first message came from another session) not closing in VS Code. Closing such a session now gives it a title first, then closes its tab.

## 1.0.53 (2026-11-22)

### Bug Fixes

- Fixed messages sent to a past session starting a brand-new session instead of continuing the original one when the computer had a VS Code window open on a parent folder of the project; the project's own window is now opened and the original conversation continues.

## 1.0.52 (2026-11-22)

### Bug Fixes

- Fixed the flashing border shown when clicking an already-open session extending past the session panel to the top of the window; the tab and the conversation below it now flash together as a single outline.

## 1.0.51 (2026-11-22)

### Improvements

- **Easier to spot an already-open session**: Clicking a session in the list that is already open in a tab now flashes the border of its whole panel in the accent color, not just the tab, so you can see right away where it is.

## 1.0.50 (2026-11-22)

### Improvements

- **Consistent button style**: Buttons in dialogs and Settings now match the Mac version: a light fill with a border, primary actions in the accent color, with the same corner radius and height.

### Bug Fixes

- Fixed some projects in the project list always showing “Timed out reading Git status”: when reading is slow, it now finishes in the background and shows correctly on the next refresh.

## 1.0.49 (2026-11-22)

### Bug Fixes

- Fixed sessions that hadn't been used in a long time still showing new messages: installing an update, Claude Code compacting the context while idle, and changing the thinking level are no longer treated as new messages, and projects without new conversations no longer show a newer last-activity time in the project list.

## 1.0.48 (2026-11-21)

### New Features

- **Favorites can be edited**: If the text of a favorite is wrong or needs an addition, click the edit button below it (or right-click and choose “Edit”) to change it. Only the copy saved in Favorites changes; the original conversation and images are not affected.
- **Save Tokens**: Settings now has a “Save Tokens” group. Both options are off by default and currently apply to Claude Code only. “Shrink Images Before the Agent Reads Them”: large images the agent reads are shrunk to 1280 pixels on the long side before they reach the model, and reading the same image again returns the original; for a 2000×1333 screenshot, this cuts the tokens it takes by about 60%. It takes effect in new sessions, and Settings shows how many images were shrunk and how many tokens were saved. “Auto-Compact Context”: choose to compact the context automatically when it reaches 200K, 300K, or 400K tokens, so less is re-read on every request. Both run on your computer without any network access.
- **Scheduled tasks can repeat by the hour**: When you create a scheduled task, you can now choose “Hourly”, for example every 2 hours from 9:00 to 23:00, with an interval of 1 to 12 hours. Each run starts a new session, so sessions don't keep growing and fewer tokens are used. You can create them on Mac, Windows, Linux, and iPhone.

### Improvements

- **Switching the model or thinking level happens right away**: Previously, switching while Claude was working queued a message that ran only when the turn ended. Switching no longer uses the message queue: a new model takes effect from Claude's next request, and a new thinking level takes effect after the current turn. This applies to sessions started after the computer is updated.
- **To-dos can be edited directly**: Each to-do now has an edit button on the right. Previously “Modify” was available only from the right-click menu.
- **More complete plan limits**: When an account has only a weekly limit, its bar no longer takes up half a row. When a computer reports a separate weekly limit for a specific model, it is shown as well.
- **The project list appears right away when you start a new task**: Projects and devices rarely change, so the computer now remembers each device's project list and refreshes it in the background. When you open New Task on your phone or computer, the last list is shown first and then replaced with the latest one, so you no longer wait for it to load every time.
- **Open sessions are marked**: When a session is already open in a tab, a small icon appears after its title in the list on the left. Clicking it again no longer opens it a second time; Kiteline switches to that tab and flashes its border in the accent color so you can find it.
- **File names in messages are easier to open**: When a reply mentions only a file name without a full path, tapping it now searches the session’s project for that file and opens it. If it can’t be found, the message says which computer and folder were searched.

### Bug Fixes

- **Fixed messages occasionally not sending on the local network**: When a message hit a brief network problem while sending, it used to stay at “Offline. Will send when connected.” until you deleted it and sent it again. Kiteline now retries automatically until the message is sent.
- **Fixed messages disappearing after sending on an unstable network**: When the network recovered and the conversation reloaded, a message that had not been delivered yet could be mistaken for a delivered one, removed from the conversation and never sent. It is now kept and sent.
- **Queued messages are no longer sent while you are editing them**: While you edit a message in the queue, that message and the ones after it are held back, and are sent after you save or cancel. Previously the original text could be sent to Claude while you were still editing.
- **Messages sent while Claude is busy go straight to the queue**: Previously such a message appeared in the conversation first and then jumped back to the queue.
- **Fixed Ctrl+Enter not saving while editing a queued message**: When you edit a message in the queue, pressing Ctrl+Enter now saves your changes. Previously it only added a line break.

## 1.0.47 (2026-11-20)

### Bug Fixes

- **Queued messages are no longer lost**: Messages you send while Claude is working wait in a queue. If you stopped Claude's current work on the computer, the queue used to be cleared without the messages reaching Claude. They now stay in the queue and are sent in order after your next message on the computer, once Claude finishes that turn; you can also send any of them right away from your phone. Messages you send from your phone right after stopping are now delivered as well, and queued messages that have not been sent yet are kept when the session is reopened.
- **Tapping “Reconnect” repeatedly no longer creates duplicate connections**: When the connection to another computer dropped, tapping “Reconnect Now” on the phone several times could open multiple connections at once and leave duplicate background processes running on that computer, using a lot of memory. Kiteline now keeps only one connection to each computer.

## 1.0.46 (2026-11-20)

### New Features

- **Close a project's VS Code window once all its sessions run in the background**: After you move a session from VS Code to the background, Kiteline closes the project's VS Code window if no session is running in it anymore, reducing the memory VS Code uses. When you start or resume a session in the background, the project's window is also closed if it is minimized and has no running sessions. A window is left open if another session is still running in it, it has unsaved changes, or you are using it in the foreground. To view the code, choose “Open in VS Code” from the session at any time. You can turn this off in Settings → Sources, where you can also close every VS Code window that has no running sessions at once. On iPhone, iPad and the WeChat Mini Program, go to Settings → Run Claude Code in the Background to turn this on or off, see which VS Code windows on your computer have no running sessions, and close them all at once. On Linux this requires Kiteline's companion extension for VS Code, and windows are closed automatically only after a session is moved to the background or closed.

### Improvements

- **The in-session browser now stands apart from the conversation**: The enlarged browser panel is styled like a browser — the toolbar and action list sit one level above the conversation background, the page area is a dark canvas, the top bar has Back, Forward, Reload and an address field, and the panel has a clear border, so it no longer blends into the conversation.

### Bug Fixes

- **Fixed messages sent from your phone while Claude is busy being treated as plugin notes instead of your own words**: Newer versions of Claude Code mark such mid-turn messages as not coming from the user, so Claude would ask you to confirm again. Background sessions now receive the message as if you typed it in the terminal, and Claude reads it before its next step; other sessions send it as your message once the current turn finishes.
- **Fixed the scroll wheel doing nothing in the Claude Code terminal**: Scrolling the wheel in a session's "claude" terminal now moves through the conversation; the wheel also works when viewing files in full-screen programs such as less.
- **Fixed scrolling in the terminal of long-running sessions on the phone**: After a Claude Code session had been running for a while, swiping with two fingers in its terminal on iPhone, iPad or the WeChat Mini Program did nothing. Scrolling works once the computer app is updated.

## 1.0.45 (2026-11-16)

### New Features

- **Watch the web pages your agent is working on, and take over at any time**: When an agent works with web pages (checking how a page looks, testing a feature, filling in forms, signing in to a dashboard, and so on), it now uses a browser provided by Kiteline, and a small live view appears in the top-right corner of the session showing the page the agent is working on and the command it just ran. You can drag the live view anywhere so it doesn't cover the conversation. Tap it to enlarge it to half the session, the whole session, the whole app, or full screen; when enlarged, the live page is on the left and the agent's full list of actions is on the right. When a step needs you, such as signing in, a verification code, or a slider puzzle, the agent asks you to take over and you get a notification; you can click, drag, and type directly on the page, then hand it back so the agent can continue. By default, the browser runs on the computer you're using, including for sessions on remote servers, so sign-ins stay on your own computer; you can change this in Settings > Agent Browser to run the browser on the computer where the agent runs instead. The browser opens the first time an agent needs it and closes automatically after being idle, and the number of browsers open at once is adjusted to the available memory, so it doesn't hold on to memory; you can also set the maximum number and the idle time in Settings. The agent's work in the browser is recorded, and you can replay it right above Agent Actions in the enlarged view, at higher speed or with long waits skipped, with the command being run shown alongside; only the parts of the screen that change are saved, so recordings take very little space, are kept for 3 days, and can be turned off in Settings.
- **Restart sessions, one or many at once**: You can restart a session from its "…" menu, or select several or all sessions to restart together. The conversation is kept, and the agent reloads its settings and skills (for example, to start using the new browser feature). Sessions that are working or waiting for you aren't interrupted; they restart automatically after the current turn. Sessions that were in VS Code continue in VS Code, and sessions running in the background stay in the background.
- **Agents now run terminal commands in the session's terminal instead of opening Terminal windows on your desktop**: When an agent needs to run something in a terminal (for example, signing and packaging that requires the login keychain, or a long task you may want to watch), the command now opens in a new tab in the terminal panel of the session that started it. You can follow the live output, type and interrupt it from your phone or computer, and when the command finishes, its terminal exits and the tab closes automatically, so nothing is left using resources. No more Terminal windows popping up on your desktop with no indication of which session opened them. If the session is on one computer and the command needs to run on another, it still appears under the session that started it.
- **Terminals now show which device they run on**: Every terminal tab now shows the name of the device it runs on (for example, "Mac Studio · zsh"), and a line below the tabs shows the device along with the folder or the running command and its status, so it's easy to tell computers apart. Like VS Code, the terminal panel shows the terminal on the left and the list of terminals on the right. Drag the divider to resize the list or double-click it to restore the default width; when narrow, the list shows icons only. The list is hidden when only one terminal is open. You can drag terminals in the list to reorder them, and right-click to rename a terminal, change its color, or split it so two terminals appear side by side. Terminal text whose color is too close to the background, such as gray line numbers and hints in the light appearance, is now automatically darkened so it stays readable. The main terminal of a session running in the background, where Claude itself runs, no longer shows a close button, so it can't be mistaken for a way to quit Claude.

### Improvements

- **Pages and dialogs now show skeleton screens while data is loading**: The first time you open session history, projects, Today, usage, to-dos, favorites, session groups, an ended session, or pages and dialogs such as files, changes, code and settings, Kiteline shows a placeholder outline that matches the page layout (lists, cards, stat tiles, charts, chat bubbles) with a light sweeping across it while data is read from your computers, instead of a blank page that looks like something went wrong. When the data arrives, the content fades in smoothly. If your session history is genuinely empty, the page now says so and lets you reload it.

## 1.0.44 (2026-11-16)

### New Features

- **Connect your phone to several computers at once**: Your phone can add this computer directly, and its sessions appear in the same list as sessions from your other computers, without linking the computers to each other first.
- **Device aliases**: Set aliases for this computer and the devices it connects to from your phone. Aliases are saved on this computer, so they appear the same on your phone, other computers and the mini program. Renaming a device that belongs to another Kiteline computer in Settings → Sources updates it on that computer too.

### Bug Fixes

- **Fixed ended sessions appearing, and sessions failing to move to the background, after a restart**: Session records left behind by a restart or a forced quit could be mistaken for running sessions when their process IDs were reused by other programs, so ended sessions showed up in the list, or moving a session to the background reported that it was still open in VS Code. Kiteline now checks each process's start time and no longer misjudges these records.

## 1.0.43 (2026-11-16)

### Improvements

- **Claude Code's "Trust this folder?" prompt is now handled for you**: Newer versions of the Claude Code extension ask whether to trust the project folder before a session opens, and nothing continues until someone answers, so it could stay stuck while you're away from the computer. If you have used Claude Code in that folder before, or you just started a task or opened a session there from your phone, Kiteline now answers "Trust" for you. Folders you have never used are still left for you to decide, and you'll get a reminder.
- **When Claude Code can't run in the background, the session page now explains why and what to do**: With background running turned on, if Claude Code can't start in the background on a computer (for example, its command line hasn't finished first-time setup, it can't reach Claude, Kiteline isn't allowed to read the project folder, or the project folder can't be found), Kiteline opens the session in VS Code instead. Previously this was only mentioned briefly after sending and was easy to miss. Now the top of that session's page shows the cause and how to fix it; once it's fixed, tap Retry to move the session to the background.

### Bug Fixes

- **Fixed phones and other computers being unable to connect when the computer name contains non-English characters**: When the computer name (for example, one written in Chinese) contained such characters, Kiteline could not create the certificate for its secure local connection, so neither phones nor other Kiteline computers could connect. Connections now work normally.

## 1.0.42 (2026-11-14)

### Bug Fixes

- **Slash commands sent while Claude is busy now appear in the queue**: Commands such as /effort or /model sent from your phone while a session is working only run after Claude Code finishes the current turn. Previously they stayed at the bottom of the conversation as "Sending", with Claude's new replies appearing above them; they are now listed above the input box with your queued messages, marked "Runs after this turn", and can be reordered, edited, deleted or sent right away.
- **Fixed the first message sometimes staying in the input box when resuming a very long session**: When a session with a large history is resumed in the background, Claude Code may still be loading it and the first message could be typed without being sent. Kiteline now checks that it was sent and submits it again if not.
- Fixed an issue where switching models from your phone could leave the session on the computer stuck on a confirmation prompt.

## 1.0.41 (2026-11-14)

### New Features

- **Choose other agents for new tasks and let Kiteline run them in the background** (Linux): Besides Claude Code, you can pick Kimi Code, Grok Build, Hermes, Muse Code, Antigravity CLI, CodeBuddy Code, Qwen Code, pi or trae-agent if they're installed on the computer. Kiteline runs them in the background, so you can reply, approve and interrupt from your phone without starting them in tmux. You can also continue their finished sessions by sending a message (except trae-agent).
- **View WorkBuddy desktop tasks**: while WorkBuddy is open, its recent tasks appear in the session list with their progress and full conversation (sending messages from your phone on Windows is still being tested, so they're view-only for now).
- **Projects on this computer can now run Claude Code in the background** (Linux): New tasks and resumed sessions no longer open VS Code. Kiteline runs Claude Code in the background instead; sending messages and approving never switch the front window and still work while the computer is locked, and VS Code uses less memory. When you want to look at the code, click “Open in VS Code” on the session’s tab bar to continue there. This is on by default; you can turn it off, or check the outbound IP, in Settings → Sources. If a background start is not possible (for example, Claude Code has not been set up in the terminal yet), the session opens in VS Code as before and the reason is shown. Windows computers are not supported yet and keep opening VS Code; remote computers are still turned on one by one after checking their outbound IP.

### Improvements

- **Press Enter with an empty input box to send the first queued message**: When Claude is busy and messages are queued, pressing Enter with an empty input box sends the message at the front of the queue right away, while the rest stay queued; press again to send the next one. With nothing queued, empty messages are not sent; messages that contain only images or files can still be sent. “Send now” likewise sends only that one message right away.
- **Fable 5.2 is now in the model list**, and the list updates itself with Claude Code: once you've used a new model in VS Code or the terminal, it appears in the model list on every device. The older model a session is currently using is still shown.
- **Lower CPU and memory use**: The client uses less CPU while sessions are working (most noticeable on computers without a dedicated GPU, in virtual machines and over remote desktop), and no longer draws animations while the window is minimized or hidden in the tray. With very large session records (hundreds of MB), the background service no longer uses a large amount of memory at startup.
- Opening the activity timeline or the subagent list on a very long session no longer slows down other actions.
- **Agent to-dos with no progress for a long time are flagged** (Windows and Linux app): To-dos an agent recorded that haven't been updated for more than 3 days are marked “No update for N days” and can be cleared in one tap; agents are also reminded to finish or close them when they check their to-dos. “My To-dos” is now a single card, with each item's source noted and a link back to its session.

### Bug Fixes

- **The input box no longer loses focus while you type**: If a session's status changes while you are typing in a conversation (for example, Claude starts or finishes a step, or a queued message is sent), the input box keeps focus, so you can keep typing or press Enter to send.
- **Messages are no longer lost when you send several in a row while resuming a past session from your phone**: Previously, sending "?" or "continue" before a resume had finished made each message try to resume the same session on its own; they collided and only one got through. Messages for the same session are now queued and sent in order once the session is back.
- **Remote sessions that need Claude Code to sign in now open in VS Code right away**: If Claude Code has not been set up in the terminal of that computer, a background start stops at the sign-in method screen. Kiteline used to wait almost a minute; it now switches to VS Code as soon as it sees that screen and tells you to run claude once in that computer's terminal to finish setup.
- **Messages from your phone are no longer delayed or delivered twice**: While the computer was computing usage, loading the list of past sessions, or searching, messages from your phone used to wait behind those operations for up to ten seconds or more, and the same message could then be delivered to the session twice. Messages, key presses, and answers are now always delivered immediately; when the computer does not respond in time, Kiteline first checks whether the message has already arrived and never sends it again.
- **Resuming a past session on an unstable network no longer sends the same message twice**: When your phone resends automatically because no response arrived, the computer recognizes the same message, resumes the session once, and sends it once.
- Fixed an issue where, when several messages were sent in a row to resume the same session, a later one occasionally arrived first. They are now delivered in the order sent.
- **Marking or pinning a session no longer makes rows overlap or jump around in the list** (iPhone, iPad, Windows, Linux): an older list sent by the computer before it finished the change no longer overrides what you just did.

## 1.0.40 (2026-11-12)

### New Features

- **Share your stats** (iPhone, WeChat Mini Program): From the Usage page or the session menu, turn today's, yesterday's, the last 7 or 30 days', or a single task's token usage, lines of code changed, time online and number of agents running at once into a shareable image with a light-hearted one-liner, ready to send to WeChat friends or post to Moments. The image contains only numbers — no conversation content, project names or file names — and carries a Kiteline Mini Program code at the bottom. Yesterday's stats also pop up the first time you open the app after 8 a.m. each day (you can turn this off on the share page), and a stats strip on the home screen and in Today's Activity lets you check and share them any time. Requires this version of Kiteline on your computer.
- **Yesterday's stats in the morning summary**: The morning push now includes a line with yesterday's token usage, lines of code added, time online and the most agents running at once, and is sent whenever you used Kiteline the day before.

## 1.0.39 (2026-11-11)

### Bug Fixes

- **Messages are no longer swallowed when a background session is blocked by a Claude Code dialog**: Claude Code sometimes shows a promotional or onboarding dialog after a reply (such as "Teach auto mode about your environment?"). Previously, a message sent from your phone at that moment landed in the dialog, and the Return key could pick an option on your behalf. Kiteline now closes these promotional dialogs automatically (the same as choosing "Not now") and never chooses an option for you. If a different dialog is open, such as a permission prompt, the message is not sent and you are asked to handle the dialog first.
- Internal notices from Kiteline's own components (such as "kiteline: reloaded") no longer appear in conversations.

## 1.0.38 (2026-11-11)

### Improvements

- **Message queue**: Messages you send while Claude is working no longer wait in the conversation and disappear after a few minutes. They now line up in a "Queued" list above the message box, and Claude reads them in order after finishing its current step. You can move each message up or down, edit it, or delete it; tap "Send now" on the right to interrupt Claude's current step and send the queued messages right away. When a task progress bar is shown, the queue appears above it. Reordering, editing and deleting work in sessions started (or reopened) after updating the computer app.

### Bug Fixes

- **Open local files mentioned by sessions on other computers**: When Claude works on another computer (such as a virtual machine or server) and saves a file to this computer, tapping the path on your phone used to say "File not found". Kiteline now looks for the file on this computer and opens it. AVI, MKV, WebM, FLAC, OGG and other audio and video file names in messages are now shown as tappable file links.

## 1.0.37 (2026-11-11)

### Improvements

- **Choose a color when creating a session group**: The New Session Group panel now has a row of nine colors, and each option in the Color menu shows its swatch.

### Bug Fixes

- Fixed turning a session group into a group chat sending the group name to every member as the first group message and asking the sessions to name the group. The group chat now uses the session group's name and no longer interrupts its sessions.
- Fixed the All, Marked, Working and Needs Approval filter buttons being cut off with no way to scroll when they don't fit. You can now scroll them sideways with the mouse wheel.
- Fixed the session list in a new tab not scrolling when it is long.
- Fixed a newly opened group chat tab being pushed out of sight in the tab bar when a split pane is narrow.

## 1.0.36 (2026-11-11)

### New Features

- **Session groups**: Put related sessions from the same stage of work into a session group. Group names, colors and members sync between your computer and phone. Switching to a group shows each of its sessions side by side in its own column; the far left of the tab bar shows the current group's color and name, and clicking it lets you switch. Each group shows badges for approvals and new messages plus the most urgent item, and when expanded, sessions that are working have a blinking status dot. Rename and recolor groups at any time (nine colors), or turn a group's sessions into a group chat in one step.
- **Session list split into Sessions, Groups and Session Groups tabs**: Status filters and view options live in the Sessions tab; device and project filters collapse into one line showing the current choice and expand when you want to change it. The Groups tab lists group chats on their own, with the Create Group button. A short explanation appears the first time.
- **WeChat Mini Program code in onboarding**: The Connect Your Phone step now shows QR codes for both the iPhone app and the WeChat Mini Program, so Android users can use the Kiteline WeChat Mini Program.

### Improvements

- **Cleaner session list**: The second line of each session now shows only its status (the tool awaiting approval, the tool running, possibly stalled, error or idle) and task progress instead of a truncated reply. Hover to see the full details.
- **More accurate new-message indicators**: Sessions you've viewed on any device no longer show as new on your other devices, and replies triggered by messages between sessions no longer count as new.
- **Session groups use fewer tokens**: Sessions in a group now speak up only when they hit a problem, need help or a handoff, or are asked directly, instead of sending acknowledgments, thanks or progress updates.
- **Smoother long conversations**: A conversation now shows only its recent messages. Tap View Earlier Messages to expand older ones, and they collapse again once you're back at the bottom, so scrolling and new messages stay smooth as the history grows.

### Bug Fixes

- Fixed conversations stopping in the middle or at the top, and no longer following new messages, after the display was turned off and on again or the system moved or resized the window.

## 1.0.35 (2026-11-09)

### New Features

- **Firewall alerts and one-tap access**: If Windows Firewall (or ufw on Linux) blocks your phone or other computers from connecting, the Readiness Check now tells you. Tap Allow Now and confirm on the computer to allow only Kiteline and the ports it uses. When adding a Kiteline computer times out, you're also prompted to check that computer's firewall.

## 1.0.34 (2026-11-09)

### New Features

- **Add other Kiteline computers**: In the client's Settings → Sources, click Add Kiteline Computer, enter the other computer's address (Mac, Windows or Linux) and the code shown on its Phone Access page, then click Allow on that computer. The two computers add each other as sources, and the other computer's sessions appear right in your session list, ready to view, reply to and approve, with actions carried out on the computer the session runs on. Ideal for working across home and office. The computers connect directly (local network, public address or your own mesh network), never through the Kiteline relay. Pair your phone with either one, and it can connect whenever either computer is online.
- **pi support**: When the open-source coding agent pi is installed on your computer, Kiteline installs its plugin automatically. You can follow its sessions on your phone and in the client, including status, the full conversation, thinking and tool calls. When pi runs in tmux (Linux) or a terminal window (Windows), you can also send messages (queued automatically while it's busy), interrupt and close sessions. Today's usage and the usage report include pi's tokens and cost.

### Security

- **Pairing codes resist guessing**: A code is discarded and replaced after 5 wrong attempts; pairing from public addresses is paused for an hour after too many failed attempts; and pairing a phone from a public address now also requires confirmation on the computer.

## 1.0.33 (2026-11-09)

### Bug Fixes

- **No more jumping text in World mode chat**: When text in the chat box neared the maximum height, the scroll bar could flicker on and off and make lines rewrap back and forth. Space for the scroll bar is now reserved.

## 1.0.32 (2026-11-09)

### Improvements

- **Select and copy message text freely**: Multiple paragraphs, headings, lists and code in a reply can now be selected in one continuous drag, as in an editor, instead of stopping at each line break. Double-click selects a word and triple-click a paragraph; copy with Ctrl+C or Copy Selected Text in the right-click menu. Each message now has a Copy button underneath to copy the whole message.
- **Copy thinking, and collapse long thinking anytime**: Expanded thinking has a copy button in its top-right corner, and long thinking has a Hide button at the bottom, so you no longer need to scroll back to the top.

## 1.0.31 (2026-11-08)

### Improvements

- **GitHub link on the About page**: Settings → About now links to the project on GitHub, so you can leave a star if you like it.

## 1.0.30 (2026-11-07)

### Bug Fixes

- **WeChat Mini Program shown correctly in the device list** (Windows, Linux): Mini Programs paired earlier that appeared as "Browser" are renamed to "WeChat Mini Program" the next time they connect.
- **Claude's questions always show their options**: In some sessions, when Claude asked a question, only an "Input needed" card with no options was shown. The full question and its options are now shown so you can answer directly, and "Allow" on a confirmation card is no longer taken as an answer to a question. Applies to sessions opened or resumed after updating.
- **Let the computer translate messages**: A new "Computer translation" service is added and used first in Auto mode. When connected to a Mac, it translates with System Translation on the Mac; a Windows or Linux computer translates online on your behalf, with a more reliable connection.
- **More reliable message translation**: When the selected translation service cannot be reached, is rate-limited or runs out of free quota, the other service is used automatically instead of failing every message.

## 1.0.29 (2026-11-07)

### Bug Fixes

- **No more empty sessions in the list** (Windows, Linux): Sessions opened in the editor on your computer but never used, and blank sessions left behind when a new session could not be submitted, used to appear in the list with no content. They now appear only after the first message is sent.

## 1.0.28 (2026-11-06)

### New Features

- **Message translation** (Windows, Linux): A new Translate button under each message translates it into the language you choose; click Original to switch back. Hovering over Translate also shows the settings button. The first time, choose the source language (detected automatically by default), the target language, and the translation service (Google Translate or MyMemory, with no sign-up or key required; in Automatic mode, MyMemory is used when Google Translate is unavailable). Change them anytime from the settings button next to the message or in Settings > General. Code blocks, inline code, and links stay unchanged, and tables are translated cell by cell. Turn on Automatically Translate Replies to have replies in a different language translated as they appear on screen. Translate is also available in the right-click menu.

### Bug Fixes

- **Chinese input methods such as Sogou now enter text on Windows** (Windows): For some users typing with Sogou or similar Chinese input methods, the candidate window appeared but the chosen characters were not entered into the message box. Chosen characters are now entered correctly in every text field.
- **No extra English notice after sending a command from your phone** (Windows, Linux): After you sent a slash command (such as changing the effort level) to a Claude Code session from your phone, an extra notice beginning with "local-command-caveat" appeared in the conversation as if you had sent it. It no longer appears.

## 1.0.27 (2026-11-05)

### New Features

- **CodeBuddy / WorkBuddy and ZCode support** (Windows, Linux): When Tencent's CodeBuddy Code or WorkBuddy, or Zhipu's ZCode, is installed on your computer, Kiteline installs the matching plugin automatically. You can follow their sessions on your phone (status, full conversation, task lists), and Today's Usage and the Usage page count their tokens. On Linux, when CodeBuddy Code runs in tmux, you can also send messages, allow or deny commands, answer questions, interrupt and close sessions; the WorkBuddy desktop app and sessions on Windows are view-only.
- **Antigravity and Muse Code support** (Windows, Linux): When Google Antigravity or Meta Muse Code is installed on your computer, Kiteline installs the matching plugin automatically. You can follow their sessions on your phone (status, full conversation), and Today's Usage and the Usage page count their tokens. On Linux, when the Antigravity CLI or Muse Code runs in tmux, you can also send messages, interrupt and close sessions, and for Antigravity allow or deny commands and answer questions (confirm Muse Code's commands on your computer); sessions in the Antigravity desktop app and IDE, and sessions on Windows, are view-only.
- **trae-agent support** (Windows, Linux): When ByteDance's open-source trae-agent CLI is installed on your computer, Kiteline installs the matching plugin automatically. You can follow its tasks and full records on your phone, and Today's Usage and the Usage page count its tokens; on Linux, when it runs in tmux, you can also send tasks from your phone. trae-agent itself has no approvals or questions and can't interrupt a running task. The Trae IDE keeps its chat data encrypted, so it isn't supported.
- **Control Antigravity on Windows from your phone** (Windows): When the Antigravity CLI runs in a Windows terminal, you can reply, allow or deny commands, answer questions, interrupt and close sessions from your phone, no tmux needed. Other command-line agents on Windows will follow as each is tested.
- **Control ZCode from your phone** (Windows, Linux): With models added using an API key, send messages to Zhipu ZCode sessions from your phone; commands to confirm and questions to answer in that turn show up on your phone, and you can interrupt it. Quit and reopen ZCode on your computer to see that turn there. Sessions using a model from your ZCode account sign-in are view-only on your phone. Turns started in the ZCode window on your computer are still confirmed there, as noted in the conversation.
- **Clearer plugin notes** (Windows, Linux): In Settings → Plugins, each plugin now lists the features it can't offer (with the reason) and the ones not yet tested, so you know what it can and can't do from your phone before turning it on.

### Improvements

- **Floating session list** (Windows, Linux): The session list on the left of the main window now floats as a rounded panel, inset from the window edges and the content on the right, with a soft shadow — matching the sidebar style of the latest macOS. Drag the gap between the panel and the content to resize the list, or drag the gap along the top to move the window; any list width you set before is kept.

## 1.0.26 (2026-11-04)

### New Features

- **Kimi Code, Hermes and Grok Build support** (Windows, Linux): When Kimi Code (Moonshot AI), Hermes (Nous Research) or Grok Build (xAI) is installed on your computer, Kiteline installs the matching plugin automatically. You can follow their sessions on your phone (status, full conversation, task lists); on Linux, when they run in tmux, you can also send messages, allow or deny commands, answer questions, interrupt and close sessions (view-only on Windows). Today's Usage and the Usage page count their tokens (and Hermes's spend); turn on "Show plan quota" under the Kimi Code plugin to see your Kimi Code quota and booster balance.
- **Run Claude Code in the background on remote computers instead of opening VS Code** (Windows, Linux): When you start a new task or resume a session on a computer connected over SSH, Kiteline can run Claude Code in the background on that computer instead of opening a VS Code window here, which also reduces VS Code's memory use. It is turned on per computer and is off by default: in Settings → Sources, click Background… next to that computer, or tap the "This session can run Claude in the background" tip at the top of a session, then check the outbound IP and turn it on once the location, network and proxy look right. Claude Code running in the background runs on the computer where the project is, with the same network settings as Claude Code in VS Code (proxy, certificates, API address). They are verified before every launch, and if they can't be confirmed the session opens in VS Code and Kiteline tells you why. Once on, sending messages, approving and closing never bring anything to the front and work even while this computer is locked; the session keeps running on that computer after SSH disconnects or this computer sleeps. A session already open in VS Code can be moved to the background in one step, and clicking "Open in VS Code" while Claude is idle moves the conversation back to VS Code. A new "claude" tab in the session terminal shows the session's original interface, which you can use directly; you can also watch and use it live by running python3 ~/.ccpulse/ccpulse-watch.py attach in a terminal on that computer. The tip in sessions can be turned off with "Don't Show Again". It also works on computers where Claude Code has only been used in VS Code, without a separate command-line install; Windows computers aren't supported yet.
- **Acting from your phone no longer interrupts your work on the computer** (Windows, Linux): When you send a message, approve or deny a command, answer one of Claude's questions or stop a reply from your phone, Kiteline now hands it straight to the Claude Code session instead of bringing VS Code to the front to paste and press keys. Typing on the computer and using other apps are no longer affected, and messages can be sent even while the computer is locked. When Claude is waiting for your approval, VS Code still shows the prompt as usual; answer it on either your phone or the computer and the other one closes. Messages you send from your phone meanwhile are delivered after the approval. A message sent while Claude is working reaches it as soon as it finishes its current step, just like typing on the computer while it works, instead of waiting for the whole reply to finish. Such messages appear in the Kiteline conversation as usual but are not shown separately in VS Code. When you answer a question, Claude receives the options you picked as they are. In VS Code, messages sent from your phone are labeled "Prompt from the kiteline plugin". This applies to Claude Code sessions started or resumed after updating Kiteline, both in VS Code and in a terminal; sessions that were already open before the update keep using the previous method. Sessions running in a terminal can now be answered from your phone without tmux, and VS Code sessions opened on this Linux computer from another computer over Remote-SSH, which could only be operated from the computer showing the VS Code window, can now be sent to directly by Kiteline on this computer.
- **Start a new task in any folder** (Windows, Linux): The project list in New Task now ends with "Open Other Folder…", so you can pick a folder you haven't used with Claude Code yet (for example, a project you just created) and start a session there. On this computer you choose it in the standard folder picker. For computers connected over Remote-SSH, you browse their folders level by level in Kiteline, with filtering, hidden folders and New Folder; Git repositories are marked. New Task in the latest iPhone app can browse this computer's folders the same way.

### Improvements

- **iPhone Live Activities show which command is waiting** (Windows, Linux): When a session on this computer is waiting for you to approve a command, the iPhone Lock Screen and Dynamic Island used to show only "Permission requested". They now show the command itself, for example "Bash: npx prisma migrate deploy".

### Bug Fixes

- **World mode and Flow Board text in English** (Windows, Linux): With the interface in English, the controls help, button tips and chat box in World mode were still shown in Chinese; they now follow the interface language. Counts of one are no longer pluralized (such as "1 sessions"), the panel titles at the bottom of the Flow Board no longer repeat, and tool lane names no longer overlap their bars.
- **Steps on the read-only page no longer repeat the tool name** (Windows, Linux): Steps in your teammate's browser used to read "Bash · Bash: npm test". They now read "Bash: npm test".

## 1.0.25 (2026-11-03)

### New Features

- **Agents can reply with a web page** (Windows, Linux): When a conclusion is easier to follow as a chart, comparison table or flow diagram, the agent can write it as a web page and send it to the conversation. It appears as a card with a title and a short summary and is also sent to your phone; click the card to open it in your default browser. Kiteline updates its screenshot skill automatically so agents know when a web page is the better reply.
- **Prompt links** (Windows, Linux): Opening a Kiteline prompt link opens New Task with the prompt filled in, and selects the project named in the link if it exists on your computer. Nothing runs until you confirm it. Right-click a message you sent and choose Copy as Prompt Link to share a request with a teammate or paste it into a pull request comment. Kiteline registers kiteline:// links automatically when it starts.
- **iPhone Live Activities** (Windows, Linux): While agents on this computer are working or waiting for approval, your paired iPhone shows the session title and status live on the Lock Screen and in the Dynamic Island; tap to open that session. Requires Kiteline 1.8 or later on iPhone, and can be turned off in the app under Settings → Push Notifications. Apple does not allow Live Activity content to be encrypted, so session titles and status are sent in plain text through the Apple Push Notification service; conversation content is never sent.
- **Share a read-only link** (Windows, Linux): Choose Share Read-Only Link… in the session menu to create a local network address for a teammate. Anyone on the same network (Wi-Fi) as the computer can view the session's conversation and the steps taken in a browser without installing Kiteline (thinking, images and key information are left out), and their page updates automatically as the session progresses. The page and its content come straight from the computer and never pass through any server. Links last 1 hour, 24 hours or 7 days, and you can stop sharing at any time.

### Improvements

- **Refresh Today’s Usage at any time** (Windows, Linux): A refresh button next to the Today’s Usage title reloads every computer's plan limits and today's usage on the spot. Claude Code and Codex report their limits with each reply, so a computer that hasn't been used for a while keeps its last reading.

## 1.0.24 (2026-11-03)

### Bug Fixes

- **Images in test reports no longer show as gray boxes** (Windows, Linux): On Windows, agents could not find the browser installed on the computer, so web test reports could not be rendered as images, the first overview image stayed a gray box in the conversation, and web page screenshots failed. Agents now use the installed Microsoft Edge or Google Chrome to render complete reports and screenshots. SVG images sent by agents are also converted to regular images before they are shown, and images sent earlier that showed as gray boxes now display normally too.
- **Images retry automatically when they fail to load** (Windows, Linux): Images in conversations, to-dos, favorites, and Today that failed to load because of a network interruption or a busy computer used to stay gray. They now reload automatically after a moment, and if several attempts fail, the image shows "Tap to Retry" so you can reload it with one click.
- **Flow board cards no longer flash black when a session joins** (Windows, Linux): When a new session joined and the session column was rearranged, session cards briefly showed as black bars with no text. They now show their content right after the rearrangement, and the board no longer flickers when it opens.

## 1.0.23 (2026-11-02)

### Improvements

- **No more brief "computer offline" during plugin updates** (Windows, Linux): When Kiteline installs or updates an agent plugin automatically, or you turn a plugin on or off in Settings → Plugins, the plugins have to be reloaded. Previously, for a few seconds during the reload your phone showed the computer as offline, the session list was emptied, and messages or actions sent in that window failed. Now sessions stay visible and the computer stays online throughout; messages and actions sent in the meantime are carried out as soon as the reload finishes, and actions already in progress are completed first.
- **More ways to paste images** (Windows, Linux): In the message box, New Task and To-Dos, you can now paste screenshots with Shift+Insert and the right-click Paste command as well as Ctrl+V. On Windows, images captured with the PrintScreen key and other sources that previously could not be pasted now paste correctly, and image files copied in File Explorer or your file manager are attached as images when pasted. When the copied content also includes text (for example, Excel cells), it is still pasted as text.

### Bug Fixes

- **Pasting no longer freezes Kiteline** (Windows, Linux): Pressing Ctrl+V in the message box, New Task or To-Dos could make Kiteline stop responding, leaving force-quit as the only option, when the clipboard was in use by another program (Windows) or when pasting content copied from another program (Linux). Pasting no longer blocks the window, and if the clipboard is briefly in use, the paste completes automatically a moment later.

## 1.0.22 (2026-11-02)

### New Features

- **Getting Started guide** (Windows, Linux): The first time you open Kiteline, a four-step guide appears. Step 1 explains that Kiteline is a companion for coding agents and checks which agents are installed on this computer (Claude Code, Codex, OpenCode and more). If none are found, it explains what to install first and links to the VS Code download; if your agent isn’t listed, you can send us its name and a note so we can prioritize support. Step 2 checks your setup (items that aren’t ready explain how to fix them, and some can be installed with one click) and lets you start Kiteline automatically. Step 3 shows a QR code for the iPhone app, then a pairing QR code and code, and confirms as soon as your phone is paired. Step 4 explains the virtual screen and lets you turn it on. Reopen it anytime from Settings → About or the main window’s welcome page.
- **Goals (/goal)** (Windows, Linux): Claude Code (2.1.139 or later) and Codex sessions in the terminal can now be given a goal. The agent keeps working toward it across turns, checks at the end of each turn whether it has been met, and stops only once it is confirmed, which suits long tasks you want the agent to push forward on its own while you're away from your computer. Click Goal below the input box in a conversation to set one; whatever you've already typed in the input box becomes the goal. You can also open it from the session menu, with multi-line and voice input. Once set, the session list shows progress such as Goal · round 3, and above the input box the conversation shows the goal, the current round, the time spent and the result of the latest check; click it to see details, clear or replace the goal, and pause or resume Codex goals. Each check result is also marked in the conversation. You're notified when a goal is achieved, can't be achieved or stops along the way (for example after an API error or when a usage limit is reached); while a goal is in progress you no longer get a separate Completed notification at the end of every turn. Goal progress is also shown for Codex desktop app and VS Code extension sessions; goals for those are set in Codex.
- **Cursor support** (Windows, Linux): When Cursor is installed on your computer, Kiteline installs the Cursor plugin automatically. You can view Cursor editor and CLI agent chats on your phone (status, full history, diffs and task lists), send messages, allow or reject commands and stop tasks. For idle editor chats, Kiteline brings the Cursor editor window for that project to the front to send, then switches back to the app you were using. Chats in the Agents window or in remote workspaces explain why they can't be controlled; on Windows, CLI agent chats are view-only (no tmux). Turn on Show monthly usage under Cursor in Settings → Plugins to see Cursor's usage this month under Today’s Usage.
- **Usage stats now include every agent** (Windows, Linux): Tokens, requests and spend in Today’s Usage and on the Usage page used to count Claude Code only. They now also include Codex, OpenCode, DeepSeek Harness, Qwen Code, Proma and Cursor (for Cursor, turn on Show monthly usage under the plugin), and the Usage page adds a By Agent breakdown. Spend comes from each agent's own records; agents and models that don't record spend are marked Tokens only instead of showing $0. The daily spend alert and spend cap now count spend recorded by all agents.

### Improvements

- **Dialogs now share one style** (Windows, Linux): All in-app dialogs (Goal, Session Info, New Task, confirmations, image viewer, update prompts and more) now have a title bar with the title on the left and maximize and close buttons on the right. Windows uses the system buttons; on Linux they follow your GNOME setting and may appear on the left. Maximize fills the screen and clicking again restores it. Drag the title bar to move the dialog, or double-click it to maximize or restore.
- **Exchanges between sessions no longer notify you** (Windows, Linux): When a session replies to a message from another session (including another session's post in a session group), you no longer get a Completed notification, and images sent during that turn are no longer pushed; the reply is still in the conversation. You are still notified when the session stops on an error or needs your confirmation, and when you also messaged the session during that turn. The screenshot skill and the session group instructions have been updated to match: when replying to another session, a session replies only to the sender and no longer sends you a separate report.
- **Flow board now sits on a grid canvas** (Windows, Linux): The flow board background is now a canvas with a two-level grid of small and large squares. Grid lines stay crisp as you zoom, and the small squares fade out as you zoom out. The star decoration in the old background has been removed.

### Bug Fixes

- **Slash command output no longer shows stray tags** (Windows, Linux): After running a slash command such as /model in Claude Code, the output shown in the conversation used to include a “<local-command-stdout>” tag. It's now removed.
- **Your messages in session groups now use the same font as sessions** (Windows, Linux): Messages you sent in a group chat used a fixed text size and tighter line spacing, so they looked different from messages in a session. They now match sessions, follow the text size set in Appearance, and can be selected with the mouse.
- **Kiteline skill commands now run for Codex and other agents on Windows** (Windows): When Codex and similar agents ran skill commands such as screenshots, to-dos and task progress in PowerShell, the command failed because PowerShell did not accept how it was written, and the agent had to rewrite it and try again. The same command now runs as is in PowerShell, Command Prompt and Git Bash.

## 1.0.21 (2026-11-02)

### New Features

- **Flow board** (Windows, Linux): A new Flow button next to the globe at the top of the sidebar puts every session on one screen: on the left, what sessions read (your requests, project files, memory, web pages, command output); in the middle, each session and its current stage; on the right, what sessions do (explore, edit, run and test, collaborate) and where the results go (changed files, check results, commits and pushes, messages to you and other sessions, plan progress). Every tool call draws a faint line across the columns; when a call happens, a stream of glowing dots flows along it and lights the line up; sessions that are working keep a few dots drifting slowly between calls, while idle sessions stay still. Four live panels at the bottom show call and thinking waveforms, call volume by tool, a model and context overview, and test and build results per session, and every call lights them up. The camera directs itself by default, panning and zooming to a busy card and listing the latest calls that passed through it (what was done, on what, by which session) before returning to the overview; you can drag and zoom, click a card to show only its links, and click a session card to open that session. Press Ctrl+Shift+D to open or leave it; on Linux it opens in a separate window.
- **Usage limits that match each agent's billing** (Windows, Linux): Besides the 5-hour and weekly limits of Claude Code and Codex, the Today’s Usage card in the sidebar and the Plan Limits section of the usage page now show your DeepSeek account balance in DeepSeek Harness (including bonus balance), and support monthly and daily limits: each agent shows as many bars as it has periods, ordered 5-hour, today, this week, this month. Requires signing in to a DeepSeek account in DeepSeek Harness; the balance isn't shown when using an API key.
- **Usage limits explained for each plugin** (Windows, Linux): Each plugin in Settings → Plugins now has a Usage limits line explaining whether that agent's limits or balance can be shown under Today’s Usage and where they come from; when they can't, it explains why and where to check them. Plugin features that need to read an agent's sign-in credentials (such as checking Cursor's monthly usage) are off by default and turned on separately below the plugin, with an explanation of what is read before you turn them on.
- **Update reminders** (Windows, Linux): When a new version is available, an update window now opens automatically, showing the version number, how many versions behind you are, and what's new in each version since yours, and you can download and install it right away. Choose Not Now to be reminded again in 24 hours, or select "Don't remind me about this version" to skip that version; you'll be reminded again when a newer version is released. The window opens without taking focus from the window you're using, so typing in other programs isn't interrupted.
- **Your phone and computer remind each other about updates** (Windows, Linux): When Kiteline on a paired iPhone or iPad is older than the version on the App Store, Kiteline on your computer tells you which devices need updating. Your iPhone or iPad also shows when Kiteline on this computer has a new version and what's new, and you can have your computer download and install it in the background, then restart Kiteline on your computer from your phone to finish (requires the version downloaded from the website).

### Bug Fixes

- **Sessions idle since before the update now close on time** (Windows, Linux): Sessions that were already open when you updated to 1.0.20 had their 24-hour countdown restarted from the update, so they were not closed on time. Kiteline now uses the last-viewed times recorded on each of your devices, and sessions not viewed for more than 24 hours before the update are closed at the next check (when VS Code needs to be switched, Kiteline still waits until the computer has been idle for 10 minutes).

## 1.0.20 (2026-11-02)

### New Features

- **Idle sessions close automatically** (Windows, Linux): sessions whose details have not been opened in Kiteline for 24 hours now have their tab on the computer closed automatically and move to History, including marked and pinned sessions, so sessions you no longer use don't tie up the computer or crowd the tab bar. Opening a session's details on any device, or sending a message from them, counts as opening it; messages from other sessions and replies the session makes in the background do not. A running session is closed after its current turn ends, and when VS Code has to be switched, Kiteline waits until the computer has been idle for 10 minutes so it doesn't interrupt you. To continue, open the session in History and send a message; it returns to the session list. This is on by default and can be turned off in Settings → Sessions.

### Improvements

- **Reminders when an agent forgets to report its progress** (Windows, Linux): with Install Task Stage Skill turned on, Kiteline also installs a small plugin for Claude Code. When Kiteline sees that the agent has moved on to the next step (for example, it has started testing, or has said what it will do next) without reporting it, it reminds the agent to report after its next action; when the agent has been changing code for a while without planning its steps, it reminds it to plan them. Reminders are shown only to the agent, not in the conversation, and take effect in newly started Claude Code sessions.
- **Group chats join the session list and open in tabs** (Windows, Linux): Group chats no longer sit above the session list. They now form their own group in the list, below the filters and ahead of the sessions. When you filter by device, project or status, or search, only groups with members in the results are shown, and search also matches group names. A group chat opens just like a session: as a tab on the right that can sit side by side with sessions, be dragged to any side to split, or be opened from the context menu with "Open in Split on Right" or "Open in Split Below". The tab bar lets you mark the group and show its members; other actions are in the "⋯" menu. Drop a session in the middle of a group chat to add it to the group, or near an edge to split as usual. A new tab's "Choose a session" list also includes groups that aren't open yet. When a group is disbanded, its tab closes automatically.
- **Group chat input matches sessions** (Windows, Linux): The group chat now uses the same input bar as a session. You can send images (by choosing them, pasting a screenshot or dragging them in) and use quick replies. The row below the input no longer shows permission mode, model and context; it shows "To all members" instead, where you can pick specific members to send to. Images and files sent in a group are copied to the computer each member runs on and delivered with the message; for members whose sessions are closed, they're delivered when the session is resumed.

### Bug fixes

- **More reliable automatic submission of new tasks** (Windows, Linux): on Windows, when VS Code opened a new window for a new task, keyboard focus was sometimes not in the Claude input box, so pressing Return did not submit the task and you had to press Return on the computer. Kiteline now places the cursor in the input box before submitting. Tasks that Claude finished within a few seconds could also be reported as “could not be submitted automatically”; this has been fixed.
- **More reliable resuming of members in a past group** (Windows, Linux): when a message sent in a past group needs to resume several sessions, Kiteline now resumes them one at a time. Previously, resuming them at the same time could open the second session as a new blank session in the first project's window, and the group message was not delivered. After resuming, Kiteline now checks that the group message actually reached the session and shows the delivery status accurately. If a session tab that VS Code restored on its own after the computer restarted does not accept the message, the message is shown as not delivered with the reason; send it to the group again.
- **Dragging sessions into groups on Windows** (Windows): fixed an issue where dragging a session from the sidebar into a group chat, or onto a group, did not add it to the group when released.
- **Task progress keeps up with the actual work** (Windows, Linux): Previously, when an agent had planned its own steps and reported one of them, then started editing code, running tests or sending screenshots without reporting the next step, the session list and task progress stayed on the earlier step. Now, when these actions clearly match the next planned step (for example, moving from diagnosing to fixing), Kiteline moves on to that step and marks it as detected automatically. Steps still only move forward and never skip a step that can't be recognized. When an agent hands work such as testing to a subagent running in the background, the current step is now also recognized from the subagent's task: for example, it shows Testing while a subagent runs browser tests, instead of staying on Developing.
- **Two or four images in a message sit side by side** (Windows, Linux): When a message had two or four images, the thumbnails used to stack in a single column. They now show in two columns.

## 1.0.19 (2026-11-01)

### Improvements

- **Task progress moved above the input box** (Windows, Linux): while a session is working, a single line above the input box shows the current step, what is being done and how long it has taken. Click it to see all steps: completed steps are checked and struck through, and the current step is highlighted in the theme color. When a task is split into parts (for example, several platforms), each part has its own row, with the steps of the current part listed under it. The task progress card that appeared at the top of the conversation, and the step labels in the pane title and the “Working” line, are no longer shown; step labels in the session list are unchanged.
- **Group chats: New Group button, marking and muting** (Windows, Linux): a New Group button now sits to the right of the Sessions heading in the session list; tap it and pick the sessions to invite (at least two) to create a group. With many sessions, filter them by device or project at the top of the panel; the create button stays pinned at the bottom. Groups can now be marked, muted or disbanded just like sessions: right-click a group or use the menu in the top-right corner of the group chat. Marked groups stay at the top with a star after the name. When an agent posts in a group you get a notification (at most one every two minutes per group), except for muted groups; tap the notification to open the group chat.

### Bug fixes

- **Messages shown as sent although they were not submitted** (Windows, Linux): if another app took the foreground on the computer while a message from the phone or Kiteline was being delivered to a session in VS Code, the text could miss the input box, or the Return key could miss it, and the message was still shown as sent. Kiteline now checks the input box after pasting and after pressing Return: if the text is not there, it pastes again; if it was not submitted, it presses Return once more. If it still fails, Kiteline says so. On Linux, turn on “Read VS Code Dialogs” in the readiness check.
- **Clearer “not delivered” notice** (Windows, Linux): when a sent message never shows up in the conversation, the notice now reads “Not in the conversation yet. Please check on the computer.”

## 1.0.18 (2026-11-01)

### New Features

- **Group chats: sessions talk to each other across devices and projects** (Mac, iPhone, iPad, Windows, Linux): Put several sessions in a group so they can coordinate directly, for example when one session needs to migrate a server that another session is still using. Sessions can be on different computers and belong to different projects. Drag one session onto another in the session list, or choose Start Group Chat from a session's menu, pick the sessions to include and, optionally, describe what they should work on together; that description is sent to all members as the first group message. Each member receives a group briefing (who the members are, which computer and project each one is in, and how to post), and Kiteline relays their messages from then on, with reply instructions attached to every group message. An agent names the group based on the work, and you can rename it at any time.
- **Group chat page**: Active groups appear at the top of the session list. Open one to see every message exchanged and whether each one was delivered, and post in the group yourself, to all members or only to selected ones, by typing or by voice. Tap the Members button in the top-right corner to slide in the member list from the right, showing each session's computer, project and current status; tap Add Members to bring in more sessions. On a computer, simply drag a session from the sidebar into the group chat to add it. Messages to a session that is waiting for your approval are delivered once you respond. If agents exchange a long run of messages, relaying pauses automatically until you choose to continue.
- **Past groups**: When all member sessions are closed, the group becomes a past group. Posting in a past group resumes those sessions in their original projects and catches them up on the group messages they missed, so they can keep working together. In a session's own conversation, group messages appear as cards; tap one to open the group chat.

### Bug Fixes

- **Task progress no longer jumps back and forth** (Windows, Linux): Previously, when an agent alternated between editing code, compile checks and running tests, the step in the session list could flip between Developing and Testing, and when an agent planned its own steps but didn't report them one by one, the step shown could be the wrong one. Detected steps now only move forward, and tasks whose steps were planned by the agent show exactly the step the agent reported; if the agent hasn't reported its progress for a while, Kiteline reminds it to.

## 1.0.17 (2026-11-01)

### Bug Fixes

- **More reliable Chinese input on Windows** (Windows): Previously, after switching between the message box, the terminal, and the search box, input methods such as Microsoft Pinyin could stop entering text until the client was reopened, and the candidate window always appeared at the top of the screen. Chinese input now works everywhere, the pinyin appears where you type, and the candidate window stays next to the cursor.

## 1.0.16 (2026-11-01)

### New Features

- **See each session's progress in the session list** (Windows, Linux): Sessions that are working now show their current step in the accent color before the status, such as "1/4 Researching", "2/4 Developing", "3/4 Testing" or "4/4 Reporting", so when several sessions are open you can see at a glance which ones are working and how far along each one is. Steps are detected from what the agent does, and nothing is shown when it is only answering a question or looking things up: reading code and looking things up is Researching, editing files is Developing, running tests and checking screenshots is Testing, sending screenshots and reports is Reporting, and committing, pushing, installing or deploying shows as Releasing. The new Task Stage skill (Settings → Agent Integration, on by default) has agents plan steps that fit the task at hand (for example, "Reproduce, Locate, Fix, Verify, Report" for a bug) and report each step as they enter it, optionally with a short note on what they're doing; progress carries on when you reply "continue". Tasks done across several platforms or modules go through the steps once per part and show as "●●○ iPhone · 2/4 Developing" in the list, with the dots showing which parts are done. If you and the agent agree on a fixed process, later tasks in the same project keep using it.
- **Task progress in the conversation** (Windows, Linux): When you open a working session or it moves on to the next step, a Task Progress card appears at the top of the conversation, listing the steps, the time spent on each and the agent's note (for tasks split into parts, a table shows the progress of each part). It hides after 8 seconds; click the card to keep it open. Click the step badge in the "working" row to see it again.
- **Terminals inside sessions** (Windows, Linux): A terminal button now appears below the input box. Click it and a terminal slides up from the bottom, inside the session; the number on the button shows how many terminals the session has open. The terminal runs on the computer where the session runs: for projects opened over Remote-SSH, that is the server itself, starting in the project folder with the same environment as the terminal in VS Code. On Windows it uses PowerShell. You can open several terminals and switch between them, with full color, Chinese input, and keys such as Ctrl+C and the arrow keys. Select text and press Ctrl+C or Ctrl+Shift+C to copy, Ctrl+V to paste, or use the right-click menu to copy, paste, and clear; drag the top edge of the terminal to resize it. Programs keep running after you hide the terminal or switch sessions, and the screen picks up where it left off when you reopen it. Press Ctrl+` to toggle the terminal. Opening and closing terminals is recorded in the activity log; what you type is not.

### Improvements

- **Filter projects by device and project in New Task** (Windows, Linux): When you choose a project, Device and Project filters now appear above the list, each showing how many projects it contains; click a selected filter again to show all. The filters appear only when you have more than one device or project. New Task starts with the device and project currently selected in the session list, and if only one project matches, it is selected automatically. Changing the filters in New Task doesn't affect the session list.
- **The code window is now a standard window** (Windows, Linux): The code IDE now has maximize and close buttons in the top-right corner. Windows uses the system buttons, and Linux follows your GNOME button layout. Double-click the title bar to maximize the window, and double-click again to restore it. The current branch and how many commits it is ahead of or behind the remote appear next to the title; click it to open Branches & Sessions.

### Bug Fixes

- **Full project paths in New Task** (Windows, Linux): Projects with long paths could show only the device name in the New Task list. This has been fixed.
- **Messages now reach sessions without a generated title** (Windows, Linux): Claude Code occasionally fails to generate a title for a session; VS Code then names the tab after the first message you sent. Kiteline previously treated such sessions as if no message had been sent yet, showed only the project folder name, and could not deliver messages or confirmations from your phone. The session list now shows that message, and Kiteline correctly identifies the tab before sending. Sessions renamed in VS Code also show their new name.

## 1.0.15 (2026-10-31)

### New Features

- **Code IDE** (Windows, Linux): "Files" and "Changes" in a session now open a code IDE window laid out like VS Code: Explorer, Source Control, Branches & Sessions, and Commit History on the left, with tabbed editors and a status bar on the right. The editor uses VS Code's grammars and color themes (Dark+, Light+) and supports syntax highlighting, find and replace, and change bars next to the line numbers. Press Ctrl+S to save; before saving, Kiteline checks whether the file on the computer has changed so Claude's latest edits aren't overwritten.
- **File management** (Windows, Linux): Create, rename, copy, cut and paste, duplicate, drag to move, upload files, and copy paths. Deleted files go to the Recycle Bin or Trash and can be restored at any time.
- **Git source control** (Windows, Linux): Stage, unstage or discard whole files or individual hunks, and view changes side by side or inline. Commit, commit and push, or amend the last commit; pull, push, fetch and stash. When a merge or rebase runs into conflicts, choose either version, then continue or abort. The commit graph shows each branch in its own color; you can search commits, view commit details, create, switch, merge, rebase and delete branches, create tags, and cherry-pick, revert or reset.
- **See which branch each session is on** (Windows, Linux, iPhone, iPad): Branches & Sessions lists the sessions running on each branch, grouped by worktree. Before you switch branches while sessions are running in the current folder, Kiteline warns you and suggests checking the branch out in a new worktree. iPhone and iPad connected to a Windows or Linux computer get all code IDE features as well.
- **Receive files from your phone** (Windows, Linux): PDF, Excel, Word and other files sent to Claude from WeChat, WeCom and other apps on iPhone or iPad are saved on the computer running the session, and Claude receives their paths and reads them.
- **Open your computer's files on your phone** (Windows, Linux): File paths that Claude mentions in its replies, such as a spreadsheet or report saved to the desktop, can be tapped on iPhone or iPad. Your computer sends the file to the phone for preview or forwarding to another app. Files whose names suggest keys or passwords are only sent after you confirm on the phone.
- **Filter sessions by device and project** (Windows, Linux): Past Sessions and the session list now have Device and Project filters below the status filters: click one to show only that computer's or project's sessions, and click it again to show all. Each shows its session count, and the filters appear only when you have more than one device or project. When you choose a project, Past Sessions lists all of that project's sessions (not only the most recent ones), sorted by date. With All Projects selected, you can still group by project, source and more.

### Improvements

- **Search past sessions by project name and title** (Windows, Linux, iPhone, iPad): Besides conversation text, sessions whose project name or title contains your search term are now listed, with a note showing whether the project name or the title matched. Results appear as soon as you pause typing, without pressing Enter. Searches are about three times faster, and searches that previously timed out with partial results now return everything.

### Bug Fixes

- **Messages sent from your phone no longer end up in VS Code's terminal** (Windows): Previously, if VS Code's keyboard focus was in the terminal, an editor or another panel, a message sent from your phone could be pasted into the terminal. Kiteline now checks the focus before sending a message or choosing a confirmation option, and moves the cursor into the session's input box first when needed. If it cannot, the message is not sent and your phone shows the reason. If VS Code has already asked "Are you sure you want to paste multiple lines of text into the terminal?" for this reason, Kiteline clicks "Cancel" automatically and no longer pushes it to your phone (this also works on Linux once "Read VS Code Dialogs" is turned on in the readiness check). Prompts that appear when you paste into the terminal yourself are not affected.

### Security

- **Claude.ai Artifact links are no longer opened** (Windows, Linux): Opening claude.ai from a network or IP address different from the one you usually use Claude on may get your account flagged. After Claude publishes an Artifact, VS Code opens a preview automatically and asks "Do you want Code to open the external website?". Kiteline now clicks "Cancel" for every Artifact link, whether it is an automatic preview or a link clicked in a session, and no longer pushes these prompts to your phone. This also fixes messages sent from your phone not being delivered while the prompt was open. Sign-in and other links are not affected. On Linux, turn on "Read VS Code Dialogs" in the readiness check first.
- **Claude.ai links in messages are no longer clickable** (Windows, Linux): Claude.ai links in messages, favorites, plans and other content are now shown as plain text, so they cannot be opened by accident.

## 1.0.14 (2026-10-27)

### New Features

- **World mode** (Windows, Linux): Click the pixel globe at the top of the sidebar or press Ctrl+Shift+E to see all your sessions as a pixel-style office campus, just like on Mac. Each coding agent is a server room, each computer is a satellite orbiting the campus, and each session is a blocky character at a desk, with different animations for working, waiting for confirmation, errors, and idle. When an agent replies, a beam travels from its server room via the satellite to the right computer; when sessions message each other, the characters get up and talk face to face. The chat box in the lower-left corner records all replies and conversations, and clicking a character lets you message that session directly. On Windows, the world appears on the right side of the main window: click a character's screen to open that session's conversation side by side, where you can read and reply right away; click a satellite to view device details; click a session in the sidebar and the camera flies to that character. Click "Leave World" in the upper-left corner or press Ctrl+Shift+E again to return to your sessions, and use the button next to it to hide the session list so the world fills the window. On Linux, the world opens in a browser window, and clicking a character's screen or a satellite opens that session or the device details in the Kiteline main window.

### Improvements

- **Faster update notices** (Windows, Linux): Kiteline now checks for updates every hour instead of every 6 hours, so a new release appears at the bottom of the sidebar within an hour.
- **Agent to-dos are closed promptly** (Windows, Linux): Coding agents now mark a to-do as done as soon as they finish it, and close items that are no longer needed with a note explaining why. When an agent sends a screenshot or reports progress while it still has open to-dos, it is reminded to close them, so finished items no longer linger in the list. A session that takes over a to-do recorded by another session, or on another computer, can close it when done; when an agent records a to-do that already exists, it continues with the existing one instead of adding a duplicate. To-dos whose session has ended are labeled "Session Ended" and listed last; you can mark them as done from the context menu or use "Create Session" to continue the work.
- **Group agent to-dos by project or agent** (Windows, Linux): Agent To-Dos now has a View Options menu, just like the session list. Group by source, project or agent; sort by status, recently updated, date added or name; and, if you use several computers, show only one of them. Until you choose otherwise, grouping follows the session list. To-dos stay with their original project and agent even after their session ends.

## 1.0.13 (2026-10-27)

### New Features

- **Alerts When VS Code Shows a Dialog** (Windows, Linux): When VS Code shows a dialog that needs your attention — for example, Remote-SSH cannot connect, “Workspace does not exist” because a remote folder is temporarily unavailable, or a save prompt before closing — Kiteline sends the dialog text to your phone and shows it at the top of the session list on iPhone until the dialog closes. Nothing is sent while you are using the computer. For connection-related dialogs, tap Try Reconnecting on your phone: Kiteline presses Retry in the dialog for you, or closes the dialog and reloads the window when there is no such button. On Linux, first turn on Read VS Code Dialogs in the readiness check: VS Code then starts with accessibility enabled (the editor works as usual) and uses its own dialog style. This takes effect after you close all VS Code windows and reopen them.
- **Alerts When a Connected Computer Goes Offline** (Windows, Linux): If Kiteline loses its connection to a computer connected over SSH for more than a minute (its sessions temporarily disappear from the list), your phone gets a notification and the reason is shown at the top of the session list on iPhone. Tap Try Reconnecting to reconnect right away; you are notified again once it is back. You can also press and hold the Lock Screen notification and choose Try Reconnecting.
- **Web Test Reports** (Windows, Linux): After finishing or fixing a web feature, Claude uses Playwright to walk through it in a real browser the way a user would, takes a screenshot at every step, and sends a test report designed for reading on your phone. Kiteline installs this skill automatically for the coding agents on this computer and on computers connected through Remote-SSH; you can turn it off in Settings. If a project does not use Playwright, it is set up in Kiteline's own folder without changing your project.
- **To-Dos and Key Info** (Windows, Linux): To-dos are now split into My To-Dos and Agent To-Dos, shown separately. For things only you can do, such as registering an account or getting an AppID or a key, the coding agent reminds you: choose Handle Now, or Add to To-Dos to deal with it later. When you are done, click Back to Session to return to the original session and tell the agent. Work the agent will do later itself goes into Agent To-Dos and is handled by the agent; you can see which session is handling it and how far it has got. If no session is working on it, choose Create Session from its context menu to open a new session with the task and the original project already filled in, and start it once you have confirmed. When an agent gives you information you will need later, such as accounts, passwords or keys, it sends a separate Key Info card: each item can be copied on its own, passwords stay hidden until revealed, and click Save to add the card to Favorites.
- **Mark Sessions** (Windows, Linux): When you are running many tasks at once, mark the sessions you need to keep an eye on, such as ones paused while waiting. Marked sessions show a star in your theme color and appear at the top of the session list, regardless of grouping. A new Marked filter at the top of the session list shows only marked sessions. Click the star that appears when you point at a session, use its context menu, or click the star in the session's tab bar to mark it; click again to unmark. Marks are removed automatically when a session is closed or ends. Marking this computer's sessions on iPhone works the same way.
- **Agent Details and Device Details** (Windows, Linux): Click the agent's avatar in a session (or choose Agent Details… from the session's context menu) to see Agent Details and change the agent's avatar and nickname: upload a picture, or choose the agent's logo, the kite, the first letter of the nickname or one of many emoji, with a background color. Use it for this session only or for every session of that agent. Click ⓘ under Sources in Settings, or the CPU and memory in a group header when the session list is grouped by source, to see device details for this computer and for computers connected through Remote-SSH: IP address, operating system, processor, memory, disk, live usage, and which coding agents are installed and their versions. This also works from an iPhone or iPad connected to the computer; avatars and nicknames are stored on this computer and stay in sync on every device connected to it.

### Improvements

- **Skills for More Coding Agents** (Windows, Linux): The screenshot, web test report, and to-do and key info skills are now installed for Claude Code, Codex, OpenCode, DeepSeek Harness and other coding agents on this computer and on remote computers. Skill content can be updated online without updating Kiteline.
- **Images Read by Claude Shown Inline** (Windows, Linux): When Claude reads an image or takes a screenshot, the image now appears as a thumbnail right below that step, so you no longer need to open the step to see it. Open it to go through every image in that group of steps.
- **Swipe Between Images** (Windows, Linux): When viewing an image, swipe left or right with two fingers on the touchpad, scroll sideways, or drag the image sideways to go to the previous or next image.
- **Message Rope in Split View** (Windows, Linux): When two sessions are open side by side, both copies of a letter, the sender's and the receiver's, are connected by a rope that hangs naturally. When the other letter scrolls out of view, the rope attaches to the top or bottom edge of its column to show whether it is above or below. As each column scrolls, the rope stretches and sways; you can drag the rope and it springs back when released. The rope stays faint so it does not get in the way, and becomes clear when you point at either letter or at the rope. You can turn it off under Messages Between Sessions in Settings.
- **One-Click Copy for Code Blocks** (Windows, Linux): Code blocks, commands, tool input and output, and thinking text show a Copy button at the top right when you point at them. Click it to copy the entire content; the button briefly shows a checkmark.
- **Drag Handle on Split Dividers** (Windows, Linux): When you point at the divider between two panes, a small round handle with arrows appears at the pointer to show that you can drag to resize; it follows the pointer and is highlighted while dragging. Double-click the divider to split evenly again.
- **Skill Settings** (Windows, Linux): Agent Integration in Settings now has separate switches for the screenshot, web testing, and to-dos and key info skills.
- **Sidebar Layout** (Windows, Linux): To-Dos, Projects and Favorites now share one row in the sidebar for a more compact layout. The number on To-Dos counts only your own to-dos; new items an agent asks you to handle appear as a red badge.
- **Leaner Live Sync** (Windows, Linux): When the computer syncs the session list to your phone, it now sends only what changed instead of the full list every time, saving data and battery on cellular and remote access. Takes effect once both the computer and the phone are updated.
- **Sessions Open Elsewhere Are Taken Over Automatically** (Windows, Linux): When a session is still open in a terminal or another window, or a VS Code window has just reloaded, Claude Code reports that the session is still open somewhere else and disables the input box. When you send a message from your phone, Kiteline now chooses Open here anyway and then sends your message. On Linux, this also requires turning on Read VS Code Dialogs first.

### Bug Fixes

- **Images Read in DeepSeek Harness Can Be Viewed** (Windows, Linux): Fixed an issue where opening a step that read an image in a DeepSeek Harness session on your phone showed a file description instead of the image. Also fixed images you send in DeepSeek Harness not loading on your phone.

### Removed

- **To-Dos No Longer Guessed from Replies** (Windows, Linux): Kiteline no longer guesses "things you need to do" from Claude's replies and asks whether to add them to your to-dos. Coding agents now remind you or add to-dos on their own when they are actually needed, so things that are not to-dos are no longer reported as to-dos.

## 1.0.12 (2026-10-25)

### New Features

- **Close Sessions** (Windows, Linux): Hovering over a session card in the session list shows a close button in its top-right corner, and the session context menu includes Close Session. Closing a session also closes its tab in VS Code (terminal sessions are sent /exit), so Claude ends the session and frees up resources on your computer. Closed sessions can be resumed from History. This also applies when you close a session on this computer from iPhone. Codex, OpenCode, DeepSeek Harness and Qwen Code sessions can be closed as well: OpenCode and Qwen Code quit their terminal interface, while Codex (terminal) and DeepSeek Harness sessions are archived there, so you can find them again in each app (OpenCode sessions on Windows aren’t supported yet).

### Bug Fixes

- Fixed an issue where, when viewing multiple images, the Done button was pushed out of the window after the window was narrowed.

## 1.0.11 (2026-10-25)

### Improvements

- **Undelivered Messages Are Flagged** (Windows, Linux): If a message you send doesn't reach Claude (for example, because it's still in the VS Code input), it's now marked as not delivered instead of disappearing silently.

### Bug Fixes

- Fixed an issue where keys typed while Kiteline was delivering a message could land in the VS Code input, leaving the message unsubmitted and merged with the next one. Anything you type during delivery is now passed back to where you were typing once delivery finishes. On the GNOME desktop, Kiteline waits until you stop typing before submitting the message; after updating, sign out and back in once for this to take effect.
- Fixed an issue where, after switching to another app and back to Kiteline, the input field lost focus and had to be clicked again before you could keep typing.

### Security

- Fixed an issue where sending a message while Claude was waiting for your confirmation (allow or deny, or a choice of options) would press Return on the default option in the confirmation. Kiteline now asks you to choose in the confirmation card first, and the message is not sent.

## 1.0.10 (2026-10-24)

### New Features

- **Open Source Licenses** (Windows, Linux): Settings > About now includes Open Source Licenses, which lists the open-source software used by Kiteline along with the full text of each license. You can search by name.

### Improvements

- **DeepSeek Harness Now Turned On Manually** (Windows, Linux): DeepSeek Harness doesn't offer an interface for third-party apps, so Kiteline has to read the connection key it stores on your computer in order to connect. So that you can make an informed choice, this plugin is now off by default, including if you were already using it. To keep using it, open Settings > Plugins, expand How It Connects to review the details, and turn it on. Other plugins are not affected.

## 1.0.9 (2026-10-24)

### New Features

- **Run VS Code on a Virtual Screen** (Windows, Linux): Click the display button in the lower-left corner of the main window, or turn it on from the tray menu or in Settings > General, to move VS Code windows to an invisible virtual screen. When Kiteline sends messages or handles confirmations, VS Code no longer appears in front of you, and focus returns to the app you were using afterward. To view VS Code, click it on the taskbar or dock, or switch to it with Alt+Tab, and that window moves back automatically; messages that are filled in but not submitted, and confirmation dialogs shown by VS Code, also bring the window back so you can see them. Click the button again to move all windows back. Windows return to their original positions when you quit Kiteline, and also if Kiteline quits unexpectedly. On Linux, this requires GNOME 45 or later (such as Ubuntu 24.04): the first time you turn it on, Kiteline installs its GNOME extension, which takes effect after you log out and back in once.
- **Release Notes** (Windows, Linux): Settings > About now includes Release Notes, which show the new features, improvements and bug fixes of each version on a timeline.
- **Screenshot Skill** (Windows, Linux): Kiteline installs a screenshot skill for Claude Code, so Claude tries to include relevant screenshots with its replies and sends them to your phone. You can turn it off in Settings > General > Agent Integration.

### Improvements

- **Automatic Switching to VS Code on Wayland** (Linux): On the GNOME desktop, when Kiteline sends a message from your phone or the client, starts a new task, or chooses an option in a confirmation, it now brings VS Code to the front automatically and switches back to the window you were using afterward, so you no longer need to switch to VS Code first. This requires the Kiteline GNOME extension, which you can install with one click in the readiness check (no administrator password needed); it takes effect after you log out and back in once.
- **Image Viewer Toolbar Matches the Mac Version** (Windows, Linux): The buttons are now at the top of the window, with paging and the title on the left, and zoom; copy, save and open in the default app; and Done on the right. New Copy (Ctrl+C, paste straight into WeChat, Office and other apps), Save… (Ctrl+S) and Open in Default App buttons.
- **Keyboard Shortcuts** (Windows, Linux): Added Ctrl+Y to open History, Ctrl+F to search in the conversation, Ctrl+I for session info, Ctrl+. to interrupt, and Ctrl+Shift+[ / ] to switch tabs, matching the Mac version.
- **Hint When the Receiving Session Isn't in the List** (Windows, Linux): When sessions message each other and the receiving session isn't visible in the sidebar, the bottom of the list shows "To" and the session name. Click it to open the session.
- **Install Updates Later** (Windows, Linux): If you choose Later after a new version is installed, the new version is put in place when you quit Kiteline, so it's ready the next time you open it.
- **Alert When a New Task Isn't Submitted Automatically** (Windows, Linux): If a new task is filled into VS Code but couldn't be submitted automatically, you get an alert asking you to press Return on your computer to submit it.

### Bug Fixes

- Fixed an issue on Windows where pop-up panels couldn't be resized by dragging their edges.
- Fixed an issue on short screens where the title bar of the Settings and Release Notes windows extended past the top of the screen and couldn't be dragged.

## 1.0.8 (2026-10-24)

### New Features

- **Zoom In and Out on Images** (Windows, Linux): The image viewer supports scrolling with Ctrl held down to zoom (pinch to zoom on a touchpad works too) and double-clicking to switch between Fit to Window and Actual Size; once zoomed in, drag to look around. You can also use the zoom buttons at the bottom, or press Ctrl++, Ctrl+-, Ctrl+0 (Actual Size) and Ctrl+9 (Fit to Window). Image files in the Files panel, and screenshots attached in the message box, new tasks and to-dos, can also be clicked to view them larger.
- **Favorites** (Windows, Linux): Right-click a message in a conversation and choose Add to Favorites to save its text and images. Favorites are stored on this computer and are kept even after the session ends or its history is cleared. The sidebar now includes Favorites, where you can search, copy and remove favorites, and click Original Message to jump back to where the message appears in the conversation.

### Improvements

- **Panels Can Be Resized** (Windows, Linux): Files, Changes, Tests, Agent map, Session Info, Search in Conversation, New Task, To-dos and confirmations can be resized by dragging an edge or corner, and moved anywhere by dragging an empty area. Panels opened from a conversation are centered on that conversation (the pane in a split view).
- **Plugins Page Shows Where Each Agent Is Installed** (Windows, Linux): The Plugins page now checks this computer and remote hosts connected through Remote-SSH, and shows which host an agent is installed on. Plugins for agents installed only on a remote host are now installed automatically as well.
- **OpenCode Switch Moved to Plugins** (Windows, Linux): "Install the Kiteline plugin for OpenCode" in Settings > General is now managed by the OpenCode switch on the Plugins page. If you turned it off before, it stays off.
- **New Coding Agents Display Fully Without an Update** (Windows, Linux): Session icons, how the agent is named in conversations, the options on confirmation cards, explanations for view-only sessions, and new kinds of conversation content are now provided by plugins. Supporting a new agent only requires installing its plugin. This also applies to phones and watches connected to this computer.
- **View-Only Sessions Explain Why** (Windows, Linux): When a session is view-only, the message field now explains why — for example, when Qwen Code isn't running in tmux.

### Bug Fixes

- Fixed an issue where session context menus showed Claude Code–only actions such as Permission Mode, Model and Effort, Compact Context and Subagents for Codex and other sessions.
- Fixed an issue where the version and capabilities on the Plugins page did not refresh until the next update check after a plugin was installed, rolled back, or turned on or off.
- Fixed an issue where a plugin version revoked by Kiteline stayed in use. Checking for updates now rolls back to the last working version automatically.

## 1.0.7 (2026-10-24)

### Improvements

- **Updated Plugin Compatibility** (Windows, Linux): The OpenCode plugin has been tested on Windows and Linux, and the compatibility table in Settings > Plugins now marks it as tested.

### Bug Fixes

- Fixed an issue where, after choosing "Restore Built-in Version" on the Plugins page, automatic updates would install the plugin's new version again. Plugins you remove manually are no longer installed automatically, and you can still install them manually from the Plugins page.
- Fixed an issue where plugins could overwrite each other when a remote host connected through Remote-SSH also had Kiteline installed. Plugins synced to a remote host are now stored separately and no longer affect the plugins installed by Kiteline on that host.

## 1.0.6 (2026-10-24)

### New Features

- **DeepSeek Harness Support** (Windows, Linux): In the Kiteline client and in Kiteline on your phone, you can view and control DeepSeek Harness sessions on this computer (the desktop app on Windows, and the command-line version started in web mode on Linux): check work status and the full conversation, send messages and images, approve or reject actions, answer questions and interrupt. DeepSeek Harness approvals apply to a single action only, so confirmation cards do not offer "Allow, and Don’t Ask Again in This Session".
- **View Proma Sessions** (Windows, Linux): While Proma is open, the session list shows recently used Proma sessions, whether they are working and their latest reply, and you can view the full conversation. Proma does not yet offer remote control, so replies and confirmations still need to be made in Proma on your computer.
- **New Plugins Page in Settings** (Windows, Linux): Lists the coding agent plugins Kiteline supports (Codex, OpenCode, DeepSeek Harness and Proma), with each plugin's version, whether its agent is installed on this computer, and what it can do in each form (CLI, VS Code extension, desktop app) on Mac, Windows and Linux: Read (view sessions and history), Write (send messages and add to a running turn), Execute (approve commands, answer questions and interrupt), or Read-only, along with whether it has been tested on that platform. Each plugin can be turned on or off; when turned off, Kiteline stops connecting to that agent and removes the Kiteline components installed in it.
- **Automatic Plugin Updates** (Windows, Linux): Kiteline regularly checks for new versions of official plugins and installs them automatically, so supporting a new coding agent or a new version of an agent no longer requires updating Kiteline. Remote hosts connected through Remote-SSH use the same plugins automatically. Plugins are signed by Kiteline and only verified versions are installed; if a new version runs into problems, Kiteline rolls back to the last working version. If a new plugin requires a newer Kiteline, the Plugins page offers "Update and Install" and installs the plugin once Kiteline has been updated.
- **Error Reports for Plugins** (Windows, Linux): When a plugin runs into a problem, the Kiteline client shows a notice, and you can choose to send an error report from your own email app. The report includes only the plugin and agent versions, your system, and where the error occurred, with no conversation content; you can review it before sending, and it is also copied to the clipboard.

### Improvements

- **No Confirmation Needed When Switching Sessions** (Windows, Linux): When Kiteline switched sessions or started a new task, a newly installed VS Code first asked whether to allow the Claude Code extension to open a link, so messages couldn't get through while you were away from your computer. Kiteline now allows the Claude Code extension to open links automatically. If VS Code still shows a confirmation, Kiteline keeps VS Code in the foreground and lets you know on your phone so you can respond on your computer.
- **Reminder to Trust New Folders When Starting Tasks** (Windows, Linux): When you start a new task from your phone for a project that isn't open in VS Code yet, Kiteline reminds you on your phone that if VS Code opens the project in Restricted Mode, you need to click “Manage” in the banner at the top of VS Code on your computer and trust the folder before the Claude Code extension runs.
- **New Readiness Check: VS Code Allows Claude Code Links** (Windows, Linux): Shows whether Kiteline can switch sessions without VS Code asking for confirmation. If it can't be set up automatically, it lists the steps to take on your computer.
- **Smoother First Use of VS Code** (Windows, Linux): When Kiteline opens VS Code for the first time, it skips VS Code's sign-in welcome screen so it doesn't block your new task.

### Bug Fixes

- Fixed an issue where the context usage of OpenCode sessions was shown as 100% in the session list.
- Fixed an issue where a confirmation shown by VS Code while Kiteline was switching sessions was covered by other windows before you could click it, so it seemed to disappear on its own.
- Fixed an issue where, in the English interface, the result shown after starting a new task or resuming a conversation from your phone didn't read correctly.

## 1.0.5 (2026-10-24)

### New Features

- **Add Remote-SSH Hosts** (Windows, Linux): In Settings → Sources, you can add a Remote-SSH host. Kiteline first checks that you can sign in over ssh without a password, deploys the observer automatically on first connection, and then shows the Claude Code sessions on that host in the session list. Remote-SSH hosts you’ve connected to in VS Code are listed so you can add them with one click. Each source can be renamed, reconnected, disabled or removed.

### Bug Fixes

- Fixed an issue on Windows where connecting to a Remote-SSH host opened a black terminal window that couldn’t be closed.

## 1.0.4 (2026-10-24)

### New Features

- **Kiteline App** (Windows, Linux): A main window that matches the Mac version. The left side shows the session list along with Today, To-Dos, History, Today’s Usage and Projects; the right side shows the full conversation, with split view and multiple tabs. You can reply, approve actions, answer questions, start new and scheduled tasks, and view files, changes, test results and subagents, with dictation, read-aloud, English and Chinese interfaces, and accent colors. Open Kiteline in the tray menu and Kiteline in the app menu both open it.
- **Messages Between Sessions** (Windows, Linux): When Claude Code sessions message each other with SendMessage, a kite flies from the sending session to the receiving one in the session list of the Kiteline app and on iPhone, and dashed lines flowing in the direction of the message link sessions that recently exchanged messages (lines to sessions above run along the left of the avatars, and lines to sessions below along the right). In conversations, these messages appear as letters to or from a session; click the heading to jump to it.
- **Automatic Connection to Remote Projects** (Windows, Linux): When you start a new task or resume a session for a project on a Remote-SSH host, Kiteline connects to the host with VS Code's Remote-SSH and opens the project folder, even if VS Code isn't running yet. If the Remote-SSH extension isn't installed in VS Code, it is installed automatically. If the Claude Code extension isn't installed on the remote host, it is installed there automatically (about 1 minute the first time). On Windows, you no longer need to choose the remote operating system the first time you connect to a host.
- **Update Check** (Windows, Linux): When a new version is available, Download and Install Kiteline appears in the tray menu and a green arrow appears in the top-right corner of the console. Tap it to see what's new. Once you confirm, the update downloads in the background with a progress bar and installs automatically, and Kiteline asks you to restart to start using it. Your settings and paired devices are kept.
- **Start at Login** (Windows): The first time you run Kiteline, Start at Login is turned on. You can turn it off under Start at Login in the console. If you move the Kiteline folder, run Kiteline once more and it will start from the new location at login.
- **Reset Pairing Token** (Windows, Linux): If a phone is lost or a pairing link may have been leaked, you can reset the pairing token in Phone Access. All paired phones are disconnected and stop working immediately, and need to scan the code to pair again.

### Improvements

- **Sending Messages from This Computer** (Linux): When you send a message to a session in VS Code from the Kiteline app, Kiteline switches to VS Code first and returns to your previous window after sending. When VS Code runs natively on Wayland, the system doesn’t allow other apps to switch windows, so Kiteline asks you to switch to VS Code first.

### Bug Fixes

- Fixed an issue where starting a new task for a project on a Remote-SSH host opened a nonexistent folder with the same path on this computer, so no session could be started.
- Fixed an issue where starting a session in a VS Code remote window failed on Linux.
- Fixed an issue on Windows where submitting a new task automatically could add a blank file in VS Code and leave the task unsubmitted.
- Fixed an issue where the same session appeared twice in the session list when a Claude Code session was open in two VS Code windows at the same time.
- Fixed an issue where, after Claude Code automatically compacted the context, the summary of the earlier conversation appeared in the conversation as a message sent by you. It now appears as "Context compacted"; open it to view the summary.
- Fixed an issue where the speech recognition model could fail to download the first time you used voice input, so speech could never be transcribed.
- Fixed an issue where View Full Transcript for a subagent in the Agent map was always empty.
- Fixed an issue where, when a phone used the English interface, notices in conversations such as API errors and interruptions still appeared in Chinese.

## 1.0.3 (2026-10-23)

### New Features

- **English Interface** (Windows, Linux): The tray menu and settings page are available in English. By default they follow the system language (Chinese on a Chinese system, English on any other language). You can also choose a language manually under Language on the settings page; the change takes effect immediately without restarting.
- **Daily Report and Morning Briefing in Each Phone's Language** (Windows, Linux): The daily report and morning briefing are written in the language selected on each phone.

### Improvements

- **More Text in Each Phone's Language** (Windows, Linux): Notices such as a source not being connected also follow the language selected on that phone.

## 1.0.2 (2026-10-23)

### New Features

- **Text in Each Phone's Language** (Windows, Linux): Alerts, status and readiness-check text sent to your phone follow the language selected on that phone, so each phone receives text in its own language. Choose English on the iPhone to see it in English.

## 1.0.1 (2026-10-22)

### New Features

- **Support for Codex and OpenCode** (Windows, Linux): In Kiteline on iPhone, you can view and control OpenAI Codex and OpenCode sessions on this computer. Check work status and the full conversation, allow or deny commands that require approval, answer questions, send messages (including images), or interrupt the current action, without simulated keystrokes. Codex terminal sessions, the VS Code extension, and Codex sessions in the ChatGPT desktop app (Windows) are all supported. Kiteline installs the OpenCode plugin automatically; restart OpenCode to activate it.
- **Computer Status** (Windows, Linux): In Kiteline on iPhone, view this computer's CPU usage and memory use, updated every 5 seconds.

### Improvements

- **New Kite Mark** (Windows, Linux): The app icon, tray icon and console header now use the kite mark that matches the Kiteline app.
- **Return to Previous Window After Sending** (Windows, Linux X11): After you send a message, handle an approval or create a new task from your phone, focus returns to the window you were using rather than remaining in VS Code.

## 1.0.0 (2026-10-22)

### New Features

- **Claude Code on iPhone for Windows and Linux**: View and reply to sessions on this computer through the Kiteline app on iPhone, with the same features as the Mac version.
- **Pairing**: Scan the QR code shown in the console, or enter the 6-digit pairing code on your phone. On the same Wi-Fi network, your phone can discover this computer automatically.
- **Remote Access**: When your phone is not on the same Wi-Fi network, it connects through the Kiteline relay, with end-to-end encryption throughout.
- **Sending Messages**: Supports sessions in VS Code (simulated keyboard input on Windows; X11 and Wayland on Linux) and sessions in the terminal (written directly to the console on Windows; on Linux, requires running in tmux).
- **Wayland Desktop Support** (Linux): Adds the Kiteline companion VS Code extension, provided with Kiteline and installed on this computer. It allows you to send messages, handle approvals and create new tasks for sessions in VS Code on desktops that use Wayland by default, such as Ubuntu 22.04 / 24.04 and Fedora. No keystrokes are sent when the window is not in the foreground, the screen is locked, or the current tab is not the target session.
- **Hold to Talk**: Speech recognition runs offline on this computer using the Fun-ASR-Nano model. The model, about 1 GB, is downloaded on first use.
- **Read Aloud**: Uses Microsoft neural voices by default, which require an internet connection; text to be read aloud is sent to Microsoft's servers for synthesis. On Windows, the system's built-in Chinese voices are available as an offline fallback.
- **Full Feature Set**: Supports lock screen push notifications, To-Dos, Today, Usage, History, Projects and scheduled tasks.
- **Console**: Opens only in a browser on this computer. The entry link is valid for one use only, and the access token does not appear in the address bar, browser history or cookies.
- **Readiness Check**: When components or permissions required for sending messages are missing, the reason is explained, and one-click installation is available (on Linux, apt, dnf, pacman and zypper are supported).
- **Launch at Login**: On Windows, an entry is added to the login startup items; on Linux, a desktop autostart entry is added. Opening Kiteline again only opens the console.

### Improvements

- When a session runs inside a VS Code remote connection (Remote-SSH), a send failure message now explains which computer the editor window is on and how to resolve the issue.
- On Linux, the readiness check now reports a missing xclip or xsel directly.

### Bug Fixes

- Fixed an issue where HTTPS verification failed when the phone connected through the LAN address of a self-built bridge network interface on Linux (such as br-vm or br-lan), because that address was not included in the certificate.
- Fixed an issue where cached images viewed on the phone were not cleaned up. Caches unused for 14 days are now removed automatically.
- Fixed an issue on Windows where, after creating a task from the phone, the content was pre-filled in VS Code but not submitted.
- Fixed an issue on Windows where task content containing characters such as +, & or % was truncated.
- Fixed an issue on Windows where Claude Code in the terminal did not submit received messages, and multi-line messages were split into separate submissions.
- Fixed an issue where, when a project had several sessions and one of them had not yet received a message, that message was pre-filled into a newly opened blank tab.

### Security

- The plaintext HTTP port is open only on this computer. On the local network, only HTTPS is provided, and the pairing QR code uses an HTTPS link.
- The local root certificate can issue certificates only for LAN and local addresses. Slow and oversized requests are disconnected automatically. Pairing is locked by source after too many incorrect pairing code entries. Dependencies are installed from a lock file, and every hash is verified.

### Removed

- The web app is no longer available. Visiting the service address in a browser shows only connection instructions, and “Open Web App” has been removed from the console.
