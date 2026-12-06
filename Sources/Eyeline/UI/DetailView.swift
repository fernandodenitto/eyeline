import EyelineCore
import SwiftUI

struct DetailView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: PrompterEngine

    var body: some View {
        Group {
            if model.hasDocument {
                VStack(spacing: 0) {
                    ScriptHeader(model: model)
                        .padding(.horizontal, 24)
                        .padding(.top, 18)
                        .padding(.bottom, 14)
                    PreviewStage(model: model, engine: engine)
                        .padding(.horizontal, 24)
                    TransportBar(model: model, engine: engine)
                        .padding(.vertical, 16)
                        .padding(.horizontal, 24)
                }
            } else {
                WelcomeView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .overlay(alignment: .top) {
            if let error = model.loadError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.red.opacity(0.18), in: Capsule())
                    .padding(.top, 10)
            }
        }
    }
}

/// First run, or nothing open: one calm screen with the two ways in.
struct WelcomeView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 22) {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.graphite)
                    .frame(width: 190, height: 118)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(.white.opacity(0.12), lineWidth: 1))
                NotchShape(flare: 4, cornerRadius: 9)
                    .fill(.black)
                    .frame(width: 86, height: 46)
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 4) {
                            Capsule().fill(.white.opacity(0.35)).frame(width: 44, height: 3)
                            Capsule().fill(Theme.amber).frame(width: 52, height: 3)
                            Capsule().fill(.white.opacity(0.35)).frame(width: 36, height: 3)
                        }
                        .padding(.bottom, 9)
                    }
            }
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Open a folder of scripts")
                    .font(.title2.weight(.semibold))
                Text("Eyeline scrolls your script right under the camera,\nso your eyes stay on the lens while you record.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button {
                    model.chooseFolder()
                } label: {
                    Label("Open Folder…", systemImage: "folder")
                        .frame(minWidth: 120)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
                .keyboardShortcut(.defaultAction)

                Button {
                    model.chooseFile()
                } label: {
                    Label("Open File…", systemImage: "doc.text")
                        .frame(minWidth: 120)
                }
            }
            .controlSize(.large)

            Button("Try the sample script") { model.openSample() }
                .buttonStyle(.link)

            Text("Markdown or plain text. You can also drop a file or folder on this window.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(40)
    }
}

struct ScriptHeader: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let metadata = model.document.metadata
        let words = model.document.spokenWordCount
        let estimate = Pacing.seconds(forWeight: model.document.totalWeight, wpm: model.prefs.wpm)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    if let section = metadata.section, !section.isEmpty {
                        Text(section.uppercased())
                            .font(.caption.weight(.semibold))
                            .kerning(0.6)
                            .foregroundStyle(.secondary)
                    }
                    Text(model.displayTitle)
                        .font(.title2.weight(.bold))
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 8)
                if model.currentURL != nil {
                    let recorded = model.isRecorded(model.currentURL)
                    Button {
                        model.toggleRecorded()
                    } label: {
                        Label(recorded ? "Recorded" : "Mark as Recorded",
                              systemImage: recorded ? "checkmark.circle.fill" : "circle")
                    }
                    .buttonStyle(.glass)
                    .tint(recorded ? Theme.recorded : nil)
                    .help("Keep track of which lessons you have recorded (⌘D)")
                }
            }
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if let duration = metadata.duration, !duration.isEmpty {
                        Label("Target \(duration)", systemImage: "target").glassChip()
                    }
                    Label("\(words.formatted()) words", systemImage: "text.word.spacing").glassChip()
                    Label("\(TimeFormat.clock(estimate)) at \(Int(model.prefs.wpm)) wpm", systemImage: "clock").glassChip()
                    Label("\(model.document.cueIndices.count) cues", systemImage: "rectangle.on.rectangle").glassChip()
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
        }
    }
}

/// A live copy of the prompter in the main window. It follows the same position, so you
/// can rehearse here or watch what the panel shows.
struct PreviewStage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: PrompterEngine

    private var previewStyle: PrompterStyle {
        var style = model.style(for: model.prefs.mode)
        if model.prefs.mode == .fullScreen {
            // Full-screen text is far too large for a preview; show it at half scale.
            style.fontSize = (style.fontSize / 2).rounded()
            style.maxColumnWidth /= 2
        }
        return style
    }

    private var maxWidth: CGFloat {
        switch model.prefs.mode {
        case .notch: model.prefs.notchWidth
        case .floating, .fullScreen: .infinity
        }
    }

    var body: some View {
        let status = engine.status
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black)
            VStack(spacing: 0) {
                HStack {
                    Text("PREVIEW · \(model.prefs.mode.title.uppercased())")
                        .foregroundStyle(.white.opacity(0.35))
                    Spacer()
                    NextCueLabel(status: status)
                }
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .padding(.horizontal, 16)
                .frame(height: 30)

                PrompterText(document: model.document, style: previewStyle, engine: engine)
                    .frame(maxWidth: maxWidth)
                    .overlay(CountdownOverlay(value: status.countdown))
                    .frame(maxWidth: .infinity)

                ProgressLine(progress: status.progress)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 12)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.primary.opacity(0.10), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .environment(\.colorScheme, .dark)
    }
}

struct TransportBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: PrompterEngine

    var body: some View {
        let status = engine.status
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 1) {
                Text(TimeFormat.clock(status.elapsed))
                    .font(.title3.weight(.semibold).monospacedDigit())
                Text("elapsed")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 76, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Elapsed \(TimeFormat.spoken(status.elapsed))")

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                transportButton("Restart from the top", "backward.end.fill") { engine.restart() }
                transportButton("Previous cue", "backward.frame.fill") { engine.previousCue() }
                transportButton("Back one paragraph", "arrow.uturn.backward") { engine.backOneParagraph() }

                Button {
                    model.togglePlay(origin: "main window")
                } label: {
                    Image(systemName: status.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 52, height: 52)
                        .contentTransition(.symbolEffect(.replace))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                // Solid amber, not tinted glass: glass tints go grey whenever the window is
                // not key, and this window usually is not while recording.
                .background(Theme.amber, in: Circle())
                .padding(.horizontal, 8)
                .help(status.isPlaying ? "Pause (⌘↩)" : "Play (⌘↩)")
                .accessibilityLabel(status.isPlaying ? "Pause" : "Play")

                transportButton("Next cue", "forward.frame.fill") { engine.nextCue() }

                Divider().frame(height: 22).padding(.horizontal, 6)

                transportButton("Slower", "minus") { model.changeSpeed(by: -5) }
                Text("\(Int(model.prefs.wpm)) wpm")
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .frame(width: 70)
                    .accessibilityLabel("\(Int(model.prefs.wpm)) words per minute")
                transportButton("Faster", "plus") { model.changeSpeed(by: 5) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: Capsule())

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 1) {
                Text("−" + TimeFormat.clock(status.remaining))
                    .font(.title3.weight(.semibold).monospacedDigit())
                Text("remaining")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 76, alignment: .trailing)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(TimeFormat.spoken(status.remaining)) remaining")
        }
    }

    private func transportButton(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
