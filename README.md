# 择途 · OpenMap

一个用 Flutter 和 Rust 开发的开源地图应用，面向 Android 10+ 和 iOS 15+。在 App 里填入自己申请的 **高德 Web 服务 Key** 或 **百度服务端 AK**，即可查看地图、搜索地点、实时定位并沿驾车路线获得前台引导。手机直连所选平台，无需部署服务器。

**0.3.0 预览版，导航功能处于实验阶段。** 应用在手机上将系统定位与平台返回的完整分段路线匹配，按进度更新距离、车标和语音。尚未完成真机道路验证，可能误判并行路、隧道或立交层级，请勿将此版本用作驾驶依据。切后台或锁屏会暂停引导。

以下为免密钥模式的虚构地图和模拟行程。

<p>
  <img src="docs/map.png" width="24%" alt="模拟地图首页">
  <img src="docs/plan.png" width="24%" alt="湖畔书店的三条模拟路线">
  <img src="docs/guide.png" width="24%" alt="模拟路口右转指令">
  <img src="docs/personalize.png" width="24%" alt="深色主题车标与语音设置">
</p>

[高德与百度接入指南](docs/web-keys.md) · [原始需求](PRD.md) · [Rust 接口](native/README.md) · [验收与扩展](docs/acceptance.md) · [许可](LICENSE)

## 接入高德和百度

1. 在[高德控制台](https://console.amap.com/dev/key/app)申请 Web 服务 Key，或在[百度控制台](https://lbsyun.baidu.com/apiconsole/key)申请服务端 AK。只用一家也可以。每人使用自己的凭据和配额。
2. 首次打开点「添加地图服务」，或进入「设置 → 地图服务」。选择平台，填入该平台的一个密钥。不要输入 SK、签名私钥或管理密码。
3. 确认使用权限和数据用途后点「检测服务」。应用会使用北京公开地标测试三个接口，可能消耗配额。检查结果后点「启用服务」或「仅启用可用功能」。
4. 使用实时定位和导航还需开通所选平台的坐标转换接口。首次主动定位时 App 会单独说明数据用途并请求系统精确位置权限。

## 看地图与导航

1. 地图首页默认展示北京示例区域。点顶部搜索框或「路线」输入城市和地点，也可以直接长按地图选目的地。轻触顶栏图源可切换已配置的服务，左侧菜单可进入设置。
2. 点左下角定位键开始实时跟随。拖动后可点定位键回到当前位置，点停止键结束定位。浏览地图时仅在当前页面跟踪。
3. 选择目的地后，点「从我的位置出发」获取一次定位并规划路线，或点「去这里」手选起点。查看路线方案、分步指引和大图。
4. 选择可导航路线，点「开始导航」并确认。若预览时手选了起点，应用会按设备的实时位置重新规划。导航中可以静音、查看全览或恢复跟随，结束时停止定位和语音。

地图由官方静态图接口按当前视野生成。车标随定位单独移动，跟随状态下按位移和时间刷新底图。每次有效定位需要请求所选平台进行坐标转换，最多每秒一次。使用前请查看接口配额和计费。此版本无后台定位、车道级引导、实时交通事件或离线导航。详见[接口、精度与限制](docs/web-keys.md)。

**使用前请核对**平台许可、费用、手机网络的出口 IP 和接口权限。要求额外数字签名或 SN 的配置无法仅凭一个 Key 使用。详见[密钥说明与排错](docs/web-keys.md)。0.1 版用户升级后需重新填写平台密钥。

## 先体验

选择「先体验」，搜索「湖畔书店」，点「去这里」查看路线。点击路线卡片切换方案，点击起点可改用手选位置。在首页长按地图也可以选点。

点「开始导航」并确认后，左上方的「模拟导航」菜单可以触发偏航、偏航后断网、定位变弱或暂停。行程默认加速 20 倍，接近转弯或终点时降至 5 倍。切到后台会暂停，返回后可手动恢复。结束需要确认，主动结束不会触发到达语。

在「设置 → 导航个性化」中可以导入车标、裁剪、旋转、预览右转、选用设备离线中文音色，或给出发和到达各加一条自录提示。设备没有可用中文语音时仍有图文引导。

| 能力 | 独立模拟模式 | Web 服务直连模式 |
| --- | --- | --- |
| 地图 | 自绘虚构路网，支持拖动、缩放、长按 | 官方地图整图刷新，支持拖动、双指缩放、长按选点和位置跟随 |
| 搜索 | 澜城 25 个示例地点 | 按城市和关键词检索，可手输本服务坐标 |
| 规划 | 最多三条模拟路线 | 按上游结果展示距离、耗时、分步说明和可用费用 |
| 导航 | 前台模拟、偏航重算、静音和到达 | 前台 GPS 跟随、本机计算路线进度、偏航重算、个性车标和本地播报 |
| 数据 | 不请求定位，不调用平台 | HTTPS 直连所选平台，定位需另行确认，无自动换源 |

## 从源码构建

本地验证使用 Flutter 3.47.5、Dart 3.13.4、Rust stable、Android SDK 36 和 NDK 28.2.13676358。先安装对应平台的 Flutter 工具链、Rust 和 rustup。以下命令从仓库根目录执行。首次下载依赖需要网络。

### Android

使用 JDK 17 或兼容的 Android Studio 工具链。在 SDK Manager 安装指定 NDK，非默认路径可设置 `ANDROID_HOME` 和 `ANDROID_NDK_HOME`。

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

需要 macOS、Xcode、CocoaPods 和对应的开发签名。构建脚本将设备静态库和模拟器通用静态库放入 `ios/Rust/`，由 [Rust.xcconfig](ios/Flutter/Rust.xcconfig) 链接。

```sh
flutter pub get
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
dart run tool/build_native.dart ios
flutter build ios --no-codesign
```

安装到真机时打开 `ios/Runner.xcworkspace` 配置 Team、Bundle ID 并签名。更改 Rust 代码后，重新运行目标平台的 `build_native.dart` 命令再构建应用。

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
- 导入素材存放在设备的私有目录，图片经裁剪重新编码。手机端可在设置中清除素材、偏好和密钥。平台上的凭据需到对应控制台撤销。
- 自有源码按 [Apache-2.0](LICENSE) 开放。Flutter 插件、Rust 依赖、平台 API 和用户自行导入的素材遵循各自许可。应用内「设置 → 开源许可」可查阅 Flutter 依赖说明。
