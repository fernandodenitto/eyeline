import EyelineCore
import SwiftUI

/// SwiftUI wrapper around the scrolling text view.
struct PrompterText: NSViewRepresentable {
    let document: ScriptDocument
    let style: PrompterStyle
    let engine: PrompterEngine
    var onClick: (() -> Void)?

    func makeNSView(context: Context) -> PrompterTextView {
        let view = PrompterTextView()
        view.onClick = onClick
        view.configure(document: document, style: style, engine: engine)
        return view
    }

    func updateNSView(_ view: PrompterTextView, context: Context) {
        view.onClick = onClick
        view.configure(document: document, style: style, engine: engine)
    }

    static func dismantleNSView(_ view: PrompterTextView, coordinator: ()) {
        view.tearDown()
    }
}

extension View {
    /// Flips chrome for teleprompter glass. The script text flips itself when drawing.
    func mirrored(_ on: Bool) -> some View {
        scaleEffect(x: on ? -1 : 1, y: 1)
    }
}

/// Elapsed time, with the target from the script's frontmatter when there is one.
struct ElapsedLabel: View {
    let status: PrompterStatus
    let target: Double?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: status.isPlaying ? "play.fill" : "pause.fill")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(status.isPlaying ? Theme.amber : .white.opacity(0.5))
            Text(TimeFormat.clock(status.elapsed))
                .foregroundStyle(.white.opacity(0.92))
            if let target {
                Text("/ \(TimeFormat.clock(target))")
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Elapsed \(TimeFormat.spoken(status.elapsed))" + (status.isPlaying ? ", playing" : ", paused"))
    }
}

/// The small microphone mark in the prompter's status row: what voice pacing is doing.
/// Nothing at all in Timed mode.
struct VoiceIndicator: View {
    @ObservedObject var model: AppModel
    @ObservedObject var voice: VoiceController
    var showsLabel = true

    var body: some View {
        if model.prefs.pacingMode != .timed {
            let failed = voice.problem != nil && voice.state == .off
            HStack(spacing: 3) {
                Image(systemName: failed ? "exclamationmark.triangle.fill" : voice.state.symbol)
                    .font(.system(size: 9, weight: .bold))
                if showsLabel, voice.state != .off || failed {
                    Text(failed ? "Voice unavailable" : shortLabel)
                }
            }
            .foregroundStyle(failed ? Color.yellow : color)
            .help(voice.problem ?? voice.state.label)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(voice.problem ?? voice.state.label)
        }
    }

    private var shortLabel: String {
        switch voice.state {
        case .off: ""
        case .starting: "Starting"
        case .listening: "Listening"
        case .following: "Following"
        case .offScript: "Off script"
        case .level: "Voice level"
        }
    }

    private var color: Color {
        switch voice.state {
        case .off: .white.opacity(0.35)
        case .starting, .listening: .white.opacity(0.6)
        case .following: Theme.recorded
        case .offScript: Theme.amber
        case .level: Theme.sky
        }
    }
}

struct RemainingLabel: View {
    let status: PrompterStatus

    var body: some View {
        HStack(spacing: 6) {
            Text("\(Int(status.wpm)) wpm")
                .foregroundStyle(.white.opacity(0.45))
            Text("−" + TimeFormat.clock(status.remaining))
                .foregroundStyle(.white.opacity(0.92))
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Int(status.wpm)) words per minute, \(TimeFormat.spoken(status.remaining)) remaining")
    }
}

/// "Next: Slide 4 — …", or what the prompter is waiting for.
struct NextCueLabel: View {
    let status: PrompterStatus
    var resumeHint: String?

    var body: some View {
        HStack(spacing: 5) {
            if status.finished {
                Text("End of script").foregroundStyle(.white.opacity(0.6))
            } else if status.pausedAtCue {
                Image(systemName: "pause.circle.fill").foregroundStyle(Theme.amber)
                Text(resumeHint.map { "Paused at cue · \($0) to continue" } ?? "Paused at cue")
                    .foregroundStyle(.white.opacity(0.8))
            } else if let next = status.nextCue {
                Text("Next").foregroundStyle(.white.opacity(0.4))
                Text(next).foregroundStyle(Theme.amber.opacity(0.95))
            } else {
                Text("No more cues").foregroundStyle(.white.opacity(0.35))
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .accessibilityElement(children: .combine)
    }
}

struct ProgressLine: View {
    let progress: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.10))
                Rectangle().fill(Theme.amber)
                    .frame(width: geometry.size.width * progress)
            }
        }
        .frame(height: 2)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(progress * 100)) percent")
    }
}

struct CountdownOverlay: View {
    let value: Int?

    var body: some View {
        ZStack {
            if let value {
                Text("\(value)")
                    .font(.system(size: 64, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.amber)
                    .frame(width: 110, height: 110)
                    .background(.black.opacity(0.82), in: Circle())
                    .overlay(Circle().stroke(Theme.amber.opacity(0.35), lineWidth: 1.5))
                    .id(value)
                    .transition(.scale(scale: 1.25).combined(with: .opacity))
                    .accessibilityLabel("Starting in \(value)")
            }
        }
        .animation(.easeOut(duration: 0.22), value: value)
        .allowsHitTesting(false)
    }
}

/// The floating and full-screen surfaces: a slim status row, the script, a progress line.
struct PanelSurface: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: PrompterEngine
    @ObservedObject var hover: HoverState
    let mode: PrompterMode

    private var usesGlass: Bool { mode == .floating && model.prefs.floatingBackground == .glass }

    var body: some View {
        let status = engine.status
        let mirror = model.prefs.mirror
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ElapsedLabel(status: status, target: model.document.metadata.targetSeconds)
                VoiceIndicator(model: model, voice: model.voice)
                Spacer(minLength: 8)
                NextCueLabel(status: status, resumeHint: model.prefs.combo(for: .playPause)?.display)
                Spacer(minLength: 8)
                RemainingLabel(status: status)
            }
            .font(.system(size: mode == .fullScreen ? 15 : 11.5, weight: .semibold, design: .rounded))
            .shadow(color: .black.opacity(usesGlass ? 0.8 : 0), radius: 3)
            .padding(.horizontal, mode == .fullScreen ? 28 : 16)
            .frame(height: mode == .fullScreen ? 44 : 30)
            .mirrored(mirror)

            PrompterText(document: model.document, style: model.style(for: mode), engine: engine,
                         onClick: { model.togglePlay(origin: "click on text") })
                .overlay(CountdownOverlay(value: status.countdown))

            ProgressLine(progress: status.progress)
                .padding(.horizontal, mode == .fullScreen ? 28 : 16)
                .padding(.bottom, mode == .fullScreen ? 16 : 10)
                .mirrored(mirror)
        }
        .overlay(alignment: .bottom) {
            HoverControls(model: model, engine: engine, hover: hover, compact: false)
                .padding(.bottom, mode == .fullScreen ? 34 : 18)
        }
        .background {
            // The floating panel's background (glass or solid) belongs to its window.
            if mode == .fullScreen { Color.black }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}

// MARK: Hover controls

/// Whether the pointer is over a prompter surface. Fed by an AppKit tracking area, which
/// keeps reporting while another app is active (SwiftUI's `onHover` does not).
final class HoverState: ObservableObject {
    /// `--pin-controls` keeps the strip visible, for screenshots and testing.
    static let pinned = CommandLine.arguments.contains("--pin-controls")

    @Published private(set) var visible = HoverState.pinned
    private var hideWork: DispatchWorkItem?

    func pointerEntered() {
        hideWork?.cancel()
        hideWork = nil
        if !visible { visible = true }
    }

    func pointerExited() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !HoverState.pinned else { return }
            self.visible = false
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }
}

/// The control strip, shown only while the pointer is over the surface.
struct HoverControls: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: PrompterEngine
    @ObservedObject var hover: HoverState
    let compact: Bool

    var body: some View {
        ZStack {
            if hover.visible {
                ControlStrip(model: model, engine: engine, showsTimes: !compact, showsHide: true)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: hover.visible)
    }
}

/// Glass buttons for driving the prompter without the main window: cue stepping, back one
/// paragraph, play/pause, speed, times and a short menu.
struct ControlStrip: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: PrompterEngine
    var showsTimes = true
    var showsHide = true

    private let height: CGFloat = 36

    var body: some View {
        let status = engine.status
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 0) {
                    icon("backward.frame.fill", "Previous cue") { engine.previousCue() }
                    icon("arrow.uturn.backward", "Back one paragraph") { engine.backOneParagraph() }
                    Button {
                        model.togglePlay(origin: "control strip")
                    } label: {
                        Image(systemName: status.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 30, height: 30)
                            .background(Theme.amber, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 4)
                    .help(status.isPlaying ? "Pause" : "Play")
                    .accessibilityLabel(status.isPlaying ? "Pause" : "Play")
                    icon("forward.frame.fill", "Next cue") { engine.nextCue() }
                }
                .padding(.horizontal, 5)
                .frame(height: height)
                .glassEffect(.regular.interactive(), in: Capsule())

                HStack(spacing: 0) {
                    icon("minus", "Slower") { model.changeSpeed(by: -5) }
                    Text("\(Int(model.prefs.wpm))")
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .frame(width: 30)
                        .accessibilityLabel("\(Int(model.prefs.wpm)) words per minute")
                    icon("plus", "Faster") { model.changeSpeed(by: 5) }
                }
                .padding(.horizontal, 3)
                .frame(height: height)
                .glassEffect(.regular.interactive(), in: Capsule())

                if showsTimes {
                    Text("\(TimeFormat.clock(status.elapsed))  ·  −\(TimeFormat.clock(status.remaining))")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .padding(.horizontal, 12)
                        .frame(height: height)
                        .glassEffect(.regular, in: Capsule())
                        .accessibilityLabel("Elapsed \(TimeFormat.spoken(status.elapsed)), \(TimeFormat.spoken(status.remaining)) remaining")
                }

                Menu {
                    Picker("Mode", selection: $model.prefs.mode) {
                        ForEach(PrompterMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                    Picker("Pacing", selection: $model.prefs.pacingMode) {
                        ForEach(PacingMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                    Toggle("Pause at Cues", isOn: $model.prefs.pauseAtCues)
                    Toggle("Mirror Text", isOn: $model.prefs.mirror)
                    Toggle("Floating Remote", isOn: $model.prefs.remoteVisible)
                    Divider()
                    Button("Restart from the Top") { engine.restart() }
                    if showsHide {
                        Button("Hide Prompter") { model.hidePrompter() }
                    } else {
                        Button(model.prompterVisible ? "Hide Prompter" : "Show Prompter") { model.togglePrompter() }
                    }
                    Button("Open Eyeline") { model.showMainWindow() }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: height, height: height)
                        .contentShape(Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .glassEffect(.regular.interactive(), in: Circle())
                .help("More")
                .accessibilityLabel("More controls")
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The floating remote: the same controls in a pill that can be parked anywhere.
struct RemotePill: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: PrompterEngine

    var body: some View {
        HStack(spacing: 8) {
            // Not a control, so dragging here moves the pill.
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 28, height: 36)
                .glassEffect(.regular, in: Capsule())
                .help("Drag to move")
                .accessibilityHidden(true)
            ControlStrip(model: model, engine: engine, showsTimes: true, showsHide: false)
        }
        .padding(10)
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }
}

// MARK: Notch

/// The camera housing's silhouette: flared where it meets the top edge of the screen,
/// rounded at the bottom.
nonisolated struct NotchShape: Shape {
    var flare: CGFloat = 8
    var cornerRadius: CGFloat = 24

    func path(in rect: CGRect) -> Path {
        let flare = min(flare, rect.width / 4)
        let radius = min(cornerRadius, (rect.width - flare * 2) / 2, rect.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + flare, y: rect.minY + flare),
                          control: CGPoint(x: rect.minX + flare, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + flare, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + flare + radius, y: rect.maxY),
                          control: CGPoint(x: rect.minX + flare, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - flare - radius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - flare, y: rect.maxY - radius),
                          control: CGPoint(x: rect.maxX - flare, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - flare, y: rect.minY + flare))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.maxX - flare, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

final class NotchState: ObservableObject {
    @Published var expanded = false
    @Published var notch = NotchGeometry(hasNotch: false, size: CGSize(width: 200, height: 32))
    /// Size of the expanded island, flares included.
    @Published var size = CGSize(width: 560, height: 300)

    static let flare: CGFloat = 8
}

/// The island that grows out of the notch.
struct NotchSurface: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: PrompterEngine
    @ObservedObject var state: NotchState
    @ObservedObject var hover: HoverState

    var body: some View {
        let expanded = state.expanded
        let collapsed = CGSize(width: state.notch.size.width + NotchState.flare * 2, height: state.notch.size.height)
        let shapeSize = expanded ? state.size : collapsed

        ZStack(alignment: .top) {
            NotchShape(flare: NotchState.flare, cornerRadius: expanded ? 26 : 10)
                .fill(.black)
                .frame(width: shapeSize.width, height: shapeSize.height)
                .shadow(color: .black.opacity(expanded ? 0.5 : 0), radius: 16, y: 6)

            content
                .frame(width: state.size.width, height: state.size.height)
                .mask(alignment: .top) {
                    NotchShape(flare: NotchState.flare, cornerRadius: expanded ? 26 : 10)
                        .frame(width: shapeSize.width, height: shapeSize.height)
                }
                .opacity(expanded ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private var content: some View {
        let status = engine.status
        let mirror = model.prefs.mirror
        return VStack(spacing: 0) {
            // The strip level with the camera: status sits in the "ears" either side of it.
            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    ElapsedLabel(status: status, target: model.document.metadata.targetSeconds)
                    VoiceIndicator(model: model, voice: model.voice, showsLabel: state.size.width >= 520)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: state.notch.size.width + 12)
                RemainingLabel(status: status)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 12)
            .frame(height: state.notch.size.height)
            .mirrored(mirror)

            PrompterText(document: model.document, style: model.style(for: .notch), engine: engine,
                         onClick: { model.togglePlay(origin: "click on text") })
                .overlay(CountdownOverlay(value: status.countdown).scaleEffect(0.8))

            NextCueLabel(status: status, resumeHint: model.prefs.combo(for: .playPause)?.display)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .padding(.horizontal, 18)
                .frame(height: 22)
                .frame(maxWidth: .infinity, alignment: .center)
                .mirrored(mirror)

            ProgressLine(progress: status.progress)
                .padding(.horizontal, 26)
                .padding(.bottom, 9)
                .mirrored(mirror)
        }
        .padding(.horizontal, NotchState.flare)
        // The reading surface stays opaque black; only these controls are glass.
        .overlay(alignment: .bottom) {
            HoverControls(model: model, engine: engine, hover: hover, compact: state.size.width < 500)
                .padding(.bottom, 10)
        }
    }
}
