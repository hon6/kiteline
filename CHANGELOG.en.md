# Kiteline Release Notes

## 3.49.84（2027-01-01）

### Improvements

- Before moving a Codex conversation to the terminal, Kiteline explains when to save your work, close the conversation, or close the project window.

### Bug Fixes

- When resuming an existing background Codex conversation, Kiteline now reports an unsent message if another app still holds the conversation or the terminal is waiting for approval. It also prevents messages from being submitted together with a pending goal.

## 3.49.83（2026-12-31）

### New Features

- Move an idle Codex conversation from VS Code to a terminal on the same computer with its history intact.

### Fixes

- Fixed an issue where skipped Codex questions could reappear after restarting Kiteline.
- Fixed an issue where opening a project with Codex or another agent could leave the project loading and start a second session when you sent your first message.
- Fixed an issue where pasting a QQ screenshot could insert its file path instead of the image.
- Fixed an issue that could interrupt updates or prevent text and images from reaching Codex when you continued a terminal conversation in VS Code.
- Restored Codex model choices when resuming a session and reduced loading time and memory use for long conversations.

## 3.49.82（2026-12-26）

### Improvements

- You can now follow recent Codex sessions started by Paseo in read-only mode. Reply and approve requests in Paseo.
- Browsing projects no longer creates files in your folders. If a handoff needs a new project ID, Kiteline shows the project folder and asks for permission first. Canceling leaves your project unchanged and stops the handoff.

### Bug Fixes

- Screenshots and images viewed by Codex now appear alongside the test steps when the session includes the image data.

## 3.49.81（2026-12-26）

### Bug Fixes

- Fixed an issue where images in new replies sometimes appeared only as links until you switched conversations.
- Fixed an issue where handing off to Codex could split a conversation in two and incorrectly show the computer as offline. You can now follow progress and reply in the original conversation.

## 3.49.80（2026-12-26）

### Bug Fixes

- Fixed an issue where Codex conversations disappeared from history after restarting the computer. You can now find and reopen them from History.
- Search results now identify replies from Codex by name.
- Fixed an issue where reconnecting to a remote computer after an interrupted transfer could repeatedly fail with an encoding error.

## 3.49.79（2026-12-24）

### Improvements

- When Codex asks a question while working, you can choose an option or type your own answer. The card closes once answered, and the question appears only once.

## 3.49.78（2026-12-24）

### Improvements

- When a session is busy, you can switch permissions now or after the current turn. In Codex, switching now interrupts the turn and resumes work with the new permissions.
- Codex replies to multiple questions now show each question with its answer.

## 3.49.77（2026-12-24）

### Improvements

- Fixed a problem where photos sent to Codex could appear as file paths and trigger a missing message warning after Codex had already replied.
- Open Project now shows the folder picker only when you click Choose or Change, preventing it from reopening after you close the dialog.
- New Codex sessions in the same folder on the same computer reuse your last permission choice. You can change it before sending.
- The new session menu lists each computer once and skips project folders that are no longer available.
- Fixed a problem where the Close action could appear in a read-only session when a plugin shared controls between sessions.
- Shortened agent instructions so agents share screenshots when useful. Kiteline now preserves other skills with the same name and keeps extra files when removing a skill.
- Codex background copies now show the conversation and images up to the time of copying, along with read-only permissions before the first message.
- Fixed starting and resuming sessions when a symbolic link points to the Codex executable bundled with an editor.
- When a batch includes both the original session and the session that took over, Kiteline now restarts the active session only once.
- Fixed missing Claude Code details when using a custom configuration folder.
- When a plugin repeatedly fails, Kiteline restores the previous working version. Late or repeated error notifications no longer remove the restored version.

- Kiteline cancels pending group messages before removing a member or disbanding a group. Group chats check delivery results when computers reconnect.
- Fixed issues where long Codex tasks could appear finished and group messages could appear delivered while still queued in Codex.
- Directed group messages stop if a recipient is no longer in the group, preventing accidental broadcasts.
- Group chats now show delivery results for messages queued in Kiteline. Wait for queued messages to be delivered or cancel them before handing off a session.
- Fixed an issue where new replies and steps could keep appearing above your most recent message.
- Kiteline now manages queued messages in Codex and other sessions. You can edit, delete, reorder, or prioritize them before they are sent.
- Codex sessions with limited controls now show their source and current settings. On supported computers, click the lock on an idle session to create a separate background copy with its conversation history.
- When a command fails, the activity list no longer previews the last two lines of the error, keeping it tidier; tap it to see the full output.
- Codex sessions running in the background in Kiteline now show context usage and the number of running subagents, and you can set, pause and clear goals: once a goal is set, Codex keeps working in persistent mode until it is done.
- **Switch model, thinking effort and permission mode in Codex sessions**: When you start a Codex session, you can now choose its model, thinking effort and permission mode (Read-only, Ask for Approval, Auto-Approve, Full Access), just as with Claude Code. During a session, you can change them at any time from the session menu or the buttons below the input box; changes apply to that session only. The models and the efforts each one supports come from Codex on the computer. Most sessions switch immediately; a few (such as ones you started yourself in a terminal outside Kiteline) switch from the next message. Sessions opened in the Codex desktop app or an editor extension are not supported yet.
- **Codex in VS Code is enough**: If a computer has the Codex extension in VS Code (or a similar editor such as Cursor) but no separate Codex command-line install, Kiteline now uses the copy bundled with the extension. You can start Codex sessions from your phone, and "Install an Agent" shows the sign-in status correctly and can sign you in.
- **One project, one entry**: When the same project folder is mounted on several computers under different paths, it sometimes showed up as several projects. Kiteline now keeps a small file with a project ID in the folder (`.kiteline/project.json`). Computers that read the same ID show the project as one entry, listing the computers it is on. The file does not appear in Git changes.

### Bug Fixes

- Kiteline now distinguishes a Claude Code account hold from revoked sign-in authorization and no longer suggests retrying when access is on hold.
- Kiteline now leaves running background sessions open when Claude Code updates. This prevents unexpected prompts to choose how to resume a conversation.
- A session that had been handed over to another agent did not receive group messages and could not tell it was in the group. The roster now follows the handoff and shows the current computer even when both sessions are online. You can address a member by the original session title, and handing off a session no longer creates a duplicate member.
- Fixed repeated errors when checking for sessions while Codex was starting for the first time.
- Opening a large page sent by an agent, such as a preview page with videos, used to take more than ten seconds even on a local network. It is now much faster.
- Fixed missing controls when several Codex sessions are open in the same project. Long replies no longer hide the current settings, and goals that fail to send no longer appear active.
- New Task now lets you choose the Codex model, reasoning effort and permission mode, and correctly explains where the session will run.
- When creating a session on the computer, switching to Codex after picking a Claude Code model left the Claude model on the model button. This is fixed.
- Activity in Codex sessions used to show only a string of "exec" and "wait" entries, with no hint of what was happening. It now shows the commands actually being run.
- The queue notice in Codex sessions used to say Claude would read the message after the current step; this is now corrected. Messages with images sent to Codex sessions running in the background in Kiteline no longer stay queued forever.
- When a Codex session running in the background in Kiteline stopped to ask for approval to run a command, it still showed as working on your phone and computer, with no approval buttons, and messages you sent never reached the conversation. It now shows as waiting for confirmation, and you can allow or deny it directly. Messages you send to these sessions are also no longer rejected with "Codex did not receive this message". While Codex is waiting for approval, sending a message or changing a setting now asks you to handle the confirmation first instead of answering it by accident, and the model, thinking effort and mode you chose are kept after Kiteline reopens.
- In "Install an Agent", when the list of agents was taller than the screen, the bottom rows were cut off and could not be scrolled to. The list now scrolls.
- **Conversations no longer jump when you open a session** (iPhone, iPad): When a session was opened, the conversation first stopped some distance above the bottom and then jumped to the latest message, most noticeably in sessions that were working and showed a task progress bar. It now opens directly at the latest message. Reopening a session and reloading the latest content no longer makes the conversation shift up and down either.
- After choosing to hand back, relay to another agent, or open a new session with the content, the work can take several seconds to a minute, but the notice used to disappear almost immediately, so nothing seemed to happen. A "Handing off…" status now stays at the bottom of the conversation and the screen until it finishes, then shows the result or the reason it failed. Tapping again while it is in progress asks you to wait.

## 3.49.76（2026-12-20）

### Improvements

- **Hand off to another agent**: When a session stops because of a usage limit, an expired sign-in, an API error or similar, a "Hand Off to Another Agent" button appears under the red notice in the conversation. Pick another agent installed on the same computer and it continues in the same project: it first reads handoff notes (only what you said and the previous agent's replies, without account details or session IDs), checks the project's current state and tests, and then finishes what you asked for. The conversation keeps going in the same session, with a line marking "… takes over from here" (tap it to see the instructions it was given); messages and confirmations you send afterwards go straight to the new agent. "Hand Off to Another Agent" in the usage-limit bar now works the same way. You can also hand off to an agent on another computer; both computers need to see the same project files, and different paths are matched automatically. The handoff notes now open with a summary of why the session stopped, the files changed, the task list and the project's current state, followed by the conversation.
- **Hand back and start a new session with content**: A session that has been handed off can now be handed back to the agent that worked on it before. That agent picks up its own earlier conversation, and the work other agents did in between is summarized into a handoff note for it. It checks the current files before continuing. In the session menu, "Start a New Session with Content" copies this session's content into a new session on an agent and computer you choose. The original session is not affected, and the new session explains what it understood and waits for your instructions before changing anything.
- **Model replies appear in the conversation sooner**: Some models hand over a whole reply together with the next action at the moment they finish. Previously that reply only appeared on your phone and computer once Claude Code had written it to the conversation log, often several seconds to more than ten seconds later. It now appears as soon as the model hands it over; content that is already produced bit by bit (such as some models' thinking) keeps showing as it arrives, and the last piece is no longer missed. Other new messages, such as actions and their results, also show up up to almost a second sooner. Showing replies as they are generated applies to Claude Code sessions started or reopened after updating.
- **Smoother with several panes updating at once** (Mac): With several sessions open side by side and multiple agents writing at the same time, the window used to stutter now and then, and typing and scrolling could lag, especially in long conversations. The conversation view now lays out only the part you can see, and updates from different sessions are spread out, so six panes streaming at once run essentially without stutter while using about half the CPU.
- **Large conversation histories no longer fill up memory**: The usage report, Today, achievements, and messages between sessions used to reread Claude Code's conversation logs from the beginning every time. With several gigabytes of logs, Kiteline could read twenty to thirty gigabytes right after starting, and the system kept what it read in memory; on a virtual machine this could fill the whole machine's memory. Kiteline now keeps the figures these features need in a small index on the computer (typically under one percent of the logs' size), reads each log only once, and afterwards reads only what has been added, without keeping what it read in memory. After updating, the first start builds the index gradually in the background, and every feature keeps working in the meantime.
- **Lower resource use when idle**: With many sessions open, Kiteline used to reread the end of every session's conversation log every second, even when nothing had changed. Logs that haven't changed are no longer reread, so with twenty idle sessions the background CPU use drops to about a quarter of what it was. The background service and each session running in the background now also use about 30 MB of memory instead of over 100 MB.
- **Faster reconnection on the phone**: When the phone reconnects (coming back to the foreground, switching networks, or opening Kiteline after a long time), the computer used to resend the whole session list. Now the phone tells the computer what it already has, and the computer sends only the sessions that changed in the meantime; when nothing changed, that takes just a few hundred bytes. Both sides then check that they match and fall back to a full resync if they don't, so nothing is missed or mixed up. The computer and Kiteline's background service (including remote computers connected over SSH) now also exchange only the sessions that changed, which lowers traffic and resource use when idle and shows session changes sooner.
- **See Kiteline’s own load and free memory** (Mac, new layout): Click CPU / Memory in the status bar to see how much CPU and memory the main app, the background service and remote connections each use, along with the loaded conversations and peak usage since launch. "Free Memory" unloads messages of conversations not on screen (they load again when opened) and clears layout caches; if usage stays high, "Restart" reopens Kiteline in a few seconds with tabs and split panes restored, and running sessions are unaffected.
- **Session status shown as colored dots**: The status mark at the bottom-right of each avatar in the session list is now a dot, matching the phone app, with colors for each state: theme color when waiting for your confirmation, red after an error, and green while working; idle sessions show none. The kite in the menu bar now stays still instead of swaying while sessions work, using fewer resources.
- **A more convenient Dispatch Center** (Mac): the window opens on an All page that lists browsers and simulators together, and you can still view just one kind. Browsers not managed by Kiteline get a live preview too; for one with a window on this computer, clicking the preview brings its own window to the front.
- **Simulators shared by model** (Mac): each simulator in the inventory now shows its model, and simulators with the same model and system on one computer are marked with how many there are. Agents can request a simulator by model: Kiteline hands over the existing one of that model, shared across projects instead of creating one per project, and queues the request while it is in use.
- **Agent browsers are released sooner**: A browser that only has a blank page and no activity for two minutes now closes on its own. Watching thumbnails in the Dispatch Center or a session's mini window no longer keeps an idle browser open; only an enlarged view or a takeover does. Browsers outside the schedule now show which program opened them, and explain why there is no live view when none is available.
- **Shared content goes straight to a new session** (Mac): after sharing from WeChat or another app to Kiteline, choosing New Session in Send to Session now opens New Task right away, so you only pick a project and an agent; there is no extra Next step. Files and your note are carried over.

### Bug Fixes

- **DeepSeek Harness sessions and balance not shown**: After DeepSeek Harness updated to 0.3, Kiteline no longer recognized it, so its open sessions were missing from the list and the DeepSeek account balance did not appear under Today's Usage. This is now fixed.
- **Couldn’t send to Grok Build (formerly Cursor) when the project was opened as a workspace**: if a project was opened in Grok Build as part of a multi-folder workspace (the window title shows “Untitled (Workspace)” or the workspace name), sending from your phone failed with “Couldn’t find a window open in Cursor”. Kiteline now finds these windows and sends the message. After the Grok Build plugin updates, restart Grok Build once. Messages now also refer to the app as Grok Build (Cursor).
- **New sessions sometimes did not open in their tab**: After sending the first message from a new session tab or the new task page, if Kiteline had just started and a computer's session list was not fully loaded yet, the tab could occasionally open another existing session in the same project, and the session actually created had to be opened manually from the list. Now only the session just created is opened. The same fix applies to opening the new session automatically on iPhone, iPad and the mini program, and to sessions opened automatically for tickets.
- **Approving a plan from Kiteline had no effect**: With newer versions of Claude Code, tapping Approve on a plan in Kiteline on your phone or computer left the plan prompt open on the computer and Claude kept waiting. Approve now approves the plan, the same as choosing the first option on the computer, and the session returns to the mode it was in before planning. Applies to Claude Code sessions started or reopened after updating.
- **Plan prompts shown as questions**: In sessions running in the background, a plan prompt was sometimes shown as a question titled "Please choose", and picking an option rejected the plan and interrupted the current task. It now shows as a plan card.
- **Permission mode out of sync with VS Code**: After choosing a different mode while approving a plan in VS Code, or switching modes from its menu, Kiteline kept showing the previous mode. It now catches up the next time Claude performs an action. Applies to Claude Code sessions started or reopened after updating.
- **"Allow, and don't ask again this session" changed the permission mode**: For some commands, this button switched the session to Accept Edits mode, after which other commands stopped asking too. It now only allows the same kind of command (for example, commands starting with touch) and leaves the permission mode unchanged; for file edits it still matches choosing "allow all edits this session" on the computer. Applies to Claude Code sessions started or reopened after updating.
- **Skill settings follow the most recent change when several computers connect to the same one** (Mac): Previously, when two computers running Kiteline connected to the same computer with different skill or token-saving settings (for example, one had "Shrink images before the agent sees them" turned on and the other did not), the one with it off removed the plugin every time it connected and the other reinstalled it a few minutes later, over and over. Each time, every open Claude Code conversation on that computer showed two plugin-reload notices. Each setting now records when it was changed, and the latest change wins: change it on any computer and the connected computer follows; when another computer with older settings connects, its settings are updated to the latest instead of changing the connected computer.
- **Session records can be read even when the agent isn't running** (Mac): On macOS 27, after agents such as ZCode, WorkBuddy or Codex quit, Kiteline sometimes could not read the session records and usage they keep on the computer, and the ZCode plugin reported an error. This is now fixed; the ZCode, WorkBuddy, Hermes, Antigravity and Cursor plugins have been updated as well.
- **New Task panel cut off on some computers** (Mac): selecting a project on a computer with several agents that cannot start sessions made the agent menu as wide as its longest name, cutting off both sides of the panel. The menu now has a fixed width and long names are truncated; the full names still appear in the list and in the note below it.
- **Empty session list hint covered the tabs** (Mac): in the classic layout, when there were no sessions yet, hints such as "No Agents Yet" overlapped the Sessions / Groups tabs and the shortcuts above them, especially in a short window. The hint now sits below the tabs.

## 3.49.75（2026-12-12）

### New

- **Dispatch Center** (Mac): the icon bar in the new layout has a new Dispatch Center that shows every browser and simulator opened by your agents, including those on other connected computers. Each item has a live preview and shows its computer, the session using it, memory, CPU, disk usage and uptime. The dispatch log records every open, queue, takeover, reclaim and close; it stays collapsed at the bottom of the window, opens with one click, can be dragged taller or shorter, and loads older entries as you scroll. Browsers that run with a debugging port but were not opened through Kiteline (for example one that a script stays connected to) are listed too, marked as not managed, with their port, tabs, resource usage and uptime. The top bar lists each computer with a memory usage bar and a badge for how many items are open on it; click a computer to see only its data, and click again to see all. Opening a browser brings up a full-size window where you click, scroll and type directly on the page; closing the window hands control back to the agent without closing the browser. Opening an iOS simulator on this computer brings up the system's own simulator window.
- **Free resources held by agents in one click** (Mac): Dispatch Center lists browser processes that were never reclaimed and simulators that are still running but were not started through Kiteline. Close them one by one or use Close All. The Storage page shows a pie chart of each computer's total and available disk space and groups browser data by when it was last used (last 24 hours, 1–7 days, 7–30 days, over 30 days). Delete everything in a period, or only its recordings, in one click; expand a period to delete by session or remove a single recording, or clean up everything that is not in use.
- **Inventory of browsers and simulators on each computer** (Mac): the Inventory page lists the browser and its version on each computer, every simulator with its system version, whether it is running, whether a session is using it, how often it has been used, and whether that computer can start another one right now, with iOS and Android counts at a glance. Agents check this inventory before using a simulator: if another computer already has one, they use it there instead of installing it again; when several computers have one, they pick the computer with the most free memory and CPU (marked “Preferred by Agents” in the inventory), and queue when capacity runs out.

### Improvements

- **No more guessed task progress when the Task Stages skill is off** (Mac, iPhone, iPad, Apple Watch, WeChat Mini Program): previously, with "Install Task Stage Skill" turned off in Settings, the session list and the conversation page still guessed stages such as "2/4 Developing" or "3/4 Testing" from what the agent was doing, and the guess was often wrong. With the skill off, stages are no longer shown and the task progress bar above the message box is hidden. The session list shows what the agent is doing right now instead: the tool it is calling followed by "ing" (for example "Bash ing", "Edit ing", "Read ing"), or "Running" the rest of the time. With the skill on, task progress is shown as before.
- **See the full conversation on Apple Watch** (Apple Watch): the session page now shows the whole conversation, with every message in full instead of only the last few lines cut short. Scroll to the top and tap "Load Earlier Messages" to keep going back. Very long replies show their opening first; tap to read the full text.

### Bug Fixes

- **Messages sent from your phone to VS Code no longer occasionally appear twice** (Mac): when the computer was slow to respond, a message sent from your phone to a Claude Code session in VS Code could occasionally show up twice in the input box, and sometimes your phone even said the message was not sent while the text had in fact been filled in twice on the computer. Kiteline now waits a little longer and only fills the text in again after confirming it really did not reach the input box, so each message is sent once and Return is not pressed an extra time.
- **Confirmation cards explain why the details can't be shown, and what to do** (Mac, iPhone, iPad, Apple Watch, WeChat Mini Program): in a few cases the details of a pending confirmation can't reach your phone (for example, when the background delivery plug-in is turned off, or the session started before the plug-in was installed). Previously the card only said "Input needed", with no hint about what to do. The card now explains the reason, suggests handling it on the computer running the session or turning on the background delivery plug-in in settings, and notes that tapping Confirm is the same as pressing Return on that computer.
- **Questions and confirmations keep working when the background delivery plug-in is turned off mid-session** (Mac, iPhone, iPad, Apple Watch, WeChat Mini Program): previously, after turning off "Install background delivery plug-in" while a session was running, its question cards stopped appearing and messages from your phone took a few extra seconds to arrive. Kiteline now switches to other ways of recognizing and delivering them right away.
- **You can keep sending messages after answering a question** (Mac, iPhone, iPad, Apple Watch, WeChat Mini Program): with the background delivery plug-in turned off, after you answered a question in a background Claude Code session from your phone, later messages were sometimes wrongly rejected because "Claude Code on the computer is waiting on a selection". This is fixed.
- **Clearer commands on permission cards** (Mac, iPhone, iPad, Apple Watch, WeChat Mini Program): with newer versions of Claude Code, the command on a permission card no longer includes the description line and rows of dashes.
- **Agent skills install correctly with a custom Claude config folder** (Mac): when Claude Code uses a custom config folder (CLAUDE_CONFIG_DIR), skills such as screenshots, to-dos and task stages used to be installed in the default location, where Claude Code couldn't see them. They are now installed into the folder Claude Code actually uses.
- **Questions and permission requests can still be answered from your phone with the background delivery plug-in turned off** (Mac, iPhone, iPad, Apple Watch, WeChat Mini Program): Previously, after turning off "Install background delivery plug-in" in Settings, a Claude Code question or permission prompt only showed "Needs confirmation" — the conversation had no confirmation card, and messages sent from your phone were blocked because Claude was waiting, so there was no way to make a choice. Claude Code sessions running in the background or in a terminal now read the question or prompt straight from the screen and show the usual option card. Turning the plug-in off now asks you to confirm and explains that sessions in VS Code may not be answerable from your phone; while it's off, the same notice stays visible in Settings. In the session list, a session waiting for an answer now shows "Needs approval · Question", and one waiting for plan approval shows "Needs approval · Plan"; permission cards state the command to be run.
- **Other sessions no longer disappear when one session's folder is on an unresponsive network drive** (Mac, Windows, Linux): previously, if a session's folder was on a network drive that had stopped responding (for example an SSHFS or NFS mount that did not reconnect after the other computer restarted), every session on that computer vanished from the list, the computer showed as online with no sessions, and it kept reconnecting. Now only that one session temporarily stops updating its branch, while the others continue to appear and update as usual; everything returns to normal once the drive responds again.
- **The session page on Apple Watch now updates live** (Apple Watch): previously, while you stayed on a session page, new messages and the session's status often didn't update until you left and came back, and after sending a message from the watch it often didn't show that the agent was working. The session page now keeps the conversation and status up to date while it's open. A message you send appears right away, marked "Sent, waiting to start", and the agent's progress and reply show up as soon as they arrive, with no need to leave and come back.
- **Files shared from other apps now start a new session correctly** (Mac): after sharing a file (such as a chat history export) from WeChat or another app to Kiteline, choosing "New Session" in "Send to Session" and clicking "Next" sometimes opened an empty New Task window without the shared file. The file and any note you added now carry over to New Task in full.
- **Smoother opening of sessions** (iPhone): When opening a session, the list's title bar and bottom tab bar used to linger for a moment and then vanish abruptly, most noticeably on older devices. The conversation now slides in from the right as a full page with its own title bar, covering the list's title bar and tab bar. Swiping from the left edge still goes back. The bottom tab bar no longer jumps when you open a session, and long conversations now appear in one step instead of jumping several times while loading.
- **Consistent title bars across pages** (iPhone): the Sessions, Projects, To-dos & Favorites, Overview and Tickets pages now share the same title bar, with titles at the same size and position, so nothing jumps when you switch tabs. The Tickets page also shows your avatar in the top-left corner; tap it to open Me. The buttons in the top-right corner of Sessions and Projects now have the same size and spacing. The search and filter buttons on the Sessions page sometimes didn't respond to taps; this is fixed.
- **No more jumping conversations with auto-translate** (WeChat Mini Program): opening a session with many English replies used to translate the last 30 replies at once, and the page jumped each time an off-screen one finished. Now only replies that appear on screen are translated, and more are translated as you scroll up.
- **Corrected system requirements in setup instructions** (iPhone, iPad, WeChat Mini Program): "Install Kiteline on your computer" now says a Mac needs macOS 12 or later, and that macOS 12 and 13 should use the matching download. The remote access item in the to-do checklist no longer shows an untranslated status.
- **Usage reset time now shows on computers running Python 3.8** (Mac, Linux): When the computer running a session used Python 3.8, the reset time could not be worked out after Claude reached its usage limit, so it was not shown. It now appears as expected.

## 3.49.74（2026-12-09）

### Bug Fixes

- **No more flickering conversations with auto-translate on** (Mac, iPhone, iPad): with "Automatically Translate Replies" turned on, opening a session with many English replies used to translate off-screen messages one by one, and the page jumped each time a translation finished, for several seconds. Now only messages that appear on screen are translated, and more are translated as you scroll up.

## 3.49.73（2026-12-09）

### Improvements

- **Hermes 1.0 support**: creating, continuing, closing and resuming sessions verified on Mac, Windows and Linux.

### Bug Fixes

- **No more start-up failures on remote Windows computers when an agent is slow to start**: right after the computer starts, or the first time an agent runs, some agents take over a minute to start. Kiteline used to report that the agent hadn't finished starting, even though the session came up shortly afterwards. Your first message is now shown as queued and is sent automatically once the agent is ready.

## 3.49.72（2026-12-08）

### New Features

- **Choose a download source for one-click agent installation, with a speed test** (Mac, iPhone, iPad): the one-click install panel has a new "Download source" option, where you can choose between the official source and the Alibaba Cloud, Tencent Cloud and Huawei Cloud mirrors. When you open the panel, Kiteline tests each source's speed on the computer you are installing to and marks the fastest; if the official source is slow it suggests a mirror, and you can test again at any time. The choice is saved on that computer: agents with npm packages, such as Claude Code, Codex, OpenCode, Qwen Code and Gemini CLI, are then downloaded from that mirror, and computers without Node.js get Node.js from the mirror too. Other agents are still installed the official way.

### Improvements

- **Reminders to upgrade outdated agents** (Mac, iPhone, iPad): the one-click agent install panel now checks the version of each installed agent. If it is older than the minimum version Kiteline supports, the panel highlights the current version and the version you need, with an Upgrade button that reinstalls the latest release. When starting a new session, outdated agents explain why they can't be used and how to upgrade. DeepSeek Harness also tells you when it needs a newer Node.js, and the one-click install sets up the required Node.js version automatically.
- **Smoother session list** (Mac, iPhone, iPad): when sessions message each other, the list no longer shows flying kites or dashed lines between sessions, so scrolling is lighter. Letters "To" or "From" another session still appear in conversations, and the Kite Messenger and kite line switches have been removed from Settings.
- **New sessions list every agent on the computer** (Mac, iPhone, iPad, WeChat Mini Program): when you start a new session, the choices now match the agents actually installed on that computer. A computer without Claude Code no longer defaults to it; the first agent that can start a session is selected instead. Computers with only the Codex desktop app, and no separate command-line tool, can now start Codex sessions using the command-line tool bundled with the app. Agents that are installed but can't be started from Kiteline yet (for example, only the Antigravity desktop app) are still listed, marked "can't start", with the reason and how to fix it. Existing sessions can still be viewed and continued.
- **Start sessions with more agents on Windows computers** (Mac, iPhone, iPad and WeChat Mini Program connected to a Windows computer): agents such as Codex, OpenCode, Qwen Code, CodeBuddy, Cursor and Gemini CLI can start new sessions directly. They run in a new, minimized terminal window on the computer and the first message is sent automatically; if you need to sign in or confirm something on the computer, Kiteline tells you so.
- **Start DeepSeek Harness sessions from Kiteline** (Mac, iPhone, iPad, WeChat Mini Program): once DeepSeek Harness is connected in Settings, you can choose it when starting a new session. Kiteline creates the session in DeepSeek Harness on the computer and sends the first message; it also appears in the DeepSeek Harness window. If DeepSeek Harness isn't running, Kiteline says so.
- **Start OpenCode sessions from Kiteline** (Mac, iPhone, iPad, WeChat Mini Program): you can now choose OpenCode when starting a new session. Kiteline runs it in the background on the computer and sends the first message; you can keep replying, and resume the session after closing it. Previously you could only view and reply to OpenCode sessions that were already open.
- **Continue earlier Gemini CLI sessions and more** (Mac, iPhone, iPad, WeChat Mini Program): Gemini CLI, GitHub Copilot CLI and other agents connected through ACP can now continue an earlier session from your phone or computer after it ended, with the previous conversation intact (requires the updated ACP plugin). If the agent you chose can't resume earlier sessions, Kiteline explains why and suggests starting a new task.
- **You decide whether skills are installed for your agents**: Getting Started has a new "Agent skills" step that explains what each skill and Claude Code plugin (background delivery, subscription usage tracking) does and what you lose without it, and you switch on only the ones you want. On a fresh install none are installed by default. Existing users keep their current settings, which can be changed any time in Settings.
- **Lighter and smoother** (Mac, iPhone, iPad): the kite that kept flying at the top of the Mac main window and the iPhone and iPad home screen has been removed. The Mac sidebar, cards and floating panels, and the iPhone and iPad tab bar, floating buttons and panels, no longer use translucent, frosted-glass or Liquid Glass effects and now have solid backgrounds, using less graphics and processor power and running more smoothly on older devices.
- **A tidier project row at the top** (Mac new layout): only projects with open sessions, or with session tabs currently open, are shown, so projects you are not using no longer take up space. Each project now always shows a close button; a closed project comes back automatically when it starts a new session or you open it again. The right-click menu can also close every project that has no running session in one step.
- **Install agents in one click from Getting Started** (Mac): in the first step, where Kiteline checks for agents, you can click "Install Agents" to install them the officially recommended way and be guided through signing in; agents are detected again automatically when you return to the window. The list always shows whether Claude Code is installed.
- **Augment CLI temporarily removed** (Mac, iPhone, iPad): Augment CLI is no longer offered in one-click agent installation or when starting a new task for now. It will return once support is complete.

### Bug Fixes

- **The Goal panel closes after you set a goal** (Mac): If the split layout changed or the conversation reloaded while the Goal panel was open, clicking Start sent the goal but left an empty Goal panel behind. Now only one panel is ever open, and it closes as soon as you click Start. Other pop-up panels no longer appear twice either.
- **Sidebar spacing fixed** (Mac): With tickets open, the row of four tiles at the top of the sidebar could stretch the whole column so cards touched the divider on the right, and a band of a different shade showed at the top. The tiles now shrink to fit, and the sidebar has one solid color from top to bottom with cards aligned on both sides.
- **Updates arrive on computers that sleep often** (Mac): The hourly check for new versions only counted time while the computer was awake, so a Mac that was often closed or asleep could go days without finding a new version. Kiteline now checks every hour of real time, and also right after the computer wakes from sleep.
- **New Claude Code sessions no longer get stuck at the trust prompt** (Mac): the first time you started a background Claude Code session in a folder, confirming "trust this folder" occasionally didn't take effect and the session stayed on the prompt. Kiteline now retries automatically.
- **Installing Goose in one click works again** (Mac): installing Goose used to fail because its installer waited for setup questions in a terminal. It now installs correctly; set it up afterwards as prompted.
- **Agents that download tools on first run no longer fail to start** (Mac, iPhone, iPad, WeChat Mini Program): pi and some other agents download the tools they need the first time they run, and on a slow network Kiteline used to report a failure after about a minute. The session is now created right away and your first message waits in the queue, then is sent automatically once the download finishes; you can edit or delete the queued message.
- **Clearer message when an agent isn't signed in** (Mac, iPhone, iPad, WeChat Mini Program): when you start a session with Cursor or another agent that is still at its sign-in screen, Kiteline now says it isn't signed in and which command to run to sign in.
- **More accurate sign-in status in one-click agent installation** (Mac, iPhone, iPad): Qwen Code and Gemini CLI now show "Signed in" after you sign in with a subscription account or an API key. Agents whose sign-in status can't be determined show "Installed" instead of a constant "Sign In" button; you can still sign in from the right-click menu. If the computer can't reach the installation source (such as GitHub), the installer now explains why within a minute or two instead of hanging silently, and Linux computers with VS Code no longer wrongly report GitHub Copilot CLI as installed. After the sign-in step, Kiteline checks again: if you are not signed in yet, it says so and offers to sign in again instead of showing "Ready". Stalled downloads now stop in time; if the official installer for Claude Code, Codex, OpenCode or GitHub Copilot CLI fails, Kiteline installs it from npm instead, and switches to a mirror in China when the default npm registry is unreachable. A failed download no longer reports "Installation complete"; Kimi Code is now recognized after installation; Kimi Code and GitHub Copilot CLI sign in with their own sign-in commands, and Kimi Code, Goose, Grok Build, Hermes and oh-my-pi now show whether you're signed in; trae-agent installs correctly.
- **Smoother one-click installation for more agents** (Mac, iPhone, iPad): with a mirror in China selected, oh-my-pi is also installed from the mirror, and Kiteline falls back to the official source when the mirror hasn't fully synced yet. The uv and Python that trae-agent needs are downloaded from the mirror too, and trae-agent no longer fails to start after installation. On a new Mac, commands installed with one click now also work right away when you open Terminal yourself. When an agent such as pi needs to download tools the first time it runs, Kiteline waits a little longer when creating a session, and explains why if the download still isn't done.

## 3.49.71（2026-12-07）

### New Features

- **Collapse confirmation cards** (Mac, iPhone, iPad, Windows, Linux, WeChat Mini Program): When an agent asks a question or requests plan approval or permission, the card above the input box now has a collapse button in its top-right corner. Collapsed, it shrinks to a single title line so you can read the plans and explanations in the conversation first, then tap the line to expand it and answer. Options you already picked are kept.
- **Drag files out of the conversation** (Mac, iPad, Windows, Linux): Image, video, audio, and document cards in a conversation can be dragged straight to the desktop, a folder, or another app such as WeChat or Mail to save or forward them, with no download step first. Files on another computer are fetched automatically as you drag.

### Bug Fixes

- **Background sessions switch to the new Claude Code automatically** (Mac, Linux): After Claude Code updated on a computer, sessions already running in the background kept using the old version, and questions it asked showed only as "Needs confirmation" on the phone and computer, with no options to choose from. Background sessions now move to the new version on their own while idle and continue the same conversation; work in progress, running commands, and scheduled wake-ups are not interrupted.
- **A /goal sent while the agent is busy no longer stays "Queued"** (Mac, iPhone, iPad, Windows, Linux, WeChat Mini Program): When a goal was sent while the agent was working, it took effect but the message kept showing "Queued". The conversation now shows "Goal set" once the goal is active and the queued label goes away.
- **Plan limits no longer stuck on an old reading** (Mac, Windows, Linux): After Claude Code updated itself on a computer, sessions running in the background could still start the previous version, which does not report plan limits, so the 5-hour and weekly limits in the status bar and Today's Usage stayed at the last reading. Background sessions now use the latest downloaded version, and limits update with every reply again.
- **Hold to talk in past sessions** (iPhone, iPad, WeChat Mini Program): When you open a session that has ended, the input bar now offers the voice button just like an active session. Hold to talk and release to send; the session resumes and receives what you said. Previously the voice button was missing on iPhone and iPad, and on the Mini Program the recording failed with a "session has ended" message.
- **Background task notices no longer appear as your messages** (Mac, iPhone, iPad, WeChat Mini Program): When a subtask finished while the agent was still working, its system notice used to appear as a message from you, shown as a block of raw markup. It now appears as a short one-line notice, like other system notices.

## 3.49.70（2026-12-07）

### Bug Fixes

- **No more missing messages mid-conversation** (Mac, iPhone, iPad, WeChat Mini Program): If you were away for a while, or the connection dropped while an agent kept working, reopening the conversation used to show only what was there before plus the newest messages; the replies in between were missing and could not be found by scrolling up. The missing messages are now filled in automatically; after a very long gap the newest part appears first, and scrolling up shows the complete history without gaps.
- **Ticket completion notice punctuation** (experimental; Mac, iPhone, iPad, WeChat Mini Program): When the resolution is written in English, the completion notice now uses English punctuation.

## 3.49.69（2026-12-06）

### New Features

- **Getting-started guide** (Mac, Windows, Linux): When the session list is empty, the middle of the list shows the next step: "Add Computer / Agent" when no agent is installed or no computer has been added, and "Open Project" once an agent is ready but there are no projects yet. Adding computers and agents is now a step-by-step guide: choose what to add first, then follow the prompts.
- **One-click agent install** (Mac, Windows, Linux): In Settings › Sources, click "Install an Agent", tap the computer to install on, and see the agents Kiteline supports (Claude Code, Codex, and more), which ones are already installed, and which are already signed in. "Install" uses each agent's officially recommended method; command-line agents install in the built-in terminal so you can watch the progress, and required runtimes such as Node.js and uv are set up for you. After installing, Kiteline guides you through signing in, also in the terminal. Agents that can't be installed in one click link to their official download page.
- **Guided server setup** (Mac, Windows, Linux): Adding a Linux / Mac server is now a step-by-step guide: enter the user name, IP address, and password; once the connection checks out, one click adds this computer's SSH public key to the server for password-free sign-in and adds it as a source. The password is used only for this step and is never saved.
- **Choose how to pair** (iPhone, iPad): The pairing screen now has a "Scan QR Code" / "Enter Pairing Code" switch at the top. It opens on scanning, with no keyboard. Scanning doesn't ask you to pick a computer; that's only needed when you enter a pairing code. Everything sits in the top half of the screen, so the keyboard never covers the code boxes.
- **Install agents from your phone** (iPhone, iPad): After you pair a computer that has no agents yet, Kiteline offers to install one, such as Claude Code, Codex or an agent from a Chinese provider, in one tap, and then guides you through signing in. You can also open a device under Settings › Connection at any time to see which agents are installed, which are signed in, which can be installed, and add more.
- **Install Kiteline on a computer from your phone** (iPhone, iPad): The pairing screen has a new "Install on a computer for me" option. If the computer is a Mac or Linux machine with SSH turned on (on a Mac, turn on Remote Login in System Settings › General › Sharing), your phone lists the computers on the same network. Pick one and enter the computer's username and password, and your phone downloads the official installer, installs and launches Kiteline, then pairs automatically, with progress shown along the way. The password is used only for this installation and is never saved or uploaded. Windows computers aren't supported yet; download the installer on the computer instead.
- **Git version control** (Mac, Windows, Linux, iPhone, iPad, WeChat Mini Program): When an agent works in a project that doesn't use Git yet, Kiteline creates a local Git repository in the project folder and first commits the current files as an initial snapshot, so if the agent breaks something you can review and roll back under Changes and History. The repository stays on your computer and is not connected to any remote; projects without a .gitignore get common ignore rules (dependencies, build output, etc.). New projects and new tasks show a "Use Git version control" switch: it stays on and locked for projects that already use Git, and is on by default for the rest, where you can turn it off for that project. Project cards without Git get an "Enable Git" button. You can turn the whole feature off in Settings › Version Control.

- **Ticket mode** (experimental; Mac, iPhone, iPad, WeChat Mini Program): Ticket mode is an experimental feature. Turn on Enable Tickets in Settings → Labs on your computer first; turning it off hides the ticket entry on every device. When you turn it on, a step-by-step guide explains how to connect a bot, set up Support, answer customers and handle tickets, and its last page takes you straight to setup; check Don't show again at the bottom left to stop it from opening automatically, or open it any time with the question mark next to Tickets in Labs or at the top right of the ticket window. Connect a WeCom smart bot or a Feishu custom app on your computer, and an AI support agent will answer customers in group and direct chats, with a separate conversation for each customer. Support only checks for problems internally, using your knowledge base and the order numbers or account details the customer provides, and never reveals the data it looks up. When it confirms a bug, it files a ticket in the customer's name and automatically opens a session to fix it based on your assignment rules. If that computer doesn't run sessions in the background, or the background session fails to start, the session opens in VS Code with the ticket details instead; you can also click Start session in the ticket details at any time to open a new handling session. Use the pin at the top right of the ticket window to keep it above other windows. Switching between the tabs at the top of the ticket window keeps your place in the conversation and any unsent text in the input bar. On iPhone and in the WeChat Mini Program, ticket conversations look and work like session chats: the same message bubbles and long-press menu, hold-to-talk in the input bar, and photos, camera, files and quick replies under +. Once the session delivers the cause, the changes and a test report, the ticket moves to Awaiting release and you get a notification. After you ship, select the tickets and click Done, and Support tells each customer that the specific issue they reported earlier has been resolved, explaining in a sentence or two how it was handled, based on the result the handling session wrote when delivering. Tickets completed together for the same customer are combined into one message, and the ticket details show what the customer was told. When a customer asks for a new feature, Support first checks how things work today, then suggests a ticket: tap Create ticket in the conversation or the banner at the top to open the create window, where you can select the relevant messages, edit the title and add a note for the handling session; confirm to file the ticket and start a session automatically, or tap Ignore and reply yourself. When a customer reports more of the same problem on a ticket that is still open (for example, "still not working"), the button becomes Add to T-xxxx: the window that opens sends the new details and messages to that ticket's original handling session, so it continues with the existing context instead of opening a new ticket. The Tickets tab on the right lists all of this customer's tickets (the conversation list no longer shows each ticket number, so it stays tidy as tickets pile up); open one to see its details (tap All Tickets at the top to go back), or use Create ticket to select the relevant messages and file a new one. Tickets stay internal to your team, and Support never mentions tickets or ticket numbers to customers. Your team can step in at any time as Support, using the same input bar as in sessions, with quick replies or voice input. Your team can also send images and files as Support (pick them from Photos or Files, or paste or drag them in). Images and files that customers send appear in the conversation, Support looks at screenshots while investigating, and screenshots are passed to the handling session along with the ticket (with Feishu, enable the "Read and upload images or files" permission for your app). Assignment rules can point straight to a project folder on a computer. Tickets in progress can be paused, resumed, reassigned to another assignment rule or marked done directly; after you add a message in the handling session, the ticket returns to Awaiting release once the session finishes replying; and when marking tickets done you can add a version number and edit the message sent to customers. Replies that fail the safety check are blocked and replaced with a fallback reply, and you are notified. After a customer sends a message, the chat shows what Support is doing in real time (thinking, checking the knowledge base, verifying details and so on), and the status is replaced by the reply once it's ready; if a reply fails to send, it is retried automatically, and any message that still isn't sent has a Resend button. Each bot can be linked to one or more projects: tickets record their project and are handled in a session opened in that project, and when a bot serves several projects, Support first confirms which one the issue belongs to. Before answering, Support checks the linked project's documents and project memory to confirm the answer (read-only; key and credential files are never read, and internal material is never mentioned in replies). You can set working hours (in a time zone you choose, or your computer's by default), an off-hours auto-reply and a welcome message. The conversation list puts what needs you at the top and shows what Support is doing right now and which project each issue belongs to; the panel beside a conversation shows the ticket's progress, handling session and test report. When the computer is offline, Kiteline shows that Support is offline. On Mac, open it from Tickets below Projects; on iPhone and in the WeChat Mini Program, use the ticket button at the bottom right (its badge shows how many items need you, and a small dot shows Working, Off hours or Offline). The entry appears only after ticket mode is turned on and set up on the computer. Bots connect directly, not through Kiteline's servers, and are free to use.

- **Multi-Agent Teams guide** (Mac): The first time you open Kiteline, an illustrated guide walks you through building a team in four steps: create a group, add agents, describe the task, and follow up on the results. You can open it again anytime from Kiteline › Multi-Agent Teams… or the welcome page.
- **Easier to create a team group** (Mac): "Create Multi-Agent Group" now sits at the top of the Groups list, so you can bring several sessions or agents together in one click.
- **Status Overview widget** (iPhone, iPad): A new Home Screen and Lock Screen widget groups your sessions by status: Needs Approval, Working, and Completed each get a row with a count, plus an Error row when something has failed. The medium and large sizes list the most important sessions in each group, and tapping a row opens the session list filtered to that status. Even with many sessions running, you can see at a glance which ones need you.

- **Hide projects** (Mac, Windows, Linux, iPhone, iPad, WeChat Mini Program): When several people share one computer, you can hide projects you don't need. Long-press a project in the project list (right-click on a computer), or choose Hide Project in the top-right corner of the project details. A hidden project's sessions no longer appear in the session list, history, or search; it sends no notifications; its activity and token usage are left out of Overview; and its items no longer appear in To-dos. Hidden projects are kept under Hidden at the bottom of the project list, where Unhide restores them. Hiding is saved only on your computer and doesn't affect anyone else's Kiteline.
- **Batch actions on sessions** (Mac, Windows, Linux): In the session list or a project's session list, ⌘-click (Ctrl-click on Windows and Linux) to select several sessions, or Shift-click to select a range. Right-click the selection: the first line shows how many sessions are selected, followed by every action that can be applied to all of them — Open Side by Side (one column per session at equal widths, wrapping into rows when they don't fit), Open in Tabs, Mark, Pin, Mute, Create a Group, Interrupt working sessions, Restart, Close (confirmed once), and Copy Session Name. Actions that only apply to some of the sessions show how many they affect. Click any session to clear the selection.

### Improvements

- **Memory is released sooner after voice transcription** (Mac): the on-device speech model uses about 2 GB once loaded; it is now unloaded after 3 minutes of inactivity (was 30). Sending several voice messages in a row still doesn't reload it.
- **Close a VS Code window after reconnecting fails** (Mac, Windows, Linux, iPhone, iPad, WeChat Mini Program): When a remote VS Code window can't connect and the prompt comes back after you tap Try Reconnecting on your phone, Kiteline asks whether to close that window, and the button on the banner changes to Close Window. Once you confirm, the prompt and the VS Code window are closed so it stops popping up. Windows with unsaved changes are not closed.
- **Choose settings before reopening a closed session** (Mac, iPhone, iPad): Closed sessions now show permission mode, model and thinking level, and goal below the input box, just like running sessions. Send a message and the session resumes with the settings you chose. If you set a goal, it is sent first, followed by your message.
- **Create a team group without any sessions** (Mac, iPhone, iPad, WeChat Mini Program): The group panel is now organized by computer. Each computer lists its installed agents (such as Claude Code and Codex) first, followed by its running sessions. Tap an agent and choose a project, and Kiteline starts a new session there when the group is created; you can add the same agent in several projects. Pick any two sessions or agents in total to create a group, even if no sessions are running. Agents that can't start a session yet are listed too, with the reason; if background running is off on a computer, tap Turn On next to Claude Code to enable it. On iPhone, switching between New Session and New Team Group in the new panel is smoother.
- **Create a team group without long-pressing** (iPhone, iPad, WeChat Mini Program): Tap + at the bottom and switch to New Team Group at the top of the panel to select sessions and create a group right away, optionally describing what they should work on. The group chat opens as soon as it's created. On iPad, a New Team Group button now sits next to the New button.
- **Change notification and sending settings on your phone** (iPhone, iPad): In Settings › Notifications, you can now change or turn off the daily summary and morning briefing times directly on your phone, and turn approval reminders, send method, and auto-close for idle sessions on or off. Requires Kiteline on your computer to be updated to this version.
- **Lower CPU usage on the computer** (Mac, iPad): With several sessions open and some of them working, Kiteline no longer re-lays out entire conversations on every session status update. Working timers now refresh together once per second and pause after you switch to another project. CPU usage while idle is noticeably lower. While sessions keep producing output, conversations no longer scroll to the bottom twice for each update, and open conversations no longer re-record their read state on every update, further reducing CPU usage.

### Fixes

- **Stuck on first launch with a new account** (Mac): Fixed an issue where Kiteline could hang on first launch in a Mac account that had never downloaded the system's Chinese fonts, leaving your phone unable to connect.
- **Buttons at the top of Projects didn't respond** (iPhone, iPad): after the Projects page finished loading, "All Projects", "All Devices" and the left half of "History" at the top left ignored taps, so you couldn't switch back to all after filtering. The loading placeholder no longer blocks these buttons once it disappears, and the same issue on other pages is fixed as well.
- **Easier to tell the two QR codes apart** (Mac, Windows, Linux, iPhone, iPad, WeChat Mini Program): The two QR codes on the computer's welcome screen are now labeled "For download" and "For pairing", and the pairing code has a highlighted border. If you scan the App download code on your phone by mistake, Kiteline now tells you to scan the code labeled "For pairing" or enter the 6-digit pairing code, instead of just saying pairing failed.
- **Consistent top-right buttons in pop-up windows** (Mac): The Done, Save and similar buttons at the top right of pop-up windows such as device details no longer show an extra box inside the glass button, matching the image viewer.
- **Filter badges fully visible** (Mac): When the status, device or project filter bar in the session list is scrolled all the way to the right, the count badge on the last button is no longer cut in half.
- **New session page offers your latest screenshot** (iPhone, iPad): A screenshot taken just before opening the page (within 3 minutes) now appears next to the input bar for one-tap attaching, without tapping "+" first; if a photo chosen from the library cannot be read, a notice is shown instead of nothing happening.
- **Sent messages no longer appear twice in the conversation** (Mac, iPhone, iPad): When the clocks of the computer and the phone differed by more than two minutes, a sent message could not be matched with its record in the conversation, so the "sending" copy stayed next to the real one and looked like a duplicate. Messages are now matched by their position in the conversation instead of by time, so clock differences no longer matter.
- **Messages sent while a session is resuming are no longer lost** (Mac, iPhone, iPad): If you send several messages while a session is resuming, they are now all delivered in order.
- **Sessions opened in VS Code weren’t sent** (Mac): The latest Claude Code extension converts full-width punctuation in the prefilled text to half-width, so new tasks from your phone and ticket sessions opened in VS Code were filled into the input box but never sent. They are now sent automatically again, and the ticket is linked to its handling session right away.
- **You are told when a message doesn't reach the session** (Mac, iPhone, iPad, WeChat Mini Program): In rare cases Claude Code accepted a message from your phone but never started working on it, and the message quietly disappeared. It is now marked as not delivered with the reason, and you can send it again with one tap (Kiteline checks first whether it already arrived, so nothing is duplicated) or reopen the session on the computer. Requires Kiteline on the computer to be updated to this version; sessions opened after the update catch this sooner.
- **Live updates in the WeChat Mini Program** (WeChat Mini Program): Fixed an issue where session status sometimes stopped updating after reconnecting to the computer until you reopened the page. Opening a group chat directly no longer shows "This group no longer exists" by mistake.
- **Session filter menu could not be used** (iPhone): Fixed an issue where Projects, Group, Sort, Flagged only, and Errors only in the filter menu at the top right of the Sessions page were all greyed out. Toggles and options in other menus work again as well.
- **Pairing lost after restarting the phone** (iPhone, iPad): Fixed an issue where, if Kiteline was woken in the background by Apple Watch, a Live Activity, or a notification after a restart and before the first unlock, it treated itself as unpaired, asked for a new pairing code after unlocking, and reset the settings on the phone.
- **Text extending outside buttons and bubbles on Apple Watch** (Apple Watch): Long options on approval buttons now shrink or wrap, and text in chat bubbles and stage tags no longer extends past their edges.
- **Buttons drifting in the folder picker** (iPhone, iPad): Fixed an issue where, after opening the folder picker from Open Other Folder, the … and Open buttons at the top right kept drifting back and forth and flickering. The pull-to-refresh and "Support is replying" animations no longer move other content on the page either. You can also browse sample folders in demo mode.

### Removed

- **Tab groups replaced by projects** (Mac, iPad): Tab groups have been removed, and the session list now shows only the Sessions and Groups tabs. In the new layout, the project bar at the top keeps a separate set of tabs for each project, so switching projects switches the whole set, covering what tab groups were used for. On Mac, ⇧⌘U (jump to a session awaiting confirmation or with new messages) still works.

## 3.49.68（2026-12-03）

### New Features

- **Resume automatically after hitting the usage limit** (Mac, iPhone, iPad, WeChat Mini Program): When a session stops because the subscription usage limit was reached, a strip above the input box shows "Usage Limit Reached" and the time it continues automatically after the reset, and Kiteline sends "Continue" once the limit resets. Tap "⋯" to cancel the automatic resume, continue right away, or hand the work to another agent on the same computer: Kiteline prepares a handoff record (what you said and the previous agent's replies), and the new agent reads it, checks the project and tests, and then carries on without undoing existing changes. Sessions that stopped long ago are not woken up automatically.
- **Handle members' requests in the group** (Mac, iPhone, iPad, WeChat Mini Program): When a group member stops to wait for you to approve a permission, approve a plan, or answer a question, the confirmation card now appears right above the group chat input box, so you no longer need to open that member's session. When several members are waiting, the card shows a tab for each of them.
- **Team templates** (Mac, iPhone, iPad, WeChat Mini Program): Tap "Save as Team Template" in the group member panel to save each member's computer, project, role, responsibilities, model, and other settings. When creating a group later, pick the template at the top to bring up the same team in one step.
- **Interrupt and redirect** (Mac, iPhone, iPad, WeChat Mini Program): When you mention members in a group message, turn on "Interrupt and Redirect" in the recipient menu. The mentioned members stop what they are doing, receive your new instructions, check the current state of the project, and continue in the new direction without overwriting other members' changes.

### Improvements

- **Reviewers and researchers are read-only by default** (Mac, iPhone, iPad): Members added with a review or research role are read-only by default: they read the code and report findings without modifying files. You can change this in member settings. Members brought in by the group lead never get more permissions than the lead.
- **Reassigned tasks pick up where they left off** (Mac, iPhone, iPad): When a group task is sent back or reopened and assigned again, the member is reminded to check how far the earlier work got, the state of the project, and the latest group messages before continuing.

## 3.49.67（2026-12-03）

### New Features

- **Connect computers through the relay** (Mac, iPhone, iPad): When two linked computers are not on the same network and neither has a public address, a computer with Kiteline Pro now connects to the other through the Kiteline relay (end-to-end encrypted; the relay cannot read the content), and switches back to a direct connection as soon as one is available. Local network, public IP, and your own mesh network remain free. Computers are not sold separately: after you subscribe on iPhone, iPad, or the WeChat Mini Program, the phone activates Pro for the computer it is connected to, or you can activate it by scanning the code in Settings › Remote Access on the computer. When adding a Kiteline computer whose address you don't know, leave the address blank and enter only the verification code to add it through the relay. The Sources page shows when a computer is connected through the relay.
- **Manage group members in the WeChat Mini Program** (WeChat Mini Program): The group chat page now shows a member bar at the top, with the lead first; tap a member to view and change its settings. In "Manage Members", tick an agent to add it to the group: choose a computer and project, and Kiteline starts a background session for it and adds it to the group. You can also appoint the lead, set roles and responsibilities, choose the model and thinking effort, lock settings, or remove members, just as on iPhone.

### Improvements

- **Project blank page lists active sessions first** (Mac): In the new layout, when a project has no open tabs, or you open a blank tab or split pane, sessions in this project that are still running but not open in a tab now appear above "History", with those awaiting confirmation first. Click one to open it in place.
- **Group members can no longer impersonate you** (Mac, iPhone, iPad): Messages that agents post in a session group are now clearly marked as member messages, so other members will not mistake them for your requests even if they imitate the format of your messages. Before deleting data, pushing or publishing, or changing permissions, members check with you first.

### Fixes

- **Project split views are kept after reopening** (Mac): In the new layout, when the same project is on several devices, reopening Kiteline or a device connecting a little later could replace the project's multi-column split view with an old single-tab layout. Your split panes and tabs are now kept as they were.
- **Voice button and keyboard in the New Task panel** (iPhone, WeChat Mini Program): While recording, "Release to Transcribe" no longer wraps into a vertical column and the button keeps a steady height, filling the space to the right of "+" and "Paste". When the keyboard appears, the whole panel moves above it so "Start" is always tappable, and longer content scrolls inside the panel. Tap an empty area of the panel, drag its content, or tap outside the panel to dismiss the keyboard.

## 3.49.66（2026-12-03）

### New Features

- **Group lead and roles** (Mac, iPhone, iPad): appoint one member of a session group as the lead to break down the work, assign the other members, and review results. Each member can have a role (front end, back end, testing, or a custom one) and a one-sentence responsibility. With a lead in place, your messages go to the lead by default and members report back to the lead first; you can still address everyone or specific members.
- **Add agents to a group directly** (Mac, iPhone, iPad): the members panel lists every agent available on your computers. Tick one and Kiteline starts a background session for it on the computer and project you choose, then adds it to the group. Agents on another computer linked to this one can join the same way; that computer starts the session with its own settings. These sessions stay inside the group instead of the session list, and you can open their progress from the member settings.
- **Group task board** (Mac, iPhone, iPad): the lead breaks the work into tasks, notes who does each one and which tasks must finish first, assigns them in order, and reviews what members deliver. Agreements such as APIs and folders are recorded in the group and sent to members with their tasks. The top of the group page shows overall progress and any tasks awaiting review or blocked; tap it to open the task board, where you can also mark tasks as done, reopen them or cancel them. Plans from the lead come to you for approval first and are assigned only after you approve, or you can comment so the lead revises them; whenever the lead wants to add another agent to the group, it needs your permission. When everything is done you are notified and the lead reports the results to you.
- **@ mentions in groups** (Mac, iPhone, iPad): type "@" in the group message box to list the members above it; tap one to send the message only to that member, or choose Everyone to send it to all members.
- **Model and thinking effort per member** (Mac, iPhone, iPad): choose a model and thinking effort for each member in its settings; the model list follows the computer that member runs on. Changes apply after you select OK.
- **Group pages are easier to tell apart** (Mac, iPhone, iPad): group pages and their tabs use a slightly warmer background, member avatars show each agent's logo, and a row at the top shows the lead and every member's role.
- **Files in conversations appear as cards** (Mac, iPhone, iPad): files mentioned in replies and attachments you send now show as cards with the file name, size, modification time and location. Tap a PDF, Word document, spreadsheet or presentation to preview it, or download it to keep a copy; images are shown directly. Cards appear only for files that actually exist on the computer, so a file name mentioned in a reply that can’t be found there no longer shows up as a card.
- **Play audio and video right in the card** (Mac, iPhone, iPad): videos show a poster, duration and dimensions, with a progress bar, skip back and forward, playback speed, rotation and full screen; audio cards have a progress bar and playback speed. Playback starts while the file is still downloading, and large files download in parts so transfers are less likely to fail.
- **Show a file in its folder** (Mac, iPhone, iPad): touch and hold or right-click a file card and choose “Show in Folder”. If the file is on this Mac, it’s selected in Finder; on iPhone and iPad, or when the file is on another computer, Kiteline lists that folder with the file selected, where you can open subfolders, go up a level and tap other files to preview them.
- **Forward files to another session or app** (iPhone, iPad): touch and hold a file card and choose “Forward to Session” to add the file to the Send to Session panel, add a note and send it to any session or a new one; choose “Forward to Another App” to send it to WeChat, AirDrop and more.
- **Find in chat history** (Mac, iPhone, iPad): browse what has appeared in a conversation by category — images, files, video, audio, links, web pages and replies — with a count on each tab; filter by name, path, URL or text in the search field, and tap any item to jump to it in the conversation.

### Improvements

- **Faster switching between projects and session groups** (Mac): with several columns open, switching between the projects at the top or between session groups no longer waits for every column to lay out again; the projects you viewed most recently stay ready and appear at once when you switch back. While the computer is idle, Kiteline also prepares the other projects you have opened, so even the first switch to one of them no longer waits
- **The limits panel can be hovered and clicked** (Mac, new layout): the limits panel that appears when you rest the pointer on the usage area of the status bar now opens where the pointer is. You can move the pointer into the panel without it closing, and clicking it opens the usage report

### Fixes

- **“Send to Session” and other panels appeared light in Dark Mode** (iPhone, iPad): when Kiteline was set to dark but the system was light, panels such as Send to Session, Share, Save to Files and file previews still appeared light. They now follow Kiteline’s appearance.
- **Switching the model of a background session no longer gets stuck** (Mac): newer versions of Claude Code ask for confirmation when switching models, and with nobody at the computer to answer, later messages and effort changes could not be delivered. When you switch the model from your phone or in group member settings, Kiteline now confirms it for you; switches you make yourself in the terminal still ask as usual.
- **Blank conversation after reopening Kiteline** (Mac, iPhone, iPad): if the computer hosting a session had not connected yet at launch, a restored conversation could stay blank. Kiteline now reloads it automatically, and shows an explanation with a Retry button when it still cannot be loaded
- **Blank conversation after opening another session's notification** (iPhone): opening a notification for a different session while viewing a conversation could show an empty page; the conversation now appears as expected
- **Session groups created in the new layout are no longer emptied when you return to the classic layout** (Mac), and switching projects in the new layout no longer changes the sessions in your classic-layout groups

## 3.49.65（2026-12-02）

### New Features

- **Full plan limits from the status bar** (Mac, new layout): hover over the usage section of the status bar at the bottom of the window to see a full limits panel with today’s token usage and cost, plus every limit window, reset time, and balance for each agent on each computer. Clicking still opens the usage report.

## 3.49.64（2026-12-02）

### Improvements

- **Handled to-do reminders now clear themselves** (Mac, iPhone, iPad, Mini Program): when an Agent has asked you to do something and you already took care of it in the conversation, or it is no longer needed, the Agent withdraws the reminder. It moves to Completed, noting which session confirmed it and why. After you reply in a session and when a task is finished, the Agent also reviews its own open to-dos, so the list no longer keeps growing.

## 3.49.63（2026-12-02）
### New Features

- **Send messages to Kimi Code in VS Code from your phone** (Mac): with the updated Kimi Code plugin, your phone shows the Kimi Code chat in VS Code, keeps it listed while idle, and lets you reply directly; confirming and stopping still happen on your computer.
- **A redesigned home screen** (iPhone, Mini Program): the bottom tabs are now Sessions, Projects, New, To-dos & Favorites, and Overview, with a "+" in the middle for starting a session at any time. Sessions are grouped into Needs You, In Progress, Just Finished, Recent, and Group Chats; finished sessions you haven't opened yet are marked "Step done". Each session shows its agent, computer, project, and branch, and approval requests can be allowed or denied right from the list; pull to refresh and the kite at the top swings along. All four tabs share the same header with your avatar and title, and the whole interface uses a liquid-glass style with smooth animations for presses, switches, and expanding panels.
- **Easier new sessions** (iPhone, Mini Program): tap "+" to open the new-session panel, switch project, computer, and agent without leaving it, and search when you have many projects. Attach photos or screenshots, dictate by holding to talk, and choose permission mode, model, effort, and goal right in the panel.
- **"Me" is now a side drawer** (iPhone, Mini Program): tap your avatar at the top left, or swipe right from the left edge; the main screen slides aside with the drawer. Common settings are listed right in the drawer, while Computers, Paired Devices, Readiness, and Privacy & Storage open on their own pages; swipe left or right to go back. Each computer shows how Claude Code runs there and how many sessions are open; if any are still running in VS Code, it reminds you to keep the VS Code window open and offers to move them to the background.
- **Create projects from your phone** (iPhone, Mini Program): on Projects, open any folder on your computer to start a session there, or let an agent create a new project: pick a location, give it a name, and describe what to build; Kiteline creates the folder on your computer and hands it to the agent. If sessions run in VS Code and the computer shows "Trust this folder", click Trust on the computer before the session can start.
- **A rearranged Overview** (iPhone, Mini Program): Today's Usage, Panoramic Views, Today's Stats, and Today's Activity, in that order; Today's Activity lists what each session did, with its conclusion and screenshots, in a feed. Today's Activity is shown as a timeline with each session's conclusion and screenshots; tap a screenshot to view it full screen and swipe between them. Today's Usage gives each agent its own row. History, Scheduled Tasks, and project details now use the same liquid-glass style.
- **Smoother conversation options** (iPhone, Mini Program): the permission mode, model, context, goal, subagent, and terminal buttons below the input box now use the liquid-glass style. Their options expand right above the buttons, which stay visible, and switching between buttons slides the content across.
- **View images you just sent** (iPhone): images that are still sending or queued open full screen right away, without waiting for the computer.
- **Smoother opening of sessions and projects** (iPhone): tapping a session or project card expands it into its page.
- **A project's files, changes, history, and branches in one place** (iPhone): switch between all four on the same page; the search bar stays put instead of jumping as you switch.
- **To-dos and Favorites in one tab** (iPhone, Mini Program): switch between them at the top; the number of items that need you is shown on To-dos.
- **Dismiss a single to-do reminder** (Mac, iPhone, iPad): each reminder from an agent now has its own Dismiss button, so you no longer have to dismiss them all; items that need you are marked with a red dot.

### Improvements

- **New Line in the input box’s edit menu** (iPhone, iPad): the Return key sends your message in conversations and new tasks. To start a new line, tap or press and hold the input box and choose New Line from the Select / Select All / Paste menu. The line break is inserted at the cursor and the message is not sent.
- **Floating tab bar on earlier iOS versions** (iPhone): on systems before iOS 26, the bottom tab bar now also floats above the screen edge as a glass capsule, with a sliding highlight on the selected tab; it shrinks to a small round button in the lower-left corner as you scroll down and expands when you scroll back up or tap it.

- **Clearer demo-mode notice** (Mini Program): the demo banner and the intro shown before entering demo mode now state that Kiteline itself provides no AI capability; it only relays the sessions on your computer to your phone for remote use.

- **The project list opens faster** (Mac): after reopening Kiteline, the Projects sidebar shows the previous list right away and updates in the background instead of loading for a long time. Projects on computers that are still connecting stay visible rather than briefly disappearing, and projects on network drives no longer slow down the whole list.

### Bug Fixes

- **Messages are no longer sent to Claude twice when the connection is unstable or the computer is busy** (Mac, iPhone, iPad, Mini Program): When the link between your computer and the device running the session was unstable, or that device was under heavy load, a message that had already been delivered could be sent again, and the queue could show the same message twice. Kiteline now waits for a definite delivery result; if none arrives, it first checks whether the message has already entered the conversation or is still queued, does not resend a delivered message, and tells you plainly when delivery cannot be confirmed. Queued messages are no longer mislabelled as "This message did not appear in the conversation", and Resend checks first as well.
- **The first message of a new task is no longer lost** (Mac): after a Claude Code update, a notice may appear when it starts. Previously, the first message of a task started in the background could fail to arrive because of it, leaving only later messages in the session. The message is now sent once the notice closes. If the notice stays open longer, the message appears in the queue above the input box, where you can edit, delete or send it right away, and it is sent automatically as soon as the notice closes. Kiteline also checks that the message actually reached the conversation and resends it once if it did not.
- **Voice messages are no longer sent to Claude repeatedly when the network changes** (Mac, iPhone, iPad): when your phone switches networks (for example, from cellular to Wi-Fi), a hold-to-talk message may be resent automatically. The computer now recognizes it as the same recording and transcribes and sends it only once.
- **Messages sent while Claude is working now appear in the right place** (Mac, iPhone, iPad, Mini Program): until Claude reads a message you sent while it was busy, the message is marked "Queued — Claude will read this after the current step". Once read, it appears after the steps Claude had already finished instead of above them, with the reply right below it.
- **The queue no longer loses or keeps stale images when you send several in a row** (Mac, iPhone, iPad, Mini Program): when Claude is busy and you send several images, the ones still uploading or queued no longer disappear from the queue after the first is delivered. If a message already handed to Claude is still listed, deleting it or sending it now removes the row instead of repeatedly saying "This message has already been sent to Claude". Image-only messages show as "[Image]" while uploading, and pressing Return in an empty input box sends only messages already in the queue, skipping ones still uploading.
- **Updating plugins on a remote computer no longer occasionally shows a "Plugin error"** (Mac): plugins synced to a remote computer now have the new version put in place before the old one is removed, so the plugin still running no longer hits half-deleted files.
- **Confirmation buttons for other agents no longer say "unsupported key" on your phone** (Mac): buttons such as Allow, Allow for this session and Add to allowlist shown for Hermes, Antigravity, the Cursor CLI and others are now passed straight to the matching plugin.
- **Viewing images no longer occasionally crashes the app** (Mac): if the conversation refreshed and had fewer images while the image viewer was open, Kiteline could quit unexpectedly; it now shows "Couldn’t Get Image" instead.
- **Scroll button rows with a regular mouse** (Mac): when a horizontal row—device, project and status filters in the session list, the buttons below the input box—doesn't fit, hover over it and turn the mouse wheel to scroll it sideways, so mice without a horizontal wheel can reach every option. Once the row reaches its end, the wheel scrolls the surrounding list again; trackpad behavior is unchanged.
- **Easier horizontal rows** (Mac): when a row doesn't fit, the side with more content fades out and shows a gently pulsing arrow you can click to page over. Hover over the row to show its scroll bar and a left-right drag pointer, then drag the content or the scroll bar to browse—dragging never triggers a button by accident. After you pick a device, project or status, the selected item scrolls to the middle of the row.
- **Replies being written no longer flicker away** (Mac, iPhone, iPad, Mini Program): when Claude finishes a passage and starts calling tools, the passage stays on screen instead of disappearing and reappearing a few seconds later along with the tool steps.
- **Queued messages no longer vanish from the list early** (Mac, iPhone, iPad, Mini Program): when you send several messages while Claude is busy, they are now handed to Claude one at a time after the current turn, each handled on its own. Messages waiting their turn stay in the queue above the input box, where you can still reorder, edit, or delete them. Previously only the first stayed visible when the turn ended and the rest briefly disappeared.

## 3.49.62（2026-11-28）

### New Features

- **Choose the permission mode, model, and goal when starting a session** (iPhone, iPad, Mini Program): just like in a conversation, the new-session page now has permission mode (Manual, Accept Edits, Plan, Auto), model and thinking level (including Ultracode), and goal buttons below the input box, so you can set them before writing the first message. The session starts with the selected mode and model; with a goal set, it keeps working toward the goal and stops only when it is confirmed as met.

### Improvements

- **Resend a message that didn't show up** (iPhone, iPad, Mini Program): when a message you sent still hasn't appeared in the conversation after a while, a Resend button now appears next to the notice, so you can send it again without retyping it on the computer.
- **Get notified when Codex is waiting for approval** (Mac, iPhone, iPad, Mini Program): with the new Codex desktop app, Codex in VS Code, or terminal Codex running without the background server, your phone now shows "Needs confirmation" and sends a notification when Codex stops for approval, instead of showing "Working" the whole time. Approve in Codex on the computer.
- **Reply to the new Codex in VS Code from your phone** (Mac, iPhone, iPad, Mini Program): sessions in the new Codex for VS Code are no longer view-only. You can reply from your phone; if Codex is busy, your message is sent after the current turn.

### Bug Fixes

- **Closed background Codex sessions no longer linger** (Mac, iPhone, iPad, Mini Program): Codex sessions started from your phone and run in the background on the computer are now marked "Background" and their terminal can be viewed. Closing the session also stops the background Codex, so it no longer stays in the session list or uses the computer's resources.
- **Finished sessions no longer show "Running"** (Mac, iPhone, iPad, Mini Program): in the project list, project details, and session history, each session now shows its actual state: "In progress" while working, "Needs confirmation" when waiting for you, and a gray "Idle" when it is done but still open. Project cards are only labeled when a session is working or waiting, and the "running" count now includes only projects with a session at work. The "In progress" history filter is renamed "Open".
- **Sessions you haven't opened now close on schedule** (Mac, iPhone, iPad): a conversation that was already on screen when the app returned to the foreground, and tabs restored automatically at launch or when switching projects and tab groups, no longer count as "opened", so sessions not opened for 24 hours close on time. They count once you send a message there, click the tab, or open them again.

## 3.49.61（2026-11-28）

### New Features

- **Automatic background updates** (Mac): When a new version is available, Kiteline downloads and installs it in the background, fetching only what has changed—usually just a few MB. Once the computer has been idle for a while, no session is running or waiting for confirmation, and no phone is viewing, Kiteline restarts to finish updating without coming to the front or interrupting ongoing sessions. You can turn this off in Settings → General → Updates; when off, you will be asked before updating.

### Bug Fixes

- **"Confirmation needed" appearing out of nowhere** (Mac, iPhone, iPad): When a session that had not been viewed for a long time was closed automatically while commands were still running in its background, the agent asked to confirm exiting, which showed up on your phone as a "Confirmation needed" card that kept reappearing every few minutes. Sessions with commands still running in the background are no longer closed automatically, and automatic closing no longer retries repeatedly.

## 3.49.60（2026-11-27）

### Improvements

- **Cleaner steps in conversations** (Mac, iPhone, iPad, Windows, Linux, Mini Program): each step an agent takes is one line with an icon, a plain action name (Read, Edit, Run command, Run tests…) and the file or command in a gray tag, followed right away by a check mark when it succeeds or a cross when it fails.
- **Share Stats opens faster** (iPhone, iPad, Mac, Windows, Linux): past days are counted once and kept, and shortly after midnight the computer prepares yesterday's numbers on its own, so opening Share Stats only needs to count today. The page shows your last numbers right away and updates them when counting finishes. Usage reports are faster too.
- **No more waiting when sending files from other apps** (iPhone, iPad): the Send to Session panel shows your last session and project lists right away so you can pick one and send, then refreshes them in the background. When the computer is slow to respond, the loading area no longer covers the options and notes above it.
- **Separate branches no longer clutter the project list** (Mac, iPhone, iPad, Windows, Linux, Mini Program): sessions running in a separate branch are listed under their original project with the branch folder shown beside them. Once a branch is merged, has no uncommitted changes and its sessions have ended, the computer removes its folder automatically; branches with unmerged work are kept.

### Bug Fixes

- **Tapping Subscribe on the Me tab did nothing** (iPhone): tapping "Kiteline Pro · Free · Subscribe" on the Me tab now opens the subscription page.
- **Context usage after compacting** (Mac, iPhone, iPad, Windows, Linux, Mini Program): after you compact the context, the percentage below the input box drops right away to the compacted size instead of keeping the old number, and Context Breakdown shows the total and each part before your next message instead of 0, with the context window size matching the current model.
- **Subscription prices show their currency** (iPhone, iPad): with an Apple Account from another country or region, prices now include the currency (such as JP¥300 or US$1.99) and the paywall notes which currency is used.

## 3.49.59（2026-11-26）

### New Features

- **See each step more clearly** (Mac, iPhone, iPad, Windows, Linux, Mini Program): when the agent edits code, the changed lines now appear right under that step, and when a command fails its last two lines of error output are shown, so you can tell what changed and what went wrong without opening anything.
- **Risky actions are flagged** (Mac, iPhone, iPad, Windows, Linux, Mini Program): deleting files, rewriting Git history, running downloaded scripts, changing databases, admin privileges, pushing, installing software and similar actions are marked on the step and on confirmation cards; open the step to see why it deserves attention.
- **See what's filling your context** (Mac, iPhone, iPad, Windows, Linux, Mini Program): tap the context percentage below the input box to see how much the system prompt, files read, command output, web pages, conversation and more each take up, and which items cost the most. The Compact Context button is there too.
- **Undo changes from a turn onward** (Mac, iPhone, iPad, Windows, Linux, Mini Program): long-press (right-click on a computer) one of your messages and choose "Undo changes from this turn on". Kiteline lists the files it will restore or delete first, then puts the files Claude changed back the way they were; you can restore them again with one tap. Currently supports Claude Code.
- **Agents can use the iOS Simulator and Android Emulator** (Mac, Windows, Linux): when an agent needs a simulator it requests one from Kiteline, and the session shows its live screen; you can take over an Android Emulator directly. Kiteline limits how many run at once based on the computer's memory, queues further requests, and shuts idle ones down so memory doesn't fill up. Adjust the limit under Simulators in Settings.
- **Spot web page errors at a glance** (Mac, iPhone, iPad, Windows, Linux): when the agent's browser hits script errors or failed requests, the browser preview shows the error count; open it to see exactly what went wrong.

### Improvements

- **Attach your latest screenshot when starting a new session** (iPhone, iPad): tapping + in the input bar now shows the screenshot you just took above it; tap it to attach, no need to dig through Photos.

### Fixes

- **Messages sent while Claude is busy no longer stay stuck at the bottom of the conversation** (iPhone, iPad, Mac): if Claude kept working for a long time after receiving the message, reopening the conversation could leave it pinned at the bottom with Claude's later replies above it, as if it had never been sent. It now appears where it was actually delivered.
- **Starting a new session with "Work in a Separate Branch" no longer reports a network interruption or creates duplicates** (Mac, Windows, Linux, iPhone, iPad): when the computer needs to create the branch and open a new window first, it now replies to the phone right away; if the network drops, the phone retries automatically and a single request only ever creates one session.

## 3.49.58（2026-11-25）

### Improvements

- **Easier side bar toggles in the new layout** (Mac): a side bar toggle now sits in the top-right corner of the window, with an icon showing whether the bar is on the left or right; click it to hide or show the bar. Hiding a bar no longer leaves a half-cut round button at the window edge. The project tabs at the top now sit on their own row instead of being crossed by the split-view dividers.
- **Start a new session from the Sessions page in the new layout** (Mac): a New Session button sits below the filters; with a project selected it starts the session in that project, otherwise you pick a project folder first. Switching back to the classic layout has moved to the activity bar on the left, and the switch button in the classic layout's top-right corner is smaller.

### Fixes

- **No more large blank areas when scrolling back in split view** (Mac, iPad): if dragging a divider or the window edge was interrupted, the chat could stay in its "resizing" state and show earlier messages as blank space; it now recovers as soon as the mouse is released.

## 3.49.57 (2026-11-25)

### Improvements

- **The Files column is collapsed by default in the new layout** (Mac, Windows, Linux): click its header or the fold button to expand it, and your choice is remembered; existing users see it collapsed once after updating.
- **Start a new Codex session from your phone** (Mac, Linux): choose Codex when creating a task, type the first message, and Kiteline launches Codex in the background on your computer so you can keep chatting from your phone; finished Codex sessions can also be continued. Windows computers are not supported yet.

### Fixes

- **Images, to-dos and similar no longer land in the wrong session when several sessions share one folder** (Mac, Windows, Linux): when the calling session can't be identified, Kiteline no longer guesses by folder and asks for an explicit session id; command output no longer includes the session name, so one session's content can't appear in another.

## 3.49.56 (2026-11-25)

### New

- **Android app and web version** (Android, phone browsers): Kiteline is now on Android (download from the website) with the same look and features as the iPhone app. Prefer not to install anything? On your computer's Wi-Fi, scan the pairing QR code on the computer with your phone camera to use Kiteline right in the browser. You can also try demo mode in your browser on the website. Everything is free on the same Wi-Fi; remote access for Android and the web version is subscribed in the Kiteline WeChat Mini Program and links to the device automatically.
- **Colleagues can ask to post** (iPhone, iPad, Mac, Windows, Linux, Mini Program): people viewing a shared read-only link can write a message asking to post. It reaches the session on your behalf, marked with who wrote it, only after you tap Allow in the share panel; Deny, or 30 minutes without a decision, discards it. You get a notification for each new request.
- **One-tap pull requests** (iPhone, iPad, Mac, Windows, Linux): choose Create Pull Request in a branch's menu under Code. Kiteline pushes the branch and creates the PR directly when GitHub CLI is installed on the computer, or opens the new pull request page on GitHub, GitLab, Gitee and similar sites. Together with Check Out in New Worktree, several tasks can run side by side on their own branches.
- **More agents over ACP** (Mac, Linux): when starting a new task you can choose Gemini CLI, Goose, GitHub Copilot CLI, Augment or Factory Droid (installed and signed in on the computer). Kiteline runs it in the background, and you can read replies, continue the conversation, approve and interrupt from your phone.

### New

- **New Storage cleanup** (Mac, Windows, Linux, iPhone, iPad): Settings → General → Storage (on iPhone: Settings → Storage on Your Computer on Your Computer) shows how much space image cache, session browser data, images sent from your phone and old test reports take. Caches unused for more than 14 days (choose 7, 14, 30 or 60) are cleaned automatically every day, and you can tap Clean Now at any time. Everything removed can be fetched again from the agent's session records; after session browser data is cleaned, websites need a new sign-in. Agent session records, to-dos, favorites and settings are never touched.

### Improvements

- **Consistent buttons in dialog title bars** (Mac): Cancel, Open, Done, Copy All and the "…" menu in the title bars of dialogs such as Choose Folder, Session Info and Select Text now use the same Liquid Glass buttons as the image viewer, with Open shown in your theme color so it stands out.

### Bug Fixes

- **Crash when opening To-dos, Favorites or Group Chats on macOS 13** (Mac, macOS 12 / 13 edition): On macOS 13, opening the To-dos, Favorites or Group Chats page from the sidebar made Kiteline quit. This is now fixed.
- **Font download prompts at launch on macOS 12 / 13** (Mac, macOS 12 / 13 edition): Each launch showed a system "needs to download the font" prompt for every Chinese font in Appearance that had not been downloaded, and the window only appeared after closing them all. Fonts are now downloaded only when you choose them, and these prompts no longer appear.
- **An unrelated sentence occasionally flashed in the conversation** (iPhone, iPad, Mac, Windows, Linux): With auto-translate on, an old translation could briefly appear at the end of the conversation while a reply was being written, then disappear a second or two later. Replies in progress are now shown as written and translated automatically once complete.
- **Stray symbols in translations** (iPhone, iPad, Mac, Windows, Linux): Translations from MyMemory no longer include stray markup such as `<em>` or `&#39;`.
- **Highlight left behind after dragging a tab** (Mac): If the tab being dragged was closed or switched to another session mid-drag, the floating tab and the drop highlight over the conversation could stay on screen after releasing the mouse. They now always clear when you let go.

## 3.49.55 (2026-11-24)

### Bug Fixes

- **Crash when opening some pages on macOS 12 and 13** (Mac, edition for macOS 12 / 13): Fixed a crash that could occur on macOS 12 and 13 when opening pages and panels such as To-dos, group chats, code, commit details, and the image viewer. The edition for macOS 14 and later is not affected.

## 3.49.54 (2026-11-24)

### New Features

- **Replies appear as they are written** (iPhone, iPad, Mac, Windows, Linux, Mini Program): Claude's reply now shows up in the conversation word by word, in step with the terminal on your computer, instead of appearing only after the whole passage is finished. Applies to Claude Code sessions started after this update.
- **Support for macOS 12, 13 and older Intel Macs**: A new Mac edition for macOS 12 Monterey and macOS 13 Ventura lets Intel Macs from 2015 onward that can only upgrade to macOS 12 or 13 install and use Kiteline (on the download page, choose the Mac download marked "macOS 12 / 13"). On these systems some visual details (such as charts, certain animations, and layout touches) are simplified; all features work the same. The edition for macOS 14 and later is unchanged.

### Improvements

- Kiteline's process now appears as Kiteline in Activity Monitor and other system tools.

## 3.49.53 (2026-11-24)

### Bug Fixes

- Fixed the session list getting reshuffled by messages between sessions: exchanges between sessions (such as a notice sent to several sessions at once) no longer update a session's last-activity time or appear in the list's message preview, so the list's times, order, and previews reflect only the conversations you take part in.
- Fixed the project filter disappearing and the filter bar collapsing right after you choose a device in the session filters: after choosing a device you can go on to choose a project, and the bar collapses once a project is chosen. The project filter also stays visible when that device has only one project.

## 3.49.52 (2026-11-23)

### New Features

- **Send messages to the new Codex desktop app from your phone**: Starting with version 26.11, the Codex desktop app no longer supports the way Kiteline used to operate its sessions, so they were view-only on your phone. You can now reply from your phone to sessions in the new Codex desktop app, and to Codex sessions running in the terminal with --no-daemon. Messages are sent right away when Codex is idle, or queued and sent when the current turn ends; after you interrupt Codex, they're sent once you resume or send another message there. The session needs to have been opened in Codex; approvals, answering questions, and interrupting still happen in Codex.

## 3.49.51 (2026-11-23)

### Fixes

- Editing a queued message now focuses the input automatically; Return saves (Option+Return for a new line).
- If you switch projects while a new session is being sent, the new session now attaches to its original tab instead of appearing in the project you switched to.
- The session picker for a split now lists only the selected project's sessions, without session groups.

### Fixes

- Editing a queued message now focuses the input automatically; Return saves (Option+Return for a new line).
- If you switch projects while a new session is being sent, the new session now attaches to its original tab instead of appearing in the project you switched to.
- The session picker for a split now lists only the selected project's sessions, without session groups.

## 3.49.50 (2026-11-23)

### Improvements

- **Redesigned data flow board**: the camera now moves between close-ups, a full overview and an angled view, with motion blur during transitions. The card being worked on lights up and its connections glow in color; an operation in progress keeps its path lit and flowing until the result comes back. The four gauges at the bottom are redesigned and scroll in real time with each call.
- The buttons at the top of the image viewer now share one style: Done uses the same rounded glass look as the zoom and copy buttons, and each button group has even spacing on all sides so it no longer looks cramped.

### Bug Fixes

- Fixed sessions from newer versions of Codex (0.166 and later) showing only your own messages, without Codex's replies, the commands it ran or its reasoning.
- Fixed sessions from the new Codex desktop app (26.11 and later), and Codex terminal sessions running without the background server, not appearing in the list. The new Codex desktop app no longer lets other apps operate its sessions, so these sessions are now shown view-only: you can follow their status and full conversation, and reply in Codex.
- Fixed messages that DeepSeek Harness sessions sent in session groups, and images, pages and to-dos they sent to your phone, not being delivered.
- Fixed the data flow board freezing with blank gauges after switching layouts in the new interface.
- Fixed the left sidebar changing width in the new interface when entering or leaving the data flow board or World, opening a project, or resizing the window. The width you set now stays the same.
- Fixed the left sidebar not collapsing on the data flow board and in World in the new interface.

## 3.49.49 (2026-11-22)

### New Features

- **Send content from other apps straight to an agent**: Kiteline now appears in the system Share menu, including WeChat’s “Forward to Other Apps → Choose an App on This Computer”, Finder’s Share and browser share menus. Send files, images, text and links to an existing session, or start a new session and choose the project and agent (Claude Code or another agent), or schedule it. Files are copied to the computer running the session, and the agent reads them from there.

### Improvements

- **New-session tabs now work like regular sessions**: the input box matches the session page, and screenshots pasted with ⌘V appear right above it. Below the input box you get the same permission mode (such as Auto), model and thinking level, goal and terminal controls. The chosen permission mode and model take effect as soon as the session starts; if you set a goal, it is set first and then your message is sent. You can open a terminal before sending, and it stays with the session once the session starts.

### Bug Fixes

- Fixed sessions without a title (for example, ones whose first message came from another session) not closing in VS Code. Closing such a session now gives it a title first, then closes its tab.

## 3.49.48 (2026-11-22)

### Bug Fixes

- Fixed messages sent to a past session starting a brand-new session instead of continuing the original one when the computer had a VS Code window open on a parent folder of the project; the project's own window is now opened and the original conversation continues.

## 3.49.47 (2026-11-22)

### Bug Fixes

- Fixed the flashing border shown when clicking an already-open session extending past the session panel to the top of the window; the tab and the conversation below it now flash together as a single outline.

## 3.49.46 (2026-11-22)

### Improvements

- **Easier to spot an already-open session**: Clicking a session in the list that is already open in a tab now flashes the border of its whole panel in the accent color, not just the tab, so you can see right away where it is.
- **Project tabs keep their order and switch instantly**: Project tabs at the top no longer reorder by recent activity; newly opened projects go to the end. Clicking a tab moves the highlight immediately with a short slide, and clicks are no longer missed.
- **New session page fits narrow split panes**: When the panel is narrow, the project, computer and agent pickers stack vertically and the input hint wraps to the available width instead of being cut off.

## 3.49.45 (2026-11-22)

### Improvements

- **Jump back to the bottom of a conversation in one tap** (computer): when you scroll up to read earlier messages, a “Back to Bottom” button now appears even if no new messages have arrived. Tap it to return to the latest message; new content then keeps scrolling into view automatically.
- **Reply by voice in AR mode's floating windows**: a microphone button now sits to the left of the input box. Switch to it, then hold “Hold to Talk” and speak; when you let go, your words are turned into text and sent to that session. Tap again to switch back to the keyboard.

### Bug Fixes

- Fixed the New Session tab not accepting pasted images: like New Task, it now lets you paste a screenshot with ⌘V, drop in images, or choose files, and the images are sent along with your message.
- Fixed nothing happening when choosing Session Info, Permission Mode, and similar items from the right-click menu of a session that isn't open; the session now opens first.
- Fixed the scroll bar covering the button labels when scrolling the row of buttons below the input box; it is now a thin bar shown below the buttons.
- Fixed some projects in the project list always showing “Timed out reading Git status”: when reading is slow, it now finishes in the background and shows correctly on the next refresh.

## 3.49.44 (2026-11-22)

### Improvements

- **Consistent button style**: Every button now shares one look — a light fill with a border darker than the fill, lit up in the accent color when selected or primary, with the same corner radius, height, padding and spacing, following VS Code. In the Git panel, Pull and Push show text only, with pending counts as badges; the More button and the commit row match the other buttons in height, and the commit message box no longer shows a double border.
- **AR Mode opens in the app window by default**: Instead of covering the whole screen, AR Mode now appears where your app window was, at the same size. Drag the top edge to move it and the edges to resize it, and press M or ⌃⌘F, or double-click the top edge, to switch to full screen. When you leave, the main window returns to where the AR window was.
- **Reply right in AR Mode's floating windows**: Each floating session window now looks like the regular session page (your messages, replies, tool calls, and times), with an input box at the bottom plus the model and context usage. Hover over a window and it moves up close and enlarges; click it and it stays that way with the cursor in the input box. Click an image to view it full size; press Esc or click empty space to deselect it.
- **Sessions in AR Mode have depth**: The session with the most recent activity is closest to you, and older sessions sit progressively further back, smaller and fainter. When a session has new activity, it slowly moves forward.
- **Choose a background in AR Mode**: Besides Transparent (your desktop shows through), you can choose Space, Sky, Sea, Forest, or Aurora, slowly moving backgrounds that loop seamlessly and turn with the view. You can also use your own video (it loops) or an image. Choose one under Background in the sidebar, or press B to cycle through them.
- **WASD works in AR Mode with a Chinese input method**: Previously, with a Chinese input method active, pressing WASD started typing pinyin and showed candidates instead of moving. Now, whenever the cursor isn't in an input box, these keys move and control the view directly.
- **Smoother AR Mode and more noticeable alerts**: Drawing work while the view moves has been reduced, and windows with new messages or waiting for approval now shake quickly for about a second, then again a few seconds later.
- **Close confirmation appears next to the button**: When you click “×” on a session card in the session list, the confirmation now appears right beside the button instead of in the middle of the screen.
- **Collapse the sidebar like VS Code** (new layout): The project list and the sessions below it each take half the height; drag the divider and the position is remembered across project switches and restarts. Click the “Projects” or “Sessions” title to collapse that section into a title bar at the bottom while the other fills the column. A project's “Recent Sessions” can be collapsed too and is collapsed by default. The file sidebar has a collapse button on the edge next to the tabs; once collapsed it leaves a narrow strip you can click to expand it again.
- **Counts shown as badges, full button text**: Counts on the session and project filter buttons now appear as badges at the top-right corner, and the button text is no longer cut off.
- **Drag horizontal rows with the mouse**: Rows that scroll sideways, such as the filter buttons and the buttons below the input box, now show a thin scroll bar when you scroll or move the pointer near them, so you can drag it to see more. It stays hidden otherwise and never takes up space or covers the buttons.
- **Today and Usage open in a window** (new layout): Click “Today” or “Usage” in the icon column on the left to open a window you can move and resize, instead of taking over the tab area. Session History no longer has its own entry; each project's “Recent Sessions” shows it instead. The classic layout is unchanged.
- **Today and Usage open instantly**: They show the last results right away and update in the background, so you no longer wait for a fresh summary each time.
- **A collapsed file sidebar takes no space** (new layout): Once collapsed it gives up its width entirely, leaving only a round button on the divider that turns into an expand arrow on hover; click it to expand.
- **Favorites show in full**: Favorites in the sidebar are no longer cut to a single line; the full content and source are shown, and the favorite you opened is clearly highlighted. Each favorite shows its full date and time at the top left and an edit button at the top right; click it to jump back to the original message.
- **Consistent margins on the session page**: The conversation, the input box, and the bars above it now share the same side margins, leaving more room for content.
- **Project list shows right after a restart**: The project list and each project's recent sessions show what was there last time and then update in the background, instead of spinning for a long time or showing “No projects”.
- **Project tabs sorted by recent activity** (new layout): The project tabs at the top of the window are now sorted by recent activity, with the most recently active project first.
- **Click a project to switch to it** (new layout): Clicking a project in the project list on the left now highlights it in the list and switches the sessions below to that project, instead of opening a separate project page.
- **No empty strip above middle sidebars** (new layout): A file sidebar or session list placed between two columns now starts at the top of the window, without an empty strip above it.

- **A guide to the new layout**: The classic layout now points out that the new layout is available to try. The first time you open the new layout, a short guide shows where sessions, projects, Open Project, to-dos, favorites, Today, and usage are; you can skip it at any time.
- **Projects grouped into Active and Other** (new layout): The filter buttons at the top are gone. Like the session list, projects are shown in two groups, with the Open Project button next to Active. The project tabs at the top of the window only show projects you have opened.
- **Clearer selection**: Selected items in the icon column, project tabs, and file tabs are now highlighted as a whole in the accent color instead of with a thin line.
- **Handier buttons by the input box**: The button to the right of the input box now shows and hides quick replies, and while quick replies are shown, the row of buttons below wraps so every button is fully visible. Done and Cancel at the top right of windows now match the other buttons, and hover tips appear right next to the button.

### Bug Fixes

- Fixed sessions that hadn't been used in a long time still showing new messages: installing an update, Claude Code compacting the context while idle, and changing the thinking level are no longer treated as new messages, and projects without new conversations no longer show a newer last-activity time in the project list.
- Fixed the order of a project's Running sessions in the new layout: they are now sorted by most recent activity, newest first.
- Fixed some sessions opening to a blank page with the message “The data couldn't be read because it isn't in the correct format.”
- Fixed a project's “Recent Sessions” often being empty in the new layout.
- Fixed the Files, Git, and other buttons at the top of the file sidebar not responding while the new layout showed a full page such as Session History or Usage, along with the page title overlapping the left sidebar and the layout switch button at the top right being squeezed.
- Fixed a large empty area at the top of the left sidebar after switching from the classic layout to the new layout.

## 3.49.43 (2026-11-21)

### New Features

- **AR Mode**: Click the “AR” button next to Flow at the top of the sidebar (or press ⇧⌘A) and the interface becomes transparent, leaving your desktop in view. Every session, along with any browser an agent is using, becomes a floating window, neatly arranged by project on a curved wall in front of you. Move with WASD, rise and descend with Q/E, drag empty space to turn, and scroll to move forward or back. Hover over a window and it moves up close and enlarges, then returns when the pointer leaves; click it and the view glides up to it and expands the full conversation so you can reply or approve right there. Windows with new messages or waiting for approval shake periodically, windows behind you are marked at the edge of the screen, and Tab takes you to each in turn. The sidebar collapses into a glass ball in the top-left corner that expands when you hover over it. You can also switch between Arc, Surround, and Flat layouts, turn on “Follow” to bring windows with new messages in front of you automatically, or turn on “Click-Through” to keep the windows on top while clicks on empty space go straight to your desktop and other apps.
- **A new layout you can switch to at any time**: A “New Layout” button now sits at the top right of the window. The new layout puts Sessions, Projects, To-Dos, and Favorites in a column of icons at the far left; click one to show it in the column beside it while your sessions on the right stay as they are. A status bar at the bottom of the window shows connected sources and phones, the CPU and memory Kiteline itself is using, the number of sessions, today's usage, and each computer's plan limits. The existing layout is unchanged and remains the default; click “Classic Layout” at the top right to switch back.
- **A flexible layout like VS Code** (new layout): After you choose a project under Projects, the sidebar lists its sessions at the top and its files below, with icons at the top to switch between Files, Git, Branches, and Commit History. The project's usage today and its cost over the last 7 days are shown as well. Click a session or a file to open it as a tab in the center area. Session tabs and file tabs can be mixed and split side by side or top and bottom, with no limit on the number of columns. A modified file tab shows “●”, and you are asked to save before closing it. Click the project name to switch straight to another project.
- **One project on several computers appears once** (new layout): When the same project folder is mounted on two computers, it appears as a single project. Each session shows which computer it belongs to, usage is combined, and you can choose which computer's files and Git to view.
- **Open Project** (new layout): Click “Open” under Projects, choose a computer and a project folder, then pick the agent to use. A session opens right away, with no need to write a task first.
- **Switch tabs by project** (new layout): All your projects are listed along the top of the window; click one to switch to it. Each project keeps its own set of open tabs and splits, and switching projects swaps the whole center area to that project's tabs, so sessions from one project no longer show up under another. Opening another project's session from the list also switches to that project. Click “×” to remove a project you don't need from the top; it comes back when you open that project again.
- **Start a new session in a tab** (new layout): Click “+” next to the tabs, and “New Session” now appears at the top. It fills in the computer, project folder, and agent from the project you are viewing (you can change them in the tab). Write the first message right in the tab, and once it is sent the tab becomes the new session, just like opening a new chat tab in VS Code. The “New Session” button in a project's session list works the same way.
- **Arrange the layout freely** (new layout): The first time you switch to the new layout, a layout window opens. The four areas (navigation, session list, file sidebar, and tabs) can all be dragged and combined side by side or top to bottom, and the status bar can go at the top or bottom of the window. Check “Don't ask again” to stop it from opening; you can open it later from “Layout” in the status bar or from the icon column on the left.
- **Color themes modeled on VS Code**: In Settings → Appearance, or from “Theme” in the new layout's status bar, choose from 13 color themes including Dark Modern, Light Modern, Dark+, Light+, Monokai, and Solarized. The sidebar, tabs, conversation area, and status bar change color together, and the window switches between dark and light to match. The default still follows the system.
- **Favorites can be edited**: If the text of a favorite is wrong or needs an addition, click the edit button below it (or right-click and choose “Edit”) to change it. Only the copy saved in Favorites changes; the original conversation and images are not affected.
- **Save Tokens**: Settings now has a “Save Tokens” group. Both options are off by default and currently apply to Claude Code only. “Shrink Images Before the Agent Reads Them”: large images the agent reads are shrunk to 1280 pixels on the long side before they reach the model, and reading the same image again returns the original; for a 2000×1333 screenshot, this cuts the tokens it takes by about 60%. It takes effect in new sessions, and Settings shows how many images were shrunk and how many tokens were saved. “Auto-Compact Context”: choose to compact the context automatically when it reaches 200K, 300K, or 400K tokens, so less is re-read on every request. Both run on your computer without any network access.
- **Scheduled tasks can repeat by the hour**: When you create a scheduled task, you can now choose “Hourly”, for example every 2 hours from 9:00 to 23:00, with an interval of 1 to 12 hours. Each run starts a new session, so sessions don't keep growing and fewer tokens are used. You can create them on Mac, Windows, Linux, and iPhone.

### Improvements

- **Switching the model or thinking level happens right away**: Previously, switching while Claude was working queued a message that ran only when the turn ended. Switching no longer uses the message queue: a new model takes effect from Claude's next request, and a new thinking level takes effect after the current turn. This applies to sessions started after the computer is updated.
- **A cleaner sidebar in the new layout**: The icon column on the left now looks like the one in VS Code, showing only icons with names on hover. Projects are marked with a folder icon; when a session is working, its folder and agent icon light up in the accent color, and they turn orange when a session is waiting for confirmation. Session titles are no longer bold and are slightly smaller, so more sessions fit on screen, and idle sessions no longer show “Idle”. Margins, spacing, and font sizes in every column now follow one set of rules, so content lines up on both sides.
- **New tasks started from a project have the project selected**: When you start a new task from a project, the computer and project are already selected in the panel that opens.
- **To-dos can be edited directly**: Each to-do now has an edit button on the right. Previously “Modify” was available only from the right-click menu.
- **More complete plan limits**: When an account has only a weekly limit, its bar no longer takes up half a row. When a computer reports a separate weekly limit for a specific model, it is shown as well.
- **The project list appears right away when you start a new task**: Projects and devices rarely change, so the computer now remembers each device's project list and refreshes it in the background. When you open New Task on your phone or computer, the last list is shown first and then replaced with the latest one, so you no longer wait for it to load every time.
- **New tasks now open a new session page** (iPhone, iPad): Tapping New Session or New Task no longer opens a panel; instead, a new session page opens, just like opening a session. When you start from a project, a session, or a to-do, the computer and project are already set and shown in the middle of the page, so there is nothing to choose; when you start from the session list, you choose the computer and project in the middle of the page. At the bottom is the same input bar as in a session: type, hold to talk, or attach images, then tap Send to start with your first message, and Kiteline switches to the new session as soon as it appears. You can also pick the agent, schedule the task, or work on a separate branch from the page.
- **Open sessions are marked**: When a session is already open in a tab, a small icon appears after its title in the list on the left. Clicking it again no longer opens it a second time; Kiteline switches to that tab and flashes its border in the accent color so you can find it.
- **File names in messages are easier to open**: When a reply mentions only a file name without a full path, tapping it now searches the session’s project for that file and opens it. If it can’t be found, the message says which computer and folder were searched.

### Bug Fixes

- **Fixed the app quitting after clicking “Original Message”**: Clicking “Original Message” in To-Dos or Favorites to jump to a session that was not open yet could make the app quit. This is fixed.
- **Fixed messages occasionally not sending on the local network**: When a message hit a brief network problem while sending, it used to stay at “Offline. Will send when connected.” until you deleted it and sent it again. Kiteline now retries automatically until the message is sent.
- **Fixed messages disappearing after sending on an unstable network**: When the network recovered and the conversation reloaded, a message that had not been delivered yet could be mistaken for a delivered one, removed from the conversation and never sent. It is now kept and sent.
- **Queued messages are no longer sent while you are editing them**: While you edit a message in the queue, that message and the ones after it are held back, and are sent after you save or cancel. Previously the original text could be sent to Claude while you were still editing.
- **Messages sent while Claude is busy go straight to the queue**: Previously such a message appeared in the conversation first and then jumped back to the queue.

## 3.49.42 (2026-11-20)

### Bug Fixes

- **Queued messages are no longer lost**: Messages you send while Claude is working wait in a queue. If you stopped Claude's current work on the computer, the queue used to be cleared without the messages reaching Claude. They now stay in the queue and are sent in order after your next message on the computer, once Claude finishes that turn; you can also send any of them right away from your phone. Messages you send from your phone right after stopping are now delivered as well, and queued messages that have not been sent yet are kept when the session is reopened.
- **Press Return in an empty input box on the computer to send a queued message**: As on the phone, pressing Return with nothing in the input box sends the first queued message to Claude right away; press it again to send the next one.
- **Tapping “Reconnect” repeatedly no longer creates duplicate connections**: When the connection to another computer dropped, tapping “Reconnect Now” on the phone several times could open multiple connections at once and leave duplicate background processes running on that computer, using a lot of memory. Kiteline now keeps only one connection to each computer.

## 3.49.41 (2026-11-20)

### New Features

- **Close a project's VS Code window once all its sessions run in the background**: After you move a session from VS Code to the background, Kiteline closes the project's VS Code window if no session is running in it anymore, reducing the memory VS Code uses. When you start or resume a session in the background, the project's window is also closed if it is minimized and has no running sessions. A window is left open if another session is still running in it, it has unsaved changes, or you are using it in the foreground. To view the code, choose “Open in VS Code” from the session at any time. You can turn this off in Settings → Sources, where you can also close every VS Code window that has no running sessions at once. On iPhone, iPad and the WeChat Mini Program, go to Settings → Run Claude Code in the Background to turn this on or off, see which VS Code windows on your computer have no running sessions, and close them all at once.

### Improvements

- **The in-session browser now stands apart from the conversation**: The enlarged browser panel is styled like a browser — the toolbar and action list sit one level above the conversation background, the page area is a dark canvas, the top bar has Back, Forward, Reload and an address field, and the panel has a clear border and shadow, so it no longer blends into the conversation.
- **Three browser view sizes** (iPhone, iPad, WeChat Mini Program): The enlarged view now has just three sizes — Half Screen, Full Screen and Floating Window — shown as three icons at the right of the top bar; tap one to switch. In the Mini Program, turn the phone sideways in Full Screen to show only the page.
- **Taking over now switches to Full Screen** (iPhone, iPad, WeChat Mini Program): Tapping Take Over enlarges the view to Full Screen so it is easier to tap things on the page; switch back to Half Screen whenever you want to watch the conversation while you work — control is not interrupted.
- **Full Screen follows the phone's rotation** (iPhone): While viewing a page in Full Screen, turn the phone sideways and the interface rotates to landscape, then back when you turn it upright — no need to tap the rotate button.
- **Easier typing while controlling the browser** (iPhone): After taking over, the text field has its own row, with Backspace, Tab, Return and page keys on the row below.

### Bug Fixes

- **Fixed messages sent from your phone while Claude is busy being treated as plugin notes instead of your own words**: Newer versions of Claude Code mark such mid-turn messages as not coming from the user, so Claude would ask you to confirm again. Background sessions now receive the message as if you typed it in the terminal, and Claude reads it before its next step; other sessions send it as your message once the current turn finishes.
- **Fixed the status bar staying visible when the browser is in Full Screen** (iPhone, iPad).
- **Fixed VoiceOver double-tap collapsing the browser mini view** (iPhone, iPad): It now enlarges the view, the same as a tap.
- **Fixed the half-screen view freezing briefly after returning from Full Screen** (WeChat Mini Program).
- **Fixed Overview cards blending into the page background** (iPhone, iPad, WeChat Mini Program): In Light appearance, cards such as Today’s Usage and Today's Stats now use a white background, clearly set apart from the page. The New Task and file preview pages in the WeChat Mini Program are adjusted the same way.
- **Fixed one task stage still showing in Chinese in Demo Mode when the interface is in English** (iPhone, iPad).
- **Fixed session group tabs being limited to the width of the first column** (Mac): The session group tabs at the top of the window now span the entire title bar and are no longer cut off when the first column is narrow. When there are too many groups to fit in one row, you can scroll sideways, and the row scrolls to the group currently shown.
- **Fixed scrolling in the terminal of long-running sessions** (iPhone, iPad, WeChat Mini Program): After a Claude Code session had been running for a while, swiping up or down with two fingers in its terminal did nothing. Scrolling now works as expected; on an iPad with a trackpad or mouse connected, a two-finger trackpad swipe or the scroll wheel works too.
- **Fixed the keyboard closing right after it appeared in the terminal in portrait** (iPad): Tapping the terminal in portrait brought up the keyboard, which then closed immediately, and a blank strip remained below the input bar after the terminal was collapsed. The keyboard now stays up, and the input bar returns to the bottom of the screen once the terminal is collapsed.

## 3.49.40 (2026-11-16)

### New Features

- **Watch the web pages your agent is working on, and take over at any time**: When an agent works with web pages (checking how a page looks, testing a feature, filling in forms, signing in to a dashboard, and so on), it now uses a browser provided by Kiteline, and a small live view appears in the top-right corner of the session showing the page the agent is working on and the command it just ran. You can drag the live view anywhere so it doesn't cover the conversation. Tap it to enlarge it to half the session, the whole session, the whole app, or full screen; when enlarged, the live page is on the left and the agent's full list of actions is on the right. When a step needs you, such as signing in, a verification code, or a slider puzzle, the agent asks you to take over and you get a notification; you can click, drag, and type directly on the page, then hand it back so the agent can continue. By default, the browser runs on the computer you're using, including for sessions on remote servers, so sign-ins stay on your own computer; you can change this in Settings > Agent Browser to run the browser on the computer where the agent runs instead. The browser opens the first time an agent needs it and closes automatically after being idle, and the number of browsers open at once is adjusted to the available memory, so it doesn't hold on to memory; you can also set the maximum number and the idle time in Settings. The agent's work in the browser is recorded, and you can replay it right above Agent Actions in the enlarged view, at higher speed or with long waits skipped, with the command being run shown alongside; only the parts of the screen that change are saved, so recordings take very little space, are kept for 3 days, and can be turned off in Settings.
- **Restart sessions, one or many at once**: You can restart a session from its "…" menu, or select several or all sessions to restart together. The conversation is kept, and the agent reloads its settings and skills (for example, to start using the new browser feature). Sessions that are working or waiting for you aren't interrupted; they restart automatically after the current turn. Sessions that were in VS Code continue in VS Code, and sessions running in the background stay in the background.
- **Agents now run terminal commands in the session's terminal instead of opening Terminal windows on your desktop**: When an agent needs to run something in a terminal (for example, signing and packaging that requires the login keychain, or a long task you may want to watch), the command now opens in a new tab in the terminal panel of the session that started it. You can follow the live output, type and interrupt it from your phone or computer, and when the command finishes, its terminal exits and the tab closes automatically, so nothing is left using resources. No more Terminal windows popping up on your desktop with no indication of which session opened them. If the session is on one computer and the command needs to run on another, it still appears under the session that started it.
- **Terminals now show which device they run on**: Every terminal tab now shows the name of the device it runs on (for example, "Mac Studio · zsh"), and a line below the tabs shows the device along with the folder or the running command and its status, so it's easy to tell computers apart. Like VS Code, the terminal panel shows the terminal on the left and the list of terminals on the right. Drag the divider to resize the list or double-click it to restore the default width; when narrow, the list shows icons only. The list is hidden when only one terminal is open. You can drag terminals in the list to reorder them, and right-click to rename a terminal, change its color, or split it so two terminals appear side by side. On iPhone and iPad, swiping up or down with two fingers scrolls through earlier terminal output, and dragging with one finger no longer selects text; tapping works like a mouse click, and touching and holding selects text. A short gesture guide appears when you open the terminal, and you can choose not to show it again. Terminal text whose color is too close to the background, such as gray line numbers and hints in the light appearance, is now automatically darkened so it stays readable. The main terminal of a session running in the background, where Claude itself runs, no longer shows a close button, so it can't be mistaken for a way to quit Claude.

### Improvements

- **Smoother window and divider dragging with multiple columns**: With several conversation columns open, especially long ones, dragging the window edge or the divider between columns used to stutter badly, taking half a second to a second per frame with five long conversations. Now, as in Xcode, conversation content keeps its current layout while you drag (temporarily leaving space on the right when widening, or clipping the right side when narrowing) and is re-laid out for the new width once you let go, so dragging keeps up with your pointer.
- **Keep Screen On** (iPhone, iPad): the screen no longer auto-locks while Kiteline is on screen, so it stays on while you follow an agent's progress or listen to replies being read aloud. Auto-lock resumes as soon as you switch to another app or go to the Home Screen. Turn it off under Settings > Appearance > Keep Screen On.
- **Session list shows which session is being read aloud** (iPhone, iPad, WeChat Mini Program): with "Read New Replies Aloud" on, sound waves ripple out from the avatar of the session currently being read, a speaker badge appears on the avatar, and the preview is marked "Reading aloud", so you can tell which session you are hearing while on the list. Tap the speaker badge to stop. The read-aloud button at the top of a conversation now lights up only when that conversation is being read.
- **Pages and dialogs now show skeleton screens while data is loading**: The first time you open session history, projects, Today, usage, to-dos, favorites, session groups, an ended session, or pages and dialogs such as files, changes, code and settings, Kiteline shows a placeholder outline that matches the page layout (lists, cards, stat tiles, charts, chat bubbles) with a light sweeping across it while data is read from your computers, instead of a blank page that looks like something went wrong. When the data arrives, the content fades in smoothly. If your session history is genuinely empty, the page now says so and lets you reload it.

### Bug Fixes

- **Fixed new tasks from your phone sometimes being filled in but not sent**: When you started a task in a project on a remote server that was busy (for example, another session in the same VS Code window was running a long operation), the new Claude Code session could take more than a minute to load, but Kiteline stopped waiting after 45 seconds. The text stayed in the input box until someone pressed Return on the computer, and the session didn't appear on your phone. Kiteline now waits up to 2 minutes for projects on remote servers and up to 1 minute for local projects, then submits automatically once the session has loaded.
- **Fixed Kiteline occasionally being closed by the system in the background** (iPhone, iPad): When a notification woke Kiteline in the background, checking whether Chinese fonts had been downloaded could sometimes take too long, causing the system to force-quit the app. This check now runs in the background and no longer affects startup.

## 3.49.39 (2026-11-16)

### New Features

- **Connect your phone to several computers at once** (iPhone, iPad): Add other computers running Kiteline in Settings → Kiteline Devices. Your phone connects to each computer directly, and sessions from all of them appear together in one list, ready to view, reply to and approve, without linking the computers to each other first. With a subscription, you can also add and use these computers through Remote Access when you are not on the same network (Remote Access must be turned on on that computer). On the free plan, your phone must be on the same network as the computer to add it. The computer must be updated to the latest version.
- **Device aliases** (Mac, iPhone, iPad): Tap Device Alias in a device's details to give it a name. The alias is saved on the computer the device belongs to, so it appears the same on your phone, your computers and the mini program. Renaming a device that belongs to another Kiteline computer updates it on that computer too.

### Bug Fixes

- **Fixed Kiteline sometimes failing to open after the computer restarts**: Kiteline keeps a record file to prevent two copies from running at once. After a restart, if the process ID in that record happened to be taken by another system program, Kiteline mistook it for an already running copy and quit right after opening. Kiteline now confirms the process really is Kiteline before giving up.
- **Fixed ended sessions appearing, and sessions failing to move to the background, after a restart**: Session records left behind by a restart or a forced quit could be mistaken for running sessions when their process IDs were reused by other programs, so ended sessions showed up in the list, or moving a session to the background reported that it was still open in VS Code. Kiteline now checks each process's start time and no longer misjudges these records.

## 3.49.38 (2026-11-16)

### Improvements

- **Claude Code's "Trust this folder?" prompt is now handled for you**: Newer versions of the Claude Code extension ask whether to trust the project folder before a session opens, and nothing continues until someone answers, so it could stay stuck while you're away from the computer. If you have used Claude Code in that folder before, or you just started a task or opened a session there from your phone, Kiteline now answers "Trust" for you. Folders you have never used are still left for you to decide, and you'll get a reminder.
- **When Claude Code can't run in the background, the session page now explains why and what to do**: With background running turned on, if Claude Code can't start in the background on a computer (for example, its command line hasn't finished first-time setup, it can't reach Claude, Kiteline isn't allowed to read the project folder, or the project folder can't be found), Kiteline opens the session in VS Code instead. Previously this was only mentioned briefly after sending and was easy to miss. Now the top of that session's page shows the cause and how to fix it; once it's fixed, tap Retry to move the session to the background. The background running panel for that computer in Settings also shows the most recent cause.

## 3.49.37 (2026-11-14)

### New Features

- **Groups and sessions are now in one list** (iPhone, WeChat Mini Program): The separate Sessions and Groups tabs are gone. Groups are sorted together with sessions using the current sort order; when grouping by device or project, groups appear as their own section at the top. Long-press New Session to create a group, or long-press a session and choose to start a group.

### Improvements

- Icon buttons on the session tab bar (Mark, Files, Changes, Tests, Open in VS Code, split, More, Close Tab) now show their name and description when you hover over them.

### Bug Fixes

- Fixed an issue where clicking a test run in the Test Report showed its details in the main window with no way back. Details now open inside the Test Report window, and Back returns to the list.
- **Slash commands sent while Claude is busy now appear in the queue**: Commands such as /effort or /model sent from your phone while a session is working only run after Claude Code finishes the current turn. Previously they stayed at the bottom of the conversation as "Sending", with Claude's new replies appearing above them; they are now listed above the input box with your queued messages, marked "Runs after this turn", and can be reordered, edited, deleted or sent right away.
- **Fixed the first message sometimes staying in the input box when resuming a very long session**: When a session with a large history is resumed in the background, Claude Code may still be loading it and the first message could be typed without being sent. Kiteline now checks that it was sent and submits it again if not.
- **Fixed an occasional crash when quitting Kiteline** (Mac).
- **Sessions no longer fail to connect after an update or reinstall** (Mac): Kiteline occasionally started before the installation had finished, after which no local or remote sessions could connect until you quit and reopened it. It now reconnects automatically.
- Fixed an issue where switching models from your phone could leave the session on the computer stuck on a confirmation prompt.

## 3.49.36 (2026-11-14)

### New Features

- **Choose other agents for new tasks and let Kiteline run them in the background** (projects on Mac and Linux computers): Besides Claude Code, you can pick Kimi Code, Grok Build, Hermes, Muse Code, Antigravity CLI, CodeBuddy Code, Qwen Code, pi or trae-agent if they're installed on the computer. Kiteline runs them in the background, so you can reply, approve and interrupt from your phone without starting them in tmux. You can also continue their finished sessions by sending a message (except trae-agent).
- **WorkBuddy desktop support**: while WorkBuddy is open, its recent tasks appear in the session list with their progress and full conversation. On a Mac you can also send messages to them from your phone and choose WorkBuddy when creating a task (Kiteline briefly brings WorkBuddy to the front to fill in and send it).
- **Projects on this computer can now run Claude Code in the background**: New tasks and resumed sessions no longer open VS Code. Kiteline runs Claude Code in the background instead; sending messages and approving never switch the front window and still work while the computer is locked, and VS Code uses less memory. When you want to look at the code, click “Open in VS Code” on the session’s tab bar to continue there. This is on by default; you can turn it off, or check the outbound IP, in Settings → Sources. If a background start is not possible (for example, Claude Code has not been set up in the terminal yet, or the system has not allowed Kiteline to access the project’s folder), the session opens in VS Code as before and the reason is shown. Remote computers are still turned on one by one after checking their outbound IP.
- **The iPhone home screen now uses a tab bar** (iPhone): The home screen shows only your sessions; projects, to-dos, usage and highlights, and settings move to the Projects, To-dos, Overview and Me tabs at the bottom. The Sessions page keeps only Search and New Session at the top, with the Sessions and Groups tabs pinned below the title bar. Sessions with new messages or pending approvals show a small dot next to the avatar instead of a number. The tab bar shrinks into a round button at the bottom left as you scroll down and expands as soon as you scroll back. Session groups are no longer shown on iPhone (unchanged on iPad and computers).
- **Home Screen widgets** (iPhone, iPad): Two new widgets, Sessions and Plan & Usage, show the status of recent sessions, your plan limits and today's token usage on the Home Screen or Lock Screen, and refresh when notifications arrive. You can also place them on your Mac desktop (macOS 14 or later).

### Improvements

- **Press Return with an empty input box to send the first queued message**: When Claude is busy and messages are queued, pressing Return (or Send on the keyboard) with an empty input box sends the message at the front of the queue right away, while the rest stay queued; press again to send the next one. With nothing queued, empty messages are not sent; messages that contain only images or files can still be sent. “Send now” likewise sends only that one message right away.
- **Fable 5.2 is now in the model list**, and the list updates itself with Claude Code: once you've used a new model in VS Code or the terminal, it appears in the model list on every device. The older model a session is currently using is still shown.
- **Lower CPU and memory use** (Mac): Kiteline no longer keeps using noticeable CPU while sessions are working, and no longer redraws the whole window repeatedly when a session group is open or computer load is shown. With very large session records (hundreds of MB), the background service no longer uses a large amount of memory at startup.
- Opening the activity timeline or the subagent list on a very long session no longer slows down other actions.
- The “working” kite animation uses less power (Apple Watch).
- **Pages show what you saw last time right away** (iPhone, iPad): Projects, Overview, To-dos, Usage, Settings and other pages open instantly with the last data while fresh data loads in the background, with “Updating” shown in the title bar, instead of a blank wait.
- **Agent to-dos with no progress for a long time are flagged**: To-dos an agent recorded that haven't been updated for more than 3 days are marked “No update for N days” and can be cleared in one tap; agents are also reminded to finish or close them when they check their to-dos. “My To-dos” is now a single card, with each item's source noted and a link back to its session.
- **Notices above the session list can be dismissed** (iPhone, iPad): VS Code dialogs, disconnection and similar notices now have a close button on the right. A dismissed notice stays hidden and reappears if the situation changes.

### Bug Fixes

- **Messages are no longer lost when you send several in a row while resuming a past session from your phone**: Previously, sending "?" or "continue" before a resume had finished made each message try to resume the same session on its own; they collided and only one got through. Messages for the same session are now queued and sent in order once the session is back.
- **Remote sessions that need Claude Code to sign in now open in VS Code right away**: If Claude Code has not been set up in the terminal of that computer, a background start stops at the sign-in method screen. Kiteline used to wait almost a minute; it now switches to VS Code as soon as it sees that screen and tells you to run claude once in that computer's terminal to finish setup.
- **Messages from your phone are no longer delayed or delivered twice**: While the computer was computing usage, loading the list of past sessions, or searching, messages from your phone used to wait behind those operations for up to ten seconds or more, and the same message could then be delivered to the session twice. Messages, key presses, and answers are now always delivered immediately; when the computer does not respond in time, Kiteline first checks whether the message has already arrived and never sends it again.
- **Resuming a past session on an unstable network no longer sends the same message twice**: When your phone resends automatically because no response arrived, the computer recognizes the same message, resumes the session once, and sends it once.
- Fixed an issue where, when several messages were sent in a row to resume the same session, a later one occasionally arrived first. They are now delivered in the order sent.
- **Marking or pinning a session no longer makes rows overlap or jump around in the list** (iPhone, iPad, Windows, Linux): an older list sent by the computer before it finished the change no longer overrides what you just did.

## 3.49.35 (2026-11-12)

### New Features

- **Share your stats** (iPhone, WeChat Mini Program): From the Usage page or the session menu, turn today's, yesterday's, the last 7 or 30 days', or a single task's token usage, lines of code changed, time online and number of agents running at once into a shareable image with a light-hearted one-liner, ready to send to WeChat friends or post to Moments. The image contains only numbers — no conversation content, project names or file names — and carries a Kiteline Mini Program code at the bottom. Yesterday's stats also pop up the first time you open the app after 8 a.m. each day (you can turn this off on the share page), and a stats strip on the home screen and in Today's Activity lets you check and share them any time. Requires this version of Kiteline on your computer.
- **Yesterday's stats in the morning summary**: The morning push now includes a line with yesterday's token usage, lines of code added, time online and the most agents running at once, and is sent whenever you used Kiteline the day before.

## 3.49.34 (2026-11-11)

### Bug Fixes

- **Messages are no longer swallowed when a background session is blocked by a Claude Code dialog**: Claude Code sometimes shows a promotional or onboarding dialog after a reply (such as "Teach auto mode about your environment?"). Previously, a message sent from your phone at that moment landed in the dialog, and the Return key could pick an option on your behalf. Kiteline now closes these promotional dialogs automatically (the same as choosing "Not now") and never chooses an option for you. If a different dialog is open, such as a permission prompt, the message is not sent and you are asked to handle the dialog first.
- Internal notices from Kiteline's own components (such as "kiteline: reloaded") no longer appear in conversations.

## 3.49.33 (2026-11-11)

### New Features

- **Session group tabs along the top of the window** (Mac): Session groups now hang from the top edge of the window like upside-down tabs. The current group is shown in its color, other groups show how many sessions need approval or have new messages, and a click switches groups. Right-click to rename or recolor a group, add sessions, show one column per session, turn it into a group chat, or delete it.

### Improvements

- **Message queue** (Mac, iPhone, iPad): Messages you send while Claude is working no longer wait in the conversation and disappear after a few minutes. They now line up in a "Queued" list above the message box, and Claude reads them in order after finishing its current step. You can move each message up or down, edit it, or delete it; tap "Send now" on the right to interrupt Claude's current step and send the queued messages right away. When a task progress bar is shown, the queue appears above it. Reordering, editing and deleting work in sessions started (or reopened) after updating the computer app.
- **Clearer demo mode** (iPhone, iPad): In demo mode, every screen now shows an orange banner saying you're in demo mode with sample data for preview only. Tap it to see how to install Kiteline on your computer, or exit the demo and connect your own computer. Demo mode no longer shows the readiness checklist or computer update prompts.

### Bug Fixes

- Fixed the conversation scroll bar showing the wrong position and size after switching to another session group and back (Mac).
- **Open local files mentioned by sessions on other computers** (Mac, iPhone, iPad): When Claude works on another computer (such as a virtual machine or server) and saves a file to this computer, tapping the path in its reply used to say "File not found". Kiteline now looks for the file on this computer and opens it.
- **More audio and video formats open with a tap** (iPhone, iPad): AVI, MKV, WebM, 3GP, FLAC, OGG, Opus, AIFF and AMR file names in messages are now shown as tappable file links.

## 3.49.32 (2026-11-11)

### Bug Fixes

- Fixed turning a session group into a group chat sending the group name to every member as the first group message and asking the sessions to name the group. The group chat now uses the session group's name and no longer interrupts its sessions (Mac, iPhone, iPad).
- Fixed the session list explanation and the empty-state hints in the Groups and Session Groups tabs being cut off in the sidebar (Mac).

## 3.49.31 (2026-11-11)

### New Features

- **Session groups** (Mac, iPhone, iPad): Put related sessions from the same stage of work into a session group. Group names, colors and members sync between your computer and phone. On Mac, switching to a group shows each of its sessions side by side in its own column, and the group remembers its splits, tabs and widths; the far left of the tab bar shows the current group's color and name, and clicking it lets you switch. On iPhone and iPad, open a group to see its sessions and view them one at a time. Each group shows badges for approvals and new messages plus the most urgent item, and when expanded, sessions that are working have a blinking status dot. Rename and recolor groups at any time (nine colors), or turn a group's sessions into a group chat in one step. Shortcuts (Mac): ⌃⌘N new session group, ⌃⌘[ / ⌃⌘] previous / next group, ⌃⌘1–9 go to a group, ⇧⌘U jump to a session that needs approval or has new messages.
- **Session list split into Sessions, Groups and Session Groups tabs** (Mac, iPhone, iPad): Status filters and view options live in the Sessions tab; device and project filters collapse into one line showing the current choice and expand when you want to change it. The Groups tab lists group chats on their own, with the Create Group button. A short explanation appears the first time.
- **WeChat Mini Program code in onboarding** (Mac): The Connect Your Phone step now shows QR codes for both the iPhone app and the WeChat Mini Program, so Android users can use the Kiteline WeChat Mini Program.

### Improvements

- **Smoother and lighter with many tabs** (Mac): Only the current session group is shown, and conversations that have been off screen for 10 minutes release their loaded messages and come back instantly when you return. Tasks keep running on the computer, and status, alerts and approvals are unaffected.
- **Cleaner session list** (Mac): The second line of each session now shows only its status (the tool awaiting approval, the tool running, possibly stalled, error or idle) and task progress instead of a truncated reply. Session group rows show their members' status.
- **More accurate new-message indicators** (Mac, iPhone, iPad): Sessions you've viewed on any device no longer show as new on your other devices, and replies triggered by messages between sessions no longer count as new.
- **Session groups use fewer tokens**: Sessions in a group now speak up only when they hit a problem, need help or a handoff, or are asked directly, instead of sending acknowledgments, thanks or progress updates.
- **Smoother long conversations** (Mac, iPhone, iPad): A conversation now shows only its recent messages. Tap View Earlier Messages to expand older ones, and they collapse again once you're back at the bottom. On Mac, messages far from the visible area are no longer drawn, so scrolling and new messages stay smooth as the history grows.

### Bug Fixes

- Fixed conversations stopping in the middle or at the top, and no longer following new messages, after the display was turned off and on again (Mac).

## 3.49.30 (2026-11-09)

### New Features

- **Firewall alerts and one-tap access** (Mac, iPhone, iPad): If your computer's firewall blocks your phone or other computers from connecting, the Readiness Check now tells you. Tap Allow Now and enter the administrator password on the computer to allow Kiteline only. When adding a Kiteline computer times out, you're also prompted to check that computer's firewall.
- **More reliable connections to your other computers** (iPhone, iPad): Connecting to a computer through a public address or port forwarding no longer fails because that address isn't on its certificate. Only the certificate of the computer you paired with is still accepted.

### Improvements

- In the activity log, actions started on this computer are now labeled "This Computer".

## 3.49.29 (2026-11-09)

### New Features

- **Add other Kiteline computers** (Mac, iPhone, iPad): In Settings → Sources, click Add Kiteline Computer, enter the other computer's address and the code shown on its Phone Access page, then click Allow on that computer. The two computers add each other as sources, and the other computer's sessions appear right in your session list, ready to view, reply to and approve, with actions carried out on the computer the session runs on. Ideal for working across home and office. The computers connect directly (local network, public address or your own mesh network), never through the Kiteline relay. Kiteline computers on your local network are listed automatically; click one to fill in its address.
- **Your phone connects as long as either computer is online** (iPhone, iPad): After pairing with one computer, your phone automatically gets access to the other. If the current computer can't be reached but the other one is online on the same network, the app switches over automatically and still shows every session from both computers. If neither can be reached, it suggests subscribing to Remote Access.
- **pi support** (Mac, iPhone, iPad): When the open-source coding agent pi is installed on your computer, Kiteline installs its plugin automatically. You can follow its sessions on your phone, including status, the full conversation, thinking and tool calls. When pi runs in tmux, you can also send messages (queued automatically while it's busy), interrupt and close sessions. Today's usage and the usage report include pi's tokens and cost. pi never asks for permission itself, so there's nothing to allow or deny.

### Security

- **Pairing codes resist guessing**: A code is discarded and replaced after 5 wrong attempts; pairing from public addresses is paused for an hour after too many failed attempts; and pairing a phone from a public address now also requires confirmation on the computer.

## 3.49.28 (2026-11-09)

### Bug Fixes

- **No more jumping text while typing**: With a mouse connected, the scroll bar in the message box could flicker on and off as the text neared the maximum height, making lines rewrap back and forth. The scroll bar now floats over the text and no longer takes up width. The chat box in World mode is fixed as well.

## 3.49.27 (2026-11-09)

### Improvements

- **Select and copy message text freely** (Mac, iPhone, iPad): Multiple paragraphs, headings and lists in a reply can now be selected in one continuous drag, as in an editor, instead of stopping at each line break. On iPhone, press and hold to select any part; the menu also offers Quote, Add to To-dos, Translate and more. Each message now has a Copy button underneath to copy the whole message.
- **Copy thinking, and collapse long thinking anytime** (Mac, iPhone, iPad): Expanded thinking can be selected and copied, and long thinking has a Hide button at the bottom, so you no longer need to scroll back to the top.

### Bug Fixes

- **Session groups show messages right away** (Mac, iPhone, iPad): Opening a session group could show a blank message list until you scrolled; the latest messages now appear immediately.

## 3.49.26 (2026-11-08)

### Improvements

- **GitHub link on the About page** (Mac, iPhone, iPad): Settings → About now links to the project on GitHub, so you can leave a star if you like it.

### Bug Fixes

- **New Task window fits its content** (Mac): after typing a long task description or attaching images, the window grows automatically so everything stays visible, instead of overlapping the title bar or cutting off the buttons at the bottom. The project list also sizes itself to the number of projects.

## 3.49.25 (2026-11-07)

### Improvements

- **Let your computer translate messages** (Mac, iPhone, iPad): A new "Computer translation" service is added and used first in Auto mode. Your phone hands the message to the connected computer: a Mac translates it on the computer with System Translation (macOS 26 or later with the language pack downloaded), fast and without going online; other computers translate online on your behalf. When System Translation is selected but is unavailable on the phone, the Mac translates it locally instead, so messages are never sent to a third-party service.

### Bug Fixes

- **WeChat Mini Program shown correctly in the device list** (Mac): devices paired with a code now keep the name they report. Mini Programs paired earlier that appeared as "Browser" are renamed to "WeChat Mini Program" the next time they connect.
- **Claude's questions always show their options** (Mac, iPhone, iPad): In some sessions, when Claude asked a question, the phone and computer showed only an "Input needed" card with no options. The full question and its options are now shown so you can answer directly, and "Allow" on a confirmation card is no longer taken as an answer to a question. Applies to sessions opened or resumed after updating.
- **More reliable message translation** (Mac, iPhone, iPad): Automatic translation no longer pops up the system "Download Languages to Translate" window from time to time; you are asked to download a language pack only when you tap Translate yourself. English replies full of technical terms are no longer mistaken for French or other languages. Scrolling away or switching sessions during automatic translation no longer shows a failure; translation resumes when the message is back on screen. When the selected online translation service cannot be reached or runs out of free quota, another available service is used automatically instead of failing every message, and a clear message is shown when System Translation is not available on the device.

## 3.49.24 (2026-11-07)

### Bug Fixes

- **No more empty sessions in the list** (Mac, iPhone, iPad): Sessions opened in the editor on your computer but never used, and blank sessions left behind when a new session could not be submitted, used to appear in the list with no content. They now appear only after the first message is sent.

## 3.49.23 (2026-11-06)

### New Features

- **Message translation** (Mac, iPhone, iPad): A new Translate button under each message translates it into the language you choose; click Original to switch back. The first time, choose the source language (detected automatically by default), the target language, and the translation service; you can change them anytime from the settings button next to the message or in Settings. On Mac, hovering over Translate also shows the settings button. Choose System Translation (on-device, so messages never leave your device; download the language pack right from translation settings to use it offline), Google Translate, or MyMemory, with no sign-up or key required, each described in settings so you can pick; in Automatic mode, Kiteline moves to the next service if one is unavailable. Code blocks, inline code, and links stay unchanged, and tables are translated cell by cell. Turn on Automatically Translate Replies to have replies in a different language translated as they appear on screen. Translate is also available in the message menu, and the button under messages can be turned off in Settings.

### Improvements

- **Smoother Settings window** (Mac): Switching between pages in Settings now resizes the window smoothly instead of jumping. The Plugins page is taller, so you can see more plugins and notes at once.

### Bug Fixes

- **No extra English notice after sending a command from your phone** (Mac, iPhone, iPad): After you sent a slash command (such as changing the effort level) to a Claude Code session from your phone, an extra notice beginning with "local-command-caveat" appeared in the conversation as if you had sent it. It no longer appears.

## 3.49.22 (2026-11-05)

### New Features

- **CodeBuddy / WorkBuddy and ZCode support** (Mac, iPhone, iPad): When Tencent's CodeBuddy Code or WorkBuddy, or Zhipu's ZCode, is installed on your computer, Kiteline installs the matching plugin automatically. You can follow their sessions on your phone (status, full conversation, task lists), and Today's Usage and the Usage page count their tokens. When CodeBuddy Code runs in tmux, you can also send messages, allow or deny commands, answer questions, interrupt and close sessions; the WorkBuddy desktop app offers no external control interface, so it's view-only.
- **Antigravity and Muse Code support** (Mac, iPhone, iPad): When Google Antigravity or Meta Muse Code is installed on your computer, Kiteline installs the matching plugin automatically. You can follow their sessions on your phone (status, full conversation), and Today's Usage and the Usage page count their tokens. When the Antigravity CLI or Muse Code runs in tmux, you can also send messages, interrupt and close sessions, and for Antigravity allow or deny commands and answer questions (confirm Muse Code's commands on your computer); sessions in the Antigravity desktop app and IDE are view-only.
- **trae-agent support** (Mac, iPhone, iPad): When ByteDance's open-source trae-agent CLI is installed on your computer, Kiteline installs the matching plugin automatically. You can follow its tasks and full records on your phone, and Today's Usage and the Usage page count its tokens; when it runs in tmux, you can also send tasks from your phone. trae-agent itself has no approvals or questions and can't interrupt a running task. The Trae IDE keeps its chat data encrypted, so it isn't supported.
- **Control ZCode from your phone** (Mac, iPhone, iPad): With models added using an API key, send messages to Zhipu ZCode sessions from your phone; commands to confirm and questions to answer in that turn show up on your phone, and you can interrupt it. Quit and reopen ZCode on your computer to see that turn there. Sessions using a model from your ZCode account sign-in are view-only on your phone. Turns started in the ZCode window on your computer are still confirmed there, as noted in the conversation.
- **Clearer plugin notes** (Mac): In Settings → Plugins, each plugin now lists the features it can't offer (with the reason) and the ones not yet tested, so you know what it can and can't do from your phone before turning it on.

## 3.49.21 (2026-11-04)

### New Features

- **Kimi Code, Hermes and Grok Build support** (Mac, iPhone, iPad): When Kimi Code (Moonshot AI), Hermes (Nous Research) or Grok Build (xAI) is installed on your computer, Kiteline installs the matching plugin automatically. You can follow their sessions on your phone (status, full conversation, task lists); when they run in tmux, you can also send messages, allow or deny commands, answer questions, interrupt and close sessions. Today's Usage and the Usage page count their tokens (and Hermes's spend); turn on "Show plan quota" under the Kimi Code plugin to see your membership's 5-hour, weekly and monthly quota and booster balance.
- **See how the agent works in the Execution Timeline** (Mac, iPad): Tap the Execution Timeline button in the top-right corner of a session to open the timeline. It takes the top third of the screen, and the conversation continues below it. Drag the divider to adjust the split. The timeline reads from top to bottom through agents, turns and steps, and from left to right through time; idle stretches fold away automatically. It fills the screen width by default, and you can also choose a three-hour, one-hour or fifteen-minute window. Each turn is color-coded by model calls and tool calls, and errors are marked in red; one tap jumps to the first error. Tap a turn's bar to see how its time was split. Replay re-enacts the whole run in about fifteen seconds, Follow keeps the view on the latest progress, and the timeline refreshes live while the session is running.
- **Run Claude Code in the background on remote computers instead of opening VS Code** (Mac, iPhone, iPad): When you start a new task or resume a session on a computer connected over SSH, Kiteline can run Claude Code in the background on that computer instead of opening a VS Code window here, which also reduces VS Code's memory use. It is turned on per computer and is off by default: in Settings → Sources, click Background… next to that computer, or tap the "This session can run Claude in the background" tip at the top of a session, then check the outbound IP and turn it on once the location, network and proxy look right. Claude Code running in the background runs on the computer where the project is, with the same network settings as Claude Code in VS Code (proxy, certificates, API address). They are verified before every launch, and if they can't be confirmed the session opens in VS Code and Kiteline tells you why. Once on, sending messages, approving and closing never bring anything to the front and work even while this computer is locked; the session keeps running on that computer after SSH disconnects or this computer sleeps. A session already open in VS Code can be moved to the background in one step, and clicking "Open in VS Code" while Claude is idle moves the conversation back to VS Code. A new "claude" tab in the session terminal shows the session's original interface, which you can use directly; you can also watch and use it live by running python3 ~/.ccpulse/ccpulse-watch.py attach in a terminal on that computer. The tip in sessions can be turned off with "Don't Show Again". It also works on computers where Claude Code has only been used in VS Code, without a separate command-line install; Windows computers aren't supported yet.
- **Acting from your phone no longer interrupts your work on the computer** (Mac, iPhone, iPad): When you send a message, approve or deny a command, answer one of Claude's questions or stop a reply from your phone, Kiteline now hands it straight to the Claude Code session instead of bringing VS Code to the front to paste and press keys. Typing on the computer and using other apps are no longer affected, and messages can be sent even while the computer is locked. When Claude is waiting for your approval, VS Code still shows the prompt as usual; answer it on either your phone or the computer and the other one closes. Messages you send from your phone meanwhile are delivered after the approval. A message sent while Claude is working reaches it as soon as it finishes its current step, just like typing on the computer while it works, instead of waiting for the whole reply to finish. Such messages appear in the Kiteline conversation as usual but are not shown separately in VS Code. When you answer a question, Claude receives the options you picked as they are. In VS Code, messages sent from your phone are labeled "Prompt from the kiteline plugin". This applies to Claude Code sessions started or resumed after updating Kiteline, both in VS Code and in a terminal; sessions that were already open before the update keep using the previous method. Sessions running in a terminal on computers connected over Remote-SSH can now be answered from your phone without tmux.
- **Start a new task in any folder** (Mac, iPhone, iPad): The project list in New Task now ends with "Open Other Folder…", so you can pick a folder you haven't used with Claude Code yet (for example, a project you just created) and start a session there. On this Mac you choose it in the standard folder picker. For computers connected over Remote-SSH, and on iPhone and iPad, you browse that computer's folders level by level in Kiteline, with filtering, hidden folders and New Folder; Git repositories are marked. Browsing starts from the folder that holds most of your projects.

### Improvements

- **Live Activities show which command is waiting** (iPhone, Mac): When a session is waiting for you to approve a command, the Lock Screen and Dynamic Island used to show only "Permission requested". They now show the command itself, for example "Bash: npx prisma migrate deploy", so you can decide whether to act right away without opening the app.
- **Hover a tab to see its full title** (Mac): When split panes are narrow and tab titles are cut off, rest the pointer on a tab for a moment and it expands to show the full title. Other tabs in the same pane narrow for the moment and the session and split buttons move into More, so nothing spills over the neighboring pane. Everything returns to normal when the pointer leaves the tab bar.

### Bug Fixes

- **World mode and Flow Board text in English** (Mac, iPhone, iPad): With the interface in English, the controls help, button tips and chat box in World mode were still shown in Chinese; they now follow the interface language. Counts of one are no longer pluralized (such as "1 sessions"), the panel titles at the bottom of the Flow Board no longer repeat, and tool lane names no longer overlap their bars.
- **Messages no longer go to a same-named project on another computer** (Mac): When several computers had a project with the same name open (for example, ccpulse), a message for a session on one computer could be delivered to another computer's VS Code window. Claude Code couldn't find the session there and opened a new blank session, and messages between sessions could open several in a row. Kiteline now checks which computer each window is connected to; if the window for the session's computer isn't open, the message isn't sent and you're told why.
- **Clicking another window while a message is being sent no longer makes it fail** (Mac): to deliver a message to VS Code, Kiteline briefly brings VS Code to the front and pastes. A click on another window during those one or two seconds used to take the focus away and the message was not sent. Clicks made during that moment are now held and replayed at the same position once the message is sent and the previous app is back in front (the same way typed keys were already held), so the click takes effect a second or two later.
- **No false error when opening Share Read-Only Link** (iPhone, iPad): If the app happened to be reconnecting to your computer when you opened the panel, it showed "Couldn't load sharing status: cancelled". It now loads the status once the connection is back and no longer shows this message.
- **Steps on the read-only page no longer repeat the tool name** (Mac): Steps in your teammate's browser used to read "Bash · Bash: npm test". They now read "Bash: npm test".

## 3.49.20 (2026-11-03)

### New Features

- **Agents can reply with a web page** (Mac, iPhone, iPad): When a conclusion is easier to follow as a chart, comparison table or flow diagram (such as a performance comparison, data analysis or a choice between options), the agent can write it as a web page and send it to the conversation. It appears as a card with a title and a short summary, and you are notified. On iPhone and iPad, tap the card to open the page in the app, where you can zoom and interact with it and share it from the top-right corner. On Mac, it opens in your default browser. The page runs on its own on the phone and cannot read anything in the app; links in it open in Safari. Kiteline updates its screenshot skill automatically so agents know when a web page is the better reply.
- **Prompt links** (Mac, iPhone, iPad): Turn a task request into a link you can send to a teammate or paste into a pull request comment or a document. When someone opens the link, Kiteline opens New Task with the prompt filled in, and selects the project named in the link if it exists on their computer. Nothing runs until they confirm it. To create one, touch and hold (right-click on Mac) a message you sent and choose Copy as Prompt Link; agents can also create links with a Kiteline command. On an iPhone with Kiteline installed, the link opens the app directly; on a computer, it first opens a web page that shows the prompt and opens it in Kiteline with one click. The prompt is kept after the “#” in the link and is never sent to our servers.
- **Live Activities** (iPhone, Mac): While agents are working or waiting for approval, the session title and status appear live on the iPhone Lock Screen and in the Dynamic Island. Sessions waiting for approval are listed first, along with the command they are waiting on; working sessions show the current step (such as "2/4 Developing"); sessions that just finished or stopped on an error are listed too. When collapsed, the Dynamic Island shows how many sessions are waiting or working, and the kite turns orange when something needs your approval. Tap to open that session. The app does not need to be open: your computer starts, updates and ends the Live Activity through push notifications. Once every session has stopped, it shows "All done" and disappears a few minutes later. If you swipe it away on the Lock Screen, it stays hidden until the current round of work ends. You can turn it off in the app under Settings → Push Notifications. Apple does not allow Live Activity content to be encrypted, so session titles and status are sent in plain text through the Apple Push Notification service; conversation content is never sent.
- **Share a read-only link** (Mac, iPhone, iPad): Choose Share Read-Only Link in the session menu to create a local network address for a teammate. Anyone on the same network (Wi-Fi) as your computer can view the session's conversation and the steps taken in a browser without installing Kiteline (thinking, images and key information are left out), and their page updates automatically as the session progresses. The page and its content come straight from your computer and never pass through any server. Links last 1 hour, 24 hours or 7 days, and you can stop sharing at any time, which disables the address immediately.

### Improvements

- **Refresh Today’s Usage at any time** (Mac, iPhone, iPad): A refresh button next to the Today’s Usage title reloads every computer's plan limits and today's usage on the spot. While the iPhone or iPad home screen is open, limits now refresh automatically every 5 minutes; previously they were read only once when the app connected, so the readings went stale if you stayed on the home screen. The "minutes ago" time next to each reading now keeps up as well. Claude Code and Codex report their limits with each reply, so a computer that hasn't been used for a while keeps its last reading.

## 3.49.19 (2026-11-03)

### Bug Fixes

- **SVG images from agents now display correctly** (Mac, iPhone, iPad): SVG images sent by agents (such as the test report overview created when no browser is available on the computer) could not be shown on iPhone and iPad, and appeared without their text on Mac. They are now converted to regular images before they are sent, and similar images sent earlier are converted automatically when you view them.
- **Flow board cards no longer flash black when a session joins** (Mac, iPhone, iPad): When a new session joined and the session column was rearranged, session cards briefly showed as black bars with no text. They now show their content right after the rearrangement, and the board no longer flickers when it opens.

## 3.49.18 (2026-11-02)

### Improvements

- **No more brief "computer offline" during plugin updates** (Mac, iPhone, iPad): When Kiteline installs or updates an agent plugin automatically, or you turn a plugin on or off in Settings → Plugins, the plugins have to be reloaded. Previously, for a few seconds during the reload your phone showed the computer as offline, the session list was emptied, and messages or actions sent in that window failed. Now sessions stay visible and the computer stays online throughout; messages and actions sent in the meantime are carried out as soon as the reload finishes, and actions already in progress are completed first.

## 3.49.17 (2026-11-02)

### New Features

- **Getting Started guide** (Mac): The first time you open Kiteline, a four-step guide appears. Step 1 explains that Kiteline is a companion for coding agents and checks which agents are installed on this computer (Claude Code, Codex, OpenCode and more). If none are found, it explains what to install first and links to the VS Code download; if your agent isn’t listed, you can send us its name and a note so we can prioritize support. Step 2 grants the required permissions and lets you open Kiteline at login. Step 3 shows a QR code for the iPhone app, then a pairing QR code and code, and confirms as soon as your phone is paired. Step 4 explains the virtual screen and lets you turn it on. Reopen it anytime from Kiteline → Getting Started or the main window’s welcome page.
- **The iPhone app explains how to install the desktop app** (iPhone, iPad): The first-launch guide has a new “Install Kiteline on Your Computer” page that explains how the desktop app and the iPhone app work together, what the desktop app does, where to download it, how to install it on Mac, Windows and Linux, and where to find the pairing code. You can copy the download link or send it to your computer with AirDrop, WeChat or Mail. The pairing screen adds “No desktop app yet? See how to install”, where you can also try Demo Mode if you don’t have a computer at hand.
- **Goals (/goal)** (Mac, iPhone, iPad, Apple Watch): Claude Code (2.1.139 or later) and Codex sessions in the terminal can now be given a goal. The agent keeps working toward it across turns, checks at the end of each turn whether it has been met, and stops only once it is confirmed, which suits long tasks you want the agent to push forward on its own while you're away from your computer. Tap Goal below the input box in a conversation to set one; whatever you've already typed in the input box becomes the goal. You can also open it from the session menu, with multi-line and voice input. Once set, the session list shows progress such as Goal · round 3 (also on Apple Watch), and above the input box the conversation shows the goal, the current round, the time spent and the result of the latest check; tap it to see details, clear or replace the goal, and pause or resume Codex goals. Each check result is also marked in the conversation. You're notified when a goal is achieved, can't be achieved or stops along the way (for example after an API error or when a usage limit is reached); while a goal is in progress you no longer get a separate Completed notification at the end of every turn. Goal progress is also shown for Codex desktop app and VS Code extension sessions; goals for those are set in Codex.
- **Cursor support** (Mac, iPhone, iPad): When Cursor is installed on your computer, Kiteline installs the Cursor plugin automatically. You can view Cursor editor and CLI agent chats on your phone (status, full history, diffs and task lists), send messages, allow or reject commands and stop tasks. For idle editor chats, Kiteline brings the Cursor editor window for that project to the front to send, then switches back to the app you were using. Chats in the Agents window or in remote workspaces explain why they can't be controlled. Turn on Show monthly usage under Cursor in Settings → Plugins to see Cursor's usage this month under Today’s Usage.
- **Usage stats now include every agent** (Mac, iPhone, iPad): Tokens, requests and spend in Today’s Usage and on the Usage page used to count Claude Code only. They now also include Codex, OpenCode, DeepSeek Harness, Qwen Code, Proma and Cursor (for Cursor, turn on Show monthly usage under the plugin), and the Usage page adds a By Agent breakdown. Spend comes from each agent's own records; agents and models that don't record spend are marked Tokens only instead of showing $0. The daily spend alert and spend cap now count spend recorded by all agents.

### Improvements

- **Dialogs now share a standard window style** (Mac): All in-app dialogs (Goal, Model & Effort, Session Info, New Task, confirmations, update prompts and more) now have a title bar with the title in it and close and full-screen buttons in the top-left corner. Full screen fills the current display, and clicking again restores the original size. Content scrolls under the title bar instead of overlapping the title. Plugin error notices also gain a close button.
- **Exchanges between sessions no longer notify you** (Mac, iPhone, iPad, Apple Watch): When a session replies to a message from another session (including another session's post in a session group), you no longer get a Completed notification, and images sent during that turn are no longer pushed; the reply is still in the conversation. You are still notified when the session stops on an error or needs your confirmation, and when you also messaged the session during that turn. The screenshot skill and the session group instructions have been updated to match: when replying to another session, a session replies only to the sender and no longer sends you a separate report.
- **Flow board now sits on a grid canvas** (Mac, iPhone, iPad): The flow board background is now a canvas with a two-level grid of small and large squares. Grid lines stay crisp as you zoom, and the small squares fade out as you zoom out. The star decoration in the old background has been removed.

### Bug Fixes

- **Slash command output no longer shows stray tags** (Mac, iPhone, iPad): After running a slash command such as /model in Claude Code, the output shown in the conversation used to include a “<local-command-stdout>” tag. It's now removed.
- **Group chat messages now use the same font as sessions** (Mac, iPhone, iPad): Messages in a session group used the system's default text size and line spacing, so they looked different from messages in a session. Group messages now use the same font, size, line spacing and bubble style as sessions, and follow the font and text size set in Appearance.
- **Kiteline skill commands now run for Codex and other agents on Windows computers reached over Remote-SSH** (Mac): When these agents ran skill commands such as screenshots, to-dos and task progress in PowerShell, the command failed because it was not written in a form PowerShell accepts. The same command now runs as is in PowerShell, Command Prompt and Git Bash.

## 3.49.16 (2026-11-02)

### New Features

- **Flow board** (Mac, iPhone, iPad): A new Flow entry next to World Mode puts every session on one screen: on the left, what sessions read (your requests, project files, memory, web pages, command output); in the middle, each session and its current stage; on the right, what sessions do (explore, edit, run and test, collaborate) and where the results go (changed files, check results, commits and pushes, messages to you and other sessions, plan progress). Every tool call draws a faint line across the columns; when a call happens, a stream of glowing dots flows along it and lights the line up; sessions that are working keep a few dots drifting slowly between calls, while idle sessions stay still. Four live panels at the bottom show call and thinking waveforms, call volume by tool, a model and context overview, and test and build results per session, and every call lights them up. The camera directs itself by default, panning and zooming to a busy card and listing the latest calls that passed through it (what was done, on what, by which session) before returning to the overview; you can drag and zoom, tap a card to show only its links, and tap a session card to open that session. On Mac, click the button next to the globe at the top of the sidebar or press ⇧⌘D; on iPhone and iPad, tap the button next to the globe at the top left of the session list.
- **Usage limits that match each agent's billing** (Mac, iPhone, iPad): Besides the 5-hour and weekly limits of Claude Code and Codex, the Today’s Usage card and the Plan Limits section of the usage page now show your DeepSeek account balance in DeepSeek Harness (including bonus balance), and support monthly and daily limits: each agent shows as many bars as it has periods, ordered 5-hour, today, this week, this month. Requires signing in to a DeepSeek account in DeepSeek Harness; the balance isn't shown when using an API key.
- **Usage limits explained for each plugin** (Mac): Each plugin in Settings → Plugins now has a Usage limits line explaining whether that agent's limits or balance can be shown under Today’s Usage and where they come from; when they can't, it explains why and where to check them. Plugin features that need to read an agent's sign-in credentials (such as checking Cursor's monthly usage) are off by default and turned on separately below the plugin, with an explanation of what is read before you turn them on.
- **Update reminders** (Mac, iPhone, iPad): When a new version is available, an update window now opens automatically, showing the version number, how many versions behind you are, and what's new in each version since yours, and you can download and install it right away. Choose Not Now to be reminded again in 24 hours, or select "Don't remind me about this version" to skip that version; you'll be reminded again when a newer version is released. The window opens without switching to Kiteline, so typing in other apps isn't interrupted. Kiteline on iPhone and iPad also checks the App Store for new versions when you open it, shows what's new, and takes you to the App Store to update.
- **Your phone and computer remind each other about updates** (Mac, iPhone, iPad): When Kiteline on a paired iPhone or iPad is older than the version on the App Store, Kiteline on your computer tells you which devices need updating. When Kiteline on the computer your iPhone or iPad is connected to has a new version, the update reminder on your phone lists what's new too, and you can have your computer download and install it in the background, then restart Kiteline on your computer from your phone to finish (requires this version or later of Kiteline on your computer, downloaded from the website).

### Bug Fixes

- **Sessions idle since before the update now close on time** (Mac, iPhone, iPad, Windows, Linux): Sessions that were already open when you updated to 3.49.15 had their 24-hour countdown restarted from the update, so they were not closed on time. Kiteline now uses the last-viewed times recorded on each of your devices, and sessions not viewed for more than 24 hours before the update are closed at the next check (when VS Code needs to be switched, Kiteline still waits until the computer has been idle for 10 minutes).
- **A dismissed "Update Kiteline" notice no longer reappears** (iPhone, iPad): The notice shown on the home screen when a plugin on your computer requires a newer version of Kiteline reappeared after the app fetched its service configuration. This has been fixed.
- **Notices and badges in the session list no longer overlap** (iPhone, iPad): When a status filter matched no sessions, the "No … sessions" notice covered Today’s Usage, the to-do reminder and the filter bar above it; it now appears below the filter bar. When the To-dos tile on the home screen shows both your to-do count and items that need your attention, the two numbers no longer sit on top of each other: items that need your attention (red) appear at the icon's top-right corner and the to-do count moves to the top-left.

## 3.49.15 (2026-11-02)

### New Features

- **Idle sessions close automatically** (Mac, iPhone, iPad, Windows, Linux): sessions whose details have not been opened in Kiteline for 24 hours now have their tab on the computer closed automatically and move to History, including marked and pinned sessions, so sessions you no longer use don't tie up the computer or crowd the tab bar. Opening a session's details on any device, or sending a message from them, counts as opening it; messages from other sessions and replies the session makes in the background do not. A running session is closed after its current turn ends, and when VS Code has to be switched, Kiteline waits until the computer has been idle for 10 minutes so it doesn't interrupt you. To continue, open the session in History and send a message; it returns to the session list. This is on by default and can be turned off in Settings → General → Sessions on the Mac.

### Improvements

- **Reminders when an agent forgets to report its progress** (Mac, iPhone, iPad, Apple Watch): with Install Task Stage Skill turned on, Kiteline also installs a small plugin for Claude Code. When Kiteline sees that the agent has moved on to the next step (for example, it has started testing, or has said what it will do next) without reporting it, it reminds the agent to report after its next action; when the agent has been changing code for a while without planning its steps, it reminds it to plan them. Reminders are shown only to the agent, not in the conversation, and take effect in newly started Claude Code sessions.
- **Group chats join the session list and open in tabs** (Mac, iPhone, iPad): Group chats no longer sit above the session list. They now form their own group in the list, below the filters and ahead of the sessions. When you filter by device, project or status, or search, only groups with members in the results are shown, and search also matches group names. On Mac and iPad, a group chat opens just like a session: as a tab on the right that can sit side by side with sessions, be dragged to any side to split, or be opened from the context menu (long-press on iPad) with "Open in Split on Right" or "Open in Split Below". The tab bar lets you mark the group and show its members; other actions are in the "⋯" menu. Drop a session in the middle of a group chat to add it to the group, or near an edge to split as usual. A new tab's "Choose a session" list also includes groups that aren't open yet. When a group is disbanded, its tab closes automatically.
- **Group chat input matches sessions** (Mac, iPhone, iPad): The group chat now uses the same input bar as a session. You can send images (from Photos, the camera, a pasted screenshot or by dragging them in) and files, use quick replies, and on iPhone hold to talk (your speech is transcribed and posted to the group). The row below the input no longer shows permission mode, model and context; it shows "To all members" instead, where you can pick specific members to send to. Images and files sent in a group are copied to the computer each member runs on and delivered with the message; for members whose sessions are closed, they're delivered when the session is resumed.
- **Faster opening and closing of split panes** (Mac): When you add or close a column, the sessions in the other columns are no longer reloaded, so there is much less lag. Opening and closing split panes and moving tabs to another pane no longer play a transition animation; the columns snap into place, just like in VS Code.

### Bug fixes

- **Task progress keeps up with the actual work** (Mac, iPhone, iPad, Apple Watch): Previously, when an agent had planned its own steps and reported one of them, then started editing code, running tests or sending screenshots without reporting the next step, the session list and task progress stayed on the earlier step. Now, when these actions clearly match the next planned step (for example, moving from diagnosing to fixing), Kiteline moves on to that step and marks it as detected automatically. Steps still only move forward and never skip a step that can't be recognized. When an agent hands work such as testing to a subagent running in the background, the current step is now also recognized from the subagent's task: for example, it shows Testing while a subagent runs browser tests, instead of staying on Developing.
- **Session list freezes or quits when scrolling with the trackpad** (Mac): Scrolling the session list with two fingers on the trackpad could freeze the interface (with a spinning cursor) or make Kiteline quit unexpectedly; dragging the scroll bar with the mouse was not affected. The Mark and Close buttons that appear when you hover over a session no longer change the size of the session card, so scrolling stays smooth.

## 3.49.14 (2026-11-01)

### Improvements

- **Task progress moved above the input box** (Mac, iPhone, iPad): while a session is working, a single line above the input box shows the current step, what is being done and how long it has taken. Tap it or swipe up to see all steps: completed steps are checked and struck through, and the current step is highlighted in the theme color. When a task is split into parts (for example, several platforms), each part has its own row, with the steps of the current part listed under it. The task progress card that appeared at the top of the conversation, and the step labels in the title bar and the “Working” line, are no longer shown; step labels in the session list are unchanged.
- **Group chats: New Group button, marking and muting** (Mac, iPhone, iPad): a New Group button now sits to the right of the Sessions heading in the session list; tap it and pick the sessions to invite (at least two) to create a group. With many sessions, filter them by device or project at the top of the panel; the create button stays pinned at the bottom. Groups can now be marked, muted or disbanded just like sessions: on iPhone and iPad, swipe right on a group to mark it, or swipe left to mute or disband it; on the Mac, right-click a group or use the menu in the top-right corner of the group chat. Marked groups stay at the top with a star after the name. When an agent posts in a group you get a notification (at most one every two minutes per group), except for muted groups; tap the notification to open the group chat.
- **Explanation when connecting over a VPN** (iPhone, iPad): the free version works when your phone is on the same Wi-Fi as your computer. Connecting back to your computer from another network through a VPN such as Tailscale counts as remote access and requires a subscription. In that case, a notice at the top of the session list explains why; tap it to see the subscription.

### Bug fixes

- **Messages shown as sent although they were not submitted** (Mac): if another app took the foreground on the computer while a message from the phone or Kiteline was being delivered to a session in VS Code, the text could miss the input box, or the Return key could miss it, and the message was still shown as sent. Kiteline now checks the input box after pasting and after pressing Return: if the text is not there, it brings VS Code back to the front and pastes again; if it was not submitted, it presses Return once more. If it still fails, Kiteline says so and names the app that was in front.
- **Clearer “not delivered” notice** (Mac, iPhone, iPad): when a sent message never shows up in the conversation, the notice now reads “Not in the conversation yet. Please check on the computer.”

## 3.49.13 (2026-11-01)

### New Features

- **Group chats: sessions talk to each other across devices and projects** (Mac, iPhone, iPad, Windows, Linux): Put several sessions in a group so they can coordinate directly, for example when one session needs to migrate a server that another session is still using. Sessions can be on different computers and belong to different projects. Drag one session onto another in the session list, or choose Start Group Chat from a session's menu, pick the sessions to include and, optionally, describe what they should work on together; that description is sent to all members as the first group message. Each member receives a group briefing (who the members are, which computer and project each one is in, and how to post), and Kiteline relays their messages from then on, with reply instructions attached to every group message. An agent names the group based on the work, and you can rename it at any time.
- **Group chat page**: Active groups appear at the top of the session list. Open one to see every message exchanged and whether each one was delivered, and post in the group yourself, to all members or only to selected ones, by typing or by voice. Tap the Members button in the top-right corner to slide in the member list from the right, showing each session's computer, project and current status; tap Add Members to bring in more sessions. On a computer, simply drag a session from the sidebar into the group chat to add it. Messages to a session that is waiting for your approval are delivered once you respond. If agents exchange a long run of messages, relaying pauses automatically until you choose to continue.
- **Past groups**: When all member sessions are closed, the group becomes a past group. Posting in a past group resumes those sessions in their original projects and catches them up on the group messages they missed, so they can keep working together. In a session's own conversation, group messages appear as cards; tap one to open the group chat.

### Bug Fixes

- **Task progress no longer jumps back and forth** (Mac, iPhone, iPad, Apple Watch): Previously, when an agent alternated between editing code, compile checks and running tests, the step in the session list could flip between Developing and Testing, and when an agent planned its own steps but didn't report them one by one, the step shown could be the wrong one. Detected steps now only move forward, and tasks whose steps were planned by the agent show exactly the step the agent reported; if the agent hasn't reported its progress for a while, Kiteline reminds it to.

## 3.49.12 (2026-11-01)

### Bug Fixes

- **The virtual display no longer keeps appearing and disappearing after you turn off your display** (Mac): With the virtual display on, turning off or unplugging your display when no other display was connected made the virtual display get created and removed every second, moving windows back and forth. The virtual display now stays removed until a display is reconnected and stays connected for a few seconds; if the display keeps dropping out, Kiteline waits longer each time. Kiteline also no longer keeps moving windows when the virtual display is the only screen.

## 3.49.11 (2026-11-01)

### New Features

- **See each session's progress in the session list** (Mac, iPhone, iPad, Apple Watch): Sessions that are working now show their current step in the accent color before the status, such as "1/4 Researching", "2/4 Developing", "3/4 Testing" or "4/4 Reporting", so when several sessions are open you can see at a glance which ones are working and how far along each one is. Steps are detected from what the agent does, and nothing is shown when it is only answering a question or looking things up: reading code and looking things up is Researching, editing files is Developing, running tests and checking screenshots is Testing, sending screenshots and reports is Reporting, and committing, pushing, installing or deploying shows as Releasing. The new Task Stage skill (Settings → Agent Integration, on by default) has agents plan steps that fit the task at hand (for example, "Reproduce, Locate, Fix, Verify, Report" for a bug) and report each step as they enter it, optionally with a short note on what they're doing; progress carries on when you reply "continue". Tasks done across several platforms or modules go through the steps once per part and show as "●●○ iPhone · 2/4 Developing" in the list, with the dots showing which parts are done. If you and the agent agree on a fixed process, later tasks in the same project keep using it.
- **Task progress in the conversation** (Mac, iPhone, iPad): When you open a working session or it moves on to the next step, a Task Progress card appears at the top of the conversation, listing the steps, the time spent on each and the agent's note (for tasks split into parts, a table shows the progress of each part). It hides after 8 seconds; tap the card to keep it open. Tap the step badge in the "working" row to see it again.

- **See your plan usage limits in the session list** (Mac, iPhone, iPad, Windows, Linux): The "Today’s Usage" card in the session list now spans the full width. The number next to its title is the total tokens used today across all your computers (input, output and cache). Below, each computer shows its Claude Code and Codex 5-hour and weekly limits, with the computer name on the left and the agent name and reading time on the right; the two limits appear side by side with the percentage used and the reset time, and turn red at 80%. Tap the card for spending, output and other details; the new Plan Limits section at the top of the Usage page also lists each computer's limits. Claude Code limits are available only when you sign in with a Claude subscription: Kiteline adds a plugin to Claude Code on your computer that records nothing but the limits, and they appear after a reply in a newly started session. Sessions opened before the plugin was added don't record limits. Codex limits are read from its local records. The "Today" and "Today’s Usage" cards have swapped places: on Mac, "Today" now sits next to "Past Sessions" in the sidebar; on iPhone and iPad, it has moved into the shortcut tiles below.

- **Terminals inside sessions** (Mac, iPhone, iPad): A terminal button now appears below the input box. Tap it and a terminal slides up from the bottom, inside the session; the number on the button shows how many terminals the session has open. The terminal runs on the computer where the session runs: for projects opened over Remote-SSH, that is the server itself, starting in the project folder with the same environment as the terminal in VS Code. You can open several terminals and switch between them, with full color, Chinese input, and keys such as Ctrl+C. On iPhone, a row above the keyboard provides Esc, Ctrl, Tab, and arrow keys, and you can drag the top edge of the terminal to resize it. Programs keep running after you hide the terminal or leave the session, and the screen picks up where it left off when you reopen it. On Mac, press ⌃` to toggle the terminal. Opening and closing terminals is recorded in the activity log; what you type is not.

### Improvements

- **Filter projects by device and project in New Task** (Mac, iPhone, iPad): When you choose a project, Device and Project filters now appear above the list, each showing how many projects it contains; tap a selected filter again to show all. The filters appear only when you have more than one device or project. New Task starts with the device and project currently selected in the session list, and if only one project matches, it is selected automatically. Changing the filters in New Task doesn't affect the session list.
- **The virtual display no longer takes over anything of yours** (Mac): The virtual display is used only for VS Code. If macOS moves it, makes it the main display, or adds it to a mirror set, Kiteline puts it back and brings the VS Code windows along, leaving your display arrangement and mirroring unchanged. When you close your laptop lid or turn off your display and no other display is connected, the virtual display is removed temporarily so the menu bar, Dock and windows aren't moved to a screen you can't see; it returns automatically once a display is connected. Windows from menu bar apps that open on the virtual display are moved back to your main display.
- **The code window is now a standard window** (Mac): The code IDE now has close and zoom buttons in the top-left corner. Double-click the title bar to fill the screen, and double-click again to restore it. The title bar is a single color, and the project name sits right after the window buttons. The top-right corner shows the current branch and how many commits it is ahead of or behind the remote (also on iPad); click it to open Branches & Sessions. Pressing Esc no longer closes the code window, so in the editor Esc only dismisses find and autocomplete. At its narrowest, the window keeps the wide layout, so your open tabs are never lost.

### Bug Fixes

- **Messages now reach sessions without a generated title** (Mac, iPhone, iPad): Claude Code occasionally fails to generate a title for a session; VS Code then names the tab after the first message you sent. Kiteline previously treated such sessions as if no message had been sent yet, showed only the project folder name, and could not deliver messages or confirmations from your phone. The session list now shows that message, and Kiteline correctly identifies the tab before sending. Sessions renamed in VS Code also show their new name.
- **You can drag the code window by its title bar** (Mac): Previously, the backgrounds of the code IDE sidebar and editor extended under the title bar, so dragging the title bar did not move the window and the title bar was two different colors. This is fixed. Other panels can also be dragged from any empty spot in the title bar.
- **Closing the code window now asks about unsaved files** (Mac): If any files are unsaved when you close the code window, Kiteline asks whether to Save All and Close, Close Without Saving, or cancel, so you don't lose your changes.

## 3.49.10 (2026-10-31)

### New Features

- **Code IDE** (Mac, iPhone, iPad): "Files" in a session is now a full code editor. On Mac and iPad it uses the same layout as VS Code: Explorer, Source Control, and Branches & Sessions on the left, with tabbed editors and a status bar on the right; on iPhone it is organized into Files, Changes, History, and Branches. The editor uses VS Code's color themes and offers syntax highlighting for more than 50 languages, code folding, find and replace, multiple cursors, bracket matching, autocompletion, and a minimap, with colored bars next to the line numbers marking uncommitted changes. Press ⌘S to save. Before saving, Kiteline checks whether the file on the computer has changed (for example, if Claude just edited it) so neither change overwrites the other, and the file's original line endings and encoding are preserved. On iPhone, files open read-only by default and the keyboard appears only after you tap Edit; a row above the keyboard provides Tab, brackets, quotes and other common symbols, plus undo and find.
- **File management** (Mac, iPhone, iPad): In the Explorer you can create files and folders, rename, copy, cut and paste, duplicate, drag to move, upload files or photos, copy paths, and reference files in the conversation. Deleted files are moved to the computer's Trash (the Recycle Bin on Windows), so they can be restored at any time.
- **Git source control** (Mac, iPhone, iPad): Merge conflicts, staged changes and unstaged changes are listed separately, and you can stage, unstage or discard whole files or individual hunks. Changes are shown side by side or inline with syntax highlighting. Enter a message to commit, commit and push, or amend the last commit, or have Claude write the message and commit. Pull (merge or rebase), push, fetch, force push (--force-with-lease), stash and pop are supported. When a merge or rebase runs into conflicts, choose the current branch's or the incoming version, then continue or abort. Long operations such as push and pull run in the background on the computer and are not affected if your phone's connection drops.
- **Commit history and branches** (Mac, iPhone, iPad): The commit graph draws each branch in its own color to show where branches diverge and merge, and labels branches, tags and remote branches. You can search commits, view commit details and the changes to each file, or view a single file's history. Create, switch, rename, delete, merge and rebase branches, check out remote branches, create tags, cherry-pick or revert commits, or reset the current branch to a chosen commit.
- **See which branch each session is on** (Mac, iPhone, iPad): Branches & Sessions lists the sessions running on each branch, grouped by worktree, along with their status, for example "3 sessions on main, 1 session in the feature/coupon worktree." Branch labels in the commit graph and the branch list also show session counts, and project details and session info show each session's branch. Before you switch branches while sessions are running in the current folder, Kiteline warns you and suggests checking the branch out in a new worktree so the sessions can work in parallel.
- **Send files to Claude from other apps** (iPhone, iPad): In WeChat, WeCom, Files, Mail and other apps, choose "Open in" and pick Kiteline. Images, PDFs, Excel and Word files appear in the "Send to Session" panel, where you can add a note (or hold to dictate) and send them to an existing session, or pick a project to start a new one. Images appear directly in the conversation; other files are transferred to the computer running the session, and Claude receives their paths and reads them. A new "File" option under "+" in the conversation lets you send files from the Files app.
- **Open files Claude creates** (iPhone, iPad, Mac): File paths on your computer that Claude mentions in its replies, such as an Excel sheet or a PDF report saved to the desktop, can now be opened directly. On iPhone and iPad, tap the path and Kiteline fetches the file from your computer and opens it in the system preview, where the button in the top-right corner forwards it to WeChat or another app or saves it to Files; on Mac, click the path to open the file in its default app. Touch and hold a message and choose "Forward File" to forward it directly. Files you send appear as file cards in the conversation; tap one to open it again. Files whose names suggest keys or passwords (such as .env files or private keys) are not sent to your phone unless you confirm.
- **Forward images in conversations** (iPhone, iPad): Touch and hold a message with images and choose "Forward" to send the original images to WeChat or another app.
- **Filter sessions by device and project** (Mac, iPhone, iPad): Past Sessions and the session list now have Device and Project filters below the status filters: tap one to show only that computer's or project's sessions, and tap it again to show all. Each shows its session count, and the filters appear only when you have more than one device or project. When you choose a project, Past Sessions lists all of that project's sessions (not only the most recent ones), sorted by date. With All Projects selected, you can still group by project, source and more.

### Improvements

- **Every feature is free on the same Wi-Fi** (iPhone, iPad, Apple Watch): When your phone and computer are on the same Wi-Fi, replying, voice, images, approvals, answering questions, creating tasks and every other feature are free. A Kiteline Pro subscription is now only needed for Remote Access, which connects to your computer peer-to-peer or through relay servers when you are not on the same Wi-Fi; the relay servers incur ongoing server and bandwidth costs, which subscriptions help cover. Monthly and annual prices have been cut in half.
- **Search past sessions by project name and title** (Mac, iPhone, iPad): Besides conversation text, sessions whose project name or title contains your search term are now listed, with a note showing whether the project name or the title matched. On Mac, results appear as soon as you pause typing, without pressing Return. Searches are about three times faster, and searches that previously timed out with partial results now return everything.

### Bug Fixes

- **Messages sent from your phone no longer end up in VS Code's terminal** (Mac): Previously, if VS Code's keyboard focus was in the terminal, an editor or another panel, a message sent from your phone could be pasted into the terminal, and VS Code would ask "Are you sure you want to paste multiple lines of text into the terminal?". Kiteline now checks the focus before sending a message or choosing a confirmation option, and moves the cursor into the session's input box first when needed. If it cannot, the message is not sent and your phone shows the reason. If the terminal prompt has already appeared for this reason, Kiteline clicks "Cancel" automatically and no longer pushes it to your phone. Prompts that appear when you paste into the terminal yourself are not affected.
- **Thin borders display fully on non-Retina displays** (Mac): On non-Retina (1x) displays, the top edge of the thin border around the message box, confirmation cards and similar elements was missing. This has been fixed.
- **The Dock no longer disappears when the virtual screen is on** (Mac): Previously, when the Dock was on the right side of the screen, turning on the virtual screen could move the Dock onto the virtual screen, out of sight. The virtual screen now stays clear of the Dock and adjusts automatically when the Dock moves.

### Security

- **Claude.ai Artifact links are no longer opened** (Mac): Opening claude.ai from a network or IP address different from the one you usually use Claude on may get your account flagged. After Claude publishes an Artifact, VS Code opens a preview automatically and asks "Do you want Code to open the external website?". Kiteline now clicks "Cancel" for every Artifact link, whether it is an automatic preview or a link clicked in a session, and no longer pushes these prompts to your phone. This also fixes messages sent from your phone not being delivered while the prompt was open. Sign-in and other links are not affected.
- **Claude.ai links in messages are no longer clickable** (Mac, iPhone, iPad, Apple Watch): Claude.ai links in messages, favorites, plans and other content are now shown as plain text, so they cannot be opened by accident on your phone or another network.

## 3.49.9 (2026-10-27)

### New Features

- **World Mode** (Mac, iPhone, iPad): Click the pixel globe at the top of the sidebar or press ⇧⌘E (on iPhone and iPad, tap the pixel globe at the top left of the session list), and the right side becomes a pixel-art company campus that shows every session at a glance. Each coding agent is a server room whose rack lights blink faster the more of its sessions are working; each computer is a satellite circling the campus, labeled with its processor and memory usage; and each session is a blocky character at a desk, seated by project, with its latest action or message shown above its head. When a session is working, its character types and code scrolls on the screen; when it needs your approval, it turns around and raises a hand; when it hits an error, it holds its head and the screen turns red; when it is idle, it naps on the desk. When an agent replies, a beam of light travels from its server room through the satellite to the right computer; when sessions message each other, the characters get up, walk over and talk face to face, and the conversation is read aloud at 2× speed. Each project's wall holds sticky notes for its to-dos: an agent pins a note to the wall when it records a to-do and takes it back to its desk when it starts on it. A meter on the company wall shows today's tokens and cost, and slogans hang on the surrounding walls. The chat box at the bottom left logs every reply, conversation and tool call; click a character or a name in the chat box to chat privately with that session by typing, pasting a screenshot or dictating. Click a character's screen to view and reply to that session on the right, and click a satellite for device details. Drag the floor to move, right-drag to rotate, scroll to zoom, or use W, A, S, D to move and Q, E to turn; click the door at the top left to leave, and use the button next to it to hide the session list.

### Bug Fixes

- Fixed an issue where Kiteline could quit unexpectedly when you pressed ⌘Z to undo after closing the New Task panel, or switching or closing a session.
- Fixed an issue where closing a session in VS Code could occasionally also close another recently used session.

### Improvements

- **Full home cards in the iPad session list** (iPad): The session list on iPad now shows Today, Today's Usage, and the To-Dos, Favorites, Projects and History shortcuts above your sessions, just like iPhone, instead of a single summary line.
- **Faster update notices** (Mac): Kiteline now checks for updates every hour instead of every 6 hours, so a new release appears at the bottom of the sidebar within an hour.
- **Agent to-dos are closed promptly** (Mac, iPhone): Coding agents now mark a to-do as done as soon as they finish it, and close items that are no longer needed with a note explaining why. When an agent sends a screenshot or reports progress while it still has open to-dos, it is reminded to close them, so finished items no longer linger in the list. A session that takes over a to-do recorded by another session, or on another computer, can close it when done; when an agent records a to-do that already exists, it continues with the existing one instead of adding a duplicate. To-dos whose session has ended are labeled "Session Ended" and listed last; you can mark them as done directly (swipe right on iPhone, right-click on Mac) or use "Create Session" to continue the work.
- **Group agent to-dos by project or agent** (Mac, iPhone): Agent To-Dos now has a View Options menu, just like the session list. Group by source, project or agent; sort by status, recently updated, date added or name; and, if you use several computers, show only one of them. Until you choose otherwise, grouping follows the session list. To-dos stay with their original project and agent even after their session ends.

## 3.49.8 (2026-10-27)

### New Features

- **Web Test Reports** (Mac, iPhone): After finishing or fixing a web feature, Claude uses Playwright to walk through it in a real browser the way a user would, takes a screenshot at every step, and sends a test report designed for reading on your phone: an overview showing whether the tests passed and why any failed, one screenshot sequence per test, and a short text summary. You can also simply ask Claude to test or verify something. Kiteline installs this skill automatically for the coding agents on this computer and on computers connected through Remote-SSH; you can turn it off under Agent Integration in Settings. If a project does not use Playwright, it is set up in Kiteline's own folder without changing your project.
- **To-Dos and Key Info** (Mac, iPhone): To-dos are now split into My To-Dos and Agent To-Dos, shown separately. For things only you can do, such as registering an account or getting an AppID or a key, the coding agent reminds you through Kiteline: choose Handle Now, or Add to To-Dos to deal with it later. When you are done, tap Back to Session to return to the original session and tell the agent. Work the agent will do later itself, such as work that could not be finished this time or work waiting on a condition, goes into Agent To-Dos and is handled by the agent; you can see which session is handling it and how far it has got. Each agent to-do remembers which session it came from: tap Create Session to open a new session with the task and the original project already filled in, and start it once you have confirmed. When an agent gives you information you will need later, such as accounts, passwords, keys or server addresses, it also sends a separate Key Info card: each item can be copied on its own, passwords are hidden until you tap to reveal them, and tap Save to add the card to Favorites.
- **Mark Sessions** (Mac, iPhone, iPad): When you are running many tasks at once, mark the sessions you need to keep an eye on, such as ones paused while waiting. Marked sessions show a star in your theme color and appear at the top of every session list, regardless of grouping. A new Marked filter at the top of the session list shows only marked sessions. To mark a session, swipe right on it or touch and hold it in the session list (on Mac, right-click it or click the star that appears when you point at it), or tap the star at the top right of the session (on Mac, in the tab bar); tap again to unmark. Marks are removed automatically when a session is closed or ends.
- **Landscape on iPhone** (iPhone): A new rotate button at the top right of the home screen turns the interface to landscape; tap it again to return to portrait. If you turn your phone and the interface does not follow, a slowly pulsing rotate button appears in the corner; tap it to switch. In landscape the layout matches iPad: the session fills the screen, the session list slides in from the left as a rounded glass panel that can be hidden at any time, To-Dos, Favorites, Projects and History are available at the top of the list, and Settings and New Task open inside the panel without covering the session you are viewing. You can split the view side by side into up to three columns. To save space, the navigation bar is hidden and Mark, Read Aloud and the session menu move to each pane’s title bar; permission mode, model and context move to either side of the Home indicator; the + panel fits in one row; confirmation and choice cards use smaller text and buttons; and bars you do not need while typing are hidden so the input field stays visible. The space above and below the notch or Dynamic Island shows today’s usage and the number of sessions, sessions waiting for confirmation and errors. Content stays clear of the notch, Dynamic Island and Home indicator.
- **Alerts When VS Code Shows a Dialog** (Mac, iPhone): When VS Code shows a dialog that needs your attention — for example, Remote-SSH cannot connect, “Cannot reconnect” after a disconnect, “Workspace does not exist” because a remote folder is temporarily unavailable, or a save prompt before closing — Kiteline sends the dialog text to your phone and shows it at the top of the session list until the dialog closes. Nothing is sent while you are using the computer. For connection-related dialogs, tap Try Reconnecting on your phone: Kiteline presses Retry or Reload Window in the dialog for you, or closes the dialog and reloads the window when there is no such button.
- **Alerts When a Connected Computer Goes Offline** (Mac, iPhone): If Kiteline loses its connection to a computer connected over SSH for more than a minute (its sessions temporarily disappear from the list), you get a notification and the reason is shown at the top of the session list. Tap Try Reconnecting to reconnect right away; you are notified again once it is back. For both kinds of alerts, you can also press and hold the Lock Screen notification and choose Try Reconnecting.
- **Agent Details and Custom Avatars** (Mac, iPhone, iPad): In a session, tap the agent's avatar or the agent logo before the title (on Mac, click the avatar, or choose Agent Details from the session menu or the sidebar's context menu) to open Agent Details. The avatar and nickname are at the top and can be changed right there. Below them you can see the agent's type and version, whether it runs in the VS Code extension or a terminal, the Kiteline plugin version and the actions available remotely, the session's model and working directory, and the IP address, operating system, processor and current usage of the device it runs on. Choose an avatar from the presets (the agent's logo, the kite, the nickname's initial or an emoji, on nine background colors) or upload an image. Once changed, the agent's avatar in the conversation, the session title bar and the session list update accordingly, and the nickname appears below the title. Use it for the current session only, or for every session of that agent on this computer, including new ones. Avatars and nicknames are stored on the computer and stay in sync on every iPhone, iPad and computer connected to it.
- **Device Details** (Mac, iPhone, iPad): Tap a computer under Connection in iPhone Settings, or tap the processor and memory usage next to a computer's name in the session list (on Mac, click ⓘ next to a computer in Settings > Sources, or click the usage next to a computer's name in a sidebar group) to see its details: host name and the IP address of each network interface; operating system version, architecture, user and uptime; processor model, core count, memory, disk and live usage; which coding agents are installed and their versions; and the Kiteline component version and number of sessions. Computers connected through Remote-SSH are included.

### Improvements

- **Home Screen and Sidebar Layout** (iPhone, Mac): On iPhone, Today and Today’s Usage now share a row, and To-Dos, Favorites, Projects and History appear as four square tiles in one row, aligned with the cards above. On Mac, To-Dos, Projects and Favorites share one row in the sidebar for a more compact layout. The counts on To-Dos and Projects appear as accent-colored badges, and To-Dos counts only your own to-dos; new items an agent asks you to handle appear as a red badge.
- **Skills for More Coding Agents** (Mac): The screenshot, web test report, and to-do and key info skills are now installed for Claude Code, Codex, OpenCode, DeepSeek Harness and other coding agents on this computer and on remote computers, and Kiteline recognizes which session used a skill. Skill content can be updated online without updating Kiteline.
- **Message Rope in Split View** (Mac, iPad, iPhone in landscape): When two sessions are open side by side, both copies of a letter, the sender's and the receiver's, are connected by a rope that hangs naturally. When the other letter scrolls out of view, the rope attaches to the top or bottom edge of its column to show whether it is above or below. As each column scrolls, the rope stretches and sways; you can drag the rope and it springs back when released. On iPhone and iPad, the rope hangs in the direction the device is tilted. The rope stays faint so it does not get in the way, and becomes clear when you point at either letter or at the rope. You can turn it off under Messages Between Sessions in Settings.
- **Images Read by Claude Shown Inline** (iPhone, Mac): When Claude reads an image or takes a screenshot, the image now appears as a thumbnail right below that step, so you no longer need to open the step to see it. Open it to swipe through every image in that group of steps.
- **Swipe Between Images** (Mac): When viewing an image, swipe left or right with two fingers on the trackpad, or drag the image sideways, to go to the previous or next image. Zoomed-in images still pan as before.
- **Smoother Multi-Column Split View** (Mac): With several session columns open, the interface no longer refreshes as a whole every time a computer reports a status update, noticeably reducing CPU usage. Adding a column or switching between columns no longer causes long freezes, and the working timer at the bottom of a busy session no longer forces the whole column of messages to be laid out again every second.
- **Lower Resource Usage** (Mac): The menu bar icon animation is no longer redrawn frame by frame. When the system is low on memory, the idle on-device speech recognition model is released right away (about 1–2 GB) instead of after 30 minutes. The virtual display now refreshes less often, reducing the system's compositing load without affecting message delivery.
- **One-Click Copy for Code** (Mac, iPhone, iPad): Code blocks, commands, tool input and output, and expanded thinking now have a copy button in the top-right corner (it appears on hover on Mac and is always shown on iPhone and iPad). Click it to copy the whole block; the button briefly shows a checkmark. On Mac you can also select part of the expanded thinking text and copy it.
- **Drag Handles on Split Dividers** (Mac, iPad): When the pointer rests on the divider between two columns (or two stacked panes), a small round handle with arrows appears at the pointer to show that you can drag left and right (or up and down) to resize. The handle follows the pointer and is highlighted while dragging. On iPad, the handle always sits in the middle of the divider. Double-click the divider to even out the sizes again.
- **Leaner Live Sync** (Mac, iPhone, iPad): When the computer syncs the session list to your phone, it now sends only what changed instead of the full list every time, cutting live-connection traffic by about 80% and saving data and battery on cellular and remote access. Takes effect once both the computer and the phone are updated.
- **Sessions Open Elsewhere Are Taken Over Automatically** (Mac): When a session is still open in a terminal or another window, or a VS Code window has just reloaded, Claude Code reports that the session is still open somewhere else and disables the input box. When you send a message from your phone, start a new task or resume a session, Kiteline now chooses Open here anyway and then sends your message.

### Bug Fixes

- **Tab Dragging Works Like VS Code** (Mac, iPad): A dragged tab now follows the pointer. Over a tab bar, an indicator shows where it will be inserted, so you can reorder tabs or move them to another split. Over a split's conversation area, highlighting the whole area moves the tab into that split, and highlighting one half splits off a new pane on that side. Press Esc to cancel a drag. On iPad, drag the title bar at the top of a split the same way; dropping it in the middle of the other split swaps the two. Fixes dragging a tab moving the whole window when the tab bar sits at the top of the window, and drops on another split having no effect.
- **Images Read in DeepSeek Harness Can Be Viewed** (iPhone, Mac): Fixed an issue where opening a step that read an image in a DeepSeek Harness session showed a file description instead of the image. Also fixed images you send in DeepSeek Harness not loading on your phone.

### Removed

- **To-Dos No Longer Guessed from Replies** (Mac, iPhone): Kiteline no longer guesses "things you need to do" from Claude's replies and asks whether to add them to your to-dos. Coding agents now add to-dos on their own when they are actually needed, so things that are not to-dos are no longer reported as to-dos.

## 3.49.7 (2026-10-25)

### New Features

- **Close Sessions** (iPhone, Mac): Each session card in the session list now has a close button in its top-right corner (on Mac it appears when you hover over the card), the session menu includes Close Session, and on iPhone you can also swipe left on a session to close it. Closing a session also closes its tab in VS Code (terminal sessions are sent /exit), so Claude ends the session and frees up resources on your computer. Closed sessions can be resumed from History. Codex, OpenCode, DeepSeek Harness and Qwen Code sessions can be closed as well: OpenCode and Qwen Code quit their terminal interface, while Codex (terminal) and DeepSeek Harness sessions are archived there, so you can find them again in each app.

### Bug Fixes

- Fixed an issue where the iPhone app quit unexpectedly when opened by tapping a push notification.
- Fixed an issue where, after turning on the virtual display, Kiteline's own windows were sometimes moved onto it as well, leaving only the menu bar icon and making the main window impossible to open. Now only VS Code windows stay on the virtual display, and windows from other apps that end up there are moved back automatically.
- Fixed an issue where the session tab bar was occasionally covered by a blur, making tabs and buttons hard to see.

## 3.49.6 (2026-10-25)

### Improvements

- **Less Unnecessary Redrawing** (Mac): Conversation content is now redrawn only when a display actually changes, reducing CPU usage.

### Bug Fixes

- Fixed an issue where toolbar buttons in pop-up windows opened from a conversation, such as the image viewer, sat right against the edges of their button backgrounds. When the window is narrow, buttons that don't fit move into the » menu on the right.

## 3.49.5 (2026-10-25)

### Improvements

- **Undelivered Messages Are Flagged** (iPhone, Mac): If a message you send doesn't reach Claude (for example, because it's still in the VS Code input), it's now marked as not delivered instead of disappearing silently.

### Bug Fixes

- Fixed an issue where text in Mac conversations appeared upside down after a display was turned off and on again, until the window was minimized and restored.
- Fixed an issue where keys typed while Kiteline was delivering a message could land in the VS Code input, leaving the message unsubmitted and merged with the next one. Anything you type during delivery is now passed back to where you were typing once delivery finishes.

### Security

- Fixed an issue where sending a message while Claude was waiting for your confirmation (allow or deny, or a choice of options) would press Return on the default option in the confirmation. Kiteline now asks you to choose in the confirmation card first, and the message is not sent.

## 3.49.4 (2026-10-24)

### New Features

- **Open Source Licenses** (iPhone, Mac): Settings > About now includes Open Source Licenses, which lists the open-source software used by Kiteline along with the full text of each license. You can search by name.

### Improvements

- **DeepSeek Harness Now Turned On Manually** (Mac): DeepSeek Harness doesn't offer an interface for third-party apps, so Kiteline has to read the connection key it stores on your computer in order to connect. So that you can make an informed choice, this plugin is now off by default, including if you were already using it. To keep using it, open Settings > Plugins, expand How It Connects to review the details, and turn it on. Other plugins are not affected.

## 3.49.3 (2026-10-24)

### Bug Fixes

- Fixed an issue where some messages in the English interface (plugin installation and syncing, remote sessions, new tasks, and messages between sessions) were still shown in Chinese.

## 3.49.2 (2026-10-24)

### Bug Fixes

- Fixed an issue on Mac where buttons such as Done and Cancel in pop-up windows were cut off, or their text extended past the button, when using a larger text size or the rounded font. Buttons on the right side of the image viewer are no longer cut off by the window edge.

## 3.49.1 (2026-10-24)

### New Features

- **Favorites** (iPhone, Mac): Touch and hold (iPhone) or right-click (Mac) a message in a conversation and choose Add to Favorites to save its text and images. Favorites are stored on your computer and are kept even after the session ends or its history is cleared; favorites you add on your phone appear on your computer right away, and vice versa. The Mac sidebar and the iPhone home screen now include Favorites, where you can search, copy and remove favorites, and click Original Message to jump back to where the message appears in the conversation.

### Improvements

- **Plugins Page Shows Where Each Agent Is Installed** (Mac): The Plugins page now checks this Mac and remote hosts connected through Remote-SSH, and shows which host an agent is installed on. Plugins for agents installed only on a remote host are now installed automatically as well.
- **New Coding Agents Display Fully Without an App Update** (iPhone, Mac, Apple Watch): Session icons, how the agent is named in conversations, the options on confirmation cards, explanations for view-only sessions, and new kinds of conversation content are now provided by the plugin on your computer. Supporting a new agent only requires installing its plugin on your computer.
- **Session Buttons Match What Each Agent Supports** (iPhone, Mac): Buttons such as Permission Mode, Model and Effort, Compact Context, Subagents and Tests now appear only for agents that support them.
- **View-Only Sessions Explain Why** (iPhone, Mac): When a session is view-only, the message field now explains why — for example, when Qwen Code isn't running in tmux.
- **Update Prompt When a Newer App Is Needed** (iPhone): If a plugin on your computer requires a newer version of Kiteline to display fully, the home screen and the affected sessions show a prompt. Tap it to update in the App Store.
- **Session List Slides Over Conversations in Portrait** (iPad): In portrait, showing the session list no longer squeezes the conversations on the right, and split conversations keep their width. The list hides automatically after you choose a session. In landscape, the list and conversations still appear side by side.
- **Full-Height Interface** (iPad): The status bar is now hidden by default so Kiteline extends to the top of the screen. You can show it again in Settings > Appearance.

### Bug Fixes

- Fixed an issue where the Mac sidebar's context menu and the Session menu showed Claude Code–only actions such as Permission Mode and Compact Context for Codex and other sessions. The Interrupt menu item now shows the agent's name.
- Fixed an issue where text in conversations on Mac couldn't be selected and copied by dragging with the mouse.
- Fixed an issue where the version and capabilities on the Plugins page did not refresh until the next update check after a plugin was installed, rolled back, or turned on or off.
- Fixed an issue where a plugin version revoked by Kiteline stayed in use. Checking for updates now rolls back to the last working version automatically.
- Fixed an issue on iPad where the kite at the top of the session list was partly hidden and covered the To-Dos button.
- Fixed an issue on iPad where conversations went blank or jumped to a different place after showing or hiding the session list or rotating the screen. Conversations at the bottom now stay at the bottom, and conversations you've scrolled back through stay on the same message.
- Fixed an issue where pasted messages, including messages sent from your phone, showed extra markup in conversations.
- Fixed an issue on iPad where there was too much empty space below the buttons at the bottom of conversations.

- Fixed an issue where the buttons at the top of the image viewer on Mac were bunched in the middle and didn't look like buttons. The previous/next, zoom, copy, save, share and other buttons are now in the window toolbar, with the title on the left and the buttons on the right; when the window is narrow, the remaining buttons move into the » menu.
## 3.49.0 (2026-10-24)

### New Features

- **DeepSeek Harness Support** (iPhone, Mac, Apple Watch): Kiteline can now view and control DeepSeek Harness sessions, including the desktop app and the command-line version started in web mode. The session list shows their work status and latest reply, and you can view the full conversation, send messages and images, approve or reject actions, answer questions and interrupt. DeepSeek Harness approvals apply to a single action only, so confirmation cards do not offer "Allow, and Don’t Ask Again in This Session".
- **View Proma Sessions** (iPhone, Mac, Apple Watch): While Proma is open, the session list shows recently used Proma sessions, whether they are working and their latest reply, and you can view the full conversation. Proma does not yet offer remote control, so replies and confirmations still need to be made in Proma on your computer.
- **New Plugins Page in Settings** (Mac): Lists the coding agent plugins Kiteline supports (Codex, OpenCode, DeepSeek Harness and Proma), with each plugin's version, whether its agent is installed on this computer, and what it can do in each form (CLI, VS Code extension, desktop app) on Mac, Windows and Linux: Read (view sessions and history), Write (send messages and add to a running turn), Execute (approve commands, answer questions and interrupt), or Read-only, along with whether it has been tested on that platform. Each plugin can be turned on or off; when turned off, Kiteline stops connecting to that agent and removes the Kiteline components installed in it.
- **Automatic Plugin Updates** (Mac): Kiteline regularly checks for new versions of official plugins and installs them automatically, so supporting a new coding agent or a new version of an agent no longer requires updating Kiteline. Remote hosts connected through Remote-SSH use the same plugins automatically, stored separately so they don't affect Kiteline installed on that host. Plugins are signed by Kiteline and only verified versions are installed; if a new version runs into problems, Kiteline rolls back to the last working version. Plugins you restore to the built-in version are no longer updated automatically. If a new plugin requires a newer Kiteline, the Plugins page offers "Update and Install" and installs the plugin once Kiteline has been updated.
- **Error Reports for Plugins** (Mac): When a plugin runs into a problem, a notice appears in the top-right corner of the screen (without switching away from your current window), and you can choose to send an error report from your own email app. The report includes only the plugin and agent versions, your system, and where the error occurred, with no conversation content, and you can review it before sending.
- **Zoom In and Out on Images** (Mac): The image viewer supports pinch to zoom on the trackpad, scrolling with ⌘ or ⌥ held down, and double-clicking to switch between Fit to Window and Actual Size; once zoomed in, drag to look around. You can also use the zoom buttons at the top, or press ⌘+, ⌘-, ⌘0 (Actual Size) and ⌘9 (Fit to Window). Image files in the Files panel, and screenshots attached in the message box, new tasks and to-dos, can also be clicked to view them larger.

### Improvements

- **Panels Can Be Moved and Resized** (Mac): Files, Changes, Tests, Agent map, Session Info, Search in Conversation, Permission Mode, Model, New Task, To-dos, the image viewer and confirmations now open as separate small windows centered on the conversation they belong to (the pane in a split view). Drag the title bar or any empty area to move them anywhere, drag an edge or corner to resize them, and keep viewing and using the conversation while a panel is open.
- **Claude Code Avatar Uses Its Logo** (Mac): In conversations, the Claude Code avatar now shows the Claude Code logo instead of the ✳︎ character, consistent with other agents.
- **No Confirmation Needed When Switching Sessions** (Mac): When Kiteline switched sessions or started a new task, a newly installed VS Code first asked whether to allow the Claude Code extension to open a link and whether to allow an external application to open the project folder, so messages couldn't get through while you were away from your computer. Kiteline now allows the Claude Code extension to open links automatically, and opening project windows no longer asks for confirmation. If VS Code still shows a confirmation, Kiteline keeps VS Code in the foreground and lets you know on your phone so you can respond on your computer.
- **Know What VS Code Is Waiting For When Starting Tasks** (Mac): When you start a new task from your phone and the project folder isn't trusted in VS Code yet (VS Code opens it in Restricted Mode, where the Claude Code extension doesn't run), or VS Code shows a dialog that needs your attention on the computer, Kiteline tells you on your phone right away what's wrong and what to click, instead of reporting after 45 seconds that the task couldn't be submitted.
- **New Readiness Check: VS Code Allows Claude Code Links** (iPhone, Mac): Shows whether Kiteline can switch sessions without VS Code asking for confirmation. If it can't be set up automatically, it lists the steps to take on your computer.
- **Smoother First Use of VS Code** (Mac): When Kiteline opens VS Code for the first time, it skips VS Code's sign-in welcome screen so it doesn't block your new task.
- **OpenCode Switch Moved to Plugins** (Mac): "Install the Kiteline plugin for OpenCode" in Settings > General is now managed by the OpenCode switch on the Plugins page. If you turned it off before, it stays off.

### Bug Fixes

- Fixed an issue where the context usage of OpenCode sessions was shown as 100% in the session list.
- Fixed an issue where a confirmation shown by VS Code while Kiteline was switching sessions was covered by other windows before you could click it, so it seemed to disappear on its own.
- Fixed an issue where, in the English interface, the result shown after starting a new task or resuming a conversation from your phone didn't read correctly.

## 3.48.1 (2026-10-24)

### Bug Fixes

- Fixed an issue where, with Reduce Motion turned on in macOS, the dashed lines between sessions in the session list didn't flow and the kite didn't fly. These effects are now controlled by the switches in Kiteline Settings → General → Messages Between Sessions.
- Fixed an issue where Kiteline on Mac quit immediately after launch when the same Claude Code session was open in two VS Code windows at the same time.
- Fixed an issue where, after Claude Code automatically compacted the context, the summary of the earlier conversation appeared in the conversation as a message sent by you. It now appears as "Context compacted"; open it to view the summary.

- Fixed an issue where View Full Transcript for a subagent in the Agent map was always empty.
- Fixed an issue where, in the English interface, notices in conversations such as API errors and interruptions still appeared in Chinese, and project status labels on the Projects page included Chinese text.

## 3.48.0 (2026-10-23)

### New Features

- **Kite Messenger** (iPhone, Mac): When one Claude Code session messages another with SendMessage, a kite flies across the session list from the sending session to the receiving one, trailing a kite line, and a ripple spreads around the receiving session's avatar as it lands. When the sessions are open in split panes on the Mac, the kite flies between their tabs. If the receiving session isn't on screen, the kite flies to the edge of the list and shows that session's name. Tap it to open the session.
- **Kite Lines** (iPhone, Mac): In the session list, dashed lines link sessions that exchanged messages in the last 15 minutes. The dashes keep flowing in the direction of the message, with arrows pointing to the receiving session: lines to sessions above run along the left of the avatars, and lines to sessions below run along the right. Older lines gradually fade.
- **Letters in Conversations** (iPhone, Mac): Messages a session sends and receives appear in the conversation as letters: the heading shows which session it's to or from, a kite postmark in the corner shows when it was sent, followed by the subject, body and signature, marked Delivered, Read, Replied or Not Delivered. Tap the heading to jump to the other session.
- **Messages Between Sessions on Apple Watch** (Apple Watch): Session details list the latest messages the session sent and received.
- **Choose Which Effects to Show** (iPhone, Mac): Turn Kite Messenger, Kite Lines and letters in conversations on or off individually in Settings → Messages Between Sessions on iPhone, or in Kiteline Settings → General → Messages Between Sessions on the Mac.
- **Service Notices and Update Alerts** (iPhone): Important notices, such as scheduled maintenance, appear at the top of the session list. Tap one for details, or dismiss it. When a new version is available on the App Store, an alert appears at the top of the session list and in Settings → About. Tap it to update.
- **Update Check** (Mac): When a new version is available, a green arrow appears at the bottom of the main window's sidebar (it's hidden when there's no update). Click it to see what's new. Once you confirm, the update downloads in the background with a progress bar and installs automatically, and Kiteline asks you to restart to start using it. Choose Later to finish the update the next time you quit Kiteline. You can also choose Kiteline → Check for Updates… at any time.
- **Open at Login** (Mac): The first time you run Kiteline after installing it, Open Kiteline at Login is turned on. You can turn it off in Settings → General.

### Improvements

- **Automatic Connection to Remote Projects** (Mac): When you start a new task, resume a session or open a project in VS Code for a project on a Remote-SSH host, Kiteline opens VS Code if it isn't already running, connects to the host and opens the project folder. If the Remote-SSH extension isn't installed in VS Code, it is installed automatically. If the Claude Code extension isn't installed on the remote host, it is installed there automatically (about 1 minute the first time) before the session starts. If the host's key file is set only in Kiteline, you're prompted to add it to your SSH configuration.

### Bug Fixes

- Fixed an issue where pinyin not yet converted with a Chinese input method could suddenly disappear from the conversation input field on Mac. The input field now also grows when the text being composed wraps to a new line.
- Fixed an issue where VS Code windows opened by Kiteline could fail to connect when the Remote-SSH host address included a user name or uppercase letters, or used a non-default port.

## 3.47.0 (2026-10-23)

### New Features

- **Interface Language Follows the System** (iPhone, Mac, Apple Watch): When the language is set to Follow System, Kiteline appears in Chinese on a Chinese system and in English on any other language. You can still choose Simplified Chinese or English manually in Settings.
- **English on Apple Watch** (Apple Watch): Apple Watch and its complications follow the language selected on iPhone.
- **Daily Report and Morning Briefing in Each Phone's Language** (iPhone, Mac): The daily report and morning briefing are written in the language selected on each phone. Notifications on the Mac follow the Mac's interface language.

### Improvements

- **English Interface Refinements** (iPhone, Mac): Counts now use singular and plural forms (for example, 1 file, 3 files). Longer English labels on buttons, segmented controls and summary cards have been resized or reworded so they're no longer cut off. Chart legends, source connection notices and computer text in demo mode now also appear in English.

## 3.46.0 (2026-10-23)

### New Features

- **English Interface** (iPhone, Mac): You can now switch the interface language to English in Settings: on iPhone, go to Settings → Appearance → Language; on the Mac, go to Kiteline Settings → General → Appearance → Language. The change takes effect immediately without restarting, and iPhone and Mac are set separately. Once switched, interface text, alerts and status from your computer, readiness checks, release notes, the activity log and system permission descriptions are shown in English.
- **Push Notifications in Each Phone's Language** (iPhone): Lock-screen notifications are sent in the language selected on each phone.

## 3.45.0 (2026-10-22)

### New Features

- **New Brand Mark: Kite** (Mac, iPhone, Apple Watch): The app icon is now a solid-color, paper-cut Beijing swallow kite flying diagonally toward the upper right, with the two strings at its chest converging into a single kite line. The launch screen, onboarding, subscription page and Mac menu bar icon are updated to match.
- **Kite at the Top of the Window** (Mac): A kite sits at the top of the main window, with its head and wingtips extending above the top edge of the window. It drifts up and down and sways side to side in the wind, and its kite line hangs down to the top of the sidebar. Its color follows the accent color. The kite does not respond to the mouse, and its animation pauses when the window is obscured. It can be turned off in “Settings → General → Appearance.”
- **Kite at the Top of the Home Screen** (iPhone): A kite flutters in the navigation bar at the top of the session list, with its color following the accent color. It flies away when the list is scrolled or searched, and flies back when the list returns to the top. It can be turned off in “Settings → Appearance → Accent Color, Font and Text Size.”

- **VS Code in a Virtual Screen** (Mac): Click the display button in the menu bar panel or at the lower left of the main window to move the VS Code window to an invisible virtual screen. When Kiteline sends messages or handles approvals, VS Code no longer appears in front of you, and the mouse does not enter the virtual screen. To view VS Code, click the button again or click “Open in VS Code” to move the window back; when Kiteline quits, the window automatically returns to its original position. This can also be turned on or off in “Settings → General.”
- **Support for Codex and OpenCode** (iPhone, Mac, Apple Watch): In addition to Claude Code, Kiteline can now view and operate sessions of OpenAI Codex and OpenCode. The session list shows their working status, latest reply and context usage; the conversation page shows the full conversation, the commands run and file changes; commands that need approval can be allowed or denied directly, and questions can be answered directly; you can also send messages (including images) or interrupt the current operation. No keystroke simulation is needed, and Codex or OpenCode does not need to be in the foreground. Computers connected through SSH are also supported. Codex terminal sessions, the VS Code extension, and Codex sessions in the ChatGPT desktop app are all supported with no setup required. Kiteline installs a plugin for OpenCode automatically, which takes effect after OpenCode is restarted; it can be turned off in “Settings → General → Agent Integration.”
- **Agent Icons and Grouping by Agent** (iPhone, Mac, Apple Watch): The session list, menu bar panel and conversation page title show the icon of the agent that owns each session (such as Claude Code), so sessions are easy to tell apart when several agents are in use. View Options adds a “By Agent” grouping, and search also accepts an agent name to find sessions.
- **Session Tabs** (Mac): At the top of each split on the right is a row of tabs, used the same way as in a browser. A session opened from the left sidebar opens in a new tab in the current split; the tab stays after you switch, click it to switch back, and click × to close it. Click “+” to create a new tab. Drag tabs to reorder them, move them to another split, or drag them to the edge of a split to separate them out. Right-click a tab to close other tabs or the tabs to its right. ⌘T creates a new tab, ⌘W closes a tab, ⌃⇥ / ⌃⇧⇥ or ⇧⌘] / ⇧⌘[ switches tabs, and ⌘1 through ⌘9 jump to a tab. Closing the window is now ⇧⌘W.
- **Computer Status** (iPhone, Mac): In the session list, the CPU usage and memory usage (used / total) of the computer are shown to the right of the machine name and updated every 5 seconds; the ring turns orange or red when usage is high. The computer name below the page title, the group headers when grouped by source, and the computer name beside each project group are all shown with it. Tap to view detailed figures such as the CPU core count and available memory. Computers connected through SSH are also supported, and the status appears in the group headers of the Mac main window sidebar.

### Improvements

- **Tab Bar Replaces the Window Title Bar** (Mac): The Files, Changes, Tests and Open in VS Code buttons have moved to the tab bar of each split. The top row of tab bars now shares a line with the window title bar, giving the conversation area more room. Context usage is now shown uniformly below the input field. When a split is narrow, the buttons are automatically collected into a More menu. The horizontal and vertical split buttons are now square icons.
- **Attach Images to New Tasks** (Mac): The New Task panel now uses a multi-line text field and supports Dictation. Press ⌘V in the text field to paste a screenshot, drag images into the panel, or choose images from Files or Photos, up to 6 images. Scheduled tasks also support this. Press Return in the text field to start a new line, and press ⌘↩ to start.
- **Paste Clipboard Images into New Tasks** (iPhone): When the clipboard contains an image, the image attachment row of a new task shows a Paste button.
- **Sidebar Selection Style** (Mac): Selected items in the left session list now use a light accent-color background with a thin border, matching the entries at the top. They no longer display a solid, highly saturated background.
- **Kite While Thinking** (Mac, iPhone, Apple Watch): While Claude is working, the status line on the conversation page, the badge on the session list avatar and the working status on the watch are replaced by a small kite that sways in the wind and moves closer and farther away. Its color follows the accent color.
- **Return to the Previous App After Sending** (Mac): After sending a message, handling an approval or creating a new task from Kiteline or the phone, the foreground is returned to the app you were using before, instead of staying in VS Code.
- **Redesigned Add to To-Dos Panel** (Mac): The title and source are placed at the top. The to-do content uses a multi-line text field: Return starts a new line, ⌘↩ adds the item, and Esc cancels. Screenshots can be dragged directly into the panel, pasted with ⌘V in the text field, or chosen from Files or Photos. Hover over a thumbnail to remove it.
- **Dictation** (Mac): When recording or editing to-dos, answering Claude's questions or creating a new task, click “Dictation” or the microphone button to start speaking. Click again to transcribe the speech into text, which is appended after the content already entered. On first use, allow Kiteline to access the microphone.
- **Uninterrupted Connection When Switching Networks** (iPhone): With Remote Access turned on, when switching between Wi-Fi and cellular, the connection moves to a new route in the background, so conversations and live status are no longer interrupted. When on the same Wi-Fi as the computer, the app connects directly; after leaving that network, it connects through the relay, and when Wi-Fi is available again, it automatically resumes a direct connection. It also reconnects faster when the signal is unstable or the network recovers.
- **Interface Text Applies to All Agents** (iPhone): The onboarding screens, the subscription page and the system permission descriptions shown on first launch no longer mention only Claude. They now apply to Claude Code, Codex and OpenCode alike.
- **Demo Mode Update** (iPhone): Sample sessions now include Codex and OpenCode, so you can try the full flow of to-do recognition, adding to To-Dos and jumping back to the original message. Sample images in conversations display correctly.
- **Remember Split Layout** (Mac, iPad): The layout of the right-hand split, the tabs open in each split and the position of the divider are saved automatically. After quitting or updating Kiteline, reopening it restores them as they were.
- **Pause Reading Aloud While Recording** (iPhone, iPad): With Read Aloud turned on, nothing is read aloud while you hold to talk or dictate, and any content being read stops immediately. New replies and updates from other sessions received during recording are read aloud in order after recording ends.

### Bug Fixes

- Fixed an issue where, when creating a new task or clicking “Open in VS Code,” a project not yet open would replace the most recently used VS Code window and interrupt the running sessions in it. Such projects now always open in a new window.
- Fixed an issue where clicking “Open in VS Code” for a local session opened the project folder in Finder instead of VS Code.
- Fixed an issue where, after Wi-Fi was disconnected, iPhone could not connect to the computer and required the app to be reopened to recover.
- Fixed an issue where, if you released the Hold to Talk button too quickly, or if recording was interrupted by a phone call or Control Center, the microphone kept recording.

## 3.44.0 (2026-10-22)

### New Features

- **Support for iPhone Duo Foldable**: When closed, the top of the home screen shows an overview dashboard with today's usage and the number of sessions that are running, awaiting approval, have new messages or have errors. When open, the left column shows the session list and the right column shows session details. When half-folded, the conversation page is split along the crease into a message area and a status and input area.
- **Pairing Can Be Completed Through the Relay**: When Remote Access is turned on, scanning the QR code to pair also tries both the local network and the relay. When entering a pairing code, if the computer cannot be found on the local network, pairing can be completed through the relay, and you must tap Allow on the computer to confirm. At any one time, a pairing code corresponds to only one computer.
- **iPhone Launch Screen**: When the app opens, it shows the brand launch screen and transitions to the home screen with an animation, so a brief black screen no longer appears. When Reduce Motion is turned on, the screen only fades out.
- **Paste Clipboard Images** (iPhone): When the clipboard contains an image, the input bar and the To-Dos “Attach Screenshot” option show a Paste button. Tap it to attach the image.
- **To-Do Attachments and Image Storage** (Mac): The To-Dos “Attach Screenshot” option supports choosing image files or dragging images in directly. When viewing a large image, “Save…” (which saves the original image) and “Share” are now available.
- **Ignore All To-Dos at Once** (iPhone, Mac): On the To-Dos page under “Not Yet Added,” when there are two or more items, you can ignore them all at once. Newly recognized items will still be prompted afterward.

### Improvements

- **Redesigned Mac Sidebar** (Mac): Today, To-Dos, History, Usage and Projects are now entry cards in two columns, showing icons, counts and brief descriptions. A red badge appears on To-Dos when there are newly recognized items. Usage refreshes automatically every 5 minutes. The “Sessions” column adds the same view options as on iPhone (grouping, sorting and filtering by computer) as well as status filtering, and pinned sessions are listed first.
- **Mac Sidebar Bottom Buttons** (Mac): The Sources, phone count, QR code and Settings buttons are enlarged. Each one opens its corresponding settings page when clicked.
- **More Relaxed Conversation Layout** (Mac, iPhone): The padding inside bubbles and tool step cards is increased, and the spacing between messages as well as between paragraphs, lists, code blocks and tables is increased. Bubbles for short replies are sized to the width of the text.
- **More Accurate Voice Transcription** (Mac): Mandarin now uses the Fun-ASR-Nano model, which runs offline on this computer. It significantly improves the recognition of proper nouns and punctuation, and recordings never leave the computer. The model is about 1 GB and is downloaded automatically on first use. Until the download completes, or if recognition fails, the system speech recognition is used automatically. Cantonese, Taiwanese Mandarin and English continue to use system speech recognition. Commonly misrecognized product names (such as Claude Code, Kiteline and VS Code) are corrected automatically.
- **Smoother Scrolling in Long Conversations** (iPhone): Status updates now refresh only the relevant parts, new content is deferred while scrolling, and messages off-screen no longer keep their rendered results. Stuttering and memory use in long conversations are noticeably reduced.
- **Thumbnails for Conversation Images** (iPhone): Images in conversations first show a thumbnail. Tap it to load the original image, which shows its file size and download progress. If loading fails, it retries automatically.
- **Automatic Connection Route Selection** (iPhone): The local network and the relay are both probed, with the local network preferred. When the local network is unavailable, the app switches to the relay immediately, and it switches back automatically when the local network recovers. The status of both routes is shown in “Settings → Connection.”
- **Relay Service Upgrade**: The relay service for Remote Access has been moved to a server with higher bandwidth. The address and how it is used remain unchanged.
- **No Longer Limited to Mac**: Instructions in iPhone and Apple Watch now uniformly use “computer.” Settings paths specific to macOS are shown only when connected to a Mac. On the pairing page, the list of computers supports horizontal swiping when several are found.
- **Formal Interface Wording**: Interface text, prompts and push notification titles on Mac, iPhone and Apple Watch now use formal wording throughout.
- **Redesigned Pairing Page** (iPhone): The page adopts a graphite background, neutral glass and thin borders. The onboarding screens shown on first launch have been adjusted to match.
- **To-Do Hint Card**: Tap anywhere on the card to view the recognized items and add them to To-Dos.
- **Release Notes as a Timeline**: Entries are grouped under New Features, Improvements, Bug Fixes and Security, with text in formal language. On Mac, release notes open in a separate window within the app (“Settings → About → Release Notes,” or the menu “Kiteline → Release Notes…”) instead of a browser.

### Bug Fixes

- Fixed an issue where ⌘V could not paste screenshots into the conversation input field on Mac. PNG, TIFF, JPEG, HEIC, GIF and WebP formats are now supported.
- Fixed an issue where “Share” did not respond when viewing a large image on iPhone. The top-right corner now offers “Save to Photos” and “Share,” and long-pressing an image also allows sharing. Both use the original image.
- Fixed an issue where viewing a large original image over the local network kept loading and never displayed.
- Fixed an issue where connecting through the relay failed after leaving Wi-Fi, requiring the app to be reopened (iPhone).
- Fixed an issue where the Mac HTTPS service stopped responding after a system network service error, requiring Kiteline to be restarted. It now recovers automatically.
- Fixed an issue where the conversation page could be dragged left and right.
- Fixed an issue where, after splitting the Mac main window, adjusting the window width caused layout errors and high CPU usage. The minimum width of each split column is now 320.
- Fixed an issue where new messages in the conversation page occasionally did not appear, leaving large blank areas (iPhone, Mac).
- Fixed an issue where sending content to a VS Code session that had not yet received a message would put the message into a newly opened blank tab. When the target session cannot be determined, VS Code is no longer operated on, and the reason is explained.
- Fixed an issue where the version number shown on the Mac About page was lower than the actual version.
- Fixed an extra space in the “Unable to Connect to Computer” message.

### Security

- The plaintext HTTP port is now open only on this computer, and only HTTPS is provided on the local network. The QR code in Phone Access is now an HTTPS link (Mac, Windows, Linux).
- The pairing QR code now uses a one-time pairing token (valid for 10 minutes and invalidated once one device has paired) and no longer contains the master token.
- Images with more than 60 million pixels are no longer decoded, preventing abnormal images from exhausting the memory of the computer or iPhone.
- Push subscriptions now accept only push tokens from the iPhone app and HTTPS addresses from browser push services, and limit the number of subscriptions per device.
- Access to the data directory (containing tokens, private keys and logs) is restricted so that only the current user can read and write it.

### Removed

- The desktop app no longer provides a web app. Visiting the local service address in a browser shows only connection instructions; please use the Kiteline app on iPhone. The Windows and Linux console has likewise removed “Open Web App.”

## 3.43.0 (2026-10-21)

### New Features

- **To-Dos**: When Claude's reply includes items that need your attention, a prompt below the message reads “N things need your attention.” You can check the items, edit them, and add them to To-Dos. You can also touch and hold any Claude reply to add it manually.
- **To-Dos Page** (iPhone, Mac): Items are grouped by their source message. Tap an item to go to the original message. You can mark items as done, delete them, edit them, and add them manually. To-Dos are saved on your computer and sync across your devices in real time. They remain viewable while offline.
- **To-Do Reminders**: When a running session identifies a new item, the Today card and the in-app banner show a prompt. Task-completion notifications also include the number of pending items.
- **To-Do Editing**: Uses a multiline text field, with support for Hold to Talk and attaching up to 9 screenshots.

### Improvements

- When answering Claude's questions, you can use Hold to Talk after selecting “Other.” The Quick Replies text field now supports multiple lines.

### Bug Fixes

- Fixed an issue where the iPhone app did not receive banner alerts while in the foreground and the notification count did not increase.

## 3.42.0 (2026-10-21)

### New Features

- **Renamed to Kiteline**: The product has been renamed from TARS to Kiteline, and the app icon and Mac menu bar icon have been updated. Your data, pairings, and system permissions are kept after upgrading, so you do not need to pair your phone again. On first launch, macOS may request local network access again.
- **Mac Signing and Notarization**: The Mac app is a universal app that supports Apple silicon and Intel models (macOS 14 or later). It is signed with Developer ID and notarized by Apple.
- **Apple Watch App**: Raise your wrist to view actions awaiting approval and to allow or deny them. Supports permission confirmation, plan approval, and answering questions. On Series 9, Ultra 2, and later models, you can use Double Tap to allow; dangerous commands require a second confirmation. You can also view the session list and details, reply to or interrupt sessions, check usage, and use four watch face complications. The watch connects to your computer through iPhone and refreshes only when you raise your wrist, to save battery.
- **Apple Watch Settings**: Adjust watch options in “Settings → Apple Watch” on iPhone, or in “Kiteline Settings → Apple Watch” on Mac. Settings stay in sync on both devices.
- **Session Split View** (Mac, iPad): Split the session area into multiple panes, nested as you like (up to two on iPad). Drag sessions in from the sidebar, and drag the divider to resize panes.
- **Wide-Screen Split Layout** (iPad, iPhone): The session list appears on the left, and the conversation appears on the right.
- **Voice Input for New Tasks**: The input fields for new tasks and scheduled tasks support Hold to Talk.
- **Privacy Policy, Terms of Use, and Support Pages**: View them in “Settings → About” on iPhone, on the subscription page, and in “Kiteline Settings → About” on Mac. They are available in both Chinese and English.

### Improvements

- **Native Conversation View on Mac**: The Mac conversation view now uses the same interface as the iPhone app. Press Return to send, press ⌘V to paste screenshots, or drag in images. Files, Changes, and Tests panels open one layer at a time, and you can press Esc to close them.
- **Expanded Mac Menus**: Added “Settings…” (⌘,), “New Task…” (⌘N), “History” (⌘Y), and a “Session” menu (Search, Project Files, Changes and Test Reports, Session Info, Permission Mode, Model, Compact Context, Interrupt, and more).
- **Mac Interface Details**: The Settings window is wider, so all tabs are visible at once. Panels now share a consistent style, with the title at the top left and “Done” at the bottom right. Tips appear above all other content and are no longer hidden by panels. History supports grouping.
- **More Reliable New Task Submission**: The Mac app clicks the send button in a new VS Code tab directly, so tasks can be submitted even when VS Code is not in the foreground. If a task cannot be submitted within 45 seconds, a push notification is sent with the reason.
- Before sending a message or handling an approval, if another app has moved VS Code to the background, the Mac app first brings it back to the foreground.
- Messages in pop-up pages now appear on top and are no longer obscured.
- When you send content to an empty session that has not yet received any messages, the prompt explains the reason and how to resolve it.

### Bug Fixes

- Fixed an issue where an unreviewed command could be approved if Claude moved to the next approval request at the moment “Allow” was tapped (iPhone, Apple Watch). The app now checks the pending request before acting, and if it has changed, the action is not performed and a message is shown.
- Fixed an issue where keystroke requests were automatically resent after a network timeout. Requests are now resent only when it is confirmed that they were not sent, and an explicit notice appears when the outcome is uncertain.
- Fixed an issue where the conversation page could be stretched wider when there were many labels below the input bar or when the text size was large.

### Security

- Relay server logs no longer record IP addresses or device identifiers.

## 3.41.2 (2026-10-20)

### New Features

- **Kiteline Pro Subscription** (iPhone): The free version lets you view sessions over the Wi-Fi network your computer is on. With a subscription, you can use Kiteline on any network, reply, use voice input, send images, handle approvals, and create new tasks. Monthly and annual plans, a free introductory trial, and Restore Purchases are available.
- **Quick Attach for Recent Screenshots** (iPhone): When you tap “+,” a preview of any screenshot taken within the past 3 minutes appears above the button. Tap the preview to attach it.
- **Pasting Screenshots on Mac**: Press ⌘V to paste a screenshot directly, or paste an image copied from Finder. The Edit menu is also now complete.
- **Renaming Sources** (Mac): You can rename each computer in “Settings → Sources,” and the new name is shown on your phone.
- **Appearance Settings** (iPhone): Choose Follow System, Light, or Dark.
- **History Grouping** (iPhone): Group sessions by date, source, or project.

### Improvements

- Updated the iPhone interface with two-color icons. Removed the banner that covered messages, and moved the task list and stall notices to the input area. Only the Stop button beside the input field is kept. Spacing in the bottom input area is now consistent, and the conversation title bar has been simplified.
- Pop-up sheets now adjust their height to fit their content.

### Bug Fixes

- Fixed an issue where the thinking level shown on the phone did not match VS Code.
- Fixed an issue where releasing a drag in a pop-up or list could accidentally trigger a button (iPhone).
- Fixed an issue where the Mac menu bar icon disappeared.
- Fixed an issue where the Permission Mode pop-up had too much empty space at the bottom.

## 3.41.1 (2026-10-20)

### Improvements

- **Faster Connections on Cellular Networks** (iPhone): On a cellular network, the app connects directly through Remote Access instead of trying local network addresses one by one. After you switch networks, the app immediately reselects the connection route, and Settings shows the current route.
- In the input bar, Permission Mode, Model, and Thinking Level are each shown as a single button, and the number of subagents is displayed. The Stop button has moved to the left of “+.”
- Quick Replies appear only while you are typing.
- Tap a file name in a message to open it. The Files page now includes “Change History.”

### Bug Fixes

- Fixed an issue where releasing a drag in a bottom sheet could accidentally trigger a button (iPhone).

## 3.41.0 (2026-10-20)

### New Features

- **Subagents and Background Tasks**: View the status, tasks, tool calls, and results of subagents started by the main agent, as well as the output of background commands.
- **Switch Permission Mode**: Change a session's permission mode on your phone (Manual, Auto-Edit, Plan, Auto), and view the current mode.

## 3.40.1 (2026-10-20)

### Bug Fixes

- Fixed an issue where pauses in a longer voice message while holding to talk caused only the last sentence to be kept.

## 3.40.0 (2026-10-20)

### Improvements

- **Remote Access Uses the Kiteline Relay by Default**: No extra setup is required. You can also switch to a relay server you host yourself in Settings → Remote Access.

## 3.39.0 (2026-10-20)

### New Features

- **Peer-to-Peer Remote Access**: A Tailscale account is no longer required. When you pair your phone with your computer, they exchange keys. Afterward, the connection is made directly whenever possible on any network, and relayed when a direct connection is not possible. All traffic is end-to-end encrypted. Disabling a device immediately disconnects its remote connections.

### Improvements

- The installation package is about half its previous size.

## 3.38.0 (2026-10-20)

### New Features

- **Remote Access**: After you enter a Tailscale key, your phone can connect to your computer even when it is not on the same Wi-Fi network. Replaced by Peer-to-Peer Remote Access starting with 3.39.0.
- **Local Network Pairing**: The iPhone app automatically discovers Macs on the same Wi-Fi network. Enter the 6-digit pairing code to complete pairing.

## 3.37.5 (2026-10-20)

### Improvements

- The pairing QR code now includes the fingerprint of the computer's certificate. The iPhone app verifies it and can establish an encrypted connection without installing a certificate profile.

## 3.37.4 (2026-10-20)

### New Features

- **Paste Screenshots**: Tap the “+” in the input bar, then choose “Paste Screenshot” or “Choose from Library.”

## 3.37.3 (2026-10-20)

### Improvements

- When an image fails to load, the app now switches to a direct download immediately, so images display faster.

## 3.37.2 (2026-10-20)

### Bug Fixes

- Fixed an issue where conversation images sometimes could not be displayed on iPhone. When a download fails, the specific reason is now shown and logged.

## 3.37.1 (2026-10-20)

### Improvements

- After the computer app is updated, the page on iPhone updates automatically without reopening it.

### Bug Fixes

- Fixed an issue where an error in the iPhone image cache prevented conversation images from displaying.

## 3.37.0 (2026-10-20)

### Improvements

- **Adopts the iOS 27 Liquid Glass Design**: The navigation bar, input bar, menus, panels and banners now use Liquid Glass. When Reduce Transparency is turned on, solid backgrounds are used instead.

## 3.36.1 (2026-10-20)

### Improvements

- Notifications are no longer duplicated: while the app is in the foreground, only the in-app banner is shown. Push notifications are sent only when the app moves to the background or the screen locks.

### Bug Fixes

- Fixed an issue where sessions with the tag “Claude Code” could not send messages.

## 3.36.0 (2026-10-20)

### New Features

- **Avatar and Name**: In conversations, your messages show the computer account's avatar and user name by default. You can change them in Settings on iPhone or Mac, and choose a system avatar or a photo from your library.
- **Session List Grouping**: Sessions can be left ungrouped, grouped by source, or grouped by project. Groups can be collapsed; a collapsed group shows a notice when it contains sessions awaiting your approval or with errors.

### Improvements

- The Read Aloud button has moved to the conversation title bar, and a sound wave animation is shown while reading aloud.
- The session “⋯” menu has been redesigned: frequently used actions appear in a grid, thinking level and context usage show their current values directly, and Read Aloud and Mute are now toggles.

### Bug Fixes

- Fixed an issue where, with multiple sessions in the same VS Code window, messages sent from the phone could go to another session. The target session is now verified before sending and before each keystroke; if it cannot be confirmed, the message is not sent and a notice is shown.
- Fixed an issue where playback with the Microsoft voice failed and “Reading Aloud” remained displayed.
- Fixed an issue where a screenshot attached before holding to talk was not sent.
- Fixed an issue where your own screenshots could not be displayed after some time. Images that fail to load are now retried automatically.

## 3.35.0 (2026-10-20)

### New Features

- **Model and Thinking Level Display**: The top of the conversation page now shows the current model, thinking level, and context usage.

### Bug Fixes

- Fixed an issue where the title of the Mac Settings window appeared as “Untitled.”

## 3.34.0 (2026-10-20)

### New Features

- **Microsoft Neural Voices for Read Aloud**: Uses a near-human Microsoft Chinese voice by default. You can change the voice and adjust the speaking rate in “Settings → Read Aloud.” When the network is unavailable, the built-in voice of the computer is used automatically.
- **Thinking Level and Ultracode**: Adjust the thinking level or turn Ultracode on or off from the “⋯” menu of a session. Changes apply only to the current session.

### Improvements

- When a certificate is not trusted, Settings and the readiness check explain how to resolve it and show the certificate's actual name.
- Popup menus with many options now scroll.

## 3.32.2 (2026-10-20)

### Improvements

- Adapted for macOS 27: The “Accessibility” permission in all prompts is renamed to “Device Control and Data Access,” the name now used by the system.

## 3.32.1 (2026-10-20)

### Bug Fixes

- Fixed an issue where messages sent from iPhone could not be submitted in Claude Code extension 2.1.301 and later. When the required system permission is not granted, the phone now clearly indicates that the message was not sent and explains how to turn the permission on.

## 3.32.0 (2026-10-20)

### New Features

- **View Full-Size Images**: Switch between images left and right, show image numbers, and copy or save images. On a computer, use the arrow keys to switch and press Esc to close.

## 3.31.0 (2026-10-20)

### New Features

- **Activity Summary**: When you return to a session after being away for more than 10 minutes, a summary at the top shows the number of replies, changed files, tests, and images from that period. Tap to jump to where you last read.

## 3.30.0 (2026-10-20)

### New Features

- **Quick Interrupt**: While Claude is working, a Stop button appears in the input bar. Confirm to interrupt the current operation.
- **Stall Alerts**: When a session has made no progress for 20 minutes, a push notification is sent, and the session list and conversation page mark it as “Possibly Stalled” with an Interrupt button.

## 3.29.0 (2026-10-20)

### New Features

- **Error Alerts**: When Claude stops because of a usage limit, context length, API overload, or an expired sign-in, a push notification reports “Stopped with an Error” with suggested steps. The session list and conversation page show the same status.

## 3.28.0 (2026-10-20)

### New Features

- **Notification Inbox**: A new notification button in the upper-right corner of the session list gathers all alerts. It shows a badge when there are unread items and notes why an alert was not pushed to the Lock Screen. The most recent 300 items are kept and shared across all your phones.

### Improvements

- The morning briefing notes the number of alerts not pushed during Do Not Disturb.

## 3.27.0 (2026-10-20)

### Improvements

- The morning briefing adds project status, listing projects with uncommitted or unpushed changes.

### Bug Fixes

- Fixed an issue where tap actions in a conversation stopped working after touching and holding a message.
- Fixed an issue where Chinese file names appeared garbled in the change report and some file statuses were incorrect.
- Fixed an issue where the computer stopped responding while reading a network disk or waiting for system authorization.
- Fixed an issue where earlier results returning late overwrote newer content in a panel.
- Fixed an issue where a failed project list refresh cleared the content already shown.
- Improved overall stability and security.

## 3.26.0 (2026-10-20)

### New Features

- **Project Overview**: Summarizes projects on all your computers, showing running and awaiting-approval sessions, Git branches and changes, commit activity, and spending over the past 7 days. Projects can be filtered.
- **Project Details**: View running sessions, history, change reports, and files for a project, and start a New Task in that project.

### Improvements

- Change reports can now be viewed for sessions that have ended.
- Projects restricted by macOS folder permissions no longer hang when read. The project card and readiness check now explain how to grant access.

## 3.25.0 (2026-10-20)

### Improvements

- Data transfers are now compressed, so content loads faster on poor networks.

## 3.24.0 (2026-10-20)

### New Features

- **Pin Sessions**: Touch and hold or right-click a session to pin or mute it. Pinned and muted settings sync between iPhone and Mac.
- **Filter by Computer**: When sessions are spread across multiple computers, you can view the sessions from just one of them.

## 3.23.0 (2026-10-20)

### New Features

- **Message Menu**: Copy, reply with a quote, read aloud, share, and select text. Messages you sent can be resent, and images can be viewed at full size.

## 3.22.0 (2026-10-20)

### Improvements

- System permissions you have already granted (Accessibility and Speech Recognition) are now kept after an update, so you no longer need to grant them again. After installing this version, you will need to grant them once more.

## 3.21.0 (2026-10-20)

### New Features

- **Readiness Check**: Lists each setting and step required for full use, with instructions. When a key item is incomplete, a reminder appears at the top of the session list.

## 3.20.0 (2026-10-20)

### New Features

- **Do Not Disturb Hours** (23:00 to 08:00 the next day by default): During these hours, push notifications are sent only for messages that need your approval. Other alerts are combined into the morning briefing.
- **Mute Sessions**: A muted session sends push notifications only when it needs your approval.

## 3.19.0 (2026-10-20)

### New Features

- **Repeat Approval Reminders**: If an approval request is still unhandled after 10 minutes and again after 30 minutes, a push notification is sent again.
- **Morning Briefing** (08:30 by default): Summarizes the sessions awaiting approval and the progress made overnight in each session.

## 3.18.0 (2026-10-20)

### Bug Fixes

- Fixed an issue where messages with screenshots were missing from Today.
- Fixed an issue where the daily spending limit was not enforced when some computers were offline.
- Fixed an issue where scheduled tasks were skipped when a computer was temporarily offline.
- Fixed an issue where pressing Return during an automatic commit could type into another app.
- Fixed an issue where messages resent after a network recovery caused Claude to receive duplicates.
- Fixed an issue where tapping an approval card repeatedly could act on the next item awaiting approval.
- Improved overall stability and security.

## 3.17.0 (2026-10-20)

### New Features

- **Search Within a Session**: Search for content within a single session. Tap a result to jump to its location.
- **Release Notes**: View the changes in each version under “Settings → About → Release Notes.”

## 3.16.0 (2026-10-20)

### New Features

- **Separate Branches for New Tasks**: New tasks can run on a separate Git worktree branch, without affecting changes in progress in the main directory.

## 3.15.0 (2026-10-20)

### New Features

- **Offline Viewing**: When your computer cannot be reached, you can still view the session list and recently viewed sessions. Messages sent while offline are sent automatically once the connection is restored.

## 3.14.0 (2026-10-20)

### New Features

- **Daily Spending Limit**: When the limit is reached, scheduled tasks are skipped automatically, and new tasks and messages require confirmation before they are sent. Responding to approval requests is not affected.

## 3.13.0 (2026-10-20)

### New Features

- **Bark Backup Push**: Reminders can be received through Bark, with optional AES encryption. Bark complements system push notifications.

## 3.12.0 (2026-10-20)

### New Features

- **Scheduled Tasks**: Set a schedule to run every day, on weekdays, or once. When it is time, a new session is created automatically in the specified project and the request is sent. Tasks can be paused or run immediately, and their results are sent as push notifications.

## 3.11.0 (2026-10-20)

### New Features

- **Read Aloud**: Have Claude’s replies read aloud. With Read-Aloud mode turned on, new replies are read aloud automatically, along with approval requests and completion updates from other sessions.

## 3.10.0 (2026-10-20)

### New Features

- **Context Usage Alerts**: Get a reminder when context usage exceeds 80%, and compact the context with one tap.
- **Ask Claude to Commit or Push**: From the change report, ask Claude to commit or push your code.

## 3.9.0 (2026-10-20)

### New Features

- **Device Management**: Each phone uses its own device token, which can be viewed, renamed and revoked individually. Revoking a device disconnects it immediately.

## 3.8.0 (2026-10-20)

### New Features

- **Browse Project Files**: View files in the session’s working directory in read-only mode, with syntax highlighting, Markdown rendering, image preview and file name search. Sensitive files are shown only after confirmation.

## 3.7.0 (2026-10-20)

### New Features

- **Spending Alerts**: Receive a push notification when daily spending reaches 80% and 100% of your budget.
- **Activity Log**: Records every action taken on iPhone and Mac, including the time, target session, source device and result.

## 3.6.0 (2026-10-20)

### New Features

- **Usage Report**: Summarizes spending and token usage by day, model, project and computer.

### Improvements

- The home screen now offers three entries: “Today,” “History” and “Today’s Usage.”

## 3.5.0 (2026-10-20)

### New Features

- **History**: Browse past conversations on all computers.
- **Full-Text Search**: Search the content of all conversations; tap a result to jump to its location.
- **Resume Sessions**: Send a message in a session that has ended to resume it in VS Code.

## 3.4.0 (2026-10-20)

### New Features

- **New Task**: On your phone, choose a project and describe the work to start a new Claude Code session in VS Code. If the project is not open, it is opened automatically.

## 3.3.0 (2026-10-20)

### New Features

- **Quick Replies**: Common replies appear above the input field. Tap one to send it. Quick replies can be customized and are synced across devices.

## 3.2.0 (2026-10-20)

### New Features

- **Today**: Summarizes the conversations, changes, tests, screenshots and conclusions of each session over a given period.
- **Daily Report**: Delivers the day’s activity at a scheduled time each day.

## 3.1.0 (2026-10-20)

### New Features

- **Change Report**: View the branch, changed files, new files and recent commits of the Git repository where a session runs, and view diffs.
- **Test Report**: Automatically detects tests run in a session and summarizes the results.
- **Usage Display**: Shows each session’s context usage, token usage and number of requests.

### Improvements

- You can preview and remove attached images in the input field. Each message shows its send time. Tables and code blocks wrap automatically.

## 3.0.0 (2026-10-20)

### New Features

- **macOS App**: Provides a menu bar, a main window and Settings. Requires macOS 14 or later.
- **Hold to Talk**: Speech is transcribed offline on the computer.
- **Replies with Screenshots**: Claude can attach screenshots of the interface, test results and more to its replies.

## 2.0.0 (2026-10-20)

### New Features

- **Mobile App**: Provides a session list and a chat-style conversation view that shows messages, reasoning, tool calls and task progress in full. Approve permission requests, answer questions and approve plans, and send text and images.
- **Lock Screen Notifications**: Receive push reminders when approval is needed, a task finishes or an image arrives.
- **Secure Pairing**: Connect to your computer by scanning a QR code or entering a 6-digit pairing code. The connection uses HTTPS with a certificate issued by the computer itself.
- **Precise Delivery**: Automatically locates the VS Code window where a session is running and sends your message there. Supports sessions in Remote-SSH and tmux.

### Bug Fixes

- Fixed an issue where the session count in source status always showed 0.
- Fixed an issue where “Jump Back to VS Code” opened a new window when the hostname was written inconsistently.
- Fixed issues with the observer’s installation path and update detection on remote hosts.

### Removed

- WeCom notification channel.

## 1.1.0

Adds support for multiple sources (this computer and any Remote-SSH host) and a menu bar panel.
