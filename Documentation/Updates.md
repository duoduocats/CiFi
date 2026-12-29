# CiFi 更新与发布

## 客户端

0.1.0 Beta 2 首次提供自动更新。旧版本用户需要先手动安装带更新器的版本。默认检查正式版并在菜单栏提醒；若要继续使用测试版本，在「通用 → 软件更新」中打开「接收 Beta 版」。主动检查和后台检查使用同一份版本筛选规则。

每次检查读取 duoduocats/CiFi 的 GitHub Releases 最近 100 项。只接受精确的 vX.Y.Z 或 vX.Y.Z-beta.N，预发布标志必须匹配，忽略草稿、旧版和未知格式。同一版本的正式版排在 Beta 之后，Beta 编号按数值比较。自动检查正常间隔 6 小时。支持睡眠暂停、网络失败退避及服务端限流。关闭自动检查同时关闭静默安装；手动检查不触发静默重启。

更新只使用独立 HTTPS 会话，不携带光影猫的登录信息、Cookie 或设备数据。支持 GitHub 的发布附件下载主机，限制响应体积。程序按内置 P-256 公钥核对发布签名、含文件名的校验行、GitHub 报告的 SHA-256 和实际文件内容，安装前再次确认该发布仍然有效。下载包上限为 32 MiB。缺少更新附件时只显示发布页，签名验证失败则不安装。

安装器使用只读挂载，在应用同一文件系统内暂存。核对通用架构、应用身份、目标系统、版本、递增构建号和 macOS 签名。安装辅助进程在原进程退出后原子交换两个应用包。新进程必须在约 30 秒内回执并通过短暂存活检查，失败时尝试交换回旧包。若恢复成功，旧版显示提醒并停用静默安装。该机制不回滚设置、钥匙串或其他用户文件，也不能覆盖所有断电、磁盘损坏或后续运行故障。

## 维护者

- 正常构建和测试不需要发布私钥。使用 `bash Scripts/build.sh` / `bash Scripts/dmg.sh` 可生成开发包。
- 发布签名与 macOS 的应用签名相互独立。当前 Mac 钥匙串的 **CiFi Release Signing v1** 为不可导出的 P-256 私钥。客户端及 Git 仓库只有 Info.plist 的 CiFiUpdatePublicKey 公钥。切勿删除或丢失该钥匙串项。更换密钥时，先使用旧密钥签发带新公钥的过渡版本；失去旧密钥后，现有用户需要手动迁移。
- `bash Scripts/sign-update.sh init` 用于首次初始化或核对本机公钥。仓库已有公钥时，不会给没有匹配私钥的机器生成替代密钥。请只在受信任的维护者 Mac 上运行签名命令，核对系统钥匙串授权请求。不要将私钥交给应用或 CI。
- 在 Info.plist 中更新 CiFiReleaseVersion（如 0.1.0-beta.3）、纯数字 CFBundleShortVersionString（如 0.1.0）和全局递增的 CFBundleVersion。保留兼容的 CiFiUpdateHealthProtocol。
- 运行以下命令生成本地候选。脚本不会推送代码、创建远程标签或发布 Release。

```sh
bash Scripts/test.sh
python3 -B Tests/Installer/run.py
bash Scripts/release.sh
bash Scripts/verify-release.sh /path/to/previous/CiFi.app
```

`Scripts/verify-release.sh` 将旧版复制到临时目录，走实际签名验证和镜像暂存，比较可执行文件后清理副本，不启动或替换用户的应用。安装器集成测试使用临时模拟应用验证替换、静默启动、超时和崩溃恢复。

创建与 CiFiReleaseVersion 对应的 v 前缀标签，并为 Beta 勾选 GitHub 的 Pre-release。将 `.build/product/` 中以下三个相同版本的文件一起上传到该 Release，不使用通用的 CiFi.dmg 文件名。

| 附件 | 作用 |
|---|---|
| CiFi-0.1.0-beta.2-universal.dmg | 通用安装包 |
| CiFi-0.1.0-beta.2-universal.dmg.sha256 | 小写十六进制 SHA-256，两个空格，DMG 文件名及一个 LF 换行 |
| CiFi-0.1.0-beta.2-universal.dmg.sig | 对上述校验文件的 ECDSA P-256 / SHA-256 签名，二进制 DER |

发布后要检查远端文件名、摘要和匿名下载。临时签名并非 Apple 公证，macOS 仍可能要求授权或再次确认钥匙串访问。
