# Linkrocket 0.2 开发测试版

2026-12-27 · 简体中文 · Flutter 3.38.5 · 基于 [Hiddify App v5.9.15](https://github.com/hiddify/hiddify-app/tree/v5.9.15) 和 [Hiddify Core v5.9.15](https://github.com/hiddify/hiddify-core/tree/v5.9.15) 的独立修改版。感谢 Hiddify 与上游贡献者。本项目与 Hiddify 官方没有隶属关系。

## macOS 便携版 0.2.10

系统代理生效后，点击主按钮默认暂停节点并直连。暂停时网站能看到本机出口 IP，分流和去广告暂停。同一网络下暂停和恢复不重写系统代理。要关闭端口并还原配置，在菜单栏选「完全断开并还原」。可取消勾选「暂停时保留系统代理」，应用会记住偏好。首次启用、还原、切换网络、更新和退出仍可能需要 macOS 授权。

首页模式开关下方显示当前分流方案、规则说明和自定义条数。点卡片可比较 14 套方案，筛选未命中规则时的出口或去广告方案。选中后点「保存策略」应用。在「自定义」页可维护个人规则和服务策略组。详见[分流与日志](docs/routing.md)。

[查看最新已发布版本](https://github.com/znlnet/Linkrocket/releases/latest) · [安装和签名更新](portable/macos/README.md)

0.2.8 接入 Sparkle 2。由 0.2.7 或更早版本升级时，先退出旧版，手动解压并替换一次应用。请放在当前用户可写的应用程序目录。后续选择「检查更新」，发现新版后点「更新并重启」。程序会按芯片下载、验签、恢复系统代理、自动替换应用并重新打开。重启后保持断开，节点、订阅和策略保留。不会在后台检查或静默安装。

项目自行签名，未经 Apple 公证。macOS 仍可能要求确认或阻止启动。遇到损坏提示请停止打开，不要关闭系统防护。

## macOS 便携版 0.2.6

[下载与更新说明](https://github.com/znlnet/Linkrocket/releases/tag/linkrocket-v0.2.6) · [构建与验证](portable/macos/README.md)

- WebSocket + TLS 使用 HTTP/1.1 升级，避免服务器已选用 HTTP/2 时收到不兼容的握手。旧节点可直接使用协议修复。未明确填写 SNI 的旧节点请刷新订阅或重新导入。
- 若仍报 D9，请在断开状态从火箭菜单选择「检测当前节点」。含提前数据参数的节点握手失败时，可在这次检测中验证普通握手。仅当通过同一节点访问测试网站并通过 TLS 校验才记住结果，下次连接生效。
- 桌面和程序坞图标缩小。点击侧栏按钮时，窗口可在 420 点宽和原宽度之间切换。全屏时只折叠内容，普通窗口跟随系统的减弱动态效果偏好。
- 临时签名的开发测试包未经 Apple 公证。请核对来源和发布摘要，遇到损坏提示时请停止打开，勿关闭系统防护。

## macOS 便携版 0.2.5

[GitHub Releases](https://github.com/znlnet/Linkrocket/releases) 提供 macOS 14 及以上版本的测试包。Apple 芯片选择 arm64，Intel 选择 x86_64。首次从 0.2.4 或更早版本升级时，先退出旧版，解压后替换应用。测试包使用临时签名，未经 Apple 公证，macOS 可能阻止打开。请保留系统安全设置。

- 从「设置」、Linkrocket 应用菜单或菜单栏火箭选择「检查更新」。只在点击时访问 GitHub。确认后下载匹配架构的 ZIP，核对长度和 SHA-256 后在访达中显示，由用户手动替换应用。客户端不会自动安装或重启。
- 节点名保留国旗、肤色和组合表情。旧的导入记录如果已经丢失组合符，需要刷新订阅或重新导入。应用继续使用系统网页代理或独立代理浏览器，不创建 VPN。
- 发布流程和验证方法见 [macOS 构建说明](portable/macos/README.md)，外部请求见[隐私说明](docs/privacy.md)。

## macOS 便携版 0.2.4

Apple 芯片测试版，适用 macOS 14 及以上。先退出旧版，在设置里更新一次订阅。对手动导入且缺少 SNI 的 WebSocket + TLS 节点，请重新导入。当前包不会创建 VPN 配置。测试包继续采用临时签名，尚未在 Mac 实机验证。

- 不需要先连接。选中节点后从菜单栏火箭选择「检测当前节点」。确认后只通过选定节点访问 Apple 的 HTTPS 测试页。D0 表示该请求完成，其他代码见[使用说明](portable/macos/使用说明.txt)。测试不跟随重定向，也不会向测试网站发送节点配置。
- 不想修改系统设置可在断开时选择「仅用代理浏览器」。独立浏览器通过 SOCKS5 访问本机端口，Safari 等应用保持原状。使用系统代理时，请重新勾选「自动设置系统代理」。
- 系统代理生效后，可选择「本次运行保持系统代理」。手动暂停时流量从本机直连，网站能看到真实出口。恢复节点时不重写系统设置。退出或切换网络仍可能需要授权。详见[隐私说明](docs/privacy.md)。
- 本次 Linux 回环验证含 31 项桌面控制器测试和 16 项 Linkrocket Flutter 测试。覆盖 WebSocket TLS 转发、证书名称错误、节点诊断、手动暂停和恢复、核心异常退出处理。未使用个人订阅验证外网。

本次 Apple 芯片 ZIP 为 70,747,583 字节，SHA-256 为 `a310ede617aaaf9dc095a1d087a9f31e8acca512a42b11046015c624b2f3e7fd`。

## macOS 便携版 0.2.3

点击连接默认启用当前网络的系统网页代理。可在菜单中关闭自动设置。正常断开或退出时恢复本次修改，不创建 VPN 配置。主界面可收起节点列表，按需查看订阅地址。支持 [14 套分流方案](docs/routing.md) 和可关闭的连接日志。菜单栏使用斜向火箭图标。「切换节点」和「代理模式」可直接切换当前节点、智能分流或全局代理。连接中切换会短暂重启本机代理。导入窗口现在会区分网络、HTTP 状态和节点解析错误。订阅跳转不再携带来源网址。详见 [网络请求与隐私说明](docs/privacy.md)。

## Android 和 iOS 共用页面

手机首页可打开「日志与策略」，手机后台服务沿用系统 VPN。手机端可以从设置查看或复制订阅地址。日志取自 Hiddify 原生核心报告的出站事件，可能缺少部分连接和拦截记录。策略组支持直连和跟随当前节点。构建时先运行 `python3 tool/prepare_routing.py` 以生成离线规则。Android 打包脚本会执行此步骤。iOS 尚无真机构建。

## macOS 便携版 0.2.2

菜单栏的纸飞机图标可启停代理、打开专用浏览器和恢复主窗口。关闭窗口后连接保持，⌘Q 退出。正常启动不访问钥匙串。升级用户可以重新添加订阅，或在菜单中手动恢复旧版配置。具体操作及本地密钥存储说明见 [Mac 版说明](portable/macos/README.md)。

## 桌面便携版 0.2.1

修复了部分 VLESS WebSocket 链接和订阅导入失败的问题。macOS 与 Windows 便携版通过 Hiddify 的独立输出文件接收配置，避免日志干扰 JSON 解析。原有节点及配置目录保持不变。

## 0.2.3 测试包校验

以下为本次本地测试构建的实际大小，包含 14 套分流方案。表中使用十进制 MB。规则一栏包含预设、来源和许可，未计入核心原有的地理数据。公开仓库不含安装包。

| 文件 | 下载 MB | 其中规则 MB | SHA-256 |
| --- | ---: | ---: | --- |
| Linkrocket-0.2.3-macOS-arm64.zip | 70.73 | 2.92 | `d35bc6d6e46901b3a990d0134774d3d7bd77b6312decc601c08cca7fd9f5733e` |
| Linkrocket-0.2.3-macOS-x86_64.zip | 77.21 | 2.92 | `fda28a5a28b7298f388e495247fb796cb4ee2bb3981e6b9e882af472dd88522a` |
| Linkrocket-0.2.3-Android-arm64.apk | 81.60 | 6.02 | `9f3d9163af5d181b6434d616d53ef48a64225219e234844db2b4ccf71d5f43f5` |

## 获取源码

本分支基于 Hiddify App v5.9.15 开发。使用免费、非商业测试场景。请同时检出根目录的两个子模块，分别提供 Hiddify Core v5.9.15 的许可和启动器，以及固定版本的 circle_flags。测试安装包、个人配置、开发密钥和编译生成物不随源码提交。

```sh
git clone --branch linkrocket https://github.com/znlnet/Linkrocket.git
cd Linkrocket
git submodule update --init hiddify-core third_party/circle_flags
```

桌面便携版需要先按 [UI 构建步骤](portable/README.md) 生成 `portable/ui.html`。具体打包步骤见 [Mac 版](portable/macos/README.md) 和 [Windows 版](portable/README.md)。体积分析见 [各平台安装包构成](docs/package-size.md)。

## 本版入口

- macOS 14 及以上可使用通用测试版，适配 Apple 芯片和 Intel。解压后把 Linkrocket.app 拖至「应用程序」。主窗口使用系统 WebKit，本机 HTTP 和 SOCKS5 代理位于 127.0.0.1:17890。采用临时签名，未进行 Developer ID 签名或公证，Mac 可能阻止启动。请阅读 [使用说明](portable/macos/使用说明.txt) 和 [构建及验证](portable/macos/README.md)。
- Windows x64 的可运行测试版解压后双击 Linkrocket.exe。详见 [便携版使用说明](portable/使用说明.txt) 和 [构建与测试](portable/README.md)。便携版由本机 Go 控制器、Flutter Web 界面、Hiddify 链接解析器与 Xray 转发核心组成，需 Edge 或 Chrome。系统代理保持原状。
- Android 版使用 Flutter 原生入口和 Hiddify Core，目标为 Android 7.0 及以上的 ARM64 设备。采用发布模式编译、开发测试密钥签名。Windows、macOS 的独立 Flutter 原生工程和 iOS 尚无安装包。
- Windows 便携版未签名，设置和原生应用数据相互独立。请先在个人测试环境核实。分享前请先阅读下方的上游许可说明。

## 独立交互预览

上个版本的 `Linkrocket-Preview.html` 可直接在新版 Chrome 或 Edge 打开。宽度小于 790 个逻辑像素时展示手机底栏，大窗口展示左右双栏。点击月亮切换深浅色，点击「＋」体验导入，点击圆形电源按钮切换连接状态。在设置中可以调整主题、移除来源或模拟更新订阅。

**预览使用会话内示例数据。** 导入只做本地表单处理，订阅不下载，网速、连接和延迟均为模拟，刷新即重置。预览中请使用虚构数据。剪贴板权限受浏览器限制，允许手动粘贴。离线版为减小体积只内嵌界面所需的部分中文字形，输入不常见的字可能显示方框。

可用下面的虚构地址体验导入。它们无法连接。

```text
vless://00000000-0000-4000-8000-000000000001@node.example.invalid:443?type=tcp&security=tls&encryption=none&sni=node.example.invalid#Tokyo
```

```text
https://example.invalid/sample
```

## 原生客户端改动

- 原生入口为 `lib/main_prod.dart`。保留 Hiddify 的配置数据库、订阅解析、隧道服务和平台通信。演示入口 `lib/preview.dart` 不参与原生连接流程。
- `lib/features/linkrocket/` 包含自适应首页、紫色圆形按钮、连接状态、时长、速率曲线、节点列表、搜索、按延迟或名称排序、收藏、主题与导入表单。新页面为简体中文。部分高级页面、系统组件和内部包名仍沿用上游。
- `lib/features/home/widget/home_page.dart` 连接原生数据源和控制器。节点按来源与标签区分，同名节点可以来自不同订阅。选用另一个订阅时可能先断开再重连。未能离线展开的配置显示为来源，连接后补充核心提供的节点。原生延迟测试作用于当前活动配置。移除来源会移除该来源下的全部节点。
- 「＋」支持粘贴一条或多条 VLESS 链接、手动填写、二维码和 HTTPS 订阅。每条链接占一行。手动表单提供 TCP、WS、gRPC 与 TLS、REALITY 等选项。手机通过相机扫码，桌面可选二维码图片。订阅默认 12 小时更新，可关闭，沿用 Hiddify 前台更新调度。
- 手机智能分流默认采用「国内外划分 + 去广告」，保留启用的局域网直连规则。详见[分流与日志](docs/routing.md)。全局代理下仅保留已启用的局域网直连规则，切换不删除自定义规则。区域规则实际效果取决于核心及规则集能否正常加载。
- 已调整主界面、主图标、系统显示名和应用标识，关闭上游自动更新入口并清空 Sentry DSN。平台原生核心和部分桌面服务保留上游名称，不建议与原版同时运行。勿将节点地址、订阅令牌、个人日志或签名密钥提交到仓库。

## 开发环境和验证

进入含 `pubspec.yaml` 的目录，使用 Flutter 3.38.5 自带的 Dart。首次构建需要访问 Flutter、pub.dev、GitHub 和平台依赖源。便携版无需安装 Android SDK。项目保留上游 Dart 包名 `hiddify` 与版本号，便于跟进依赖。无需单独更改 import。先执行以下命令生成本地化和数据模型。

```sh
python3 tool/prepare_routing.py
flutter pub get
dart run slang
dart run build_runner build --delete-conflicting-outputs
dart analyze lib test/linkrocket
flutter test test/linkrocket test/features/route_rules/builtin_rules_test.dart test/features/proxy/proxies_overview_notifier_test.dart
```

已执行静态分析及 Linkrocket 专项测试。测试涵盖 360×740、390×844、1080×820 三种视口、真实二维码图片解码、链接与表单校验、搜索、收藏、删除来源、明暗主题和原生核心的分流配置序列化。Android ARM64 的 Flutter AOT 发布代码和资源已编译。离线预览已在 Chromium 中打开并检查。

本次尚未验证 Android 真机启动、系统 VPN 授权、真实远端 VLESS 出口或第三方订阅商。macOS 桌面便携版已临时签名，尚未在真实 Mac 上验证。桌面便携版的共享逻辑已经过 Linux 本地 VLESS 回环测试。没有随包提供任何可用代理账户。开发构建请在自有测试设备上验证。

## 本地构建

下面各节均在完成上述公共步骤后执行。使用 `CHANNEL=prod` 让 Makefile 根据 `dependencies.properties` 下载对应版本的核心。源码包不包含预编译平台二进制文件、生成的 Dart 文件、个人证书或上游发布流水线。以下命令使用 GNU Make、curl 和 tar。

### Android

测试包标识为 `dev.linkrocket.client`，版本为 0.2.3（50918）。安装后在首页点「＋」，选择粘贴 VLESS 链接、手动输入、扫码或 HTTPS 订阅。选中节点，保留默认的「智能分流」，点击圆形连接按钮并确认系统 VPN 提示。测试时请核对出口地址，并在通知栏断开后再核对一次。开发密钥不随源码提供。如果换了签名，系统将拒绝覆盖安装。先保留自己的订阅或节点信息，再卸载旧测试版。

本次测试包已通过 Android 发布构建、签名校验、ZIP 完整性检查、14 套分流规则解压及条数校验、11 个 ARM64 原生库的 16 KB 对齐检查，以及启动项和 VPN 服务声明检查。二次构建的签名和校验值可能与本次不同。

| 项目 | 本次测试包 |
| --- | --- |
| APK | Linkrocket-0.2.3-Android-arm64.apk |
| 字节数 | 81,601,114 |
| SHA-256 | `9f3d9163af5d181b6434d616d53ef48a64225219e234844db2b4ccf71d5f43f5` |
| 签名 | APK Signature Scheme v2，Android Debug |
| 证书 SHA-256 | `8a48b4d1650cb0c0d8584d3c844fec5603ad07794b38eaa3f8ac668bb388b750` |

构建使用 Flutter 3.38.5、JDK 17、Gradle 8.13、Android Gradle Plugin 8.11.1、Kotlin 2.2.0、Android SDK 36、Build Tools 35.0.0、NDK 28.2.13676358 和 CMake 3.22.1。准备 Python 3.11+、curl 和 Android Command-line Tools，设置 `ANDROID_HOME`，并在本机审阅相应的 SDK 许可。测试构建使用本机的 Android 调试签名，需在未配置 `android/key.properties` 的工作副本中执行。脚本会下载并检查固定版本核心的 SHA-256，生成代码，运行测试，编译并检查 APK。

```sh
python tool/build_android.py --arm64-test
```

可直接检查已有的 ARM64 包。检测项目包括签名、启动入口、VPN 服务声明、原生库架构、ELF 对齐和许可资源。上述检查不能验证设备上的隧道和路由。

```sh
python tool/check_apk.py build/app/outputs/flutter-apk/app-release.apk
```

如需传统调试包，可以执行 `python tool/build_android.py`。只准备核心可用 `python tool/build_android.py --prepare-core`。正式分发需单独配置发布签名，不要将签名材料加入仓库。

### Windows x64

在 Windows 上安装包含 C++ 桌面开发工具的 Visual Studio，启用开发者模式。可用 Git Bash 和 GNU Make 执行。首次运行需保留整个 Release 目录及依赖库。

```sh
make CHANNEL=prod windows-libs
flutter build windows --release --target lib/main_prod.dart
```

如果未安装 Make，在 Windows PowerShell 中可用以下命令替代第一条准备命令。

```powershell
New-Item -ItemType Directory -Force -Path hiddify-core/bin | Out-Null
Invoke-WebRequest -Uri https://github.com/hiddify/hiddify-core/releases/download/v5.9.15/hiddify-lib-windows-amd64.tar.gz -OutFile core-windows.tar.gz
tar.exe -xzf core-windows.tar.gz -C hiddify-core/bin
```

### macOS 便携版

生成 UI 后，在项目根目录执行 `python3 portable/macos/package.py`。依赖、签名方式和测试边界见 [macOS 构建说明](portable/macos/README.md)。

### macOS 和 iOS 的 Flutter 原生工程

在 macOS 上准备 Xcode 和 CocoaPods。macOS 调试配置默认关闭 Network Extension。iOS 的无签名构建只用于编译检查。要验证完整隧道功能，在 Xcode 中为主程序与隧道扩展设置自己的开发团队、可用的 Bundle ID、App Group、Network Extension 和签名描述文件。项目中 `dev.linkrocket.client` 为占位标识，请同时核对 `ios/Base.xcconfig` 和 `macos/Runner/Configs/NetworkExtension.xcconfig`。

```sh
make CHANNEL=prod macos-libs
flutter build macos --debug --target lib/main_prod.dart
```

```sh
python3 tool/prepare_routing.py
make CHANNEL=prod ios-libs
(cd ios && pod install)
flutter build ios --release --no-codesign --target lib/main_prod.dart
```

### 可选的手动构建

[macOS 发布流程](.github/workflows/release-macos.yml) 在 linkrocket 分支更新 VERSION、RELEASE_NOTES.md 或手动运行时发布 Mac 包。

`.github/workflows/linkrocket.yml` 仅响应手动运行。它提供 Android 调试 APK、Windows 发布目录和 Apple 平台编译检查选项，未在远端运行。前两项会在运行后将测试文件留在所用仓库的 Actions 构建记录中 3 天。工作流不会发布商店版本或创建 GitHub Release。运行前请核对仓库访问权限、平台许可和构建环境。

### 重建交互演示

本地调试可以执行 `flutter run -d chrome --target lib/preview.dart`。重建单文件版请在 Linux 安装 Python 3、fontTools、Noto Sans CJK，并将 `FLUTTER_ROOT` 设为 Flutter 3.38.5 的 SDK 根目录。脚本读取 Debian 的字体文件路径。

```sh
flutter build web --release --no-web-resources-cdn --no-wasm-dry-run --target lib/preview.dart
python3 tool/package_preview.py
```

## 交付前的真机检查

1. 首次启动应显示空列表，点击圆形按钮可添加节点。使用自己的测试来源，检查错误输入能否撤销。
2. 允许系统 VPN 或代理权限后，核对实际出口和断开后的系统代理恢复。检查从睡眠恢复、网络切换和权限拒绝。
3. 导入两个带同名节点的不同订阅，切换后核对活动来源与实际出口。检查断网更新失败是否保留旧配置。
4. 分别验证局域网、区域直连和需要代理的目标，再从全局切回智能分流。规则集不可用时单独核查路由。
5. 验证收藏与主题在重启后保留，移除活动来源会停止原连接。

## 来源和许可

保留 [Hiddify App](https://github.com/hiddify/hiddify-app) 的 [本版本许可](LICENSE.md) 与 [原始许可链接](https://github.com/hiddify/hiddify-app/blob/v5.9.15/LICENSE.md)、[Hiddify Core 许可](hiddify-core/LICENSE.md) 以及各依赖的许可。Linkrocket 修改部分使用同一份应用许可。该版本许可正文前列有附加条款，涉及 GitHub 公开派生仓库、版本同步、通过 GitHub Actions 发布、署名、非商业用途和名称界面限制。准备向朋友分发前，请核对随包的完整原文并落实相应要求。

Hiddify Core 固定为 v5.9.15，构建脚本校验对应版本的预编译归档。circle_flags 固定为 19d83cba60de91143491a441b5076583bf1681a8。项目代码沿用上游许可。其他组件请参阅各自的许可文件。上游原始说明见 [README-upstream.md](README-upstream.md)。
