import AppKit
import SwiftUI

final class PetModel: ObservableObject {
    static let bellTapDelay: TimeInterval = 0.07
    static let bellEffectDuration: TimeInterval = 0.49
    static let typingHold: TimeInterval = 0.46

    @Published var keyboardEnabled: Bool { didSet { save("KeyboardEnabled", keyboardEnabled) } }
    @Published var soundEnabled: Bool { didSet { save("SoundEnabled", soundEnabled) } }
    @Published var typingSound: Bool { didSet { save("TypingSound", typingSound) } }
    @Published var volume: Double { didSet { save("Volume", volume) } }
    @Published var reducedMotion: Bool { didSet { save("ReducedMotion", reducedMotion) } }
    @Published var clickThrough: Bool { didSet { save("ClickThrough", clickThrough) } }
    @Published var paused: Bool { didSet { save("Paused", paused) } }
    @Published var motionSettings: MotionSettings {
        didSet {
            if let data = try? JSONEncoder().encode(motionSettings.normalized) {
                defaults.set(data, forKey: "MotionSettings")
            }
            redraw()
        }
    }
    @Published var inputStatus = "全局按键反馈已关闭"
    @Published var linkAvailable = false
    @Published private(set) var previewActive = false
    @Published private(set) var configuredSounds: Set<PetSound>
    @Published private(set) var themeChoices: [PetThemeChoice]
    @Published private(set) var theme: PetTheme?

    var preferencesChanged: (() -> Void)?
    var requestInputPermission: (() -> Void)?
    var copyBridgeCommand: (() -> Void)?
    private let defaults: UserDefaults
    private let audio: SoundEffects
    private let themeLibrary: PetThemeLibrary
    private let views = NSHashTable<PetView>.weakObjects()
    private var pressed = PressedKeys()
    private var activeRuns = Set<UUID>()
    private var releaseTask: DispatchWorkItem?
    private var resultTask: DispatchWorkItem?
    private var demoTasks: [DispatchWorkItem] = []
    private var demoRun: UUID?
    private var lastSound = -Double.infinity
    private var lastTurn = -Double.infinity
    private(set) var caption = KeyCaption()
    private(set) var lastSweep = -Double.infinity
    private(set) var lastTypingStroke = -Double.infinity
    private(set) var bellStrikes: [TimeInterval] = []
    private(set) var typingFacing: TypingFacing = .front
    private(set) var typingTurn: PetTurn?
    private(set) var lastBlink = -Double.infinity
    private(set) var latestResult: TaskPhase?
    var holdsTypingKey: Bool { pressed.holdsTypingKey }
    var phase: TaskPhase? { latestResult ?? (activeRuns.isEmpty ? nil : .working) }
    var animateLess: Bool { reducedMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var themeID: String { theme?.choice.id ?? PetThemeChoice.builtIn.id }
    var themeName: String { theme?.choice.name ?? PetThemeChoice.builtIn.name }

    init(defaults: UserDefaults = .standard, themeLibrary: PetThemeLibrary = PetThemeLibrary()) {
        self.defaults = defaults
        self.themeLibrary = themeLibrary
        let audio = SoundEffects()
        self.audio = audio
        configuredSounds = audio.configured
        defaults.register(defaults: ["SoundEnabled": true, "TypingSound": true, "Volume": 0.36])
        keyboardEnabled = defaults.bool(forKey: "KeyboardEnabled")
        soundEnabled = defaults.bool(forKey: "SoundEnabled")
        typingSound = defaults.bool(forKey: "TypingSound")
        volume = min(1, max(0, defaults.double(forKey: "Volume")))
        reducedMotion = defaults.bool(forKey: "ReducedMotion")
        clickThrough = defaults.bool(forKey: "ClickThrough")
        paused = defaults.bool(forKey: "Paused")
        let configuredMotion = defaults.data(forKey: "MotionSettings")
            .flatMap { try? JSONDecoder().decode(MotionSettings.self, from: $0) }
        motionSettings = configuredMotion?.normalized ?? MotionPreset.natural.settings
        themeChoices = [.builtIn] + themeLibrary.choices()
        theme = defaults.string(forKey: "SelectedPetTheme").flatMap { try? themeLibrary.load($0) }
    }

    private func save(_ key: String, _ value: Any) {
        defaults.set(value, forKey: key)
        if paused { clearKeys() }
        preferencesChanged?()
        redraw()
    }

    func attach(_ view: PetView) { views.add(view) }
    func redraw() { for view in views.allObjects { view.refresh() } }

    func selectTheme(_ id: String) throws {
        guard id != themeID else { return }
        theme = id == PetThemeChoice.builtIn.id ? nil : try themeLibrary.load(id)
        defaults.set(id, forKey: "SelectedPetTheme")
        redraw()
    }

    func importTheme(from folder: URL) throws {
        let imported = try themeLibrary.install(from: folder)
        themeChoices = [.builtIn] + themeLibrary.choices()
        theme = imported
        defaults.set(imported.choice.id, forKey: "SelectedPetTheme")
        redraw()
    }

    func trial(_ active: Bool) {
        if active { cancelDemo() }
        clearKeys()
        previewActive = active
    }

    func clearDesktopKeys() {
        if !previewActive { clearKeys() }
    }

    func clearKeys() {
        releaseTask?.cancel()
        pressed.clear()
        caption = KeyCaption()
        lastSweep = -.infinity
        lastTypingStroke = -.infinity
        lastTurn = -.infinity
        typingFacing = .front
        typingTurn = nil
        bellStrikes.removeAll(keepingCapacity: true)
        redraw()
    }

    func input(_ stroke: KeyStroke) {
        let isPreview = stroke.source == .preview
        guard isPreview || (!previewActive && !paused) else { return }
        guard pressed.update(stroke) else { return }
        releaseTask?.cancel()

        if stroke.down {
            let now = CACurrentMediaTime()
            let typingKey = MacKeys.isTypingKey(stroke.code)
            if typingKey {
                let gap = now - lastTypingStroke
                if gap >= 1.30 {
                    typingFacing = .front
                    typingTurn = nil
                }
                if gap >= Self.typingHold {
                    lastTurn = now
                } else if now - lastTurn >= motionSettings.turnInterval {
                    let next = typingFacing.next
                    typingTurn = PetTurn(from: typingFacing, to: next, startedAt: now)
                    typingFacing = next
                    lastTurn = now
                }
                lastTypingStroke = now
            }
            if MacKeys.modifiers[stroke.code] == nil && now - lastSweep >= 105.0 / 1000 {
                lastSweep = now
                if typingKey && !animateLess {
                    bellStrikes.removeAll { now - $0 >= Self.bellEffectDuration }
                    bellStrikes.append(now)
                }
                if typingSound && now - lastSound >= 0.18 {
                    lastSound = now
                    play(.bounce, scale: 0.53)
                }
            }
            caption = pressed.caption
            redraw()
        } else if pressed.isEmpty && MacKeys.modifiers[stroke.code] == nil {
            let task = DispatchWorkItem { [weak self] in
                guard let self, self.pressed.isEmpty else { return }
                self.caption = KeyCaption()
                self.redraw()
            }
            releaseTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: task)
        } else {
            caption = pressed.caption
            redraw()
        }
    }

    func touch() {
        guard !paused else { return }
        lastBlink = CACurrentMediaTime()
        redraw()
        play(.touch)
    }

    func acceptRun(_ id: UUID, _ phase: TaskPhase) {
        if phase == .working {
            activeRuns.insert(id)
        } else if activeRuns.remove(id) != nil {
            showResult(phase)
        }
        redraw()
    }

    private func showResult(_ phase: TaskPhase) {
        latestResult = phase
        lastBlink = CACurrentMediaTime()
        resultTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            self?.latestResult = nil
            self?.redraw()
        }
        resultTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: task)
        if !paused { play(phase == .finished ? .finished : .attention) }
    }

    func previewSound(_ sound: PetSound) {
        audio.play(sound, volume: volume, restart: true)
    }

    func installSound(_ url: URL, for sound: PetSound) throws {
        try audio.install(url, for: sound)
        configuredSounds = audio.configured
    }

    private func play(_ sound: PetSound, scale: Double = 1) {
        guard soundEnabled else { return }
        audio.play(sound, volume: volume * scale)
    }

    func playDemo() {
        cancelDemo()
        trial(false)
        let sampleRun = UUID()
        demoRun = sampleRun
        let beat = 0.28
        let keyCount = Int(ceil((motionSettings.turnInterval + 0.04) / beat)) * 2
        let keySteps = (0..<keyCount).flatMap { index -> [(Double, (PetModel) -> Void)] in
            let delay = 0.22 + Double(index) * beat
            let key = index.isMultiple(of: 2) ? MacKeys.a : MacKeys.s
            return [(delay, { $0.demoKey(key, true) }), (delay + 0.13, { $0.demoKey(key, false) })]
        }
        let chord = 0.22 + Double(keyCount) * beat
        let steps: [(Double, (PetModel) -> Void)] = [(0, { $0.acceptRun(sampleRun, .working) })] + keySteps + [
            (chord, { $0.demoKey(MacKeys.leftShift, true); $0.demoKey(MacKeys.one, true) }),
            (chord + 0.77, { $0.demoKey(MacKeys.one, false); $0.demoKey(MacKeys.leftShift, false) }),
            (chord + 1.20, { $0.acceptRun(sampleRun, .finished); $0.demoRun = nil })
        ]
        for (delay, next) in steps {
            let task = DispatchWorkItem { [weak self] in if let self { next(self) } }
            demoTasks.append(task)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
        }
    }

    private func demoKey(_ code: UInt16, _ down: Bool) {
        input(KeyStroke(code: code, down: down, source: .preview))
    }

    private func cancelDemo() {
        for task in demoTasks { task.cancel() }
        demoTasks.removeAll()
        if let demoRun { activeRuns.remove(demoRun) }
        demoRun = nil
    }
}
