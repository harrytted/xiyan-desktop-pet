import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PetArtwork: NSViewRepresentable {
    @ObservedObject var model: PetModel

    func makeNSView(context: Context) -> PetView { PetView(model: model, interactive: false) }

    func updateNSView(_ view: PetView, context: Context) {
        if model.previewActive {
            DispatchQueue.main.async { [weak view] in
                guard model.previewActive, let view, let window = view.window,
                      window.firstResponder !== view else { return }
                window.makeFirstResponder(view)
            }
        } else if view.window?.firstResponder === view {
            view.window?.makeFirstResponder(nil)
        }
        view.refresh()
    }
}

struct SettingsView: View {
    @ObservedObject var model: PetModel
    @Environment(\.colorScheme) private var scheme

    private var paper: Color {
        scheme == .dark ? Color(red: 0.15, green: 0.18, blue: 0.13) : Color(red: 0.98, green: 0.96, blue: 0.92)
    }
    private var green: Color {
        scheme == .dark ? Color(red: 0.61, green: 0.73, blue: 0.46) : Color(red: 0.25, green: 0.34, blue: 0.21)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("溪言桌宠").font(.system(size: 34, weight: .semibold, design: .serif))
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 11)

            HStack(alignment: .top, spacing: 22) {
                VStack(spacing: 12) {
                    PetArtwork(model: model).frame(height: 167)
                        .background(paper, in: RoundedRectangle(cornerRadius: 17))
                        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(green.opacity(0.2)) }
                    HStack {
                        Button(model.previewActive ? "结束试按" : "试按键盘") {
                            model.trial(!model.previewActive)
                        }
                        .buttonStyle(.borderedProminent)
                        Button("播放示例") { model.playDemo() }
                            .buttonStyle(.bordered)
                    }
                    if model.previewActive {
                        Text("按键预览 · Esc 退出").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 258)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        settingsGroup("角色主题") {
                            Picker("当前角色", selection: themeSelection) {
                                ForEach(model.themeChoices) { choice in
                                    Text(choice.name).tag(choice.id)
                                }
                            }
                            if let choice = model.theme?.choice {
                                let credits = [choice.author, choice.license].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                                if !credits.isEmpty {
                                    Text(credits).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            Button("导入主题…", action: chooseTheme)
                        }

                        settingsGroup("动作节奏") {
                            Picker("动作预设", selection: presetSelection) {
                                ForEach(MotionPreset.allCases) { preset in
                                    Text(preset.title).tag(Optional(preset))
                                }
                                if model.motionSettings.preset == nil {
                                    Text("自定").tag(Optional<MotionPreset>.none)
                                }
                            }
                            DisclosureGroup("细调动作") {
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack {
                                        Text("转身间隔")
                                        Spacer()
                                        Text(model.motionSettings.turnInterval, format: .number.precision(.fractionLength(2)))
                                        Text("秒")
                                    }
                                    .monospacedDigit()
                                    Slider(value: $model.motionSettings.turnInterval, in: MotionSettings.turnRange, step: 0.05)
                                        .accessibilityLabel("转身间隔")
                                    HStack {
                                        Text("动作幅度")
                                        Spacer()
                                        Text(model.motionSettings.amplitude, format: .percent.precision(.fractionLength(0)))
                                    }
                                    .monospacedDigit()
                                    Slider(value: $model.motionSettings.amplitude, in: MotionSettings.amplitudeRange, step: 0.05)
                                        .accessibilityLabel("动作幅度")
                                    Toggle("铃铛振波", isOn: $model.motionSettings.showsBell)
                                }
                                .padding(.top, 5)
                            }
                        }

                        settingsGroup("键盘联动") {
                            Toggle("跨应用按键反馈", isOn: $model.keyboardEnabled)
                            Text(model.inputStatus).font(.caption).foregroundStyle(.secondary)
                            if model.keyboardEnabled {
                                Button("设置系统权限") { model.requestInputPermission?() }
                                    .font(.caption)
                            }
                        }

                        settingsGroup("音效") {
                            Toggle("启用音效", isOn: $model.soundEnabled)
                            Toggle("打字时播放按键音效", isOn: $model.typingSound)
                                .disabled(!model.soundEnabled)
                            HStack {
                                Text("音量")
                                Slider(value: $model.volume, in: 0...1)
                            }
                            .accessibilityLabel("音量")
                            ForEach(PetSound.allCases) { sound in
                                soundRow(sound)
                            }
                            Text("导入的音频按原文件播放。未设置的动作保持静音。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        settingsGroup("桌面") {
                            Toggle("点击穿透", isOn: $model.clickThrough)
                            Toggle("减少动态效果", isOn: $model.reducedMotion)
                        }

                        settingsGroup("Codex 联动") {
                            Text(model.linkAvailable ? "可接收 Codex CLI 任务状态" : "本地连接尚未启动")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("复制联动命令") { model.copyBridgeCommand?() }
                                .disabled(!model.linkAvailable)
                        }
                    }
                    .padding(.trailing, 9)
                    .padding(.bottom, 5)
                }
                .frame(minWidth: 252)
            }
            .padding(.horizontal, 24)
            .padding(.top, 5)
            .padding(.bottom, 22)
        }
        .tint(green)
        .frame(minWidth: 590, minHeight: 435)
        .background(paper)
    }

    private var themeSelection: Binding<String> {
        Binding(get: { model.themeID }, set: { id in
            do { try model.selectTheme(id) } catch { NSAlert(error: error).runModal() }
        })
    }

    private var presetSelection: Binding<MotionPreset?> {
        Binding(get: { model.motionSettings.preset }, set: { preset in
            if let preset { model.motionSettings = preset.settings }
        })
    }

    private func chooseTheme() {
        let panel = NSOpenPanel()
        panel.title = "选择包含 theme.json 的主题文件夹"
        panel.prompt = "导入"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.begin { result in
            if result == .OK, let folder = panel.url { importTheme(folder) }
        }
    }

    private func importTheme(_ folder: URL) {
        do { try model.importTheme(from: folder) } catch { NSAlert(error: error).runModal() }
    }

    private func soundRow(_ sound: PetSound) -> some View {
        let configured = model.configuredSounds.contains(sound)
        return HStack {
            Text(sound.title)
            Spacer()
            Button("试听") { model.previewSound(sound) }
                .disabled(!configured || model.volume == 0)
                .accessibilityLabel("试听\(sound.title)")
            Button(configured ? "更换" : "导入") { chooseSound(sound) }
                .accessibilityLabel("\(configured ? "更换" : "导入")\(sound.title)音效")
        }
        .controlSize(.small)
    }

    private func chooseSound(_ sound: PetSound) {
        let panel = NSOpenPanel()
        panel.title = "选择\(sound.title)的原声片段"
        panel.prompt = "导入"
        panel.allowedContentTypes = [.audio]
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do {
                try model.installSound(url, for: sound)
            } catch {
                let alert = NSAlert(error: error)
                alert.runModal()
            }
        }
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 15, weight: .semibold))
            content().font(.system(size: 13))
            Divider().padding(.top, 3)
        }
    }
}
