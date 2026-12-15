// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFAudio
import UIKit

/// Keeps the app running while it is in the background with a session open, so that the connection
/// lasts until the person ends it.
///
/// iOS suspends an app some 30 seconds after it leaves the screen, and a suspended app's connections
/// are soon gone. One that plays sound is left running: this plays silence, mixed with whatever else
/// plays. The sessions themselves are suspended meanwhile, and play none of the remote sound.
@MainActor
final class BackgroundKeeper {
    private var player: AVAudioPlayer?
    private var observers: [any NSObjectProtocol] = []
    /// The system took the sound away (a call, say), and with it the reason to leave the app running.
    var onInterruption: () -> Void = {}
    /// It is playing again after that.
    var onRecovery: () -> Void = {}

    var isRunning: Bool { player?.isPlaying == true }

    /// Returns whether the app will be left running.
    func start() -> Bool {
        if observers.isEmpty { observe() }
        return play()
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        player?.stop()
        player = nil
        // The audio session is left active, as `AudioPlayer` leaves it: the remote sound may be using it.
    }

    private func play() -> Bool {
        if isRunning { return true }
        do {
            // As `AudioPlayer` sets it up, which shares it.
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: .mixWithOthers)
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silence)
            player.numberOfLoops = -1
            self.player = player
            return player.play()
        } catch {
            player = nil
            return false
        }
    }

    private func observe() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
                let type = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
                MainActor.assumeIsolated { self?.interrupted(hasEnded: type == .ended) }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.player = nil
                    self?.interrupted(hasEnded: true)
                }
            },
        ]
    }

    private func interrupted(hasEnded: Bool) {
        if hasEnded, play() { onRecovery() } else { onInterruption() }
    }

    /// A second of silence: a WAV file of 8-bit mono at 8 kHz, whose middle is 128.
    private static let silence: Data = {
        let rate: UInt32 = 8000
        func bytes(_ value: some FixedWidthInteger) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var data = Data("RIFF".utf8) + bytes(36 + rate) + Data("WAVEfmt ".utf8)
        data += bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(rate) + bytes(rate) + bytes(UInt16(1)) + bytes(UInt16(8))
        data += Data("data".utf8) + bytes(rate) + Data(repeating: 128, count: Int(rate))
        return data
    }()
}
