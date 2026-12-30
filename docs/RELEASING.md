# 维护与发布

两个应用共享打包工具，各自保留独立的版本号。仓库根目录的 `VERSION` 表示整套发行包的版本。只改动一个应用时，另一个应用可以沿用原来的版本号。

## 准备

1. 更新有改动的应用的 `Info.plist`，递增 `CFBundleShortVersionString` 和 `CFBundleVersion`。保留应用标识以延续用户偏好。
2. 同步 `VERSION`、使用说明、下载地址和版本说明。更新界面图时使用模拟数据。
3. 在已联网的 Mac 上运行两个测试脚本。检查逐秒历史、暂停恢复、睡眠后首次读数、无传感器、默认不保存进程排行和 CSV 导出。

```sh
./NetTicker/test.sh --full-day
./SystemTicker/test.sh --full-day
./scripts/release.sh
(cd dist && shasum -a 256 -c SHA256SUMS.txt)
```

## 打包与验证

- 单独运行任一应用的 `build.sh` 时，默认编译当前架构。可设置 `ARCHS=universal`。脚本从源码建立干净的应用包，只复制指定的界面、图标、许可和声明。
- `scripts/release.sh` 在临时目录构建两个通用包，调用 `scripts/package.sh` 验证签名、架构、ZIP 解压后的文件和 DMG 校验码。默认输出目录是 `dist/`。发布时只选本次清单列出的文件，避免混入上个版本。
- 首次发布使用 ad hoc 签名。准备 Developer ID 签名时，在构建前设置 `SIGN_IDENTITY` 为钥匙串中的 Developer ID Application 身份。签名并不自动完成公证。按 [Apple 的公证流程](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) 完成应用和镜像的公证与票据装订，并在最终文件确定后重新计算校验值。不要提交证书、私钥或凭据。
- 在另一个干净的用户环境验证下载、首次打开、拒绝可选功能、退出和替换升级。保留系统默认安全设置。用真实设备分别检验硬件读数，无法验证的机型应在发布说明中注明。

## 发布

检查 `git status` 和暂存区，仅提交源码、测试、文档、通用资源与构建脚本。为通过验证的提交创建与 `VERSION` 一致的 `vX.Y.Z` 标签。将标签推送到目标仓库后，在 GitHub Releases 以此标签创建版本，附上 DMG、两个独立 ZIP 和 `SHA256SUMS.txt`。GitHub 会自动提供该标签的源码包。

从公开下载地址验证文件名、大小和 SHA-256。若安装包需要更正，使用新的发行版本和标签，保留原版本的可追溯性。
