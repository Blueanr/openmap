# 择途 · OpenMap

择途是用 Flutter 和 Rust 开发的开源地图应用，支持 Android 10+ 和 iOS 15.5+。在 App 里填入自己的 **高德 Web 服务 Key** 或 **百度服务端 AK**，即可搜索地点、查看驾车路线并用手机定位。只配一家也可以，无需部署服务器。

**0.4.0+4 预览版** 使用 MapLibre GL 渲染 OpenFreeMap 的 OpenStreetMap 矢量底图。切换高德或百度会改变搜索、坐标转换和驾车规划的服务商，底图始终相同。路线匹配、转向提示与语音调度在本机执行。每次出发可单独选择是否在后台和锁屏时继续导航。

**实验性引导尚未完成真机道路验证。** 底图和路线来自不同数据源，可能有偏移、道路缺失或更新差异。手机定位也可能误判平行路、隧道和立交层级。请勿将本版本用作驾驶依据。

[接入与升级指南](docs/web-keys.md) · [原始需求](PRD.md) · [Bmap Android 实现分析](docs/bmap-analysis.md) · [Rust 接口](native/README.md) · [验收与扩展](docs/acceptance.md) · [许可](LICENSE)

以下为免密钥模式的虚构地图和模拟行程。

<p>
  <img src="docs/map.png" width="24%" alt="模拟地图首页">
  <img src="docs/plan.png" width="24%" alt="湖畔书店的三条模拟路线">
  <img src="docs/guide.png" width="24%" alt="模拟路口右转指令">
  <img src="docs/personalize.png" width="24%" alt="深色主题车标与语音设置">
</p>

## 接入高德和百度

1. 在[高德控制台](https://console.amap.com/dev/key/app)申请 Web 服务 Key，或在[百度控制台](https://lbsyun.baidu.com/apiconsole/key)申请服务端 AK。按需开通地点搜索、坐标转换和驾车规划。
2. 点「添加地图服务」或打开「设置 → 地图服务」。选中平台，输入或粘贴个人密钥。请勿输入 SK、签名私钥或管理密码。
3. 阅读数据用途，确认已获准使用相应服务和第三方底图后点「检测服务」。检测用北京公开地标测试三个 Web 接口，不读取设备位置，可能消耗配额。核对结果后启用。

**旧版升级**　已保存个人密钥的用户在原平台点「重新确认」，阅读底图说明，留空密钥即可重新检测。0.1 的连接令牌不能用作地图密钥。详见[升级步骤与排错](docs/web-keys.md)。

## 看地图与导航

1. 地图首页先展示北京示例区域。点搜索框，用普通键盘输入城市和地点，或长按地图选择目的地。可拖动、双指缩放、切换明暗主题。
2. 点定位键并允许系统精确定位，即可跟随当前位置。拖动后再点定位键可恢复跟随。离开地图浏览页或切后台会停止普通定位。
3. 选择目的地后，点「从我的位置出发」取一次定位并规划路线，或手选起点预览。选择方案可查看路线全览和分步指引。正式出发时会根据当前定位重新计算手选起点的路线。
4. 点「开始导航」，按需勾选或取消「后台与锁屏导航」，再点「同意并开始」。等到界面显示「锁屏引导已开启」再切后台或锁屏。仅前台模式下离开应用会暂停导航。导航中可以静音、查看全览、恢复跟随或主动结束。

Android 使用带导航通知的定位前台服务，可从通知返回或结束导航。拒绝通知时本次仅支持前台。iOS 使用 Core Location 和后台音频模式，启用后显示系统定位指示。两端都依赖系统调度、网络和可用配额。强制关闭应用后须重新出发。

**费用与功能限制**　定位期间每秒最多发起一次坐标转换，开启后台导航后仍会消耗配额、流量和电量。当前版本不提供车道级引导、实时交通事件或真实道路离线导航。请先核对[服务许可、网络限制和数据流](docs/web-keys.md)。

## 先体验

选择「先体验」，搜索「湖畔书店」，点「去这里」查看路线。点击路线卡片切换方案，点击起点可改用手选位置。在首页长按地图也可以选点。

点「开始导航」并确认后，左上方的「模拟导航」菜单可以触发偏航、偏航后断网、定位变弱或暂停。行程默认加速 20 倍，接近转弯或终点时降至 5 倍。切到后台会暂停，返回后可手动恢复。结束需要确认，主动结束不会触发到达语。

在「设置 → 导航个性化」中可以导入车标、裁剪、旋转、预览右转、选用设备离线中文音色，或给出发和到达各加一条自录提示。设备没有可用中文语音时仍有图文引导。

| 能力 | 免密钥模拟 | 在线模式 |
| --- | --- | --- |
| 地图 | 自绘虚构路网，支持拖动、缩放、长按 | 原生 MapLibre GL 渲染矢量地图，路线、车辆和目的地分层更新 |
| 搜索 | 澜城 25 个示例地点 | 按城市和关键词检索，可手输本服务坐标 |
| 规划 | 最多三条模拟路线 | 按上游结果展示距离、耗时、分步说明和可用费用 |
| 导航 | 前台模拟、偏航重算、静音和到达 | 本机匹配完整路段、偏航重算、个性车标和本地播报，可选后台导航 |
| 数据 | 不请求定位，不调用地图服务 | 手机分别连接所选平台与 OpenFreeMap，平台密钥只发给对应平台 |

## 从源码构建

本地验证使用 Flutter 3.47.5、Dart 3.13.4、Rust stable、Android SDK 36 和 NDK 28.2.13676358。先安装对应平台的 Flutter 工具链、Rust 和 rustup。以下命令从仓库根目录执行。首次下载依赖需要网络。

### Android

MapLibre 插件的 Android 源码需要 Java 21。建议使用 JDK 21，运行 `flutter doctor -v` 核对 Flutter 实际使用的 JDK。在 SDK Manager 安装指定 NDK，非默认路径可设置 `ANDROID_HOME` 和 `ANDROID_NDK_HOME`。

```powershell
flutter pub get
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
dart run tool/build_native.dart android
flutter build apk --release
```

默认构建支持填写个人密钥和免密钥模拟。如需仅含演示入口的版本，使用以下命令。

```powershell
flutter build apk --release --dart-define=OPENMAP_WEB=false
```

输出在 `build/app/outputs/flutter-apk/app-release.apk`。两种构建使用同一包名，输出文件会相互覆盖。当前 Gradle 使用本机调试证书签名，适用于本地安装测试。正式分发前需配置自己的发布签名，并重新核对授权。调试运行可把 `flutter build apk --release` 换为 `flutter run`。

### iOS

需要 macOS、Xcode 和 CocoaPods，最低部署版本为 iOS 15.5。构建脚本将设备静态库和模拟器通用静态库放入 `ios/Rust/`，由 [Rust.xcconfig](ios/Flutter/Rust.xcconfig) 链接。

```sh
flutter pub get
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
dart run tool/build_native.dart ios
flutter build ios --no-codesign
```

安装到真机时打开 `ios/Runner.xcworkspace` 配置 Team、Bundle ID 并签名。测试锁屏导航时核对 Background Modes 中的位置更新和音频选项。更改 Rust 代码后，重新运行目标平台的 `build_native.dart` 命令再构建应用。

## 测试

```powershell
flutter pub get
dart run tool/build_native.dart host
cargo test --locked --manifest-path native/Cargo.toml
cargo clippy --locked --manifest-path native/Cargo.toml --all-targets -- -D warnings
flutter analyze --no-pub
flutter test --no-pub
```

测试不需要平台密钥。界面测试直接加载主机 Rust 库，使用本地模拟响应代替平台接口。公开仓库的[构建任务](.github/workflows/check.yml)包括上述检查、Android 测试包和 iOS 无签名构建。真机、账户权限和发布条件见[验收清单](docs/acceptance.md)。

## 隐私与许可证

- 无需注册择途账号。应用不持久化关键词、搜索结果、路线和轨迹。启用后的密钥通过 Android Keystore 保护的加密存储或 iOS Keychain 保存，设置列表仅显示末四位。
- [MapLibre](https://maplibre.org/) 按视野从 [OpenFreeMap](https://openfreemap.org/) 加载矢量瓦片和字体。服务方可看到网络地址和请求的地图区域。底图使用 [OpenMapTiles](https://openmaptiles.org/) 和 [© OpenStreetMap 贡献者的数据](https://www.openstreetmap.org/copyright)，适用相应署名和 ODbL 数据许可要求。
- 导入素材存放在设备的私有目录，图片经裁剪重新编码。手机端可在设置中清除素材、偏好和密钥。平台上的凭据需到对应控制台撤销。
- 自有源码按 [Apache-2.0](LICENSE) 开放。Flutter 插件、Rust 依赖、平台 API 和用户自行导入的素材遵循各自许可。第三方底图叠加、路线引导、坐标处理及公开发布的授权尚未核实。启用前请查看[接入指南](docs/web-keys.md)中的许可说明。
