import AVFoundation
import Foundation

enum PetSound: String, CaseIterable, Identifiable {
    case bounce, touch, finished, attention

    var id: String { rawValue }
    var title: String {
        switch self {
        case .bounce: return "按键反馈"
        case .touch: return "点击桌宠"
        case .finished: return "任务结束"
        case .attention: return "任务异常"
        }
    }
}

final class SoundEffects {
    private let directory: URL
    private var players: [PetSound: AVAudioPlayer] = [:]

    init(directory: URL = SoundEffects.defaultDirectory) {
        self.directory = directory
        for sound in PetSound.allCases {
            let local = try? Data(contentsOf: storedClip(sound))
            if let local, let player = try? Self.prepare(local) {
                players[sound] = player
            }
        }
    }

    var configured: Set<PetSound> { Set(players.keys) }

    func install(_ url: URL, for sound: PetSound) throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 20 * 1024 * 1024 else { throw ClipError.tooLarge }
        let data = try Data(contentsOf: url)
        let player = try Self.prepare(data)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: storedClip(sound), options: .atomic)
        players[sound]?.stop()
        players[sound] = player
    }

    func play(_ sound: PetSound, volume: Double, restart: Bool = false) {
        guard volume > 0, let player = players[sound], restart || !player.isPlaying else { return }
        if restart { player.stop() }
        player.currentTime = 0
        player.volume = Float(volume)
        player.play()
    }

    private static let defaultDirectory = URL.applicationSupportDirectory
        .appendingPathComponent("io.github.harrytted.xiyandesktoppet/Sounds", isDirectory: true)

    private func storedClip(_ sound: PetSound) -> URL {
        directory.appendingPathComponent(sound.rawValue + ".audio")
    }

    private static func prepare(_ data: Data) throws -> AVAudioPlayer {
        guard let player = try? AVAudioPlayer(data: data), player.duration > 0 else {
            throw ClipError.invalidAudio
        }
        player.prepareToPlay()
        return player
    }

    private enum ClipError: LocalizedError {
        case invalidAudio, tooLarge

        var errorDescription: String? {
            switch self {
            case .invalidAudio: return "无法播放此文件。请选用有效的 WAV、MP3 或 M4A 音频。"
            case .tooLarge: return "请选用小于或等于 20 MB 的原声片段。"
            }
        }
    }
}
