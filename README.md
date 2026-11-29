# 溪言桌宠

一个跟着打字动起来的桌面宠物，支持 macOS 和 Windows。按键时显示当前键位。导入自己的角色后，桌宠会随打字节奏切换姿态，停下来时回到待机。

![罗小黑桌宠随打字抬爪、转身，停手后趴下](Examples/luo-xiaohei/preview.gif)

*上图为本地罗小黑主题演示。仓库提供配置模板，四张姿态图由用户自行准备。* [罗小黑案例与配置](Examples/luo-xiaohei/README.md)

## 从源码运行

先克隆仓库，再在项目根目录执行对应平台的构建命令。

```sh
git clone https://github.com/harrytted/xiyan-desktop-pet.git
cd xiyan-desktop-pet
```

### macOS

需要 macOS 13 或更新版本及 Xcode 命令行工具。构建产物同时支持 Apple 芯片和 Intel。

```sh
bash build.sh --zip
```

打开 `dist/<版本>/溪言桌宠.app`，从菜单栏的键盘图标进入设置。ZIP 同时生成在 `dist/`。需要磁盘镜像时，运行 `bash build.sh --dmg`。脚本使用 ad hoc 签名。

### Windows

支持 Windows 11。从源码构建需要 .NET 10 SDK。用 PowerShell 运行与设备架构对应的命令。

```powershell
# Intel / AMD
.\Windows\build.ps1

# ARM64
.\Windows\build.ps1 -Runtime win-arm64
```

在 `dist/` 找到 `xiyan-desktop-pet-win-x64.zip` 或 `xiyan-desktop-pet-win-arm64.zip`。完整解压后运行 `XiyanDesktopPet.exe`，可从任务栏通知区域的键盘图标重新打开设置。便携包自带运行时。 [Windows 使用指南](Windows/README.md)

## 试用与自定义

- **试按键盘**。在设置里点「试按键盘」，先体验键位反馈。点「播放示例」可预览动作和任务状态。
- **导入角色**。在「角色主题 → 导入主题…」选择包含 `theme.json` 和四张姿态 PNG 的文件夹。macOS 和 Windows 共用同一套主题格式。 [主题格式](Examples/README.md)
- **调整动作和声音**。可选「安静」「自然」「活泼」，也可以自己调转身间隔、动作幅度和铃铛振波。「音效」支持导入本地 WAV、MP3 或 M4A。

## 跨应用按键与隐私

跨应用按键反馈默认关闭。键位只在本机用于即时显示和触发动作，按键历史不写入磁盘。

- macOS 开启后需要「输入监控」和「辅助功能」权限。应用只在系统可识别的编辑区域显示反馈，受保护或无法确认的输入区域会暂停反馈。
- Windows 只在系统可识别的原生可编辑文本框中显示反馈，跳过密码框、只读框和网页内的输入框。

## Codex 联动

macOS 在设置中点「复制联动命令」，Windows 点「复制 PowerShell 命令」。将命令贴到终端，并把示例提示词换成自己的任务。

通过这条命令运行 `codex exec --json` 时，桌宠会显示工作中、完成、失败或中断。任务状态通过本机连接传给桌宠，原始输出继续显示在终端。

## 测试与许可证

在 macOS 上运行 `bash scripts/test.sh`，检查主题导入、素材校验和偏好恢复。

源码按 MIT 许可证发布。用户本地导入的图片和音效遵循各自的授权。 [MIT 许可证](LICENSE)
