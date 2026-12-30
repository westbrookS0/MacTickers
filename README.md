# MacTickers · 网速行情与系统行情

两款独立的 macOS 菜单栏工具。网速行情回答「现在上行和下行网速是多少，谁在占带宽」，系统行情把「整机功耗、充电器输入和电池充放电、CPU占用情况、RAM情况等」画在同一张图里。按秒采样，支持回看近 7 天曲线、切换 K 线和导出 CSV。

**[下载两款应用 · 通用 DMG](https://github.com/westbrookS0/MacTickers/releases/download/v1.0.0/MacTickers-1.0.0-universal.dmg)**　·　[仅网速行情](https://github.com/westbrookS0/MacTickers/releases/download/v1.0.0/NetTicker-1.3.0-universal.zip)　·　[仅系统行情](https://github.com/westbrookS0/MacTickers/releases/download/v1.0.0/SystemTicker-1.11.0-universal.zip)　·　[所有版本与校验值](https://github.com/westbrookS0/MacTickers/releases)

macOS 13+　·　Apple 芯片与 Intel 通用包　·　中文界面　·　[MIT](LICENSE)　·　[English](README.en.md)

## 安装

1. 打开 DMG，把想用的一个或两个应用拖到「应用程序」。也可以解压单独的 ZIP，把里面的应用拖过去。没有系统目录写入权限时，可以使用个人文件夹中的「应用程序」。
2. 打开应用，等几秒就能看到第一组读数。无需安装依赖、创建账号或逐项授权硬件。
3. 关闭窗口后，菜单栏会继续更新。点击菜单栏数字可重新打开窗口。按 ⌘P 暂停或继续，按 ⌘Q 退出并停止采样。

> **首次打开**　1.0.0 使用本地临时签名，未使用 Developer ID 签名或通过 Apple 公证。macOS 可能分别拦截两个下载的应用。请先核实来源和 [SHA-256 校验值](https://github.com/westbrookS0/MacTickers/releases/download/v1.0.0/SHA256SUMS.txt)。确认信任后，可按 [Apple 的说明](https://support.apple.com/zh-cn/102445)，尝试打开，再到「系统设置 → 隐私与安全性」中对该应用选择「仍要打开」。遇到损坏、恶意软件警告或校验不符请停止运行。也可[自行编译](#从源码构建)。

## 网速行情 · NetTicker 1.3.0

![网速行情的下载和上传曲线、当日流量及全天概览](docs/images/net.png)

- 在菜单栏看实时下载和上传速度，点开查看各方向的前三名。按 ⌘2 打开应用排行，按 ⌘1 回到曲线。
- 选择实时、近 10 秒或近 1 分钟的平均速度。展开应用可以看到进程，常见代理转发流量单列。
- 网卡总量和应用归属的统计范围不同。短连接、VPN 和代理会影响归属，读数不适合流量计费。

[操作指南、统计口径与 curl 下载详情](NetTicker/README.md)

## 系统行情 · SystemTicker 1.11.0

![系统行情的整机功耗、充电器输入、电池功率和温度](docs/images/system.png)

- 点「整机功耗」同时查看三条功率曲线。电池功率为正表示充电，为负表示放电。充电器输入是电脑收到的直流功率。
- 切换 CPU、GPU、内存、交换空间、风扇和温度。进程排行可帮助定位负载，进程 CPU 功率仅反映可读取的 CPU 能耗。
- 传感器随设备和 macOS 版本变化。没有风扇或电池、系统不提供计数器时，相应读数可能显示「—」。已在 Apple 芯片 Mac 上测试，Intel 仅完成构建和签名验证。

[操作指南、指标口径与进程归组](SystemTicker/README.md)

两张预览图均由应用界面使用模拟数据生成。

## 权限与隐私

两款工具都不需要管理员权限、辅助功能、完全磁盘访问或屏幕录制权限来完成日常监控。它们不安装系统扩展或后台守护程序，不设置开机启动，不上传采样记录。macOS 只提供部分数据时，其他指标仍可用。

| 功能 | 何时读取 | 保存与联网 |
| --- | --- | --- |
| 网速和应用排行 | 运行时读取网卡计数器和系统自带的 `nettop` 统计 | 只保存网卡流量。应用排行短时留在内存，不采集数据包正文 |
| 硬件与进程排行 | 运行时读取系统指标和可见进程的用量 | 默认只保存整机曲线。CPU、RAM、耗电和 GPU 排行历史可按需开启 |
| Python 脚本与项目 | 默认关闭，打开后从当前用户的进程信息推断 | 不读取项目文件。若同时保存排行，名称也会写入本机 |
| curl 下载详情 | 点开指定进程时读取启动信息和已打开的文件描述符 | 不打开下载文件。另点「读取本机任务记录」才查询一次本机 Codex 记录 |
| 下载文件大小 | 仅在你点「向来源查询大小」时 | 向受支持的 HTTPS 来源发送一次 HEAD 请求，对方能看到请求路径及网络地址 |
| CSV 导出 | 在系统保存面板选择位置 | 只导出整机或网卡指标，不含进程排行 |

历史保存在 `~/Library/Application Support/MacTickers/` 下的两个独立目录。应用采样期间会定期清理超过 8 天的记录。停止运行时不会后台清理。此版本使用独立标识，不会主动导入早期本地版本的数据库。卸载时按 ⌘Q 退出，把应用移到废纸篓。若要清空历史，再移除对应的 `NetTicker` 或 `SystemTicker` 子目录。

## 从源码构建

需要带有 Swift 编译器和 macOS SDK 的 Apple Command Line Tools 或 Xcode。使用系统的 AppKit、WebKit、IOKit 和 SQLite。无需下载第三方库。在仓库根目录执行以下命令，可任选一个应用。

```sh
./NetTicker/build.sh
./SystemTicker/build.sh
```

应用会生成在各自的 `build/` 目录。运行下面的脚本可以测试两款应用，生成双架构 DMG、两个 ZIP 和 SHA-256 校验清单。

```sh
./NetTicker/test.sh --full-day
./SystemTicker/test.sh --full-day
./scripts/release.sh
```

测试使用临时数据库，包含真实网卡和系统采样。请在已联网的 Mac 上运行。打包脚本只在本机生成 `dist/` 下的文件。详见[维护与发布说明](docs/RELEASING.md)。

## 反馈与许可

欢迎[反馈问题](https://github.com/westbrookS0/MacTickers/issues)或提交改进。请附上系统版本、芯片型号和复现步骤。截图请先遮挡进程名、目录、下载链接和任务标题等私人信息。

源码、离线界面、图标生成代码和构建脚本采用 [MIT 许可](LICENSE)。CPU 温度传感器编号参考了 [Stats](https://github.com/exelban/stats)，其许可见[第三方声明](THIRD_PARTY_NOTICES.txt)。
