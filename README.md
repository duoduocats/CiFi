<p align="center">
  <img src="Documentation/Images/icon.png" width="118" alt="CiFi">
</p>

<h1 align="center">CiFi</h1>

<p align="center">
  <strong>See your signal.</strong><br>
  光影猫二代的原生 macOS 菜单栏工具<br>
  A native macOS menu bar monitor for Photonicat 2
</p>

<p align="center">
  <a href="https://github.com/duoduocats/CiFi/releases/download/v0.1.0-beta.7/CiFi-0.1.0-beta.7-universal.dmg"><strong>下载 Beta 7 · Universal DMG</strong></a>
  &nbsp;·&nbsp; <a href="https://github.com/duoduocats/CiFi/releases/tag/v0.1.0-beta.7">版本说明与校验文件</a>
  &nbsp;·&nbsp; <a href="#english">English</a>
</p>

CiFi 把光影猫的蜂窝信号、4G / 5G 制式和设备电量放在 Mac 菜单栏。点开就能看到网速和流量，无需反复打开路由器管理页。

<p align="center">
  <img src="Documentation/Images/panel-light.png" width="350" alt="CiFi 浅色面板，模拟数据">
  <img src="Documentation/Images/panel-dark.png" width="350" alt="CiFi dark panel with sample data">
</p>

## 日常使用

- **菜单栏**　自选信号、电量、温度、网速和今日流量，拖动排序并实时预览。把信号和网络制式排在一起，4G 或 5G 下方就会显示四段信号刻度。紧凑模式还可将相邻的上传、下载速率上下排列。
- **实时网络**　查看近 60 秒上下行曲线和设备统计的今日、本月蜂窝流量。CiFi 不下载测试文件测速。
- **连接恢复**　使用 HTTPS 时，短暂超时、网络路径变化或唤醒后，CiFi 会优先复用同一设备的有效会话。看到「上次读数 · 重试中」时，面板显示的是上次成功读取的信息，实时网速暂时隐藏。
- **在线设备**　点击设备数量，查看已连接的 Wi-Fi 终端及其名称、IP 和 MAC 地址。只有租约、无法确认是否在线的设备会单独列出。
- **信号详情**　展开查看设备报告的 RSRP、RSRQ、SINR、频段和服务小区。不同固件和基带支持的项目会有差异。
- **本地提醒**　按需启用低电量、充满、过热、弱信号、5G 降级、断开、恢复和流量阈值提醒。

## 安装与连接

1. 在 macOS 14 或更新版本上，下载上述 DMG，将 CiFi 拖入“应用程序”。同一个包支持 Apple Silicon 和 Intel。
2. 启动后允许访问本地网络。CiFi 默认只显示在菜单栏。再次打开应用即可进入设置。
3. 直连光影猫的标准网关时，CiFi 会尝试识别设备。通过其他路由连接时，请在 **设备管理 → 手动** 中填入实际管理地址并测试，例如 `https://172.16.0.1:9443`。
4. 通过可信渠道核对证书指纹，阅读设备服务条款后输入管理密码，点击「信任并登录」即表示同意。首次通过 HTTPS 登录默认勾选「记住密码」和「自动登录」。不想保存时，取消「记住密码」即可同时关闭两项。

## 软件更新（从 0.1.0 Beta 2 开始）

**Beta 1 用户需要手动升级一次。** 退出旧版，打开 Beta 7 的 DMG 并将 CiFi 拖入“应用程序”替换旧版。新版本在「通用 → 软件更新」中提供检查与安装。建议从 DMG 拖到可写的“应用程序”文件夹，不要在挂载的镜像里运行。

- 默认每 6 小时自动检查正式版。开启「接收 Beta 版」后同时检查预发布版。关闭后台检查后仍可手动检查。
- 有新版本时，菜单栏和弹窗会出现更新图标。点击安装按钮会校验新包并重启 CiFi，设备本身不会重启。
- 静默更新默认关闭。开启后，后台检查发现可验证的更新时，在设置和状态面板都关闭且没有设备操作时安装。手动检查仍由你决定何时安装。
- 无法通过应用内安装的版本提供前往发布页的入口。如果新版本启动失败，CiFi 会尝试恢复旧版并停用静默安装。

检查更新通过独立会话访问公开的 GitHub Releases。GitHub 会收到常规连接信息（如 IP 地址和请求路径）。此请求不包含设备登录信息、网络读数或个人账号。关闭自动检查后，仅用户发起的更新操作会请求 GitHub。

## 隐私与兼容性

CiFi 直接连接设备，不需要云端账号。密码可保存在 macOS 钥匙串中。只有管理地址和证书指纹都匹配时才会自动使用保存的密码。HTTP 连接仅支持手动单次登录，建议使用 HTTPS。

**Beta 7** 使用临时签名，尚未通过 Apple 公证，macOS 可能阻止直接打开。本次重连修复已通过模拟设备测试，尚未在两台 Mac 上同时连接实机验证。Intel 和 macOS 14 尚未实机验证。网络模式切换和重启可能断网，需二次确认，尚未在真机执行。

[反馈问题](https://github.com/duoduocats/CiFi/issues)时，请注明系统与固件版本，遮盖设备标识、网络地址、证书指纹和登录信息。

## 从源码构建

需要 macOS 和 Apple 的 Swift 工具链。克隆仓库后，在项目根目录运行以下命令。

```sh
bash Scripts/test.sh
bash Scripts/build.sh
bash Scripts/dmg.sh
```

应用和安装包输出到 `.build/product/`。测试使用模拟设备数据，不需要管理密码。

[构建说明](Documentation/Build.md) · [设备接口](Documentation/Photonicat.md) · [验证记录](Documentation/Verification.md)

## English

CiFi shows your Photonicat 2’s cellular signal, network type and battery in the Mac menu bar. Open the panel for a 60-second speed chart, data usage, connected Wi-Fi devices and LTE or NR details. On HTTPS, CiFi reuses a valid session after a brief timeout, a network path change, or wake from sleep. Reorder the indicators and choose which alerts you want.

[Download Beta 7](https://github.com/duoduocats/CiFi/releases/tag/v0.1.0-beta.7) for macOS 14 or later. The universal DMG includes Apple Silicon and Intel builds. This beta is ad-hoc signed, without Apple notarization. Intel and macOS 14 have not been tested on hardware.

Starting with 0.1.0 Beta 2, use **General → Software Update**. Beta 1 users need one manual upgrade. Stable release checks run every six hours by default. Beta releases and silent installation are separate opt-ins. Update checks contact GitHub without sending device credentials or telemetry. [Update and release guide](Documentation/Updates.md).

Allow local network access. For routed connections use **Device → Manual** and enter the hotspot’s HTTPS address. Verify the certificate fingerprint before signing in. CiFi uses the local management interface without a cloud account. First-time HTTPS sign-in selects Remember password and Auto-login by default. Clear Remember password to disable both. Saved passwords stay in macOS Keychain. Read the linked device terms before signing in.
