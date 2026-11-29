# 溪言桌宠 · Windows

解压整个 ZIP，进入解压后的目录，运行 `XiyanDesktopPet.exe`。设置窗口会随应用打开。关闭设置后，从任务栏通知区域的键盘图标重新打开。便携包包含 .NET 桌面运行时，适用于 Windows 11。

- 在「预览」里点击「试按键盘」，按 Esc 结束。没有角色主题时，应用直接展示键位。
- 在「角色主题」里导入包含 `theme.json` 与四张 PNG 的本地文件夹。macOS 和 Windows 共用 [主题格式](https://github.com/harrytted/xiyan-desktop-pet/blob/main/Examples/README.md)。[罗小黑案例](https://github.com/harrytted/xiyan-desktop-pet/tree/main/Examples/luo-xiaohei) 提供预览和配置参考，需要自行准备对应的四张姿态图。
- 在托盘菜单点「调整桌宠位置」，拖动悬浮区，再点「完成位置调整」。设置支持鼠标穿透，托盘支持随时暂停反馈。
- 开启「跨应用按键反馈」后，系统能确认的原生可编辑文本框才会触发键位和动作。密码框、只读框及网页内的输入框会跳过。键位在本机用于即时反馈，无历史记录。
- 「音效」里可导入本地的 WAV、MP3 或 M4A。配置和导入内容保存在 `%LOCALAPPDATA%\XiyanDesktopPet`。
- 在设置中点「复制 PowerShell 命令」，运行 `codex exec --json` 并将输出交给随包附带的接入器。接入器把任务状态发给桌宠，Codex 的 JSON 输出仍会出现在 PowerShell。桌宠和终端需以相同的 Windows 用户和权限级别运行。

## 从源码打包

在仓库目录打开 PowerShell，安装 [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) 后运行：

```powershell
.\Windows\build.ps1
```

产物在 `dist/xiyan-desktop-pet-win-x64.zip`。要为 Windows ARM64 打包，运行：

```powershell
.\Windows\build.ps1 -Runtime win-arm64
```
