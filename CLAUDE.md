# ShuaCrew

ShuaCrew is Shua in the notch: the owner's own macOS assistant. It sees the screen, talks, and does anything on the Mac
(drives apps, clicks, types, runs shell commands, AppleScript and Shortcuts). The notch and a lock-screen card are the
whole app: no windows, no Dock icon. The old crew harness (gateway, web UI, sessions, playbooks, ventures, iOS/Watch,
Chrome extension) was removed on 2026-12-09 at the owner's request; it's in git history before that date.

## Shape
- `apps/mac` (Swift): the notch (`NotchController`, `NotchModel`, `NotchViews`), voice (`Voice`: on-device speech in,
  sentence-streamed speech out), the action server (`ActionServer`: look/click/type/key/scroll/media/system on
  127.0.0.1 with a per-launch token), the lock-screen card (`LockScreen`, private SkyLight via dlsym), and the hands it
  reuses (`SparkHands`, `SparkPress`, `ScreenElements`, `ClickHints`).
- `apps/brain` (TypeScript, run by Node 25 directly): one warm Claude conversation (Agent SDK, streaming input) with
  in-process `mac` tools that call the action server, plus Bash/Read/Write/Edit/Web tools. `policy.ts` decides what runs
  on its own, what waits for a yes in the notch, and what is refused. The app spawns it as a child, so it shares the
  app's macOS permissions.
- `apps/speech/kokoro_worker.py`: Shua's natural voice (Kokoro-82M on MLX), spawned by `NeuralVoice` with the runtime
  and model already installed in `~/.shuacrew/speech/installed`; falls back to the Mac voice if they're missing.
- Settings window (`SettingsWindow`, `Prefs`: every setting in UserDefaults `shua.*`); the lock card (`LockCard`,
  `PlayerCard`) mirrors its Lock Screen choices. `AudioOutputs` switches the sound output (Core Audio).
- Context: every ask sends a screenshot (`shua.eye`, on by default) and the last 30 min of apps/windows (`Activity`,
  memory only). `MacProfile` learns the Mac (apps, projects, recent files, calendars, contacts, tools) into
  `~/.shuacrew/mac-profile.md` (0600), read by the brain per conversation; it skips `~/Code/nectar` (work stays out).
- `Camera`: one photo on request via the brain's `camera` tool (`shua.camera`); never from the lock screen.
- The brain researches first: anything that may have changed since training is searched and read on the web.
- Answers can carry interactive cards (brain tool `show` → `AnswerCard`/`AnswerCardView`): weather, list, stats, steps,
  choices, links, progress, schedule; buttons ask a follow-up, open a link, copy, or start a timer. Same view in the
  notch, the lock card and Chats.
- The notch keeps only the latest exchange; `ChatHistory` (~/.shuacrew/history.json, 0600) feeds the app's Chats page.
  The app window (Home, Chats, settings) opens from the gear, the menu, or reopening ShuaCrew; it's in the Dock only
  while open.
- Notch extras: `timer` tool (live countdown, chime), files dropped on the notch go with the next question, the
  selected text goes with each question, music fades (`Ducker`, the player's own volume) while Shua listens/talks.
- Claude apps: the brain loads the personal login's claude.ai connectors (Gmail, Calendar, Drive, Notion, Linear…)
  in the background (`MCP_CONNECTION_NONBLOCKING`); `policy.ts` lets reads run and holds writes for a yes.
- NetShua: when its agent bridge is on (token in `~/Library/Application Support/NetShua/agent-token`), the brain adds it
  as the `netshua` MCP server (127.0.0.1:47820) for web tasks as the owner. Whisper uses port 47831 (NetShua dev: 47821).
- Memory: `remember`/`forget` tools write `~/.shuacrew/memory.md` (0600), sent with every conversation; Shua learns on its
  own unless `shua.autoLearn` is off (Settings → Shua → Memory).
- Auto-talk (`shua.autoTalk`): after a spoken answer Shua listens again (5 s patience); a spoken yes/no answers a
  confirm card. `shua.touchToApprove`: allowing a confirm needs Touch ID or the Mac password (`Approval`).
- Speaks first (`Proactive`): reminders (`remind` tool → `~/.shuacrew/reminders.json`), meeting heads-up, a morning
  brief on the first unlock before noon, and finished background tasks (brain → action `notify`).
- Background tasks (`start_task`): their own Agent SDK sessions; kind `code` is a Claude Code session in a project
  folder (never ~/Code/nectar). Anything needing a yes is refused there and reported as left over.
- Texts (`imessage.ts`, `shua.texts`): the owner texts their own number; the brain reads that thread from chat.db
  (Full Disk Access) and replies marked ◆. Remote turns can't run anything that needs a yes.
- Look to talk (`LookToTalk`, `ShuaCrewCore/Gaze`, `shua.lookToTalk`, off by default): Vision reads head pose + pupils
  from a 640×480 camera feed (~8 fps, frames dropped); a 0.6 s look charges the notch (`model.gaze`: glow + ears) and
  starts listening; looking away before speaking cancels. Each person teaches their look once in the notch
  (`teachLook`, saved as `shua.lookCalibration`). Camera off while locked/asleep, in call apps, or when another app has
  the mic.
- Instant commands (`ShuaCrewCore/QuickCommand`, `QuickRunner`): music, volume, timers, open app, dark mode, time, date
  and "undo that" run on the Mac in ms, without the brain; anything longer or compound goes to the brain. `SpeedLog`
  feeds Settings → General → Speed. The screen is captured as soon as listening starts (`prefetchScreen`).
- Ghost hands (`GhostHands`, `shua.ghostHands`): a ring glides to each click/scroll/typing spot first (overlay excluded
  from captures); your own mouse move or key while Shua acts stops the turn and refuses hand actions for 4 s.
- Undo Shua (`UndoLog`, brain `undo` tool + `undo.ts`): volume, apps opened, dark mode, typing (⌘Z) and files the brain
  writes (backed up to ~/.shuacrew/undo first, pruned daily) can be reversed, newest first, for 30 minutes.
- Hold right ⌥ to dictate into the focused field (`Dictation`, pasted, clipboard restored). `location`, `message`
  and `call` tools; texts and calls always wait for a yes. Payments go through Apple Pay only: no card is ever stored.
- Accounts: if the main plan runs out of usage, the brain moves the turn to the backup login (`~/.claude-bwpro`,
  `SHUA_CLAUDE_BACKUP_DIR`, Settings → Shua) for five hours, carrying the conversation along (`accounts.ts` copies the transcript; the backup resumes it). Never the work login (`~/.claude-nectar`).
- Lock screen: questions asked there run in the brain's locked mode (`judgeLocked`, enforced in a PreToolUse hook for
  every tool): answers, web search, music and volume only.
- Claude account: `~/.shuacrew/claude-accounts/2` (the owner's personal plan) via `CLAUDE_CONFIG_DIR`; model
  `claude-opus-5-5` at effort `low` (override with the `shua.model` default or `SHUA_MODEL`).

## Working here
- `pnpm test` (brain policy tests), `cd apps/mac && swift build` / `swift test`.
- `bash apps/mac/scripts/install.sh` builds, signs (Apple Development identity: keeps privacy grants) and installs
  /Applications/ShuaCrew.app, quitting the running copy first. `SHUACREW_STAGE=<dir>` builds into a folder instead.
- Verify in the real app without touching the keyboard or mouse: run the staged binary with
  `SHUACREW_NOTCH_SNAPSHOT=<dir>/notch.png` (optional `SHUACREW_SNAPSHOT_ASK`): it captures every notch state, asks the
  real brain one question, and writes `notch-*.png` plus `notch-chat.txt`. Logs: ~/.shuacrew/notch.log, brain.log.
- The snapshot ask runs for real on the owner's Mac (it really changes volume, opens apps…): ask harmless things.
