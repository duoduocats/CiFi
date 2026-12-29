# 本机构建

目标为 macOS 14+。使用 Apple Swift 6.3.3 编译器的 Swift 5 模式和 macOS SDK；建议安装当前 Xcode 或 Command Line Tools。源文件由脚本收集，工程不依赖 Xcode 项目文件和外部 Swift 包。构建不需要个人登录信息。脚本在项目根目录运行。

```sh
bash Scripts/test.sh
bash Scripts/build.sh
bash Scripts/dmg.sh
```

- `.build/product/CiFi.app` 为通用应用。脚本分别编译 arm64 和 x86_64，再合并并验证最低系统版本、架构及本机签名。
- `.build/product/CiFi.dmg` 为 UDZO 压缩镜像。脚本自动挂载并核对签名、二进制及 Applications 链接后卸载镜像。
- 如需指定独立输出目录，在构建和打包时提供同一个绝对路径 `BUILD_DIR`。开发版可用 `BUILD_DIR="$PWD/.build/debug" bash Scripts/build.sh --native`，不用于交付。
- 已包含 D 白瓷图标。需要重新生成时运行 `bash Scripts/icons.sh D`，图标由 Swift 和 Core Graphics 绘制。
- `bash Scripts/preview.sh` 使用离线模拟模型，生成中英文、浅深色、两档设置窗口尺寸的标注样片，位置为 `.build/qa/preview/`。应用执行文件没有模拟设备启动开关。
- 在实际使用的 Mac 上，仅保留一个已登录的实例，关闭设置和弹窗后，运行 `python3 Scripts/measure.py /Applications/CiFi.app 90`。输出包含单核 CPU 时间占比、RSS、系统 footprint（工具可用时）和应用文件字节数。这个脚本只测量已经运行的实例。

维护者制作可自动安装的发布附件需使用 [更新发布流程](Updates.md)。`Scripts/dmg.sh` 单独生成的镜像不带发布签名。

## 项目结构

| 位置 | 职责 |
| --- | --- |
| Sources/main.swift | 菜单栏、窗口和弹窗生命周期 |
| Sources/AppModel.swift | 连接状态、设置、单次请求、睡眠与网络变化 |
| Sources/Core | 标准数据、设备协议、网关发现、轮询、速度差分、钥匙串 |
| Sources/Provider | Photonicat 适配、认证、专用传输和操作白名单 |
| Sources/Updates | GitHub 版本检查、安装包验证、暂存、替换与启动回执 |
| Sources/UI | 原生模板图、菜单栏详情和设置 |
| Sources/Alerts.swift | 阈值、状态迁移、防抖及系统通知 |
| Tests | 纯本地响应、调度、流量、身份边界、控制计划和通知测试 |

扩展设备时实现 DeviceProvider，明确适配器自己的身份识别和登录方式，再在连接工厂中接入。UI 只消费 DeviceSnapshot 和 DeviceCapabilities。新固件应从已授权的常规管理界面获取脱敏样本，先做只读验证，破坏连接的测试需另行授权。

脚本采用临时签名，未配置 Developer ID 或公证。重建应用后系统可能再次要求确认钥匙串访问。仓库不包含个人配置、签名身份或自动上传工作流。

离线对照基线可在本机使用以下命令重现。它只运行模型、手工生成的样例读数和图标绘制，不连接真实网络或访问钥匙串。

```sh
mkdir -p .build/qa .build/swift-cache
swiftc -Osize -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path .build/swift-cache Sources/{AppModel,Alerts}.swift Sources/Updates/*.swift Sources/Core/*.swift Sources/Provider/*.swift Sources/UI/*.swift Tools/IdleHarness.swift -o .build/qa/idle-test
.build/qa/idle-test
```
