# 择途 · OpenMap

一个用 Flutter 和 Rust 开发的开源地图应用，面向 Android 10+ 和 iOS 15+。你可以在虚构的澜城试一段导航，也可以自行部署个人服务，用高德或百度的 **Web 服务密钥** 查地点、看地图和规划驾车路线。

**当前是 0.1.0 预览版。** 真实地图只提供行前规划。只有模拟模式会显示转向引导、移动的车标和语音播报。请勿用于实际驾驶。

<p>
  <img src="docs/map.png" width="24%" alt="模拟地图首页">
  <img src="docs/plan.png" width="24%" alt="湖畔书店的三条模拟路线">
  <img src="docs/guide.png" width="24%" alt="模拟路口右转指令">
  <img src="docs/personalize.png" width="24%" alt="深色主题车标与语音设置">
</p>

[需求文档](PRD.md) · [高德与百度接入指南](server/README.md) · [Rust 接口](native/README.md) · [验收与扩展](docs/acceptance.md) · [许可](LICENSE)

## 先体验

选择「先体验」，搜索「湖畔书店」，点「去这里」查看路线。点击路线卡片切换方案，点击起点可改用手选位置。在首页长按地图也可以选点。

点「开始导航」并确认后，左上方的「模拟导航」菜单可以触发偏航、偏航后断网、定位变弱或暂停。行程默认加速 20 倍，接近转弯或终点时降至 5 倍。切到后台会暂停，返回后可手动恢复。结束需要确认，主动结束不会触发到达语。

在「设置 → 导航个性化」中可以导入车标、裁剪、旋转、预览右转、选用设备离线中文音色，或给出发和到达各加一条自录提示。设备没有可用中文语音时仍有图文引导。

| 能力 | 独立模拟模式 | 个人 Web 服务模式 |
| --- | --- | --- |
| 地图 | 自绘虚构路网，支持拖动、缩放、长按 | 原厂静态图，地点缩放、路线预览，保留平台标识 |
| 搜索 | 澜城 25 个示例地点 | 按城市和关键词检索，可手输本服务坐标 |
| 规划 | 最多三条模拟路线 | 按上游结果展示距离、耗时、分步说明和可用费用 |
| 导航 | 前台模拟、偏航重算、静音和到达 | 实时引导未接入，禁用开始按钮 |
| 数据 | 不请求定位，不调用平台 | 仅在主动检测或查询时连接个人服务，无自动换源 |

## 接入高德和百度

1. 在[高德控制台](https://console.amap.com/dev/key/app)申请 **Web 服务 Key**，或在[百度控制台](https://lbsyun.baidu.com/apiconsole/key)申请 **服务端 AK**。只用一家也可以。请确认平台授权、服务端出口 IP、接口和额度。
2. 按[部署指南](server/README.md)在自己的服务器配置 `AMAP_KEY`、`BAIDU_AK` 和独立生成的 `OPENMAP_TOKEN`。服务使用 Node.js 22+，没有额外 npm 依赖。手机需要能访问已配置有效证书的 HTTPS 地址。
3. 在获准使用的前提下构建个人版。打开「添加地图服务」，选择平台，填入个人服务地址和连接令牌。平台密钥始终留在服务端。检测会向所选平台发送北京公开地标样例，三项请求可能计入额度。通过后手动启用。
4. 只启用检测成功的功能。高德采用 GCJ-02，百度采用 BD-09。切换会清空搜索、选点和路线。连接可以删除，服务端密钥在平台控制台单独撤销。

默认构建为独立演示版，不接受 Web 连接。没有内置平台密钥、公共代理、真实地图数据或用户轨迹。仓库不提供任何第三方平台的使用授权。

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

个人 Web 服务版改用以下构建命令。

```powershell
flutter build apk --release --dart-define=OPENMAP_WEB=true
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

安装到真机时打开 `ios/Runner.xcworkspace` 配置 Team、Bundle ID 并签名。个人版同样使用 `--dart-define=OPENMAP_WEB=true`。更改 Rust 代码后，重新运行目标平台的 `build_native.dart` 命令再构建应用。

## 测试

```powershell
flutter pub get
dart run tool/build_native.dart host
cargo test --locked --manifest-path native/Cargo.toml
cargo clippy --locked --manifest-path native/Cargo.toml --all-targets -- -D warnings
node --test server/*.test.mjs
flutter analyze --no-pub
flutter test --no-pub --dart-define=OPENMAP_WEB=true
```

测试不需要平台密钥。界面测试直接加载主机 Rust 库，使用本地模拟响应代替平台接口。公开仓库的[构建任务](.github/workflows/check.yml)包括上述检查、Android 演示包和 iOS 无签名构建。真机、账户权限和发布条件见[验收清单](docs/acceptance.md)。

## 隐私与许可证

- 无账号、无广告和埋点。应用不持久化关键词、搜索结果、路线和轨迹。地图服务的 HTTPS 地址和连接令牌通过 Android Keystore 保护的加密存储或 iOS Keychain 保存。
- 导入素材存放在设备的私有目录，图片经裁剪重新编码。手机端可在设置中清除素材、偏好和本机连接。服务端和地图平台的数据处理由各自的配置与协议决定。
- 自有源码按 [Apache-2.0](LICENSE) 开放。Flutter 插件、Rust 依赖、平台 API 和用户自行导入的素材遵循各自许可。应用内「设置 → 开源许可」可查阅 Flutter 依赖说明。
