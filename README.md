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
- **Floating**: a movable, resizable, always-on-top panel with adjustable opacity. Its
  frame is remembered per display.
- **Full Screen** on the display you choose, and a **mirror** option for teleprompter glass.
- **Click-through**, so the panel never swallows a click meant for what is under it.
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

- Global shortcuts that work while another app is in front (no Accessibility permission).
- A menu bar item with the same controls.

## Build

Requirements: macOS 15 or later, Swift 6.2 or later. The Xcode Command Line Tools are
enough; Xcode itself is not needed. There are no third-party dependencies.

```sh
./Scripts/build-app.sh        # builds build/Eyeline.app (ad-hoc signed)
open build/Eyeline.app
swift test                    # parser and scroll-timing tests
```

The app icon is copied from `Resources/AppIcon.icns` when that file exists.

Command line:

```sh
open build/Eyeline.app --args /path/to/notes.md --show notch --play
build/Eyeline.app/Contents/MacOS/Eyeline --dump /path/to/notes.md   # print the parsed outline
```

`--show` takes `notch`, `floating` or `fullscreen`; `--sample` opens the built-in sample.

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
- **Cues** are lines of the form `**[…]**`. `Slide 3 — Title` and `Slides 2–3` become
  amber slide cues; cues that mention the screen, a notebook, a demo or a walkthrough
  become blue screen cues; anything else is a neutral cue. Cues are not spoken and are
  not counted as words.
- `*[…]*` inside a paragraph is a **stage direction**: dimmed, italic, not counted.
- `**bold**`, `*italic*`, `` `code` ``, links, `>` quotes, lists, `##` headings, tables
  and fenced code are supported. Underscores are never treated as emphasis, so
  `snake_case` survives.
- `## Resources` (also References, Links, Sources, Further reading) ends the spoken
  script. Settings can show it again.

## Privacy

Everything stays on your Mac. Eyeline makes no network connections, has no analytics and
reads only the files you open. It is not sandboxed, and it asks for no permissions.
Preferences, recorded marks and reading positions live in `UserDefaults`
(`app.eyeline.Eyeline`).

## Known limitations

- **Hide from screen capture** sets the window's sharing type to "none". On macOS 27.3
  the prompter was left out of `screencapture` screenshots and of a ScreenCaptureKit
  display capture. Recorders are free to capture differently, and this has not been
  tested with every one of them: make a short test recording before a real take.
- The notch placement on a real notched display follows the system's reported safe area
  and has not been checked on hardware yet; the virtual notch on external displays has.
- No voice-paced scrolling. Speed is set by you, in words per minute.
- Words inside a block are assumed to be evenly spread over its height. The pace is exact
  per paragraph, approximate within one.
- Tables are flattened to one line per row.
- The app is ad-hoc signed and not notarised: it runs on the Mac that built it; elsewhere
  Gatekeeper will ask.
- No licence has been chosen yet.
