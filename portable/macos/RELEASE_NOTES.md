## 选择 0.2.13 测试包

| 系统 | 下载及启动方式 |
| --- | --- |
| macOS 14+ | Apple 芯片选 `macOS-arm64.zip`，Intel 选 `macOS-x86_64.zip`。解压后移到「应用程序」。 |
| Windows x64 | 原生版选 `Windows-x64.zip`。便携版选 `Windows-x64-portable.zip`，需 Edge 或 Chrome。完整解压后启动 Linkrocket.exe。两个版本均未做 Windows 代码签名。 |
| Linux x64 | 解压 `Linux-x64.tar.gz`，保留 bundle 目录，运行 `./bundle/hiddify`。在 Ubuntu 24.04 验证。 |
| Android ARM64 | `Android-arm64-test.apk` 使用临时测试签名。若与旧版签名不同，无法直接覆盖安装，请先备份配置。 |
| iOS | `iOS-unsigned.zip` 是供开发者签名的设备构建，无法直接安装。主程序和隧道扩展需要匹配的签名、描述文件、App Group 和 Network Extension 权限。 |

## 本次改动

- macOS 与 Windows 便携版增加 TCP、UDP 独立开关。默认开启 TCP。UDP 需要应用主动使用 SOCKS5 UDP ASSOCIATE，节点也要支持 UDP 转发。不会自动接管忽略代理设置的应用。
- macOS 隐藏 Dock 图标。菜单栏中，停止时显示空心火箭，运行时显示动态尾焰，暂停时显示静止实心火箭。双击恢复主界面，单击或右键打开菜单。
- 统一节点过滤和日志、策略的选项卡样式。修复 Windows 中文分流规则读取和 Linux 窗口图标路径。

## macOS 升级

0.2.8 起可在火箭菜单选择「检查更新」，再点「更新并重启」。更新完成后需手动连接。0.2.7 及更早版本请断开并退出，手动替换应用。Mac 测试版使用项目自己的签名，未经 Apple 公证。若系统阻止打开，请核对来源和 SHA256SUMS.txt，保持系统安全防护开启。

基于 [Hiddify App](https://github.com/hiddify/hiddify-app) 与 Hiddify Core 5.9.15 独立开发，仅供非商业使用。详见[项目许可](https://github.com/znlnet/Linkrocket/blob/linkrocket-v0.2.13/LICENSE.md)。
