# Linkrocket 编译与发布

[返回首页](../README.md) · [Mac 便携版](#mac-便携版) · [Windows](#windows) · [Linux](#linux) · [Android](#android) · [Apple 原生工程](#apple-原生工程) · [GitHub Actions](#github-actions)

## 获取源码

使用 Flutter 3.38.5 自带的 Dart、Python 3.11 以上版本和 curl。首次构建需要访问 GitHub、pub.dev 和相关平台的依赖源。以下命令从包含 `pubspec.yaml` 的仓库根目录执行。

```sh
git clone --branch linkrocket https://github.com/znlnet/Linkrocket.git
cd Linkrocket
git submodule update --init hiddify-core third_party/circle_flags
flutter pub get
```

两个子模块分别提供 Hiddify Core v5.9.15 启动器源码和固定版本的 circle_flags。请保留仓库锁定的版本。个人配置、密钥、安装包和生成文件不随源码提交。

## 桌面便携版的离线界面

Mac 和 Windows 便携版共用 `lib/portable.dart`。先在 Linux 上生成内嵌页面。准备 Go 1.25、`fonts-noto-cjk` 和 Python 虚拟环境，在环境中安装 `fonttools==4.61.1`。将 `FLUTTER_ROOT` 指向 Flutter SDK 根目录。脚本使用 Debian 和 Ubuntu 的 Noto 字体路径。

```sh
flutter test --no-pub test/linkrocket/desktop_test.dart
flutter build web --no-pub --release --no-web-resources-cdn --no-wasm-dry-run --target lib/portable.dart
python3 tool/package_portable.py
```

输出为 `portable/ui.html`。在其他机器打包时，将该文件放到相同的相对路径。仅生成离线界面无需运行原生工程的代码生成步骤。

## Mac 便携版

发布包使用系统 WebKit 和系统网页代理。在上一步的 Flutter 环境生成图标，再将 `portable/Linkrocket.icns` 和 `portable/ui.html` 一起交给打包环境。

```sh
dart run tool/macos_icon.dart
```

在装有 Xcode 命令行工具、Python 3.11+ 和 Go 1.25 的 Mac 上执行以下命令。

```sh
python3 portable/macos/package.py
codesign --verify --strict --deep --verbose=2 build/linkrocket-mac/Linkrocket.app
lipo -archs build/linkrocket-mac/Linkrocket.app/Contents/MacOS/Linkrocket
```

离线分流规则从 jsDelivr 获取，下载失败或 SHA-256 不符时改试 GitHub 原始文件。两者都不符合 [锁定的摘要](../portable/macos/rules.lock.json) 时终止构建。手机端同样使用这批输入。

基础包保存在 `build/linkrocket-mac/`，使用临时签名。脚本检查核心与规则归档的 SHA-256。Linux 交叉构建、双架构拆包、Sparkle 签名和安装验证详见 [Mac 打包说明](../portable/macos/README.md)。向用户分发时使用下方的 GitHub Actions 发布流程。

## Windows

**便携版**完成离线界面后，按 [Windows 便携版构建与测试](../portable/README.md)生成图标资源并运行 `python3 portable/package.py`。输出在 `build/linkrocket-portable/`。

**Flutter 原生版**需在 Windows 上安装 Visual Studio 的 C++ 桌面开发组件并启用开发者模式。完成下方的原生代码生成后，在 Git Bash 中使用 GNU Make 执行。

```sh
make CHANNEL=prod windows-libs
flutter build windows --release --target lib/main_prod.dart
```

保留整个 `build/windows/x64/runner/Release/` 目录。没有 GNU Make 时，可在 PowerShell 中用下面三条命令替代 `make` 步骤。

```powershell
New-Item -ItemType Directory -Force -Path hiddify-core/bin | Out-Null
Invoke-WebRequest -Uri https://github.com/hiddify/hiddify-core/releases/download/v5.9.15/hiddify-lib-windows-amd64.tar.gz -OutFile core-windows.tar.gz
tar.exe -xzf core-windows.tar.gz -C hiddify-core/bin
```

## Linux

在 Ubuntu 24.04 x64 上准备 Flutter 的 Linux 桌面工具链、GTK 3、Ayatana AppIndicator 和 libcurl 开发包。先完成下方的原生代码生成，再构建并在图形桌面中启动。

```sh
make CHANNEL=prod linux-amd64-libs
flutter build linux --release --target lib/main_prod.dart
build/linux/x64/release/bundle/hiddify
```

窗口标题为 Linkrocket。复制程序时保留整个 `bundle` 目录和可执行权限。`portable/os_linux.go` 仅供控制器测试，使用虚构配置。

## 原生代码生成

原生工程入口为 `lib/main_prod.dart`。在 Windows、Linux、macOS 或 iOS 原生构建之前生成规则、翻译和 Dart 代码。Android 脚本已包含这些步骤。

```sh
python3 tool/prepare_routing.py
flutter pub get
dart run slang
dart run build_runner build --delete-conflicting-outputs
```

## Android

准备 JDK 17、Android SDK 36、Build Tools 35.0.0、NDK 28.2.13676358 和 CMake 3.22.1。配置 `ANDROID_HOME` 并在本机确认需要的 SDK 许可。项目使用 Gradle 8.13、Android Gradle Plugin 8.11.1 和 Kotlin 2.2.0。

```sh
python3 tool/build_android.py --arm64-test
python3 tool/check_apk.py build/app/outputs/flutter-apk/app-release.apk
```

脚本校验核心归档，运行专项测试，生成使用本机调试签名的 ARM64 测试包。使用未配置 `android/key.properties` 的工作副本。`--prepare-core` 只准备核心，省略参数可构建调试 APK。检查包含签名、VPN 服务声明、架构、ELF 对齐和许可资源。真机授权与流量分流需要另外验证。

## Apple 原生工程

在 Mac 上准备 Xcode、CocoaPods，并完成原生代码生成。macOS 调试配置默认关闭 Network Extension。

```sh
make CHANNEL=prod macos-libs
flutter build macos --debug --target lib/main_prod.dart
```

iOS 工程使用 `Runner/AppIcon.icon`，请选择 Xcode 26。以下命令分别构建未签名的设备版和可在模拟器中运行的调试版。

```sh
make CHANNEL=prod ios-libs
(cd ios && pod install)
flutter build ios --release --no-codesign --target lib/main_prod.dart
flutter build ios --simulator --debug --target lib/main_prod.dart
```

实机测试隧道时，需要为主程序和扩展配置开发团队、Bundle ID、App Group、Network Extension 与签名描述文件。核对 [iOS 配置](../ios/Base.xcconfig) 和 [Mac 扩展配置](../macos/Runner/Configs/NetworkExtension.xcconfig) 中的占位标识。

## 测试与交互预览

完成原生代码生成后，可以执行专项测试。

```sh
dart analyze lib/features/linkrocket lib/portable.dart lib/features/home/widget/home_page.dart lib/preview.dart test/linkrocket
flutter test test/linkrocket test/features/route_rules/builtin_rules_test.dart test/features/proxy/proxies_overview_notifier_test.dart
```

桌面控制器测试需要生成的 `portable/ui.html`、空闲的 17890 端口和本机核心。将 `LINKROCKET_ENGINE`、`LINKROCKET_PARSER` 设为 Xray 和 Hiddify 启动器的绝对路径，`LINKROCKET_ASSETS` 指向规则数据目录，`LINKROCKET_PRESET` 指向 `routing.json`。Linux 测试目录只使用虚构节点。

```sh
(cd portable && go vet ./... && go test -race -count=1 -timeout=180s ./...)
```

用 `flutter run -d chrome --target lib/preview.dart` 查看模拟界面。预览只用会话内的示例数据。生成单文件演示时，沿用离线界面的 Linux 字体环境。

```sh
flutter build web --release --no-web-resources-cdn --no-wasm-dry-run --target lib/preview.dart
python3 tool/package_preview.py
```

## GitHub Actions

| 流程 | 触发方式与结果 |
| --- | --- |
| [多平台发布](../.github/workflows/release-macos.yml) | 在 `linkrocket` 分支递增 [VERSION](../portable/macos/VERSION) 并更新[发布说明](../portable/macos/RELEASE_NOTES.md)，也可手动运行。同时更新 pubspec.yaml 和 iOS 工程的版本及构建号。流程在同一提交上生成各平台包，待校验、Mac 签名与更新检查完成后创建同一个 Release。 |
| [Mac 网络测试](../.github/workflows/desktop-network.yml) | 用临时应用和本机回环验证来源识别、直连测速、VLESS 转发与规则优先级。 |
| [跨平台测试构建](../.github/workflows/linkrocket.yml) | 手动选择 Android、Windows、Linux、macOS 或 iOS。除 macOS 编译检查外，构建产物保留 3 天。Android 为测试签名，iOS 设备构建未签名。 |

发布前请按 [Mac 维护说明](../portable/macos/README.md)配置仓库密钥。不要提交私钥、节点、订阅地址或个人日志。

真机检查覆盖首次导入、同名节点切换、订阅更新失败后保留旧配置、联网与睡眠恢复、系统授权拒绝、局域网直连、广告拦截及退出还原。最后重启确认收藏、主题与应用列表保留。
