# Linkrocket 0.2.13 · macOS 测试版

最低系统版本为 macOS 14，应用 ID 为 `dev.linkrocket.portable`。请先阅读 [安装和使用说明](使用说明.txt)。

## 更新并重启

使用 0.2.7 或更早版本时，先断开并退出，从[最新发布页](https://github.com/znlnet/Linkrocket/releases/latest)下载与芯片匹配的 0.2.8 或更高版本。旧解压器不支持框架中的符号链接，所以首次需要手动解压并替换一次。请将应用安装到当前用户可写的应用程序目录。

1. 在设置、应用菜单或火箭菜单选择「检查更新」。应用按需启动 [Sparkle 2](https://sparkle-project.org/)，检查对应芯片的更新列表。启动应用时不检查版本。
2. 只有在签名、应用标识和版本检查通过，并且下载地址与仓库、版本及 CPU 匹配时，才会提示「更新并重启」。取消不会下载安装包。下载后使用内置的 Ed25519 公钥在解压前校验签名。
3. 若代理正切换或未能恢复系统设置，取消安装。否则自动退出并由 Sparkle 安装和重启。节点、订阅与策略独立存储，重启后保持断开。系统可能要求网络设置或应用目录的授权。
4. 测试版使用项目自行签发的代码签名证书，未经 Apple 公证。签名连续性无法保证每台 Mac 都放行。应用不会关闭系统安全防护或要求用户信任自签根证书。

每次检查从 GitHub 开始。更新列表与安装包分别处理网络重试，依次使用 `ghproxy.net` 和 `ghfast.top`。镜像只提供相同文件，签名列表内的地址仍必须是本仓库的官方发布地址。网络重试只复用对完全相同条目的确认。详见[更新隐私说明](../../docs/privacy.md)。

## 维护者发布流程

[发布工作流](../../.github/workflows/release-macos.yml) 仅在 znlnet/Linkrocket 的 linkrocket 分支执行。首次发布前由仓库管理员在可信 Mac 上执行 `openssl rand -hex 32 | pbcopy`，把剪贴板内容安全备份到密码管理器，保存到 [Actions 的仓库密钥](https://github.com/znlnet/Linkrocket/settings/secrets/actions) `LINKROCKET_RELEASE_SEED`，然后清空剪贴板。每个项目使用独立、随机的密钥。请勿提交、发送或定期更换该值。仅维护者需要这一步。

- 推送递增的 [VERSION](VERSION) 和[发布说明](RELEASE_NOTES.md)，或从 [Actions](https://github.com/znlnet/Linkrocket/actions/workflows/release-macos.yml) 手动执行。已有标签不会被覆盖。未配置密钥时会试打包、丢弃试签输出并停止发布。设置后可重新运行失败的任务，若中间产物已过期则重新运行整个工作流。
- Linux 生成离线 Flutter 界面、运行测试并交叉构建两套基础包。手动执行可选择 macos-15 原生构建基础包。基础包仅用于构建，未包含 Sparkle。正式发布仅使用 Mac 运行器完成的最终安装包。
- Mac 运行器检查固定版本 Sparkle 的 SHA-256，使用临时密钥和仅监听本机的服务器做两次连续升级测试。正式签名步骤从同一个保密种子按不同用途派生代码签名密钥和 Ed25519 更新签名密钥。签名身份放在临时钥匙串，用完删除。对比上次发布的 `linkrocket-trust.json`，密钥变化时停止。此文件仅含证书指纹和更新公钥。种子遗失需另行迁移，不能静默更换。
- 对每个架构编译窗口、嵌入 Sparkle、签名并重新解压校验。分别生成两个签名的 `appcast-*.xml` 和 ZIP。发布任务复核 SHA-256 和分支头，再以当前提交创建正式版本。请勿将无关发布标记为 latest，客户端通过 latest 获取更新列表。
- [发布后检查](../../.github/workflows/verify-macos.yml) 下载并核对 GitHub 摘要、框架签名、证书指纹、更新公钥和 CPU，单独记录 Gatekeeper 评估。用匹配运行器的解析器和转发器进行本地回环测试。隔离测试无法代替用户 Mac 上的首次安装和系统授权验证。

## 0.2.6 连接诊断

- 快速测试不依赖系统代理。菜单「检测当前节点」在用户确认后启动临时 Xray 实例，只配置一个 VLESS 出站，无直连出站，使用随机回环端口。先检查节点 TCP，再通过 HTTP CONNECT 访问固定的 Apple HTTPS 测试页。检查目标证书，不跟随跳转，只返回传输类型、状态码、时间或固定错误提示。并行切换节点时丢弃过时的结果。未取得有效响应时不会用直连结果冒充成功。测试不会修改当前策略与访问记录。
- 域名和 IP 的处理见 [导入器](../profile.go)。仅当 WS + TLS 链接缺少明确的 SNI 时，使用合法的域名 Host 作为 TLS 名称，识别 serverName 别名。保留显式 sni、TLS 验证及原路径。已有节点需要更新订阅或重新导入。没有从旧的出站 JSON 猜测用户原始的安全设置。
- 已保存节点及策略组中的 WebSocket + TLS 出站在运行时使用 HTTP/1.1。若初次检测返回 D5、D8 或 D9，且 WS 路径中有单个合法的正数 ed 参数，经过确认的检测可以在同一节点上移除该参数再试一次。只有 HTTPS 验证成功才在该节点上记住普通握手偏好。原始配置保留，订阅更改节点参数时重置偏好。
- 「仅用代理浏览器」记住关闭自动设置系统代理的偏好。独立浏览器改用 SOCKS5 和 TCP，避免与旧版 HTTP 代理浏览器进程共用参数。正常系统模式会复查生效的 HTTP 和 HTTPS 端点。
- 「暂停时保留系统代理」默认开启，只在应用已接管并核实系统代理时生效。可在连接前或连接时取消勾选，偏好会保留。显式暂停时源自浏览器的请求通过本机直连服务转发，真实出口可见。此时程序不使用节点、分流或连接日志。恢复时切回所选节点。点「完全断开并还原」会先还原系统设置，再释放本机端口。取消还原授权时请留意当前状态。故障退出、配置移除和正常退出不会自动开启此模式。系统授权仍由 macOS 控制，程序不保存密码，未安装常驻特权服务。

## 组成

- `Linkrocket.m` 提供 AppKit 主窗口和菜单，用系统 WKWebView 的临时数据存储运行 Flutter Web。入口来自 `lib/portable.dart`。UI、字体和渲染资源均随包提供。主窗口只加载当前控制程序的本机地址。
- `os_darwin.go` 对接用户目录、单实例文件锁、浏览器启动及窗口生命周期。配置通过 AES-GCM 存储。每次安装使用独立的本地随机密钥，保存在当前用户的私有目录。窗口的生命周期独立于 WebKit 前后台定时器。
- `Helpers/parser` 从本项目所含 Hiddify 启动器源码编译，通过相对路径加载 `Frameworks/hiddify-core.dylib`，只将 VLESS 链接转换为出站参数。TCP 和 UDP 可在应用代理设置中独立切换，旧配置默认只开启 TCP。连接入口为 127.0.0.1:17890。UDP 需要支持 SOCKS5 UDP ASSOCIATE 的应用和节点，协商时使用 TCP 控制连接，数据发往 Xray 返回的本地 UDP 端口。仅开启 UDP 时不接管系统网页代理，关闭最后一项会停止代理。暂停直连只保留 TCP。流量计数仅包含由控制器转发的 TCP 数据。
- 主窗口不要求安装其他浏览器。可选的「打开代理浏览器」只对专用的 Chrome、Edge、Brave、Chromium 用户目录生效。默认使用 SystemConfiguration 配置当前服务的网页代理，不安装 VPN 扩展。已有代理或 PAC 时保留原设置。项目根目录的 `macos/` 仍保留独立的 Flutter 原生工程。

## 分流与日志

点首页模式开关下方的规则卡片或从「日志与策略」进入「分流策略」，可比较 14 套 Johnshall 离线分流方案。选择后点「保存策略」生效。默认采用国内外划分加去广告，可叠加 200 条自定义域名、IP 和 CIDR 规则。服务策略组可选固定节点、当前节点或直连。智能模式优先匹配原有域名规则，再匹配 IP。可选「增强分流」在这些规则之后、默认出口之前检查 Loyalsoldier 的国内和 GFW 清单，不额外拦截广告。全局模式旁路策略。Xray 的路由次序与上游 no-resolve 行为并不完全等同。详见 [规则说明](../../docs/routing.md)。

连接日志按实际出站标签区分直连、指定节点与拦截，默认关闭。地址显示及复制从受保护的控制接口按需读取。请同时阅读 [隐私说明](../../docs/privacy.md)。

## 窗口和图标

AppKit 接收本地主页面的收起或展开请求。收起时保留窗口的左边缘和高度，宽度变为 420 点。展开时恢复上次宽度，并根据当前显示器的可用区域调整位置。全屏时仅切换应用内面板。桌面图标使用项目原有的火箭图案，四边各留约 10% 透明空间。菜单栏图标仍是独立的模板图标。

## 菜单栏与升级

点击关闭或按 ⌘W 后窗口隐藏，代理继续运行。停止时显示空心火箭，运行时显示实心火箭与动态尾焰，暂停时显示无尾焰的静止实心火箭。双击图标显示主窗口，单击或右键打开菜单。开启减弱动态效果后图标保持静止。菜单通过匿名管道直接控制本机服务，不依赖 WebKit 前台计时器。切换节点的子菜单只使用显示名称和临时选择编号，每 30 项分一组。菜单和主窗口共用同一份选择。切换会重启正在运行的代理，当前连接可能中断。停止状态切换只保存设置。应用以菜单栏模式运行，不显示程序坞图标。点「显示主窗口」可恢复窗口。选择「退出 Linkrocket」或按 ⌘Q 会停止本机服务。

新版的私有目录为 `~/Library/Application Support/Linkrocket/Portable/Local/`，权限为 0700。配置文件 `profiles.dat` 和随机密钥 `profile.key` 权限均为 0600。同一用户下能读取两个文件的程序也能解密配置。请保护整个目录，备份时一起保存两者。检测到配置存在但缺少密钥时，不生成替代密钥。

旧版文件保留在上一级目录。可直接重新添加订阅，或在菜单栏选择「从旧版恢复配置…」。只有在确认恢复后才调用钥匙串读取旧密钥，系统可能提示授权。成功后旧节点会合并到本机配置，已有来源以 ID 或相同订阅地址去重。旧文件与钥匙串条目均不删除。

## 在 Mac 上本地构建

使用 Python 3.11+、Go 1.25 及 Xcode 命令行工具。从源码包内含 `pubspec.yaml` 的目录执行以下命令。脚本下载三个上游核心归档及 rules.lock.json 对应的离线分流源文件并核对 SHA-256。请先按上级 README 中的 Linux 构建流程生成 `portable/ui.html`，并在 Flutter 依赖安装后运行 `dart run tool/macos_icon.dart` 生成 `portable/Linkrocket.icns`。这两个构建文件均不提交到 Git。

```sh
python3 portable/macos/package.py
codesign --verify --strict --deep --verbose=2 build/linkrocket-mac/Linkrocket.app
lipo -archs build/linkrocket-mac/Linkrocket.app/Contents/MacOS/Linkrocket
```

脚本在 Mac 上使用本机 Xcode 头文件和 clang，并通过系统 codesign 临时签名。输出目录为 `build/linkrocket-mac/`。再次构建可用 `--out` 指定新的空目录。该命令只构建未接入签名更新的基础包。重新构建的签名和 ZIP 摘要会变化。

如需在本机制作磁盘映像，可以在成功构建和验签后执行以下命令。它只包含应用、使用说明和「应用程序」快捷方式。

```sh
set -eu
stage="$(mktemp -d)"
ditto build/linkrocket-mac/Linkrocket.app "$stage/Linkrocket.app"
cp portable/macos/使用说明.txt "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -format UDZO -volname Linkrocket -srcfolder "$stage" build/linkrocket-mac/Linkrocket.dmg
hdiutil verify build/linkrocket-mac/Linkrocket.dmg
```

## 本次交叉构建与检查

本次内部包在 Linux 上由 Go 1.25.14、Zig 0.13.0、rcodesign 0.29.0 和 Python 3.12 生成。通过 Zig 的 Darwin C 工具链与少量系统框架声明构建窗口和解析器。应用从系统加载 AppKit、WebKit 和 Security 等框架。将 `go`、`zig`、`rcodesign`、`curl` 加入 PATH 即可在 Linux 上复现。请勿使用 Python 的优化模式运行检查。

```sh
python3 portable/macos/package.py
python3 portable/macos/check_package.py build/linkrocket-mac/Linkrocket-0.2.13-macOS-Universal.zip
```

本次 Apple 芯片 ZIP 中的主程序、控制程序、解析器、Xray 和 Hiddify Core 均检查了可执行权限、Mach-O 签名代码页、嵌套代码及资源摘要。共享逻辑在 Linux 上执行测试，含并发检测、HTTP 与 SOCKS5 经本地 VLESS 的回环转发、导入、来源限制、订阅更新失败和配置加密读写。回环测试用的端点是本地测试程序。

**基础包签名限制**　本地基础包使用 ad hoc 临时签名，未使用 Apple Developer ID，也未公证。rcodesign verify 对临时签名报告缺少 CMS 内容。随包脚本只检查摘要、程序结构和资源，不能确认 Apple 系统信任。Mac 上可使用下面的系统命令分别检查签名和启动策略。若系统阻止打开，请保留提示，不要关闭系统防护。

```sh
codesign --verify --strict --deep --verbose=2 /Applications/Linkrocket.app
spctl --assess --type execute --verbose=4 /Applications/Linkrocket.app
```

## 真机检查

1. 确认启动、窗口缩放、深浅主题、键盘粘贴及二维码图片导入。新装及升级后确认启动不触发钥匙串提示。验证可手动恢复，取消后仍能重新导入订阅。
2. 用自有测试节点验证实际出口、智能分流和断开后的恢复。将主窗口最小化，再恢复检查状态。
3. 确认系统代理已生效，主窗口和菜单各暂停、恢复一次。确认状态在「系统代理已启动」和「已暂停 · 直连」间切换，系统网页代理保持指向本机。检查「完全断开并还原」能恢复原设置并释放端口。重新连接后关闭主窗口，确认菜单栏仍可操作、本地代理持续运行。从菜单切换两次节点和代理模式，点菜单栏「显示主窗口」恢复窗口并核对选中项，再按 ⌘Q，确认进程退出、本地端口释放。

```sh
lsof -nP -iTCP:17890 -sTCP:LISTEN
```

真机启动、Apple 系统验签、系统代理授权与恢复、钥匙串授权和真实代理出口尚未验证。公开分发前请阅读项目根目录的许可说明。

## 按芯片拆包

以下命令从完整的双架构测试包生成两个独立压缩包。输入文件保持不变。脚本提取所有程序和动态库中对应的 CPU 代码，保留共用资源，再逐个重新临时签名。Mac 端用 codesign 检查，Linux 端按本项目脚本核对代码页和资源摘要。

```sh
python3 portable/macos/split.py build/linkrocket-mac/Linkrocket-0.2.13-macOS-Universal.zip --out build/mac-split
```

如只需要一个架构，可在末尾添加 `--arch arm64` 或 `--arch x86_64`。本地测试包不执行自动发布。
