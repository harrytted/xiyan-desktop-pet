import AppKit
import QuartzCore

final class PetView: NSView {
    private let model: PetModel
    let interactive: Bool
    private var timer: Timer?
    private var tailLift: CGFloat = 0
    private var typingLift: CGFloat = 0
    private var updatedAt = CACurrentMediaTime()
    private var mouseStart: NSPoint?
    private var windowStart: NSPoint?
    private var localModifiers = ModifierState()
    private var moved = false
    var savePosition: ((NSPoint) -> Void)?
    var clampFrame: ((NSRect) -> NSRect)?

    init(model: PetModel, interactive: Bool) {
        self.model = model
        self.interactive = interactive
        super.init(frame: .zero)
        model.attach(self)
        setAccessibilityElement(true)
        setAccessibilityLabel(model.themeName)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { !interactive && model.previewActive }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { interactive }

    override func keyDown(with event: NSEvent) {
        guard !interactive, model.previewActive else { return }
        if event.keyCode == MacKeys.escape {
            model.trial(false)
            window?.makeFirstResponder(nil)
        } else if !event.isARepeat {
            model.input(KeyStroke(code: event.keyCode, down: true, source: .preview))
        }
    }

    override func keyUp(with event: NSEvent) {
        guard !interactive, model.previewActive else { return }
        model.input(KeyStroke(code: event.keyCode, down: false, source: .preview))
    }

    override func flagsChanged(with event: NSEvent) {
        guard !interactive, model.previewActive,
              let down = localModifiers.update(event.keyCode, flags: UInt64(event.modifierFlags.rawValue)) else { return }
        model.input(KeyStroke(code: event.keyCode, down: down, source: .preview))
    }

    override func resignFirstResponder() -> Bool {
        localModifiers = ModifierState()
        if !interactive, model.previewActive {
            DispatchQueue.main.async { [weak self] in
                guard let self, window?.firstResponder !== self else { return }
                model.trial(false)
            }
        }
        return super.resignFirstResponder()
    }

    override func mouseDown(with event: NSEvent) {
        guard interactive else { return }
        mouseStart = NSEvent.mouseLocation
        windowStart = window?.frame.origin
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard interactive, let window, let start = mouseStart, let origin = windowStart else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - start.x
        let dy = now.y - start.y
        guard moved || hypot(dx, dy) >= 3 else { return }
        moved = true
        window.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        guard interactive, mouseStart != nil else { return }
        if moved, let window {
            if let frame = clampFrame?(window.frame) { window.setFrameOrigin(frame.origin) }
            savePosition?(window.frame.origin)
        } else {
            model.touch()
        }
        mouseStart = nil
        windowStart = nil
    }

    func refresh() {
        guard window?.isVisible == true else { return }
        if accessibilityLabel() != model.themeName { setAccessibilityLabel(model.themeName) }
        needsDisplay = true
        guard !model.animateLess, timer == nil else { return }
        updatedAt = CACurrentMediaTime()
        let next = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.advance() }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    private var targetLift: CGFloat {
        guard !model.animateLess, !presentationPaused, !model.caption.isEmpty else { return 0 }
        return model.caption.modifiers.isEmpty || model.caption.main.isEmpty ? 0.73 : 1
    }

    private var presentationPaused: Bool { interactive && model.paused }

    private func advance() {
        let time = CACurrentMediaTime()
        let elapsed = min(time - updatedAt, 0.07)
        let target = targetLift
        let recentTyping = time - model.lastTypingStroke < PetModel.typingHold
        let turning = model.typingTurn?.isMoving(at: time) == true
        let typing = !model.animateLess && !presentationPaused && (model.holdsTypingKey || recentTyping || turning)
        let typingTarget: CGFloat = typing ? 1 : 0
        tailLift += (target - tailLift) * (1 - exp(-elapsed / 0.112))
        let typingEase = typingTarget > typingLift ? 0.105 : 0.148
        typingLift += (typingTarget - typingLift) * (1 - exp(-elapsed / typingEase))
        updatedAt = time
        let visible = window?.isVisible == true
        if visible { needsDisplay = true }
        let settled = abs(tailLift - target) < 0.016 && abs(typingLift - typingTarget) < 0.016
        let lastBellStrike = model.bellStrikes.last ?? -.infinity
        let bellDuration = model.motionSettings.showsBell ? PetModel.bellEffectDuration : PetModel.bellTapDelay
        let accentsFinished = time - model.lastSweep >= 0.30 && time - model.lastBlink >= 0.43 &&
            time - lastBellStrike >= bellDuration
        if !visible || model.animateLess || (!recentTyping && !turning && accentsFinished && settled) {
            tailLift = target
            typingLift = typingTarget
            timer?.invalidate()
            timer = nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }

        let canvas = PetTheme.canvas
        let scale = min(bounds.width / canvas.width, bounds.height / canvas.height)
        context.translateBy(x: (bounds.width - canvas.width * scale) / 2,
                            y: (bounds.height - canvas.height * scale) / 2)
        context.scaleBy(x: scale, y: scale)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let now = CACurrentMediaTime()
        let motion = !model.animateLess && !presentationPaused
        let caption = presentationPaused ? KeyCaption() : model.caption
        let phase = presentationPaused ? nil : model.phase
        let theme = model.theme
        let anchors = theme?.anchors ?? .keyOnly
        let amplitude = CGFloat(model.motionSettings.amplitude)
        let upright = motion ? typingLift : 0
        let bellAge = motion ? now - (model.bellStrikes.last ?? -.infinity) : .infinity
        let pawBeat = bellAge < PetModel.bellTapDelay ? sin(bellAge / PetModel.bellTapDelay * .pi) * upright : 0
        let tapAge = now - model.lastBlink
        let tapBeat = motion && tapAge < 0.35 ? sin(tapAge / 0.35 * .pi) * 0.52 : 0

        var bellOpacity = 0.0
        var bellSwing = 0.0
        if motion && model.motionSettings.showsBell {
            let duration = PetModel.bellEffectDuration
            for strike in model.bellStrikes {
                let age = now - strike
                guard age < duration else { continue }
                bellOpacity = max(bellOpacity, min(1, age / 0.06, (duration - age) / 0.13))
                let ringingTime = max(0, age - PetModel.bellTapDelay)
                bellSwing += 0.32 * sin(ringingTime * 32) * exp(-ringingTime / 0.105)
                drawBellWave(in: context, at: anchors.bell, age: age, dark: dark)
            }
        }

        if let theme {
            theme.draw(in: context, lift: upright, facing: model.typingFacing, turn: model.typingTurn,
                       at: now, pawBeat: max(pawBeat, tapBeat), amplitude: amplitude)
            if !caption.isEmpty {
                let lift = motion ? tailLift * 4 * amplitude : 0
                let point = CGPoint(x: anchors.tail.x, y: anchors.tail.y - lift)
                context.setFillColor(Self.color(dark ? 0xc0d49d : 0x49664a))
                context.fillEllipse(in: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10))
            }
        } else if caption.isEmpty && phase == nil {
            let hint = interactive ? "⌨" : "导入主题后可预览角色"
            let location = CGPoint(x: anchors.key.x, y: anchors.key.y - 2.4 * tapBeat * amplitude)
            drawLabel(hint, at: location, dark: dark, fontSize: interactive ? 20 : 15)
        }

        if bellOpacity > 0 {
            drawBell(in: context, at: anchors.bell, opacity: bellOpacity, swing: bellSwing, dark: dark)
        }
        if !caption.isEmpty {
            drawLabel(caption.spoken, at: anchors.key, dark: dark, fontSize: 20)
        }
        if let phase {
            drawLabel(phase.title, at: anchors.status, dark: dark, fontSize: 15,
                      attention: phase == .failed || phase == .interrupted)
        }
    }

    private func drawBellWave(in context: CGContext, at pivot: CGPoint, age: TimeInterval, dark: Bool) {
        let delay = PetModel.bellTapDelay
        let progress = (age - delay) / (PetModel.bellEffectDuration - delay)
        guard (0..<1).contains(progress) else { return }

        let spread = progress * (2 - progress)
        let opacity = min(1, progress * 13) * pow(1 - progress, 1.35)
        let radiusX = 12 + spread * 35
        let radiusY = 5 + spread * 12
        let ripple = CGRect(x: pivot.x - radiusX, y: pivot.y + 22 - radiusY,
                            width: 2 * radiusX, height: 2 * radiusY)
        context.setStrokeColor(Self.color(dark ? 0x8d5b27 : 0x925b23, alpha: 0.75 * opacity))
        context.setLineWidth(3.6 - spread)
        context.strokeEllipse(in: ripple)
        context.setStrokeColor(Self.color(dark ? 0xffd984 : 0xebaa38, alpha: opacity))
        context.setLineWidth(1.85 - spread * 0.55)
        context.strokeEllipse(in: ripple)
    }

    private func drawBell(in context: CGContext, at pivot: CGPoint, opacity: CGFloat, swing: CGFloat, dark: Bool) {
        let rim = Self.color(dark ? 0x523725 : 0x644223)

        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: pivot.x, y: pivot.y)
        context.rotate(by: swing)
        context.setAlpha(opacity)

        let hook = CGRect(x: -4, y: -3, width: 8, height: 10)
        context.setStrokeColor(rim)
        context.setLineWidth(3.7)
        context.strokeEllipse(in: hook)
        context.setStrokeColor(Self.color(0xefb45a))
        context.setLineWidth(1.8)
        context.strokeEllipse(in: hook)

        let shell = CGRect(x: -13, y: 3, width: 26, height: 23)
        context.setFillColor(Self.color(dark ? 0xf2b950 : 0xe8a940))
        context.fillEllipse(in: shell)
        context.setStrokeColor(rim)
        context.setLineWidth(2)
        context.strokeEllipse(in: shell)

        context.setFillColor(Self.color(0xffdf89))
        context.fillEllipse(in: CGRect(x: -7, y: 7, width: 6, height: 3))
        context.beginPath()
        context.move(to: CGPoint(x: -11, y: 12))
        context.addQuadCurve(to: CGPoint(x: 11, y: 12), control: CGPoint(x: 0, y: 17))
        context.move(to: CGPoint(x: 0, y: 21))
        context.addLine(to: CGPoint(x: 0, y: 25))
        context.strokePath()
    }

    private func drawLabel(_ text: String, at center: CGPoint, dark: Bool, fontSize: CGFloat, attention: Bool = false) {
        let ink: UInt32 = attention ? 0xfff3e5 : (dark ? 0x172615 : 0xfffcef)
        let surface: UInt32 = attention ? 0x8b4939 : (dark ? 0xc0d49d : 0x3d5234)
        let foreground = NSColor(cgColor: Self.color(ink)) ?? NSColor.labelColor
        func textAtSize(_ size: CGFloat) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: foreground
            ])
        }
        let proposed = textAtSize(fontSize)
        let string = proposed.size().width > 128 ? textAtSize(fontSize * 128 / proposed.size().width) : proposed
        let size = string.size()
        let x = min(max(center.x, size.width / 2 + 11), 389 - size.width / 2)
        let y = min(max(center.y, size.height / 2 + 4), PetTheme.canvas.height - size.height / 2 - 4)
        let rect = CGRect(x: x - size.width / 2 - 9, y: y - size.height / 2 - 4,
                          width: size.width + 18, height: size.height + 8)
        NSColor(cgColor: Self.color(surface))?.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
        string.draw(at: CGPoint(x: x - size.width / 2, y: y - size.height / 2))
    }

    static func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}
