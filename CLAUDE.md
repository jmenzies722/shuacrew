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
- Accounts: if a plan runs out of usage, the brain moves the turn to the next personal login for five hours, carrying
  the conversation along (`accounts.ts` copies the transcript; the next login resumes it). Order: main
  (`~/.shuacrew/claude-accounts/2`), then `~/.claude-bwpro` (Brazework Pro), then `~/.shuacrew/claude-accounts/3`, 4…
  (3 = Brazework team org), and last the Nectar login (`~/.claude-nectar`, owner's call 2026-12-10); `Accounts.backups`
  lists them, `SHUA_CLAUDE_BACKUP_DIRS` passes them.
- Coach and builder: `learn` tool (`learning.ts` → `~/.shuacrew/learning.json`: paths, quizzes, spaced revision,
  portfolio), lesson cards (`show` kind lesson), `point` (ghost ring, no click), `build` presets as background code jobs
  with live progress in the notch (`task_progress`), evening drill / Sunday report nudges (`shua.coachNudges`).
- Dock (`DockControl`, `ShuaCrewCore/DockLayout`, brain `dock` tool, Settings → Dock): add/remove/move apps and
  folders, size/hide/side, unused apps, profiles in `~/.shuacrew/dock-profiles.json`. Writes via `defaults import` +
  `killall Dock`, backed up first for Undo; the pre-Shua Dock is `~/.shuacrew/dock-before-shua.plist`.
- Lock screen: questions asked there run in the brain's locked mode (`judgeLocked`, enforced in a PreToolUse hook for
  every tool): answers, web search, music and volume only.
- Claude account: `~/.shuacrew/claude-accounts/2` (the owner's personal plan) via `CLAUDE_CONFIG_DIR`; model
  `claude-opus-5-5` at effort `low` (override with the `shua.model` default or `SHUA_MODEL`).

- Brain map (`BrainMap.swift`, `ShuaCrewCore/BrainGraph`, Settings → Brain): everything Shua knows (memory, profile,
  chats, learning, Dock, reminders) as a zoomable, searchable map that replays its growth. Power page: task model,
  effort (`shua.taskModel`, `shua.effort`), speed, logs, `shuacrew://` links (`dock?profile=` for Focus automations).

- Drop shelf (`FileWorks`, `ShuaCrewCore/FileActions`, brain `files` tool): files dropped on the notch get one-tap actions
  picked by type (convert, shrink, cut out, copy text, GIF, merge, zip, AirDrop…), done on the Mac, saved next to the
  originals (never over them, undo trashes them), draggable out of the notch.
- Lyrics (`Lyrics.swift`, `ShuaCrewCore/LRC`, `shua.lyrics`): time-synced from LRCLIB (title/artist/length sent) or the
  Music track's own; under the player in peek and on the lock card. `AIGlow` rings the notch/lock ask while Shua works.
- The brain writes its real connector list to `~/.shuacrew/connectors.json` (0600) for the Brain map.

- Apple-style extras (2026-12-10): a smooth listening island with a live transcript and voice wave (`ListeningViews`,
  mode `.listen`), dictation states in the island, peek on wake (`WakeGlance`, `shua.peekOnWake`), the morning brief as
  a sheet (`show` kind brief → `model.brief`), sounds matched to haptics (`Sounds`, `shua.sounds`), a song-coloured edge
  that pulses with the beat, a cursor trail and "3 of 7" step count (brain `progress` tool), two-finger swipes on the
  notch (skip songs, pull open), clipboard history in memory only (`ClipHistory`, ⌃⌥V, brain `clipboard` tool, secrets
  skipped), screen grab (⌃⌥G, `ScreenGrab`, crops in ~/.shuacrew/grabs pruned daily), Focus-aware Shua (`FocusWatch`
  reads ~/Library/DoNotDisturb/DB; Focus colour, quiet nudges, Dock profile named after the Focus, `shuacrew://focus`),
  the Brain map's "This week" recap, and Live Activities in the ears (`LiveActivities`: downloads watched natively,
  flights/deliveries/scores via brain `live`). `SHUACREW_SNAPSHOT_FEATURES=1` snapshots only these states.

## Working here
- `pnpm test` (brain policy tests), `cd apps/mac && swift build` / `swift test`.
- `bash apps/mac/scripts/install.sh` builds, signs (Apple Development identity: keeps privacy grants) and installs
  /Applications/ShuaCrew.app, quitting the running copy first. `SHUACREW_STAGE=<dir>` builds into a folder instead.
- Verify in the real app without touching the keyboard or mouse: run the staged binary with
  `SHUACREW_NOTCH_SNAPSHOT=<dir>/notch.png` (optional `SHUACREW_SNAPSHOT_ASK`): it captures every notch state, asks the
  real brain one question, and writes `notch-*.png` plus `notch-chat.txt`. Logs: ~/.shuacrew/notch.log, brain.log.
- The snapshot ask runs for real on the owner's Mac (it really changes volume, opens apps…): ask harmless things.

- Black glass (2026-12-10, `GlassKit.swift`): one design system for the notch, cards, lock card and Settings:
  `.glass`/`.glassCapsule`/`.glassCircle` (levels inset/raised/floating, pointer-following light), `GlassSwitch`,
  `GlassSlider`, `GlassSegments`, `.bubble(mine:)` speech bubbles (yours accent on the right, Shua's glass on the left),
  `.liquidIn`/`AnyTransition.liquid`. Use these, not system controls or ad-hoc fills. The band beside the hardware notch
  stays true black (cap overlay in `NotchView`) so the panel and the notch read as one piece.
- Streaming: `ShuaCrewCore/AnswerText` cleans markdown as it arrives; the brain sends `source` events (search queries,
  pages read) shown as a chip trail (`SourceTrail`). The answer area sizes itself to the screen (`answerLimit`,
  `NotchModel.canvasHeight`) and scrolls rather than clipping.
- Real pictures on cards (`LinkPreview`, `ShuaCrewCore/LinkMeta`, `shua.cardPictures`): rows with a `url` show that
  page's own preview picture (og:image), fetched by the Mac over public https only, memory cache, no cookies; `show`
  kind `images` is a picture strip. The brain passes page urls, never invented image addresses.
- `SHUACREW_SNAPSHOT_DESIGN=1` snapshots the design states (mock stream, cards, pictures, every Settings page) without
  asking the brain.

- Elite pass (2026-12-10). Measure: `SpeedLog` traces each ask (sent, first word, every tool, card, total) to
  `~/.shuacrew/speed.jsonl`; `SHUACREW_BENCH=<file.md>` runs 10 fixed asks; `SHUACREW_FRAMES=<file.md>` streams a mock
  answer and reports dropped frames and processor use. Both need `SHUACREW_NOTCH_SNAPSHOT` set too (without it the
  staged copy starts as a full second app: hotkeys, mic prompt).
- Speed: brain `weather` tool (Open-Meteo, no search), searches side by side, cards last; model routing for simple
  asks exists (`route.ts`) but is off unless `SHUA_FAST_MODEL` is set (Haiku measured slower here).
- Speak to prompt (`prompt` tool → `PromptPaste`): pasted into the focused field, never Return, undoable;
  `SHUACREW_PASTE_DRY=<file>` writes instead of pasting.
- Checked clicks (`ClickCheck`, `ShuaCrewCore/ClickMatch`): a click naming its control is refused when something else
  is there, and reports whether the screen changed; `SHUACREW_CLICK_DRY=1` skips the real click. Background tasks
  persist in `~/.shuacrew/tasks.json` and can be resumed (`resume_task`).
- Unlock offer (`ShuaCrewCore/UnlockOffers`, `OfferStrip`, `shua.unlockOffer`): one thing under the wake glance after
  10+ min away, twice a day at most, 90 min apart, never with the morning brief or while locked.
- Streaming smoothness: `StreamingText` draws one Text per paragraph, settled text is opaque (see-through runs force a
  CPU blend per run), the fade is 5 steps, markdown is parsed at most 20×/s, and `NotchController.feed` gathers
  deltas into ~10 model updates a second (each redraws the whole notch; the reveal smooths the rest). The Settings window drags from its top strip only
  (`isMovableByWindowBackground` made AppKit rebuild every control's outline on each animated frame).

- Out of the way (2026-12-10, `ShuaCrewCore/WorkAware`, `shua.outOfWay`, on by default): only an opening you made
  (click, ⌥Space, menu) takes the keyboard; Shua's own openings (spoken answer, nudge, confirm, card) use
  `openPanel(.spokenAsk/.nudge/…)` and leave keys and clicks with your app. Three keys in another app within 2 s tuck an
  open answer (or the wake glance) into the notch (`model.tucked`: a dot in the ear; resting the pointer there brings it
  back); never while a confirm, the clipboard list or dropped files are up. No peek while a mouse button is down or
  within 1 s of a keystroke, and the peek delay is at least 0.28 s. `SHUACREW_FRAMES_CARDS=<n>` repeats the card
  spring-in for profiling.
- Liquid resize (2026-12-10): the input bar lives in an `Island` (its own NSHostingView). A SwiftUI TextField placed
  directly in the panel was redrawn by AppKit on every frame the panel grew (it rides the bottom edge), and each redraw
  waited on the window server. Anything with an AppKit control on a moving edge goes in an `Island`.
- Moods (2026-12-10, `ShuaCrewCore/Mood`, `shua.moods`): the notch face's eyes are sleepy 23:00-06:00, squint after
  12 s of thinking, smile when an answer lands, wink when a background task finishes, look worried on a failure, and
  glance toward where the ghost ring is working (`model.lookX`). Listening and speaking always win over a mood.
- Tidy my desk (2026-12-10, `Desk.swift`, `ShuaCrewCore/DeskLayout`, brain `desk` tool): arranges the main screen's
  windows through Accessibility (tidy/focus/split/grid), saves named layouts in `~/.shuacrew/desk-layouts.json`,
  applies the one named after a Focus, and `put_back`/undo restores the last arrangement. Every move is read back.
  `SHUACREW_DESK_DRY=1` plans without moving; the design snapshot run moves only ShuaCrew's own window.
- `pnpm test` may try to reinstall modules without a terminal; `node --test apps/brain/src/*.test.ts` is the same run.
- Pick up where I left off (2026-12-10): locking saves every window's place (`~/.shuacrew/desk-last.json`, 0600); the
  unlock offer's "Pick up" calls `Desk.resume` (raises the window you were in, moves drifted windows back) with no trip
  to the brain, and falls back to asking the brain when that app is closed.
- Screen rewind (2026-12-10, `ScreenRewind.swift`, `ShuaCrewCore/Rewind`, `shua.rewind`, OFF by default, brain `rewind`
  tool): every 30 s the front window's words (Vision, on-device) are kept in memory for 30 min. Never pictures, never
  disk; `Rewind.privateApps` (password managers, Outlook, Teams, Slack, Zoom) and private/sign-in/bank/nectar window
  titles are decided before any capture; secret-looking lines are dropped; off or locked forgets/pauses.
- Party notch (2026-12-10, `Party.swift`, `ShuaCrewCore/Confetti`, `shua.celebrate`): confetti falls from under the
  notch when a timer or background task finishes (`NotchController.celebrate`; quiet during a Focus or while locked;
  one Canvas, timeline stops after 1.9 s), and the peek face nods to the music.
- Day in review (2026-12-10, `DayLog.swift`, `ShuaCrewCore/DayReview`, `shua.dayReview`): app names and seconds at the
  Mac today in `~/.shuacrew/day.json` (0600; idle >2 min and locked time not counted); once after 18:30 a "Your day"
  sheet (same sheet as the morning brief) via `showSheet`, only at a quiet moment, gone after 20 s. Drawn on the Mac:
  nothing is sent to the brain.
- Snapshot captures can come back stale (an earlier frame) right after the panel changes size; compare md5s or rerun
  before trusting a picture. A Focus being on changes what snapshot runs show (confetti, nudges).
- Agent craft (2026-12-10, brain `craft.ts`, `ShuaCrewCore/AgentCraft`, `AgentViews.swift`): `plan` tool (event `plan` →
  `PlanCardView`; strike/move a step, Go/Stop, starts itself after 8 s untouched; answered by POST `/plan`), `check`
  tool (a Stop hook sends Shua back once per turn after 3+ hand actions; `CheckBadge`), lessons (`lessons.json`: a real
  no on a confirm writes a rule, `lesson` tool for spoken corrections; sent with every conversation), a second opinion
  (Haiku, event `opinion` on the confirm card, never blocks; `shua.secondOpinion`), taught skills (`Teach.swift`
  records app, clicked control names, shortcuts, typed counts only, never in private apps/windows; `skills.json`;
  `skill` tool run = steps for the model, not a replay), the night queue (`night.json`; the app pings `/night` after
  10 min locked between 23:00 and 06:00; quiet background jobs; `GET /night` gives the morning sheet).
- Fun (2026-12-10): opinions (`shua.personality` calm/balanced/bold → `SHUA_PERSONALITY`), pet eyes (`Pet`,
  `NotchController.petTick`, `shua.pet`), streaks and trophies (`TrophyCase`, `streaks.json`, `shua.trophies`, a row on
  the evening card, six rows at most), work soundtrack (`Soundtrack.swift`, `WorkKind`, brain `soundtrack` tool;
  only ever starts music when asked, then follows the work and pauses for meetings).
- Smoothness rules (2026-12-10): never publish an ObservableObject value from inside a view's render unless it
  changed (the settled answer did, and pinned a core); never animate a gradient-filled or shadowed shape's geometry
  per frame (draw it once, animate opacity); draw gradients as plain views with `.clipShape`/`.mask`, not
  `shape.fill(gradient)`. `SHUACREW_FRAMES` reports processor use at rest and with a finished answer open: both ~3%.

- Answer surface and smart player (2026-12-10): Shua's answer runs the full width of the notch with `AnswerActions`
  under it once done (Copy, Shorter, More detail, As steps: the last three ask a follow-up); the input prompt reads
  "Reply, or ask something new" mid-conversation. `SmartRow` under the player (`ShuaCrewCore/MediaSmart`): shuffle,
  repeat (off → all → one), sleep timer (15/30/60 min or end of song, `NotchController.sleepMusic`), more like this
  (Music only), the Mac's volume; audio of 15 min or more skips ±15/30 s instead of by track. Notch only, not the
  lock card.
- App window and Shua's cursor (2026-12-10): the app window is resizable, tiles and goes full screen
  (`.fullScreenAllowsTiling`); under 800 pt wide the sidebar folds to icons, Home's shortcuts go two across. Brain `app`
  tool → action `app` → `SettingsWindow.place(page:where:)` (left/right puts the app you were in on the other half via
  `Desk.beside`; real Split View can't be entered by code, only full screen). Home shows the live exchange with
  `SettingsPage.related(to:)` page chips. Ghost cursor is a frosted round dot with a dark name tag and a rounded
  highlight that wraps the control (no arrow, no brackets); after a hand action your real pointer is warped back
  (`shua.keepPointer`, on by default; AX presses never move it). The ghost panel is capturable only in snapshot runs.
- More ideas (2026-12-10, `MoreIdeas.swift`, `ShuaCrewCore/Extras.swift`; NOT `Extras.swift`, which holds the timer):
  `Glances` (60 s and 6 s timers, each a `shua.*` toggle in Settings, default on): battery at 20/10% and charging,
  headphone levels on connect (`system_profiler`), rain before the next event (Open-Meteo, only if location is already
  allowed), "From your iPhone" (Universal Clipboard marker in `ClipHistory`; row tap asks Shua via `LiveActivity.ask`),
  meeting mode (`MeetingMode`: a call app holding the mic, two looks; notes offer after 3+ min), weekly wrap
  (`~/.shuacrew/week.json`, Sunday 17:00 sheet). Quick commands: `note …` → `QuickNote` (Notes, with app/window;
  `SHUACREW_NOTE_DRY=<file>`), `focus`/`pomodoro` → `FocusSession` (timer, deep-work music if nothing plays, runs a
  shortcut named "Shua Focus" if present), `guest mode` → `NotchController.setGuest` (`Guest.on`: eye off, no chat
  history/trophies/clips/rewind/week, brain `/guest` resets with no memory, profile, lessons or skills), `my day` →
  `DayPlan.card` (also a second pull-down on the empty open notch). Clipboard rows have "Paste as" (plain, summary,
  English). Grab chips add "File a ticket". YouTube in Chrome/Safari shows in the player (`SparkHands.browserPlaying`,
  needs Allow JavaScript from Apple Events; polled only while nothing else plays).
- Real-brain checkup (2026-12-10): `SHUACREW_BENCH_ASKS=<file>` gives the benchmark your own asks ("label|question" a
  line; "!guest on"/"!guest off" switch guest mode); answers land in `<bench file>.answers.md`. Instant commands leave
  no speed trace, so don't put them in that file (each waits 3 min). Test runs (`SHUACREW_NOTCH_SNAPSHOT` set) no
  longer write to Chats. Tool step labels are sent before the tool's input is known, so they name the thing ("Your
  skills"), not the action. Don't attach `sample` while measuring frames: it pauses the app and inflates drops.
- Finishing pass (2026-12-10): `Tips` (`ShuaCrewCore/Extras.swift`) is the one list of things to say: the "what can I
  say" / "help" quick command shows it as a sheet (`showTips`), Home shows it as "Try saying" when no exchange is live,
  and the empty notch's chips rotate through it by day (`Tips.chips`). The evening card's first row counts the day's
  calls and quick notes (`DayTally.meetings/notes`, `DayLog.count`). Bench file: "!no" declines the next confirm card
  (it writes a real rule to `lessons.json`: remove it after); run with `SHUACREW_CLICK_DRY=1` for click asks.
- Streaming frames (2026-12-10): the cost while an answer is written is not the text (slowing its timeline to 8 a
  second changed nothing) but the glass growing: with `Theme.spring` on `talkHeight` the panel never came to rest
  between lines. While words are arriving (`model.writing`, cleared 0.35 s after the last piece) the height eases for
  0.12 s per line; everything else keeps the spring (a card arriving on the short ease dropped ~30 frames). Model
  updates are gathered to ~10 a second. A/B over interleaved runs: ~69 dropped of ~680 before, ~32 after. One run
  varies by 3x: compare several. `SHUACREW_FRAMES_GAP=<ms>` sets when the test's card arrives (default 600).
- Waveforms (2026-12-10): three of them. The wide wave in the listening island (`VoiceWaveView`, fed by the mic through
  `WaveGain`, which scales to the loudest recent level so a quiet mic fills it; `listen: loudest mic level` is logged
  after each listen, 0 meaning no sound reached it). The five `Bars`: in the right ear at rest, and beside the status
  text when the notch is open or peeking (the ears hold buttons there, so before this there was no wave at all while
  an answer was spoken). The feature snapshot run says one sentence aloud (`waveCheck`) and logs `wave rehearsal`.
- Voice, minimal and hands-free (2026-12-10, `Ears.swift`, `ShuaCrewCore/Ears.swift`): a spoken ask stays in the notch
  (`shua.minimalVoice`, on; `WorkAware.opensChat`, `stayMinimal`): wave in the ear while Shua thinks and talks, then the
  tucked dot; pointer on the notch, a click or ⌥Space brings the chat down. Confirms, plans and cards still open; muted
  voice opens the chat. `Ears` is the between-turns listener (one at a time with `Voice`; off while locked, in guest
  mode, in test runs, and on a Bluetooth mic, which would drop AirPods to call quality): talking over Shua
  (`shua.bargeIn`, on; `BargeIn.novel`: three words in a row Shua didn't say stop it and become your ask) and "Hey
  Shua" (`shua.heyShua`, off: the mic stays open, orange dot). Apple's recognizer can't spell "Shua" ("you up",
  "Sheila") and a custom language model wouldn't build, so Apple only notices a greeting and Whisper confirms the name
  (`HeyShua.match`). Auto-talk waits 0.7 s and drops Shua's own words coming back through the mic (`BargeIn.echo`).
  Talk keys: hold is 0.16 s, the mic input is warmed on key-down (`Voice.warm`; log `mic: listening N ms`), instant
  commands skip the Whisper re-read. Whisper asks use beam 5, a third of a second of quiet at each end, a timeout that
  grows with length, and a prompt with app and people names from the Mac profile (`HeyShua.vocabulary`); the turn
  stays open up to 1.5 s more while your voice is still audible. Feature snapshot run: `rehearseMinimal`,
  `rehearseEars` (`SHUACREW_WAKE_PHRASES="a|@Voice:b"`, synthesised to files, never played), `micCheck`.
- Snappy motion (2026-12-10): `SHUACREW_FRAMES_MOTION=1` (with `SHUACREW_FRAMES`) measures only the notch's own
  moves, six times each: frames missed while moving, and the wait for the first frame of each move (log line
  `motion …`). Closing was always instant; the lag was on the way in. Fixed: `NextEvent.read()` (EventKit, 20–140 ms)
  was called from the peek card's drawing code; it now answers from memory and refreshes off the main thread. The
  screen capture at listen start is picture-only (`look` with `summary: false`: the control walk held the main thread
  50–150 ms) and its JPEG is encoded off the main thread. The open panel and the peek card are laid out once at full
  size (`openSize`, `peekSize`) and revealed by the glass growing, with a 0.1 s fade: no blur, no scale (animating
  the whole panel missed 80–200 frames per dozen moves, this ~40). Springs are shorter (`Theme.spring` 0.34/0.82,
  `island` 0.3/0.78). Keeping the open panel alive while closed was tried and dropped (it was laid out during every
  other move). Still heavy: building the player card with lyrics for a peek (30–78 ms). Music playing changes every
  number: compare runs taken in the same state.
- Settings look (2026-12-10): `Tile` is a solid, saturated tile with a white glyph (System Settings style), not black
  glass with a glow; the sidebar's pages scroll (`pageList`, `pageRow`) so the "Shua is ready" row is never cut off;
  `GlassMenu` (GlassKit) replaces system pop-up buttons; Home's "Try saying" card has its own padding (`Card` has none).
- Touch everything (2026-12-10, `Touch.swift`, `ShuaCrewCore/Touch.swift`): `Feedback` is the one place for small
  touch feedback (press/tap/toggle/detent/land/refuse: a haptic plus a quiet tick; silent in snapshot runs);
  `PressStyle`, `GlassSwitch`, `GlassSlider` (a tick each tenth) and `GlassSegments` call it, so new controls get it
  for free. The timer is a `TimerRow` in the peek: pause (`LiveTimer.pausedLeft`), ±1 min, drag sideways to set
  (`TimerScrub`, snapped steps), stop; `NotchController.armTimer` reschedules the end from `timer.end`. Pinned tiles
  (`Shelf`, `ShelfTile`, `shua.shelf`, four at most, Settings → Notch): up next, weather (Open-Meteo, only if location
  is already allowed), focus, today, streak, timer; `LateShelf` builds them 0.26 s after the peek lands (built with
  it they cost its first frame ~25 ms); `SHUACREW_SHELF` overrides the choice in test runs. Downloads rows open the
  file or show it in Finder (`LiveActivity.path`); a download can't be paused from here (the browser owns it). Lock
  card `LockControls` (`shua.lockControls`): focus, timer, play/next, voice: all local, nothing goes to the brain.
  Steering (`Steer.kind`): said or typed while a turn is using tools, "stop" ends it and anything else stops the turn
  and re-asks with a note to carry on with the change (`steer` in the `/ask` body); background tasks can't be steered.
  `SHUACREW_SNAPSHOT_STOP=touch` ends the design run after the touch states (~40 s). The `fit-*.png` pictures can't
  draw scrolling rows (the chips look missing there): judge those from `notch-*.png`.
- Never import `apps/brain/src/main.ts` to check it (it starts a real brain that reads the Messages thread): use
  `node --experimental-strip-types --check`.
- Auto mode, other accounts, talk-only notch (2026-12-10). Auto mode (`route.ts` `tier`/`pickRoute`, `shua.auto` →
  `SHUA_AUTO`, on by default): each ask is quick (fast model if `shua.fastModel` is set, low effort), work (chat model,
  the chosen effort) or deep (`shua.deepModel` or the chat model, high effort; plan/compare/debug/research words, 700+
  characters or 3+ files). Effort changes mid-conversation with `applyFlagSettings({ effortLevel })`; event `route`
  → `Turn.tier` → `TierTag`. Other accounts (`accounts.ts`, brain `account` tool, `shua.otherAccounts`): every backup
  login except work ones (`WORK` = nectar, by folder, organisation or email) can be asked a question; `askAccount`
  runs a short helper under that login (Sonnet, streaming input so `mcpServerStatus` works; it waits for the
  connectors, then sends the question), read-only (`connectorVerdict` allow or refused, no built-in tools). Names and
  connectors live in `~/.shuacrew/accounts.json` (0600), refreshed once a day a minute after start (`learnAccounts`,
  off in test runs unless `SHUA_ACCOUNT_PROBE=1`), listed in the system prompt and Settings → Power. Measured: a
  lookup in another account 5–8 s, the daily check ~2 s each. Talk-only notch (`shua.notchChat`, off): no typing
  field in the notch; `NotchFooter` has a talk button and one Chat button; what you said is a quiet line, not a
  bubble; ⌥Space, the peek's Type pill and the menu open the Chats page (`model.openChat`). Settings → Notch → "Type
  in the notch" brings the field back. Two-finger swipes only count on the notch panel itself (they used to fire from
  scrolling the app window). The `show` tool's reply tells the model not to repeat itself after a card.
- Chats matches the notch (2026-12-10, `AppPages.swift`): the Chats page is built from the notch's own pieces in one
  reading column (`ChatsPane.column`, 760). The latest exchange is the notch's `TurnView(inApp: true)` (quiet question
  line, steps, sources, plan/confirm, `AnswerActions`; follow-ups use `submitInApp` so they stay in the window) and is
  hidden from the history list while it is the same one (`shownLive`). Kept exchanges (`ChatBubble(item:)`) use the
  same layout; `ChatHistory.Item` now keeps `sources` and `tier`. Header: face, live status, round glass buttons
  (search, mute, new conversation, a native menu; Clear All Chats asks first). Foot: `Tips.chips`, talk button,
  field, stop, send. `ChatBackdrop` is the notch's light, drawn once. Design run: `notch-chats-live.png`.
- Shua hearing itself (2026-12-10): the talking-over listener took Shua's own voice for the owner six times in a row
  ("$8.96" is heard as "eight dollars and 96", an address as "JNZ 722": words that aren't in the written answer; and
  a voice out of a speaker is garbled badly enough that no word check is reliable). Three layers now. (1) `Ears` in
  `.barge` mode opens its own engine (`overEngine`) with the system echo canceller (`setVoiceProcessingEnabled`,
  ducking set to minimum), on the `shua.ears.audio` queue because switching it on takes 1.4–1.9 s (so the first two
  seconds of an answer can't be talked over); the mic then has 9 channels and the recognizer gets the first.
  `SHUACREW_EARS_AEC=0` turns it off. (2) `BargeIn.voiced`/`own`: numbers, money, addresses, sound-alikes and near
  misses count as Shua's; filler words never prove it's you (`novel` needs three words in a row with two that mean
  something). (3) A finished talk-over that is Shua's own sentence is dropped, and three talk-overs in a minute rest
  the ears until the talk keys are used. `micOurs` includes the ears (a spoken answer used to start meeting mode when
  a call app was open). `SHUACREW_EARS_ONLY=1` (with the feature run) says `SHUACREW_EARS_LINE` aloud and logs what
  the mic heard; it speaks out loud on the owner's Mac, so run it sparingly.
- Driving, Skydive-style (2026-12-14, `Driving.swift`, `LiveScreen.swift`, `ShuaCrewCore/Drive.swift`): brain tool `do`
  runs up to 20 hand steps (click/type/key/scroll/open/wait) in one call; after each step `LiveScreen.settle()` waits
  only until the screen stops moving (a 48×27 brightness grid read from each BGRA frame on the capture queue,
  `FrameSignature`/`Settle`: still for 0.25 s, at most 1.6 s), then one picture of the end state comes back (from the
  stream: `look` uses the live frame while it runs). The stream (8 fps, 1568 px, Shua's windows left out, memory only)
  starts with the first hand action (~85 ms) and stops 8 s after the last, on `done`, or on takeover
  (`shua.liveEyes`). While driving: a breathing accent edge round the screen and a Stop bar at the bottom
  (`shua.driveHUD`; both `sharingType = .none`, so never in the model's pictures); Stop calls
  `GhostHands.takeOver`. Hand speed `shua.handSpeed` fast/normal/slow scales the ghost glide. Risky buttons
  (`RiskyControl` = `policy.ts` `riskyControl`, same words: send/submit/delete/pay/publish…, first 40 chars): a click
  by such a label (or ⌘Return) waits for a yes, a `do` batch asks once for all its risky steps, and the Mac refuses a
  click whose real target is risky when the label asked for isn't (`RiskyControl.slipped`), so x/y can't slip past.
  `mark` tool (`Marks`): circle/box/underline/arrow/text by label or look x,y, click-through, fades. Snapshot runs:
  `SHUACREW_SNAPSHOT_STOP=drive` (with DESIGN) = HUD picture + live-eyes timings; `SHUACREW_SNAPSHOT_SETTINGS=1` =
  only the app window's pages. Sidebar is now Home/Chats/Brain, Settings (Shua, Screen & Camera, Notch, General,
  Permissions) and a folded More; Home shows four tips; finished answers drop research step chips when sources show.

## Local eyes and talking while driving (2026-12-15, branch feat/local-eyes)
- `ScreenText` (Vision OCR on the live frame, on this Mac: fast ~110 ms, accurate ~360-540 ms at 1568 px) +
  `ShuaCrewCore/TextFind` (words matched along screen rows across OCR pieces, each word's own box; tested).
- `do` steps: `{do:'wait', for:text, ms}` watches the screen until the text shows (fast/careful reads alternate; app
  control names from round 3); any step may carry `expect` (+`expect_ms`, default 3000): missing → the batch stops there.
- Click/mark by label: control name first; if none or only a partial name ("Sable" for "Sable File"), the exact words
  read off the screen are clicked via the x/y path (ClickCheck + RiskyControl still apply), "(found by reading the screen)".
- Talk while driving (`shua.driveEars`, Settings → Shua → Hands, default on): the ears open in barge mode while
  `Driving.active`; your voice → `Driving.hold()` (hands pause between steps, HUD "Listening…", 20 s cap); then
  stop/steer → `Driving.abort` (batch ends before its next step) and `ask` steers the running job; noise, echo or a
  yes/no → `release()`.
- Voice: Whisper starts reading during the pause (0.45 s quiet, no voice) and the result is used when nothing was said
  after it began ("whisper: used the reading started in the pause"), saving ~1 s per spoken turn (not yet measured live).
- Testing staged copies: launch with `open -n --env …`, never the bare binary from a shell (TCC kills it on speech
  access: the shell is the responsible process). `SHUACREW_SNAPSHOT_STOP=drive` (+`SHUACREW_CLICK_DRY=1`) rehearses
  OCR, wait-for, expect, dry click-by-text and talk-while-driving; kill the staged copy by path afterwards.

## Local vision, numbered tags, screen firewall (2026-12-15, branch feat/local-vision)
- Numbered tags (Set-of-Mark): `look` numbers every control (`ShuaCrewCore/MarkTable`, `#id label · role · center`) and
  draws the numbers on the picture the model sees (`SetOfMark`, `shua.somTags`); `click`/`do` take `id`. ScreenElements
  x/y are CENTERS (the summary used to treat them as corners: every listed spot was off by half a control).
- Firewall (`ShuaCrewCore/ScreenGuard`): `Untrusted.clean` hides on-screen text that reads like orders to an AI
  (and hidden characters) before it reaches the model; the prompt says screen text is data. `TerminalGuard`: Shua's
  hands never press Return (or type a newline) in a terminal, Sable included: commands go through Bash and policy.ts.
- Local eyes (`LocalVision` actor ↔ `apps/vision/vision_worker.py` over an owner-only Unix socket
  `~/.shuacrew/vision/run/eyes.sock`; frames as BGRA bytes, memory only, HF offline): UI-Venus-1.5-2B 6-bit on MLX,
  `shua.localVision` (on if installed; install with `apps/vision/setup.sh`). Starts with driving (~2-4 s incl. kernel
  warm-up), rests after 10 idle min. Each settled screen that changed (FrameSignature) is read ahead (~4.5 s; reads
  queue, so a busy screen can make the first question wait ~10 s); then each question ~0.3 s (prompt cache per frame).
  Used only after control names and OCR fail (click and mark). A click by eye goes ahead only if the control the Mac
  finds at that spot names itself as the target (ClickMatch agrees); else one zoomed second look (crop round the guess
  at 2x: 20→25/40 on the bench, +3-9 s), else the guess goes back to the model as an unconfirmed suggestion.
- Bench: `SHUACREW_GROUND_SET=<dir>` (drive rehearsal) writes a screenshot + the Mac's own control boxes;
  `apps/vision/ground_bench.py <dir> venus-2b holo2-4b --side 1568,1280`. Measured on this M1 Pro, 40 named controls:
  UI-Venus-2B 50% (cold 4.5 s, then 0.28 s), Holo2-4B 55% (7.6 s, 0.39 s), UI-Venus-8B ~12 s cold. Misses cluster on
  look-alike Dock and menu-bar icons; named controls never need the eyes. `SHUACREW_EYES=1` in the drive rehearsal
  scores the eyes in the app and dry-clicks an icon by description (with `SHUACREW_CLICK_DRY=1`).
- Orb and slim peek (2026-12-15, owner's pick "notch + floating orb", minimal rest): `Orb.swift` (`ShuaOrb`,
  `OrbModel`, `OrbSphere`, `shua.orb`, on): while driving, a lit glass sphere + glass pill ("2/5 Clicking Compose",
  Stop) floats beside the spot Shua acts on (`GhostHands.act` → `Driving.follow`; below/beside the target, flips left
  near the right edge, never covers the click point), listens (bars) while you talk, turns amber with "Your yes? …"
  while a confirm waits (`Driving.waitingForYes`), ends with a tick or a stop sign. Replaces the bottom Stop bar (off
  brings it back); the breathing edge stays. Snapshots: `shot-orb-{acting,listening,review,done}.png` in the drive run.
  Peeks Shua opens by itself (pointer not on the notch: Focus change, timer, launch) start slim (`model.peekCompact`,
  `MiniPlayer`: art, title, wave, play/pause, progress hairline; 420×110 vs 490×314); the pointer on it opens the full
  player and tiles. Skydive itself has no notch (a floating blue orb, a Stop button, annotations; MacStories/OpenAI).
- Liquid Glass (2026-12-15, owner: "it looks flat, match macOS"): `Prefs.NotchLook.liquid` (default; existing installs
  moved once via `shua.liquidMoved`). On macOS 26+ `GlassSurface` (every `.glass`/`.glassCapsule`/`.glassCircle`) uses
  SwiftUI `glassEffect(.regular.tint(…).interactive(…))`; the open notch body is `NotchBody` (real glass under the
  black band; rest stays black); the window backdrop is less smoked (0.5). The orb is a `GlassEffectContainer`
  (ball + pill share glass IDs, so they flow together while moving). Black/Glass/Tinted looks keep the hand-drawn
  black glass. Glass refracts whatever is behind the window: snapshot colours vary with the desktop.
- Island layout, no shortcuts (2026-12-15, owner: "get rid of the bottom shortcuts… work exactly like Skydive"): the
  music peek is `IslandPlayer` (cover rises into the black band beside the camera, wave in the right ear, one
  scrubber, one transport row; favourite/shuffle/repeat/sleep/volume/lyrics fold behind its More button,
  `model.playerMore`); the slim peek is `IslandMini` (cover and wave in the ears, one centred title line, hairline).
  No suggestion chips in the open notch, no QuickActions or pinned tiles in the peek (`LateShelf` no longer shown
  there); the idle peek is the next event plus one "Ask Shua anything" field and the talk button. Clipboard and New
  Conversation moved into the open notch's menu (only mute and ••• stay in the ear). Supersedes `MiniPlayer`.
  No talk/Chat foot in the talk-only notch (`NotchFooter` unused; Stop shows in the ear while Shua thinks or talks).
  One way in: a click on the resting notch shows the same full peek as hovering (a tucked answer comes back
  instead); the long panel only opens for an answer, a card, a confirm or the menu.
- Music accuracy + compact notch (2026-12-15): `SparkHands.nowPlaying` checks every open player and prefers the one
  playing (Spotify used to win just for being open; media commands follow the same rule); the position's clock starts
  when the script answered (`readAt` → `Playing.stamp`), not after the cover loads; while the peek/open notch shows a
  playing song it re-reads every 4 s (scrubs in Music and AirPlay lag send no notification); Music streams with no
  scriptable artwork get the cover from Apple's public catalogue search (title + artist, cached). The player peek has
  a chat button beside the wave. Sizes: full player 430×152 (was 500×206), slim 380×82, idle 420×102, open 520+ wide.
  `IslandPlayer.height(band:more:lyrics:)` counts the real layout (title block under the band can be taller than the
  cover): a fixed guess clipped the transport row.
- Guide mode and double Esc (2026-12-15, `Guide.swift`): `shua.guide` (Settings → Hands, right-click menu, ••• menu;
  off by default). On: the Mac refuses click/type/key/scroll and any `do` batch with a non-wait step (a named click
  points the ghost ring there instead), wait steps may run 90 s, and each ask carries `guide: true` so the brain
  points, says one line, and waits for the owner. "Show me how / teach me / guide me" does the same for one ask
  (prompt rule). `DoubleEsc`: Esc twice within 0.5 s in any app stops a busy turn or driving (takeover); Shua's own
  synthetic Esc doesn't count; a third press starts a new pair. The drive rehearsal logs `drive rehearsal: guide …`.
- Shua lives in a floating orb (2026-12-15, owner: "everything in the computer, not the notch"; picks: nothing drops
  down, orb always there and draggable). `OrbHome.swift` (`shua.orbHome`, on by default, Settings → Hands): a glass
  orb with Shua's eyes (`HomeOrbView`, position `shua.orbHome.origin`), click for `OrbChat` in a `ChatPanel` beside
  it (header with Stop/mute/menu/close, the session's turns via `TurnView`, `InputBar` to type or talk; Esc closes),
  drag to move. While on, `NotchController.set` refuses every mode but rest and `openPanel` opens the orb chat
  (keyboard only for your own openings); ⌥Space, a click on the notch and `openChat` toggle it; the ears never show
  the cover. While Shua drives, the orb lets clicks through and the chat steps aside (`OrbHome.driving`). Both
  windows are `sharingType = .none` outside snapshot runs. Design run writes `notch-home-{orb,chat,chat-empty}.png`.
  App window: Home's eight shortcut tiles became one "Ask Shua anything" bar (opens the orb chat); the Chats page
  dropped its idea chips. `SHUACREW_SNAPSHOT_SETTINGS=1` only runs when DESIGN isn't also set.
- Settings redesign (2026-12-15): each page's header is a 40 pt tile, a 24 pt title and `SettingsPage.blurb` (one plain
  line). `Row` takes an optional `detail:` second line (use it instead of `.help` for anything that needs explaining).
  The Notch page is now "Orb" (`case .notch` kept for links/search): a live orb hero with the `shua.orbHome` switch,
  Orb rows, Look, then the notch-only rows and Glances (dimmed with a "only used when the orb is off" header while
  the orb is on). The orb switch left the Hands section; the Hands note is two sentences.
- Orb chat look (2026-12-15): 420×580, lit dark glass (accent glow from behind the face, brighter while working),
  gradient hairline rim, slim header (face in a ringed circle, "Shua" + status dot: green ready, blue listening,
  amber working), `TurnView(bubbles: true)` so your words are accent bubbles, a time-of-day greeting when empty, a
  2.5% top fade. `InputBar` draws its own placeholder (macOS ignores a TextField prompt's colour; it was unreadable).
- Home page (2026-12-15): no generic page header (the greeting is the header; top padding 14). A lit glass hero holds
  Shua's face, the greeting with a ready dot, and the "Ask Shua anything" bar. Then "Right now" (or Try saying as
  tappable cards two across, one across under 600 pt), Up next + This Mac at equal height, and Recent chats (last 3,
  newest first, one plain line each via `HomePane.oneLine`).
- Voice and answers (2026-12-15): with the orb on, a caption panel beside the orb (`OrbCaption`, never takes a click)
  shows a live wave and your words while you talk (solid white, crossfaded; per-word fading flickered), then
  "Heard" + the final reading Shua acts on for 2.6 s. The MusicMeter tap is off while the orb is on: building its
  audio device cut Shua's voice mid-word as a song started ("UK YUTE is p…"), and only the notch's bars used it.
  Answer buttons: Copy, plus Undo when Shua did something, or "Do it for me" / "Show me where" for a how-to answer
  (Shorter / More detail / As steps are gone).
- Brain page (2026-12-15): the map fits itself to the free space on open, on resize and with the scope button
  (`fit()`), so nothing hides under the toolbar, the list or the timeline. A "What Shua knows" list on the left (hidden
  while This week is open) shows each branch with its count; a tap flies to that hub and selects it. At "Now" every
  node shows: upcoming calendar events have future dates and the timeline used to hide them. The map grows in over
  about 1.4 s, so the settings snapshot waits 2 s on Brain (at 0.7 s the last hubs looked dim and Calendar missing).
- Everything goes through the models (owner, 2026-12-15): `QuickRunner.local` lets only guest mode run on the Mac
  (a privacy switch); music, volume, timers, reminders, undo, tips and the rest go to the brain, which has a tool for
  each, and Whisper's final reading is never skipped for an "instant" command. With the orb on, `showSheet` (evening
  review, week wrap, day plan) and the brain's brief cards go into the orb's chat; nothing drops from the notch.
- No guest mode, smarter asks (owner, 2026-12-15): nothing runs locally (`QuickRunner.local` is false; the menu only
  offers "End Guest Mode" should it ever be on). Auto routing no longer drops quick asks to low effort (route.ts): a
  short ask isn't a simple one. The prompt's "End to end, research first" rule: find the facts first, finish the whole
  job, check it worked, and stop only for a yes on send/buy/delete/publish or a real ambiguity.
- Auto model (owner, 2026-12-15: "auto mode, based on the request"): `Prefs.Brain.auto` ("auto", the default) makes
  Brain.swift pass SHUA_MODEL=Opus, SHUA_FAST_MODEL=Sonnet, SHUA_DEEP_MODEL=Opus and SHUA_AUTO=1: simple asks on
  Sonnet, work on Opus, deep asks on Opus at high effort. route.ts counts play/album/song/playlist/artist/new/recent/
  release as work, so music and anything new goes to Opus (and searches).
- With the orb on, `NotchView` draws nothing (a clear, clickable shape; a click opens the orb's chat): its edge never
  lined up with the real notch. On the lock screen the notch is drawn as before. Notch snapshots come back empty then.
- Orb motion is clock-driven (TimelineView in `OrbSphere` and `WorkSpinner`), never `repeatForever` started in
  onAppear: those froze halfway when another animation cut in (owner: "the spinning orb gets stuck halfway"). The core
  is a turning tint/cyan/pink swirl (slow at rest, fast working) under the glass; working adds a comet on the rim.
- The caption beside the orb also shows the work (owner: "always see it thinking, not just waiting"):
  `OrbHome.working` = the turn's current step or the thinking label ("Working, step 2 / Searching for Figma…"),
  Shua's words while speaking ("Saying"), then "Done" briefly. Heard words stay 1.4 s first. Hidden while the chat is open.
- Chats page restyle 2 (owner, 2026-12-15: "make the chat page look better"): Shua's side has a `ShuaAvatar` (still
  mini orb + face; a WorkSpinner ring while working), the answer is plain text with no box, finished steps are one
  quiet `DoneSteps` line, and your bubble shows only the time (no tier tag / eye). `TurnView(page: true)` does the same
  for the live exchange. `LiquidIn` now ends shown even if its animation is cut short: the playlist card's rows were
  blank in Chats.
- No cards, just do it (owner, 2026-12-16: "I don't want it to make me cards, I want it to just do things"): the prompt
  calls `show` only when the owner asks to see something laid out; otherwise Shua answers in words or does the task end
  to end (picks the best option itself, opens the page, acts on what's open). The weather tool no longer shows a card.
- Faster than Freefall (owner, 2026-12-16: "build all three"). (1) Steps run as they're written (`stream-steps.ts`):
  the brain reads each `do` call's input as it streams (`input_json_delta`) and hands every step the policy allows on
  its own to the Mac as its object closes (`do` with `look: false`, `keep: true` after the first so a stop between
  pieces holds); the first step needing a yes ends the streaming and the normal path runs the rest; the handler claims
  its stream by matching steps (`StreamBook`) and ends with one picture. Measured live: step 1 ready 110 ms into a
  550 ms call. Log `stream: do of N steps, K started while it was being written`. `SHUA_STREAM_STEPS=0` turns it off.
  (2) Fast judge (`judge.ts`, `FastJudge` in main.ts): Haiku 5.5 in its own warm streaming session (~0.65 s; Apple's
  on-device model scored 7/10 on the same test and was dropped), POST `/decide {kind: complete, text}`; rules first
  (`dangling`: "and", "to", "saying"… mean more). Second opinions on confirm cards use it first (was a ~3 s cold start).
  `SHUA_FAST_JUDGE=0` turns it off. (3) Acting when you're done talking (`ShuaCrewCore/EndOfTurn`, `Voice.askJudge`):
  the words are judged at each 0.2 s pause, even mid-speech; "done" ends the turn at ~0.55 s quiet (was 1.1-2.6 s),
  "more" holds it up to 2.4 s. Log `voice: ended at N ms of quiet` / `voice: judged done by model in N ms`.
- Eyes and companion (owner, 2026-12-16: "does it really stream my screen… add the design of Freefall if it's better").
  Eyes: `Driving.watch(on:)` starts the live stream as you start talking or send an ask (memory only, Shua's windows
  left out; macOS shows its recording dot) and `unwatch()` rests it 8 s after the turn (log `eyes: live from the ask`,
  `eyes: rested`); `end()` stops the stream only once no watch is pending. Single click/type/key/scroll go through
  `ActionServer.afterHand`: the stream's signature before vs after (>1% of cells) → the result carries a fresh picture
  and the brain's `hand()` passes it to the model, so it needn't spend a turn on `look`. Companion (`Orb.swift`,
  Freefall's patterns in Shua's own look, not their teardrop): flies out of the home orb (`OrbHome.homeCenter`; home
  dims to 0.22 while it's out) and back when done; states acting (rim comet), thinking (eyes glance, shimmering words,
  `Driving.between()` after each step), listening (rings + bars), review (amber, "Press “Send”?" with Cancel/Allow on
  the pill → `orb.onAnswer` → `model.answer`, Touch ID still applies), failed (one shake + `plainFailure` sentence,
  2.6 s), done ("Done · checked" after a passing `check`), stopped. Status dot at the start of the pill, quiet Stop.
  Marks inside a glass ball must be part of the glass view's own content (`ZStack { core; mark }.glassEffect`): a
  sibling or overlay inside a `GlassEffectContainer` is drawn under the glass (the tick/eyes/"!" were invisible).
  The pill has a dark floor (0.42) so the window behind doesn't show through in blocks. Drive rehearsal writes
  `notch-orb-{acting,thinking,listening,failed,review,done}.png`.
- Resting orb is free (2026-12-16): at rest `OrbSphere`'s TimelineView is paused and the swirl turns in Core Animation
  (`RestingSwirl`: conic `CAGradientLayer` + an endless rotation, run by the window server). Redrawing it from the
  clock cost ~15% of a core all day, and 10 a second cost the same as 24 (top: ~20% → ~6%, wakeups 25 → 2 a second).
  Working states keep the SwiftUI clock. Any always-on motion should go this way, not through a TimelineView.
