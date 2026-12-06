@preconcurrency import AVFoundation
import CoreAudio
import Foundation

/// An audio input the user can pick.
nonisolated struct AudioInput: Identifiable, Equatable, Sendable {
    /// Core Audio's persistent device UID.
    let id: String
    let name: String
    let deviceID: AudioDeviceID
}

nonisolated enum AudioInputs {
    /// Every device that has input channels.
    static func all() -> [AudioInput] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard inputChannels(of: id) > 0,
                  let uid = string(kAudioDevicePropertyDeviceUID, of: id),
                  let name = string(kAudioObjectPropertyName, of: id)
            else { return nil }
            return AudioInput(id: uid, name: name, deviceID: id)
        }
    }

    static func defaultInput() -> AudioInput? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr else { return nil }
        return all().first { $0.deviceID == id }
    }

    private static func inputChannels(of device: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ selector: AudioObjectPropertySelector, of device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

/// Listens to a microphone without disturbing anyone else who is using it.
///
/// The tap reads the input in the device's own current format: Eyeline never asks the
/// device for another sample rate or channel layout, and never turns on voice processing
/// or gain control. A recorder capturing the same microphone keeps getting exactly what
/// it had. Nothing is recorded: buffers are measured, passed to the recogniser, dropped.
nonisolated final class AudioCapture: @unchecked Sendable {
    /// Called off the main thread with each buffer and its level in dBFS.
    typealias Handler = @Sendable (_ buffer: AVAudioPCMBuffer, _ level: Double, _ duration: Double) -> Void

    private var engine = AVAudioEngine()
    private var running = false
    private(set) var format: AVAudioFormat?
    private var observer: NSObjectProtocol?

    /// Starts capturing from the device with this UID, or the system default input when
    /// it is empty or no longer connected. Returns the name of the device in use.
    @discardableResult
    func start(deviceUID: String, onConfigurationChange: @escaping @Sendable () -> Void, handler: @escaping Handler) throws -> String {
        stop()
        // A fresh engine each time, so a change of device always takes.
        engine = AVAudioEngine()
        let input = engine.inputNode
        var deviceName = AudioInputs.defaultInput()?.name ?? "Default input"
        if !deviceUID.isEmpty, let device = AudioInputs.all().first(where: { $0.id == deviceUID }),
           let unit = input.audioUnit {
            var id = device.deviceID
            let status = AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            if status == noErr { deviceName = device.name }
        }
        // The hardware's own format. Asking for anything else here could make Core Audio
        // reconfigure a device another app is recording from.
        let hardware = input.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else {
            throw SpeechPipelineError("The microphone “\(deviceName)” is not delivering audio.")
        }
        format = hardware
        input.installTap(onBus: 0, bufferSize: 2048, format: hardware) { buffer, _ in
            let duration = Double(buffer.frameLength) / hardware.sampleRate
            handler(buffer, AudioCapture.level(of: buffer), duration)
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { _ in onConfigurationChange() }
        engine.prepare()
        try engine.start()
        running = true
        return deviceName
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
    }

    /// RMS level of the loudest channel, in dB relative to full scale.
    static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return -100 }
        var loudest = 0.0
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength))
            var sum = 0.0
            for sample in samples { sum += Double(sample) * Double(sample) }
            loudest = max(loudest, sum / Double(buffer.frameLength))
        }
        return loudest > 0 ? max(10 * log10(loudest), -100) : -100
    }
}
