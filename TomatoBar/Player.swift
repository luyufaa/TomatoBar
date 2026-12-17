import AVFoundation
import SwiftUI

@MainActor
class TBPlayer: ObservableObject {
    private static let silentThreshold: Double = 0.001

    private var windupSound: AVAudioPlayer?
    private var dingSound: AVAudioPlayer?
    private var tickingSound: AVAudioPlayer?
    private var isTickingRequested: Bool = false

    @AppStorage("windupVolume") var windupVolume: Double = 1.0 {
        didSet {
            if windupVolume <= Self.silentThreshold {
                windupSound?.stop()
                windupSound = nil
            } else {
                windupSound?.setVolume(Float(windupVolume), fadeDuration: 0)
            }
        }
    }

    @AppStorage("dingVolume") var dingVolume: Double = 1.0 {
        didSet {
            if dingVolume <= Self.silentThreshold {
                dingSound?.stop()
                dingSound = nil
            } else {
                dingSound?.setVolume(Float(dingVolume), fadeDuration: 0)
            }
        }
    }

    @AppStorage("tickingVolume") var tickingVolume: Double = 1.0 {
        didSet {
            if tickingVolume <= Self.silentThreshold {
                releaseTickingPlayer()
            } else if isTickingRequested {
                playTickingIfNeeded()
            } else {
                tickingSound?.setVolume(Float(tickingVolume), fadeDuration: 0)
            }
        }
    }

    init() {}

    func playWindup() {
        guard windupVolume > Self.silentThreshold else { return }
        if windupSound == nil {
            windupSound = loadPlayer(named: "windup")
        }
        guard let player = windupSound else { return }
        player.setVolume(Float(windupVolume), fadeDuration: 0)
        player.currentTime = 0
        player.play()
    }

    func playDing() {
        guard dingVolume > Self.silentThreshold else { return }
        if dingSound == nil {
            dingSound = loadPlayer(named: "ding")
        }
        guard let player = dingSound else { return }
        player.setVolume(Float(dingVolume), fadeDuration: 0)
        player.currentTime = 0
        player.play()
    }

    func startTicking() {
        isTickingRequested = true
        guard tickingVolume > Self.silentThreshold else {
            releaseTickingPlayer()
            return
        }
        playTickingIfNeeded()
    }

    func stopTicking() {
        isTickingRequested = false
        releaseTickingPlayer()
    }

    private func playTickingIfNeeded() {
        if tickingSound == nil {
            guard let player = loadPlayer(named: "ticking") else { return }
            player.numberOfLoops = -1
            tickingSound = player
        }
        guard let player = tickingSound else { return }
        player.setVolume(Float(tickingVolume), fadeDuration: 0)
        if !player.isPlaying {
            player.play()
        }
    }

    private func releaseTickingPlayer() {
        tickingSound?.stop()
        tickingSound = nil
    }

    private func loadPlayer(named assetName: String) -> AVAudioPlayer? {
        guard let asset = NSDataAsset(name: assetName) else {
            print("Missing audio asset: \(assetName)")
            return nil
        }
        do {
            let player = try AVAudioPlayer(data: asset.data, fileTypeHint: AVFileType.wav.rawValue)
            player.prepareToPlay()
            return player
        } catch {
            print("Error initializing audio player '\(assetName)': \(error)")
            return nil
        }
    }
}
