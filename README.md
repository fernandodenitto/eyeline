# Eyeline

**The teleprompter that lives under your camera.**

Eyeline is a native macOS teleprompter for people who record lessons with a screen
recorder and a webcam. It scrolls your Markdown script in a narrow column that grows out
of the MacBook notch, so your eyes stay on the lens while your slides or browser stay in
front. On a display without a notch it draws the same island at the top centre, and it
also works as an ordinary floating window or full screen.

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

## Build

Requirements: macOS 26 or later (the interface uses Liquid Glass, which starts there),
Swift 6.2 or later. The Xcode Command Line Tools are
enough; Xcode itself is not needed. There are no third-party dependencies.

```sh
./Scripts/build-app.sh        # builds build/Eyeline.app (ad-hoc signed)
open build/Eyeline.app
swift test                    # parser, scroll-timing and MCP protocol tests
./Scripts/mcp-e2e.sh          # drives the built app through its MCP server and checks it reacted
```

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
`--preview-menu-bar` shows the menu bar remote's content in an ordinary window.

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
| `set_options` | Mirror, hide from capture, click-through, pause at cues, countdown, focus line, click-to-pause, library filters, global shortcuts. |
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

## Privacy

Everything stays on your Mac. Eyeline makes no network connections, has no analytics and
reads only the files you open (or that an agent you connected opens). It is not sandboxed,
and it asks for no permissions.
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
- No voice-paced scrolling. Speed is set by you, in words per minute.
- Words inside a block are assumed to be evenly spread over its height. The pace is exact
  per paragraph, approximate within one.
- Tables are flattened to one line per row.
- The app is ad-hoc signed and not notarised: it runs on the Mac that built it; elsewhere
  Gatekeeper will ask.
- No licence has been chosen yet.
