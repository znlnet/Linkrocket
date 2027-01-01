# Linkrocket

基于 [Hiddify](https://github.com/hiddify/hiddify-app) 的轻量 VLESS 客户端。支持手动导入、HTTPS 订阅、直连测速和 14 套离线分流方案。需要自备节点。

[下载各平台测试版](https://github.com/znlnet/Linkrocket/releases/latest) · [分流与日志](docs/routing.md) · [隐私说明](docs/privacy.md) · [编译与发布](docs/build.md)

## 选择下载包

- macOS 14 及以上按芯片选择 arm64 或 x86_64。支持菜单栏后台运行、双击恢复窗口和签名更新。
- Windows x64 原生版解压后运行 Linkrocket.exe。便携版文件名含 portable，需要 Edge 或 Chrome，使用独立配置。
- Linux x64 在 Ubuntu 24.04 验证。解压后保留整个 bundle 目录，启动其中的 hiddify。
- Android ARM64 APK 使用测试签名。不同签名之间无法覆盖安装，请先备份配置。
- iOS 开发包未签名，无法直接安装。主程序和隧道扩展均需 Apple 开发团队、App Group 和 Network Extension 配置。

Windows 便携版与 macOS 版可分别控制 TCP 和 SOCKS5 UDP 转发。UDP 要求应用支持 UDP ASSOCIATE，节点也需支持 UDP。忽略本机代理的应用不会被自动接管。Linux 版已修正窗口标题和图标路径。

## 在 Mac 上使用

1. **安装**　需要 macOS 14 或更高版本。Apple 芯片选 `arm64`，Intel 选 `x86_64`。解压后将 Linkrocket 拖入「应用程序」。测试版未经 Apple 公证，系统可能要求确认。
2. **导入**　点「＋」粘贴 VLESS 链接或 HTTPS 订阅，也可以扫码或手动填写。选择节点，点圆形按钮连接。
3. **分流**　默认使用智能分流。点首页规则卡片切换方案、开启「增强分流」或添加规则。在「设置 → 代理软件列表」可让指定应用优先走节点。
4. **更新**　在火箭菜单选择「检查更新」，确认后自动替换并重启。使用 0.2.7 或更早版本时，先按[升级说明](portable/macos/README.md)手动替换一次。

Mac 版使用系统网页代理，只处理进入代理的连接。**暂停后默认直连，网站能看到本机出口 IP。** 要还原系统代理，请在火箭菜单选择「完全断开并还原」。

## 项目与许可

Linkrocket 基于 Hiddify App 和 Core v5.9.15 独立开发，重做了桌面与手机界面、节点管理和分流设置，增加了 Mac 菜单栏、应用分流和签名更新。感谢 Hiddify 及上游贡献者。本项目与 Hiddify 官方无隶属关系。

仅供非商业使用。修改部分沿用[项目许可](LICENSE.md)，请同时阅读 [Hiddify 原始许可](https://github.com/hiddify/hiddify-app/blob/v5.9.15/LICENSE.md)、[Core 许可](https://github.com/hiddify/hiddify-core/blob/v5.9.15/LICENSE.md)和[上游说明](README-upstream.md)。
