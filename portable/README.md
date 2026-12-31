# Linkrocket 0.2.1 Windows x64 便携版

macOS 双架构应用的构建和测试说明见 [macOS](macos/README.md)。下面介绍 Windows 版。

本目录是 2026-12-27 增加的桌面入口。原生 Flutter 应用仍使用 Hiddify 平台隧道。便携版共用 Flutter 页面、导入对话框和二维码逻辑，入口为 `lib/portable.dart`。使用步骤和本地数据目录见 [使用说明](使用说明.txt)。

## 工作方式

- Go 启动器打开随机回环端口并在 Edge 或 Chrome 的应用窗口加载内嵌 Flutter 界面。控制接口检查 Host、Origin 和本次会话的随机令牌。关闭窗口后控制器停止本机代理，Windows Job Object 负责随启动器回收 Xray。
- Hiddify Core 5.9.15 将 VLESS 分享链接转换为 Xray 出站参数。应用只提取 VLESS 节点，不执行订阅中的完整配置。支持多行链接、Base64 订阅、同名节点去重、手动和定时更新。更新失败时保留原配置。
- Xray Core 26.12.22 从标准输入读取配置，启动本机 TCP 代理。转发层在 127.0.0.1:17890 接收 HTTP 与 SOCKS5，测量实际读写字节。上游数据文件提供中国大陆域名和 IP 分流。切换节点或模式会重启当前实例。
- Windows 数据持久化使用系统 DPAPI。Linux 平台文件只用于测试，写入测试目录的是未加密测试数据。不要将真实配置用于 Linux 测试。
- 本版本不接管系统代理，不安装 Windows 服务、TUN 或驱动，默认只开启 TCP，可在设置中单独开启 SOCKS5 UDP 转发。启动指示表示本地端口可用。专用浏览器使用独立配置文件，其他应用需要单独指定代理地址。

## 从源码构建

以下为本次采用的 Linux 构建方式。先完成仓库根目录的 Flutter 依赖和代码生成步骤，安装 Go 1.25、Python 3.11+、curl、字体工具 fontTools 和 Debian 的 fonts-noto-cjk。将 FLUTTER_ROOT 设为 Flutter 3.38.5 的目录，并将 Flutter、Dart 和 Go 放入 PATH。以下命令从应用项目根目录执行。

```sh
flutter build web --release --no-web-resources-cdn --no-wasm-dry-run --target lib/portable.dart
python3 tool/package_portable.py
go install github.com/akavel/rsrc@v0.10.2
"$(go env GOPATH)/bin/rsrc" -arch amd64 -ico windows/runner/resources/app_icon.ico -o portable/rocket_windows_amd64.syso
(cd portable && go mod download)
python3 portable/package.py
```

设置过 GOBIN 时，请从 GOBIN 运行 rsrc。打包脚本使用官方上游归档并核对 SHA-256。输出位于 `build/linkrocket-portable/`。Git 仓库不跟踪生成的 `portable/ui.html`。该文件由 Go 嵌入，只能在本地控制器中运行。构建 macOS 版本时只需完成前两条命令，然后按 macOS 说明操作。

## 回归测试

在 Windows 或 Linux 准备同版本的 Hiddify 命令行、Xray 和规则文件。将环境变量 LINKROCKET_PARSER 和 LINKROCKET_ENGINE 设为两个可执行文件的绝对路径，LINKROCKET_ASSETS 设为 geoip.dat 与 geosite.dat 所在的目录。确认本地 17890 端口空闲，在 portable 目录执行 `go test -count=1 -v ./...`。Linux 还可加 `-race`。

端到端测试启动回环 VLESS 服务端，使用固定 HTTP 响应终止请求。客户端分别通过 HTTP、SOCKS5 访问保留域名 check.invalid 并检查服务端响应，测试不依赖第三方代理。另有导入、收藏、更新失败、同源检查及端口冲突测试。Windows 专属测试用于验证 DPAPI 存取。测试程序已交叉编译，Windows 专属测试没有执行。

本次已在 Linux 通过 7 项 Go 测试及并发检查。在 Chromium 中从空列表开始，验证了链接导入、本机代理启动、深色与全局模式、停止和关闭窗口。未验证 Windows 实机、真实海外出口、实际订阅商兼容性和系统级 VPN。跨平台的 Flutter 原生构建使用上级目录中的独立流程。

## 上游

- [Hiddify App](https://github.com/hiddify/hiddify-app/tree/v5.9.15) 与 [Hiddify Core](https://github.com/hiddify/hiddify-core/tree/v5.9.15)
- [Xray Core 26.12.22](https://github.com/XTLS/Xray-core/tree/v26.12.22)，使用上游未经修改的 Windows 二进制和同一归档内的规则数据
- [Go Windows API](https://github.com/golang/sys/tree/v0.39.0)

应用修改部分沿用根目录 LICENSE.md。二进制包的 licenses 目录列出各组件来源和许可。本项目没有自动发版或商店发布。
