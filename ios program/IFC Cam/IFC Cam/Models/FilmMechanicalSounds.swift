import AVFoundation

/// Original mechanical cues. Ambient audio obeys the iPhone Silent switch and
/// mixes with other playback; the app's sound preference controls both cues.
/// https://developer.apple.com/design/human-interface-guidelines/playing-audio
@MainActor
final class FilmMechanicalSounds {
    static let shared = FilmMechanicalSounds()

    private var shutter: AVAudioPlayer?
    private var wind: AVAudioPlayer?

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        shutter = player(named: "film-shutter")
        wind = player(named: "film-wind")
    }

    private func player(named name: String) -> AVAudioPlayer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav") else { return nil }
        let player = try? AVAudioPlayer(contentsOf: url)
        player?.prepareToPlay()
        return player
    }

    func playShutter(enabled: Bool) {
        guard enabled else { return }
        shutter?.currentTime = 0
        shutter?.play()
    }

    func playWind(enabled: Bool) {
        guard enabled else { return }
        wind?.currentTime = 0
        wind?.play()
    }
}
