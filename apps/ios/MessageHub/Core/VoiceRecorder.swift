import AVFoundation
import Foundation
import Observation

/// Voice messages: records the microphone to an AAC file until stopped. The hub turns it into each service's voice
/// note (an iMessage audio message or a WhatsApp voice note), as it does for the desktop and web recordings.
@MainActor
@Observable
final class VoiceRecorder {
    private(set) var recording = false
    private(set) var started: Date?
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var url: URL?

    /// Starts recording; returns an error to show, or nil.
    func start() async -> String? {
        guard !recording else { return nil }
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard allowed else { return "Message Hub can't use the microphone. Allow it in Settings > Privacy & Security > Microphone." }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("voice", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let u = dir.appendingPathComponent("Voice-\(Int(Date().timeIntervalSince1970)).m4a")
            let r = try AVAudioRecorder(url: u, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ])
            guard r.record() else { return "Could not start recording" }
            recorder = r
            url = u
            started = Date()
            recording = true
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Stops; returns the file to send, or nil when thrown away. Under a second is a slip of the finger, as in Messages.
    func stop(send: Bool) -> StagedFile? {
        guard recording, let recorder, let url else { return nil }
        recorder.stop()
        self.recorder = nil
        recording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let long = Date().timeIntervalSince(started ?? Date()) >= 1
        started = nil
        if send && long {
            return StagedFile(url: url, filename: "Voice message.m4a", mime: "audio/mp4", voice: true)
        }
        try? FileManager.default.removeItem(at: url)
        return nil
    }
}
