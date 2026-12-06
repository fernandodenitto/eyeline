import AppKit
import Combine
import EyelineCore

/// What the chrome shows. Published a few times a second, not every frame.
struct PrompterStatus: Equatable {
    var isPlaying = false
    var countdown: Int?
    var elapsed = 0.0
    var position = 0.0
    var total = 0.0
    var wpm = 140.0
    var currentCue: String?
    var nextCue: String?
    var pausedAtCue = false
    var finished = false

    var progress: Double { total > 0 ? min(max(position / total, 0), 1) : 0 }
    var remaining: Double { Pacing.seconds(forWeight: total - position, wpm: wpm) }
}

/// Owns the reading position and moves it. The position is measured in words, so every
/// surface showing the script — whatever its width or font — follows the same engine.
final class PrompterEngine: ObservableObject {
    private enum Phase: Equatable {
        case paused
        case countdown(remaining: Double)
        case playing
    }

    @Published private(set) var status = PrompterStatus()

    private(set) var document = ScriptDocument.empty
    private(set) var position = 0.0

    var wpm = 140.0 { didSet { publish(force: true) } }
    var pauseAtCues = false
    var countdownSeconds = 3
    var countdownOnResume = false
    /// Called whenever scrolling stops, so the position can be saved.
    var onStop: (() -> Void)?

    private var phase = Phase.paused
    private var elapsed = 0.0
    private var hasStarted = false
    private var pausedAtCue = false
    private var lastTick: CFTimeInterval?
    private var fallback: Timer?
    private var glide: (from: Double, to: Double, time: Double, duration: Double)?
    private let surfaces = NSHashTable<PrompterTextView>.weakObjects()

    var isPlaying: Bool { phase != .paused }
    /// Where the position is, or where it is gliding to.
    var targetPosition: Double { glide?.to ?? position }
    private var isActive: Bool { phase != .paused || glide != nil }

    // MARK: Surfaces

    func attach(_ surface: PrompterTextView) {
        surfaces.add(surface)
        surface.setPosition(position)
        surface.setTicking(isActive)
    }

    func detach(_ surface: PrompterTextView) {
        surfaces.remove(surface)
    }

    // MARK: Document

    func load(_ document: ScriptDocument, position: Double = 0) {
        self.document = document
        self.position = document.clamp(position)
        phase = .paused
        elapsed = 0
        hasStarted = false
        pausedAtCue = false
        glide = nil
        refresh()
    }

    /// Swaps in a new version of the same script, keeping the reader's place.
    func reload(_ newDocument: ScriptDocument) {
        let target = glide?.to ?? position
        position = PositionRemapper.remap(target, from: document, to: newDocument)
        glide = nil
        document = newDocument
        refresh()
    }

    // MARK: Transport

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard !document.isEmpty, !isPlaying else { return }
        if position >= document.totalWeight - 0.01 {
            position = 0
            elapsed = 0
            hasStarted = false
        }
        pausedAtCue = false
        let needsCountdown = countdownSeconds > 0 && (!hasStarted || countdownOnResume)
        phase = needsCountdown ? .countdown(remaining: Double(countdownSeconds)) : .playing
        hasStarted = true
        refresh()
    }

    func pause() {
        guard isPlaying else { return }
        phase = .paused
        refresh()
        onStop?()
    }

    func restart() {
        phase = .paused
        elapsed = 0
        hasStarted = false
        pausedAtCue = false
        glide(to: 0)
        onStop?()
    }

    func nextCue() {
        let from = glide?.to ?? position
        guard let index = document.nextCueIndex(after: from) else { return }
        pausedAtCue = false
        glide(to: document.starts[index])
    }

    func previousCue() {
        let from = glide?.to ?? position
        pausedAtCue = false
        glide(to: document.previousCueIndex(before: from).map { document.starts[$0] } ?? 0)
    }

    func backOneParagraph() {
        let from = glide?.to ?? position
        pausedAtCue = false
        glide(to: document.paragraphBackTarget(from: from))
    }

    func jump(toBlock index: Int) {
        guard document.blocks.indices.contains(index) else { return }
        glide(to: document.starts[index])
    }

    /// Manual scrolling: moves immediately and never fights the auto-scroll.
    func scroll(to newPosition: Double) {
        glide = nil
        pausedAtCue = false
        position = document.clamp(newPosition)
        syncSurfaces()
        publish(force: false)
        updateTicking()
    }

    private func glide(to target: Double) {
        let clamped = document.clamp(target)
        if abs(clamped - position) < 0.01 {
            position = clamped
            glide = nil
        } else {
            glide = (from: position, to: clamped, time: 0, duration: 0.32)
        }
        refresh()
    }

    // MARK: Frame clock

    /// Called by every visible surface's display link. Time only moves forward, so two
    /// surfaces on two displays can both call this without double-stepping.
    func tick(_ timestamp: CFTimeInterval) {
        guard let last = lastTick else {
            lastTick = timestamp
            return
        }
        let delta = timestamp - last
        // A second surface's link in the same frame adds nothing; one step per frame.
        guard delta > 0.002 else { return }
        lastTick = timestamp
        // After a stall (sleep, a blocked main thread) resume gently instead of leaping.
        let dt = min(delta, 0.1)

        if var current = glide {
            current.time += dt
            let t = min(current.time / current.duration, 1)
            let eased = 1 - pow(1 - t, 3)
            position = current.from + (current.to - current.from) * eased
            glide = t >= 1 ? nil : current
            if t >= 1 { position = current.to }
        }

        switch phase {
        case .paused:
            break
        case .countdown(let remaining):
            let left = remaining - dt
            phase = left <= 0 ? .playing : .countdown(remaining: left)
        case .playing:
            elapsed += dt
            if glide == nil { advance(by: dt) }
        }

        syncSurfaces()
        publish(force: false)
        updateTicking()
    }

    private func advance(by dt: Double) {
        let before = position
        var after = Pacing.advance(before, by: dt, wpm: wpm)

        if pauseAtCues,
           let cue = document.cueIndices.first(where: { document.starts[$0] > before && document.starts[$0] <= after }) {
            after = document.starts[cue]
            position = after
            phase = .paused
            pausedAtCue = true
            onStop?()
            return
        }
        if after >= document.totalWeight {
            position = document.totalWeight
            phase = .paused
            onStop?()
            return
        }
        position = after
    }

    private func refresh() {
        syncSurfaces()
        publish(force: true)
        updateTicking()
    }

    private func syncSurfaces() {
        for surface in surfaces.allObjects {
            surface.setPosition(position)
        }
    }

    private func updateTicking() {
        let active = isActive
        if !active { lastTick = nil }
        // Display links stop while a window is hidden or covered, and there may be no
        // surface on screen at all (an agent pressing play with the prompter hidden).
        // This slow timer keeps time moving then; when a link is running its timestamps
        // are ahead of the timer's, so the timer's ticks are dropped as "no time passed".
        if active, fallback == nil {
            let timer = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick(CACurrentMediaTime()) }
            }
            RunLoop.main.add(timer, forMode: .common)
            fallback = timer
        } else if !active {
            fallback?.invalidate()
            fallback = nil
        }
        for surface in surfaces.allObjects {
            surface.setTicking(active)
        }
    }

    private func publish(force: Bool) {
        var next = PrompterStatus()
        next.isPlaying = isPlaying
        if case .countdown(let remaining) = phase { next.countdown = max(Int(remaining.rounded(.up)), 1) }
        next.elapsed = elapsed.rounded(.down)
        // Whole-word steps keep SwiftUI updates to two or three per second; the text
        // itself is moved every frame by the surfaces, not by SwiftUI.
        next.position = force ? position : position.rounded()
        next.total = document.totalWeight
        next.wpm = wpm
        next.currentCue = document.currentCueIndex(at: position).flatMap { document.blocks[$0].cue?.summary }
        next.nextCue = document.nextCueIndex(after: position).flatMap { document.blocks[$0].cue?.summary }
        next.pausedAtCue = pausedAtCue && phase == .paused
        next.finished = !document.isEmpty && position >= document.totalWeight - 0.01
        if next != status { status = next }
    }
}
