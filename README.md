<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Eyeline icon">
</p>

<h1 align="center">Eyeline</h1>

<p align="center"><strong>The teleprompter that lives under your camera.</strong></p>

<p align="center">
  <a href="https://github.com/fernandodenitto/eyeline/releases/latest"><img src="https://img.shields.io/github/v/release/fernandodenitto/eyeline?label=download&color=FFB224" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Swift-6.2-orange" alt="Swift 6.2">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT licence"></a>
</p>

<p align="center">
  <img src="docs/images/notch.png" width="656" alt="The Eyeline prompter hanging from the top of the screen, with its hover controls">
</p>

Eyeline is a native macOS teleprompter for people who record lessons with a screen
recorder and a webcam. It scrolls your Markdown script in a narrow column that grows out
of the MacBook notch, so your eyes stay on the lens while your slides or browser stay in
front. On a display without a notch it draws the same island at the top centre, and it
also works as an ordinary floating window or full screen.

- **Under the camera.** A notch island, a floating panel or full screen, left out of
  screen recordings.
- **Paced by words or by your voice.** A steady speed in words per minute, or on-device
  speech recognition that follows what you say.
- **Plain Markdown.** Your notes are the script; slide and screen cues are picked out.
- **Scriptable.** Global shortcuts, a menu bar remote and an MCP server for agents.
- **Private.** No network connections, no analytics, no third-party dependencies.

**Contents:** [Install](#install) · [Screenshots](#screenshots) · [Features](#features) ·
[Shortcuts](#shortcuts) · [Script format](#script-format) · [Voice pacing](#voice-pacing) ·
[Agents (MCP)](#agents-mcp) · [Build from source](#build-from-source) ·
[Privacy](#privacy) · [Known limitations](#known-limitations) · [Licence](#licence)

## Install

Requires **macOS 26 or later**, on Apple silicon or Intel.

1. Download `Eyeline-1.2.0.dmg` from the
   [latest release](https://github.com/fernandodenitto/eyeline/releases/latest).
2. Open it and drag **Eyeline** onto **Applications**.
3. Open Eyeline. The app is not notarised by Apple, so the first time macOS refuses with
   "Apple could not verify…". Click **Done**, go to **System Settings ▸ Privacy &
   Security**, scroll to the message about Eyeline and click **Open Anyway**. This is
   needed once.

If you prefer the terminal, this does the same as step 3:

```sh
xattr -dr com.apple.quarantine /Applications/Eyeline.app
```

Eyeline opens with a sample script: press play and read it. Then open your own Markdown
file or a folder of lessons. The only permission it ever asks for is the microphone, and
only if you choose a voice pacing mode.

To build it yourself instead, see [Build from source](#build-from-source).

## Screenshots

The main window: the library on the left, a live preview of the prompter, and every
setting in the inspector.

<p align="center">
  <img src="docs/images/main-window.png" width="820" alt="Eyeline main window with a course library, the script preview and the inspector">
</p>

The floating prompter, with the hover controls showing.

<p align="center">
  <img src="docs/images/floating.png" width="760" alt="The floating prompter panel">
</p>

## Features

**Library**

- Open a folder: every `notes.md` inside it is listed, grouped by section folder and
  ordered by numeric prefix (`05-…/lessons/03-…/notes.md` → `5.3`), with the title and
  duration from its frontmatter. Search, next/previous lesson.
- Open single files, drop a file or folder on the window or the Dock icon, Open Recent.
- Mark lessons as recorded and see how many are left.
- Live reload: edit the script in your editor and the prompter follows, keeping your place.
- The reading position is remembered per file.

**Prompter**

- **Notch**: a black island flush with the top of the screen, sized to taste. It floats
  over every Space and over full-screen apps, and never takes focus from the app you are
  recording.
- **Floating**: a movable, resizable, always-on-top panel, on smoked Liquid Glass or on
  solid black with adjustable opacity. Its frame is remembered per display.
- **Full Screen** on the display you choose, and a **mirror** option for teleprompter glass.
- **Voice pacing**: instead of a fixed speed, the prompter can follow the words you say,
  recognised on this Mac, or simply scroll while you speak. See "Voice pacing".
- **Click-through**, so the panel never swallows a click meant for what is under it.
  With click-through on, the hover controls and click-to-pause cannot work (the panel
  ignores the mouse): use the shortcuts, the menu bar or the floating remote.
- **Hide from screen capture** (on by default). See [Known limitations](#known-limitations).

**Reading**

- Frame-synced scrolling at a speed in **words per minute**. The pace is measured in
  words, not pixels, so it stays the same at any font size or column width.
- Trackpad and wheel scrolling always work and simply move your place.
- A focus line keeps the line you are reading bright and dims the rest.
- Jump to the next or previous cue, restart, or go **back one paragraph** to retake a
  fluffed sentence.
- Optional pause at every cue, and a 3-2-1 countdown.
- Elapsed time, time remaining at the current speed, the target duration from the
  script, a progress line and a "Next: Slide 4 — …" hint.
- Size, line spacing, column width, alignment and font (rounded, system, serif).

**Control**

- **Hover controls**: move the pointer over the prompter and a strip of glass buttons
  fades in — previous cue, back one paragraph, play/pause, next cue, speed, times and a
  "…" menu (mode, pause at cues, mirror, hide, open the main window). It hides 1.5 s
  after the pointer leaves. Clicking it does not take focus from the app in front.
- **Click the text to play or pause** (optional, off by default).
- **Menu bar remote**: the menu bar item opens a small panel with the current lesson,
  progress, play/pause, cue stepping, a speed slider, the mode picker, next/previous
  lesson and the recorded mark.
- **Floating remote** (optional): the same controls in a pill you can drag anywhere, for
  example onto a second display.
- Global shortcuts that work while another app is in front (no Accessibility permission).
- **Agents**: an MCP server lets Claude or another agent drive all of it. See
  [Agents (MCP)](#agents-mcp).

Eyeline never starts scrolling by itself: after a launch it is paused, wherever you left
off. Only `--play` on the command line starts playback at launch. Every play and pause is
logged with what asked for it (`log stream --predicate 'subsystem == "app.eyeline.Eyeline"' --info`).

## Build from source

Requirements: macOS 26 or later (the interface uses Liquid Glass, which starts there),
Swift 6.2 or later. The Xcode Command Line Tools are
enough; Xcode itself is not needed. There are no third-party dependencies.

```sh
./Scripts/build-app.sh        # builds build/Eyeline.app (ad-hoc signed)
open build/Eyeline.app
swift test                    # parser, scroll-timing, voice aligner and MCP protocol tests
./Scripts/mcp-e2e.sh          # drives the built app through its MCP server and checks it reacted
./Scripts/voice-e2e.sh        # synthetic speech through the recogniser and the aligner (see Voice pacing)
./Scripts/make-dmg.sh         # universal build packed into dist/Eyeline-<version>.dmg
```

`build-app.sh` builds for the Mac it runs on; set `EYELINE_UNIVERSAL=1` for Apple silicon
and Intel in one binary, `EYELINE_VERSION` for the version number and `EYELINE_APP` for
another output path.

With only the Command Line Tools installed, `swift test` sometimes fails to build with
"plugin for module 'TestingMacros' not found". It is intermittent and unrelated to the
code: run it again.

The app icon is copied from `Resources/AppIcon.icns` when that file exists.

Command line:

```sh
open build/Eyeline.app --args /path/to/notes.md --show notch --play
build/Eyeline.app/Contents/MacOS/Eyeline --dump /path/to/notes.md   # print the parsed outline
```

`--show` takes `notch`, `floating` or `fullscreen`; `--sample` opens the built-in sample.
For screenshots and testing: `--pin-controls` keeps the hover controls visible, `--dark`
forces the dark appearance, `--settings [general|shortcuts|agents]` opens Settings, and
`--preview-menu-bar` shows the menu bar remote's content in an ordinary window, and
`--tall` makes the main window as tall as the screen so the whole inspector shows.

## Shortcuts

Global (work in any app, rebindable in Settings ▸ Shortcuts):

| Action | Default |
|---|---|
| Play / Pause | ⌃⌥Space |
| Faster / Slower (5 wpm) | ⌃⌥↑ / ⌃⌥↓ |
| Next cue / Previous cue | ⌃⌥→ / ⌃⌥← |
| Back one paragraph | ⌃⌥⌫ |
| Show / hide prompter | ⌃⌥P |

In Eyeline:

| Action | Shortcut |
|---|---|
| Play / Pause | ⌘↩ |
| Restart from the top | ⇧⌘R |
| Next cue / Previous cue | ⌘] / ⌘[ |
| Back one paragraph | ⌘⌫ |
| Faster / Slower | ⌘= / ⌘- |
| Larger / Smaller text | ⌥⌘= / ⌥⌘- |
| Show / hide prompter | ⌘P |
| Notch / Floating / Full Screen | ⌘1 / ⌘2 / ⌘3 |
| Next lesson / Previous lesson | ⌥⌘↓ / ⌥⌘↑ |
| Mark as recorded | ⌘D |
| Open file / Open folder | ⌘O / ⇧⌘O |
| Keyboard shortcuts | ⌘/ |

In the full-screen prompter: Space, ↑ ↓, → ←, ⌫ do the same without modifiers; Esc leaves.

## Script format

Plain Markdown. Any `.md` or text file reads fine; these conventions add structure:

```markdown
---
title: "Sourdough: the first loaf"
section: S2 — Bread basics
duration: ~6 min
---

# Teaching script

**[Slide 1 — Title]**

Paragraphs can be hard-wrapped in the file;
they are joined back together.

*[Walkthrough]* Stress a **word**, read `code` exactly.

**[Screen: the oven camera]**

> A callout.

## Resources

- Not spoken, so not shown.
```

- **Frontmatter** (`title`, `section`, `duration`, anything else) is shown in the window,
  never in the scrolling text.
- **Cues** are lines of the form `**[…]**`, or a `**[…]` that opens a bold sentence
  (`**[Slide 3] The key point.** Then the rest…` gives a cue and a spoken paragraph).
  `Slide 3 — Title` and `Slides 2–3` become amber slide cues; a range is shown as a range
  and is found by any slide number inside it. Slide numbers may repeat or go back
  (`Slide 2 — back to: …`): "go to slide N" lands on the first one.
  Cues that mention the screen, a notebook, a demo or a walkthrough
  become blue screen cues; anything else is a neutral cue. Cues are not spoken and are
  not counted as words.
- `*[…]*` inside a paragraph is a **stage direction**: dimmed, italic, not counted.
- `**bold**`, `*italic*`, `` `code` ``, links, `>` quotes, lists, `##` headings, tables
  and fenced code are supported. Underscores are never treated as emphasis, so
  `snake_case` survives.
- `## Resources` (also References, Links, Sources, Further reading) ends the spoken
  script. Settings can show it again.

## Voice pacing

Three pacing modes, chosen in the inspector (**Pacing**), in the "…" menu of the hover
controls, in the menu bar remote, in the Prompter menu, or by an agent (`set_options`):

- **Timed** (the default): a steady speed in words per minute.
- **Voice**: the prompter follows the words you say. Pause and it waits. Go off script
  and it holds its place until you come back. Fluff a sentence and say it again, and it
  goes back with you. Cues and stage directions are never expected to be spoken, and
  "Pause at each cue" still stops at every cue.
- **Voice Level**: no recognition at all. The script scrolls at the set speed while you
  are speaking and holds while you are silent.

**How Voice works.** Audio from the microphone goes to macOS's on-device recogniser
(`SpeechAnalyzer` with `SpeechTranscriber`, new in macOS 26; the older
`SFSpeechRecognizer` is not used). The script's unusual words are given to it as context.
What it hears is matched against a window of the script around your position: about 60
words ahead and 45 behind. The position only moves on evidence: the next words in order
are followed directly; a jump ahead needs several matching words, more of them the
further it is, and common words ("the", "and", "to") count for very little; going back
needs at least three matching words of an earlier sentence. Words that match nothing
leave the position where it is. Between the recogniser's reports the reading line keeps
moving at your measured speaking rate, a little ahead of the last word heard, and stops
at the end of the paragraph until it hears the next one. It never moves faster than 7
words a second.

**The fallback inside Voice.** When you are clearly speaking but no words are recognised
for a couple of seconds, or the next words in the script are code (`inline code` or a
code block, which no recogniser transcribes reliably), the script scrolls at the set
speed for as long as you keep speaking, and holds on silence. Words that are recognised
but are not in the script are treated as an aside: the position holds.

**The indicator.** A small microphone mark sits in the prompter's status row (top left in
the notch): *Listening*, *Following your voice*, *Off script: holding*, *Following voice
level*. The inspector shows the live input level with the speech threshold, the last
words heard, and any problem in plain words. When voice pacing cannot run at all, the
mark in the prompter becomes a yellow warning reading "Voice unavailable".

**Microphone.** "System default" follows the system input; or pick a device. Eyeline
reads the device in whatever format it is already running: it never asks for another
sample rate or channel layout, and it does not turn on voice processing, echo
cancellation or automatic gain. A recorder using the same microphone should be left
undisturbed (see the test below; this is the part to check with your own recorder).
Pausing stops listening and releases the microphone; so does switching to Timed.

**Language.** The picker lists what macOS can recognise on this Mac. A language marked
"(not installed)" needs its model downloaded from Apple by macOS, once, with the button
underneath. If the model is missing or recognition fails, the inspector says so and
Eyeline scrolls by voice level.

**Permissions.** The first time you choose a voice mode, macOS asks whether Eyeline may
use the microphone. If you refuse, pacing goes back to Timed and the inspector shows why,
with a button that opens System Settings ▸ Privacy & Security ▸ Microphone. On macOS 27.3
`SpeechAnalyzer` did not ask for the separate Speech Recognition permission; the usage
text for it is in the app in case another version does.

The app is ad-hoc signed. Its signature changes with every build, and macOS ties privacy
permissions to the signature, so **after each `./Scripts/build-app.sh`, or after installing
a newer release, macOS may ask for the microphone again**, or show Eyeline as allowed in System Settings while still
refusing it. If that happens, remove the stale entry and answer the prompt again:

```sh
tccutil reset Microphone app.eyeline.Eyeline
```

### Trying voice following

This needs a person and a microphone; it is the part that could not be automated.

1. `./Scripts/build-app.sh`, then `open build/Eyeline.app --args --sample --show floating`.
2. In the inspector, under **Pacing**, choose **Voice**. Answer the macOS microphone
   prompt with Allow. Check **Language** (English (United States) to start with) and
   **Microphone**.
3. Set **Countdown** to Off for the test, then press play. The indicator in the prompter
   should say *Listening*, and the level meter in the inspector should move when you
   speak and sit left of the threshold mark when you are quiet. If the meter does not
   move, the inspector says so after three seconds ("No audio is arriving from …"):
   pick another microphone.
4. Read the first paragraph at your normal pace. Expected: *Following your voice*, and
   the reading line stays on or just ahead of the word you are saying.
5. Stop mid-sentence for five seconds. Expected: the text stops within about a second.
   Continue: it picks up.
6. Say two sentences that are not in the script. Expected: *Off script: holding*, no
   movement. Go back to the script where you left it: it continues.
7. Read a sentence, then say it again from its start. Expected: within about a second of
   your third or fourth word the text glides back to that sentence.
8. Scroll the prompter by hand a few paragraphs ahead, or press the next-cue shortcut,
   and read from there. Expected: it follows from the new place.
9. Turn on **Pause at each cue** and read up to a cue. Expected: it stops at the cue and
   releases the microphone; play continues from there.
10. Open a script with a code block and read into it. Expected: *Following voice level*
    while you read the code aloud, back to *Following your voice* after it.
11. With your screen recorder capturing the same microphone, record while Eyeline is
    following you, then pause and resume Eyeline during the recording. Expected: the
    recording has no clicks, gaps, level changes or pitch change at those moments.
12. Press pause. Expected: the orange microphone dot in the macOS menu bar goes away.

If it loses you, the "Heard:" line under the meter shows what the recogniser understood,
which usually explains it. Lower **Sensitivity** if room noise counts as speech, raise it
if quiet speech is missed. To watch it from a terminal:
`log stream --predicate 'subsystem == "app.eyeline.Eyeline"' --info` (starting, stopping
and problems are logged; words never are).

### Checking it without a microphone

```sh
./Scripts/voice-e2e.sh                 # voice Samantha, 175 wpm
./Scripts/voice-e2e.sh Daniel 200      # another voice and rate
build/Eyeline.app/Contents/MacOS/Eyeline --follow-audio take.aiff script.md [--locale en-US] [--fast]
```

`voice-e2e.sh` has `say` read a made-up script to a file, with a pause, an off-script
aside and a repeated sentence, then feeds the file at real-time pace through the same
recogniser and aligner the app uses, and prints every move, the holds, and how far the
reading line would have been from the word being spoken. `--follow-audio` does the same
for any recording and script.

### What to expect

Measured with synthetic speech on macOS 27.3 (65 s of audio, 138 script words): the
position followed to the end, held through a 30-word aside, and went back 0.9 s after the
third word of a repeated sentence. The reading line was within one word of the spoken
word half of the time and within about four words nine times out of ten; the worst case,
nine words behind, was at the start of a paragraph after a cue.

- The recogniser reports words in bursts, about once a second. The smooth motion in
  between is an estimate from your speaking rate, so the line can be a few words behind
  when you start a paragraph or speed up, and it catches up within a second or two.
- The line waits at the end of each paragraph until the first words of the next are
  heard, so each paragraph starts about a second late.
- All measurements are with synthetic American and British voices. Accented speech,
  a noisy room, a distant microphone and fast technical vocabulary have not been
  measured; the matching tolerates misheard and skipped words, but how often it holds
  when it should move is something only real takes will show.
- Going back needs three matching words, so repeating only the last word or two of a
  sentence does not move the text back. Going back further than about 45 words, or ahead
  further than about 60, is not followed: scroll there, and it follows from that place.
- Reading a paragraph that also appears, nearly word for word, elsewhere within the
  window can be taken for a jump.
- Capturing a microphone that a recorder is also using was designed for, not tested.
- Voice Level cannot tell your voice from any other sound above the threshold.

## Agents (MCP)

Eyeline ships an [MCP](https://modelcontextprotocol.io) server, so an agent such as Claude
can do anything you can do in the app: open lessons, play, pause, seek, change speed and
appearance, move the prompter, mark lessons as recorded, or load a rewritten paragraph.

**Setup.** Settings ▸ Agents (MCP) shows both snippets with the real path of your copy
and a Copy button.

```sh
claude mcp add eyeline -- "/Applications/Eyeline.app/Contents/MacOS/eyeline-mcp"
```

Claude Desktop (`claude_desktop_config.json`):

```json
{
  "mcpServers": {
    "eyeline": { "command": "/Applications/Eyeline.app/Contents/MacOS/eyeline-mcp" }
  }
}
```

**How it works.** The client starts `eyeline-mcp`, a small program inside the app bundle
that speaks JSON-RPC 2.0 over stdin/stdout (protocol revisions 2024-11-05 to 2026-07-28).
It forwards each tool call to the running app over a Unix domain socket,
`~/Library/Application Support/Eyeline/control.sock`, and starts Eyeline if it is not
running. There is no network listener of any kind.

**Example prompts**

- "Open lesson 5.3 in the notch at 150 wpm and pause at each slide."
- "Mark 1.1 to 1.4 as recorded, then open the next one I haven't recorded."
- "Tighten the paragraph I'm on and load it in the prompter without touching the file."
- "Jump to slide 6 and start in floating mode on my second display."

**Tools**

| Tool | What it does |
| --- | --- |
| `get_state` | Open script, playing or not, speed, position, current and next cue, times, prompter, all settings. |
| `get_script` | Parsed script: frontmatter, every cue and every block with its start position. |
| `get_script_source` | Raw Markdown of the open script. |
| `search_script` | Find text in the open script. |
| `list_library` | Lessons in the open folder with number, title, duration, recorded mark. |
| `list_displays` | Connected displays. |
| `play`, `pause`, `toggle_play` | Start or stop scrolling. |
| `set_speed` | Words per minute, or the speed that fits a duration. |
| `seek` | Move to a cue index, slide number, block, position, fraction or text match. |
| `next_cue`, `previous_cue`, `back_paragraph`, `restart` | Step through the script. |
| `show_prompter`, `hide_prompter` | Show in notch, floating or full-screen mode, on a chosen display; hide. |
| `show_remote`, `show_main_window` | Floating remote; bring the main window forward. |
| `set_appearance` | Font, size, spacing, column width, alignment, notch size, floating background, reading line. |
| `set_options` | Mirror, hide from capture, click-through, pause at cues, countdown, focus line, click-to-pause, library filters, global shortcuts, and voice pacing: `pacing_mode` (`timed`, `voice`, `voice_level`), `voice_locale`, `microphone`, `voice_sensitivity`. |
| `open_folder`, `rescan_library` | Choose and rescan the library folder. |
| `open_script`, `open_sample`, `close_script` | Open a lesson by number ("5.3"), title or file path. |
| `next_lesson`, `previous_lesson` | Step through the library. |
| `set_recorded` | Mark one or several lessons as recorded or not. |
| `load_text` | Show Markdown in the prompter without any file. |
| `write_script` | Replace a script file on disk. Off unless you allow it. |

**Safety model**

- Local only: a Unix socket in your own Application Support folder (folder mode 0700,
  socket 0600). Eyeline also checks that the connecting process runs as your user.
- Settings ▸ Agents (MCP) ▸ **Let agents control Eyeline** turns the channel off entirely.
- **Allow agents to edit script files** is off by default. While it is off, `write_script`
  refuses with a message saying so. While it is on, it can only replace an existing
  Markdown or text file inside the open library folder, or the file that is open, and it
  writes atomically. No tool creates, renames or deletes files, and no tool can change
  these two settings.
- An agent can read what you could open in the app: `open_script` accepts any Markdown or
  text file by path, and `get_script_source` returns it. Other file types are refused.
- An agent that can use these tools can also turn off "hide from screen capture" or start
  playback while you record. Connect only agents you trust with that.
- An agent can choose a voice pacing mode, which makes Eyeline listen to the microphone
  while it plays. It cannot grant the microphone permission (only you can, in the macOS
  prompt), and no tool returns audio or the recognised words: `get_state` reports only the
  pacing mode, the state (`off`, `starting`, `listening`, `following`, `off_script`,
  `voice_level`), any problem, and the microphones and languages available.

## Privacy

Everything stays on your Mac. Eyeline makes no network connections, has no analytics and
reads only the files you open (or that an agent you connected opens). It is not sandboxed.
The only permission it asks for is the microphone, and only if you choose a voice pacing
mode.

Voice pacing: the microphone is open only while the prompter is playing in a voice mode.
Speech is recognised on this Mac by macOS's on-device model. No audio and no transcript is
sent anywhere, and neither is written to disk or to the log: buffers are measured, handed
to the recogniser and dropped, and the recognised words live in memory only as long as it
takes to match them to the script. If macOS has no on-device model for the language,
Eyeline does not fall back to an online recogniser; it scrolls by voice level instead.
The one network transfer in this area is not Eyeline's: if a language's speech model is
not installed and you click **Download Model from Apple** in the inspector, macOS
downloads it from Apple.
Preferences, recorded marks and reading positions live in `UserDefaults`
(`app.eyeline.Eyeline`).

## Known limitations

- **Hide from screen capture** sets the window's sharing type to "none". On macOS 27.3
  the prompter was left out of `screencapture` screenshots and of a ScreenCaptureKit
  display capture. Recorders are free to capture differently, and this has not been
  tested with every one of them: make a short test recording before a real take.
- The notch placement on a real notched display follows the system's reported safe area
  and has not been checked on hardware yet; the virtual notch on external displays has.
- The hover controls were checked by moving the pointer in and out; that a click on them
  leaves the front app active, and click-to-pause, were not exercised by an automated
  click and deserve a try before a real take.
- The main window needs about 1280 pt of width with the inspector open (980 pt without).
- Voice pacing has the limits listed under "Voice pacing ▸ What to expect".
- Words inside a block are assumed to be evenly spread over its height. The pace is exact
  per paragraph, approximate within one.
- Tables are flattened to one line per row.
- The app is ad-hoc signed and not notarised: on a Mac that did not build it, Gatekeeper
  has to be told once to open it (see [Install](#install)).
- The Intel half of the universal build compiles but has not been run on an Intel Mac.

## Licence

[MIT](LICENSE) © 2026 Fernando De Nitto
