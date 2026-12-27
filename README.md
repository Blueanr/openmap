# 择途 · OpenMap

一个用 Flutter 和 Rust 开发的开源地图应用，面向 Android 10+ 和 iOS 15+。在 App 里填入自己申请的 **高德 Web 服务 Key** 或 **百度服务端 AK**，手机即可向所选平台请求静态地图、地点搜索和驾车路线。无需部署服务器。

**当前是 0.2.0 预览版。** 真实地图只提供行前规划。只有免密钥模拟模式会显示转向引导、移动的车标和语音播报。请勿用于实际驾驶。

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
4. 输入城市和地点，选择目的地及起点即可查看驾车方案。切换服务会清空旧搜索、选点和路线，保留车标和语音偏好。

**使用前请核对**平台许可、费用、手机网络的出口 IP 和接口权限。要求额外数字签名或 SN 的配置无法仅凭一个 Key 使用。详见[密钥说明与排错](docs/web-keys.md)。0.1 版用户升级后需重新填写平台密钥。

## 先体验

选择「先体验」，搜索「湖畔书店」，点「去这里」查看路线。点击路线卡片切换方案，点击起点可改用手选位置。在首页长按地图也可以选点。

点「开始导航」并确认后，左上方的「模拟导航」菜单可以触发偏航、偏航后断网、定位变弱或暂停。行程默认加速 20 倍，接近转弯或终点时降至 5 倍。切到后台会暂停，返回后可手动恢复。结束需要确认，主动结束不会触发到达语。

在「设置 → 导航个性化」中可以导入车标、裁剪、旋转、预览右转、选用设备离线中文音色，或给出发和到达各加一条自录提示。设备没有可用中文语音时仍有图文引导。

| 能力 | 独立模拟模式 | Web 服务直连模式 |
| --- | --- | --- |
| 地图 | 自绘虚构路网，支持拖动、缩放、长按 | 原厂静态图，地点缩放、路线预览，保留平台标识 |
| 搜索 | 澜城 25 个示例地点 | 按城市和关键词检索，可手输本服务坐标 |
| 规划 | 最多三条模拟路线 | 按上游结果展示距离、耗时、分步说明和可用费用 |
| 导航 | 前台模拟、偏航重算、静音和到达 | 实时引导未接入，禁用开始按钮 |
| 数据 | 不请求定位，不调用平台 | 主动检测或查询时通过 HTTPS 直连所选平台，无自动换源 |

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
