# Bmap 7.250520.Final 的 Android 实现

**这份 APK 直接集成了高德和百度的 Android 地图、定位与导航组件。** 两套地图页面共用一层界面逻辑，分别创建厂商的 `MapView`。驾车导航另有导航视图、算路调用、位置监听和前台服务。包中还存在腾讯地图的视图入口。仅凭这些证据，无法确认任何一家移动导航 SDK 可以用个人 Web 服务 Key 启动。

## 样本与证据范围

| 项目 | 结果 |
| --- | --- |
| 应用 | `me.gfuil.bmap`，版本 `7.250520.Final`，版本号 183 |
| 文件 | 86,833,079 字节，目标 Android API 33，原生库架构 `arm64-v8a` |
| SHA-256 | `cc73333726f514916a47d90fc0ce78d95df470a658058d627789ae5cb37b8e2d` |
| 检查范围 | Android 清单、包内库名、五个 DEX 的类型关系与应用侧调用点。未安装或运行 APK，未访问地图平台，未读取凭据值。 |

以下位置均为**解压后对应 DEX 文件内的十六进制字节偏移**。除特别注明为 `classes.dex` 外，均位于 `classes4.dex`。类和方法保留样本中的名称，部分已经混淆。表内列出相关方法中的调用点，分支是否执行需另行验证。

## 首页、地图与路线预览

| 证据 | 观察到的调用 |
| --- | --- |
| 启动与菜单 | 清单中默认启用的启动别名 `StartActivity` 指向 `me.gfuil.bmap.a`，其父类为 `k9.b6`。`k9.b6.n0` 中创建了多个页面对象，其中包括 `q9.k6`（`00417ebe`）。该页的 `B0` 向 `DrawerLayout` 注册抽屉监听（`004dd94a`），向 `NavigationView` 注册菜单选择监听（`004dda20`）。 |
| 共用地图界面 | 高德页面基类 `n9.l`、百度页面基类 `n9.u` 均继承 `n9.y0`，经 `n9.b2` 继承 AndroidX `Fragment`。两者的 `B0` 均调用 `n9.y0.B0`，其中向 `me.gfuil.bmap.view.ZoomCardView` 注册缩放监听（`0047df56`）。 |
| 高德地图 | `n9.l.B0` 构造 `com.amap.api.maps.MapView`（`00478066`）并调用 `ViewGroup.addView`（`00478094`）。`n9.l.S1` 调用 `getMap`（`00477cc2`），注册长按和视角变化监听（`00477d70`、`00477d98`）。 |
| 百度地图 | `n9.u.B0` 构造 `com.baidu.mapapi.map.MapView`（`00479902`），调用 `addView`、`getMap`（`00479930`、`0047993a`），注册长按与地图状态变化监听（`004799fc`、`00479a10`）。 |
| 腾讯地图 | 同样继承 `n9.y0` 的 `n9.l1` 在 `B0` 中构造 `com.tencent.tencentmap.mapsdk.maps.MapView`（`0047f72a`）。 |
| 地点与路线 | `r9.o1.r` 调高德 `PoiSearch.searchPOIAsyn`（`00531530`），`r9.o1.s` 调百度 `PoiSearch.searchInCity`（`005315d4`）。另可见 `q9.i0.o2` 调高德 `RouteSearch.calculateDriveRouteAsyn`（`004c4938`），`q9.q2.E2` 调百度 `RoutePlanSearch.drivingSearch`（`004d1740`）。 |

这组证据支持应用在共同的页面结构下分别管理各家原生地图，并接收长按、视角与缩放事件。静态检查无法确认用户第一次打开时会进入哪个页面，也无法确定控件的实际位置、颜色或切图动画。

## 驾车导航

### 高德

清单中的 `me.gfuil.bmap.d` 继承 `k9.a2`。这个类的 `onCreate` 调用 `F0`，其中可见 `AMapNavi.getInstance`（`00404ad0`）与 `AMapNaviView.onCreate`（`00404c8e`）。

- `R0` 调用 `calculateDriveRoute`（`00405034`）。`U0` 中有 `startNaviWithPath` 和 `startNavi` 两个启动调用点（`00406d9a`、`00406daa`）。
- `k9.a2$a.onNaviInfoUpdate` 读取 `NaviInfo.getPathRetainDistance`（`00404748`）。`k9.a2.onDestroy` 调用 `stopNavi`（`00405d2e`）。

### 百度

清单中的 `me.gfuil.bmap.b` 继承 `k9.p2`。其 `v0` 通过导航管理器获取算路接口，调用 `IBNRoutePlanManager.routePlan`（`00409d88`）。

- `k9.p2$a.handleMessage` 引用 `q9.h2.i1`（`00408146`）。`q9.h2` 内可见 `getRoutePlanInfo`、`selectRoute`（`004ce31a`、`004ce3e8`），并有创建 `q9.k2` 的调用（`004ce4f2`）。
- `q9.k2.onCreateView` 调用 `IBNRouteGuideManager.onCreate` 和 `setNaviListener`（`004cf5f4`、`004cf624`）。`q9.k2$a.onArriveDestination` 调用 `forceQuitNaviWithoutDialog`（`004cef3c`）。`q9.k2.onDestroyView` 调用引导管理器的 `onDestroy`（`004cffde`）。

两家的回调类 `k9.a2$a`、`q9.k2$a` 均继承 `t9.e`。后者继承百度 `IBNaviListener` 并实现高德 `AMapNaviListener`，说明应用在监听层复用了部分结构。包内还能看到 `libAMapSDK_NAVI_v9_8_3.so`、`libBaiduMapSDK_map_for_navi_v7_6_0.so` 和 `libapp_BaiduNaviApplib.so`，与 DEX 中的 SDK 调用相互印证。

## 定位、前台服务与语音

- **位置来源。** `t9.d` 继承百度 `BDAbstractLocationListener`，实现高德与 Android 系统定位监听接口。该类分别调用 `AMapLocationClient.setLocationListener`（`005456e4`）、`LocationClient.registerLocationListener`（`005457b8`）和系统 `LocationManager.requestLocationUpdates`（`00545574`）。`n9.l.e1` 有两家客户端的启动调用（`00477efe`、`00477f28`），`onPause` 有对应停止调用（`00478b22`、`00478b4c`）。这些分支不能证明两家同时定位。高德导航页还可见 `setIsUseExtraGPSData` 和 `setExtraGPSData`（`00406688`、`00405e54`）。
- **持续运行。** 清单声明精确、粗略、后台定位和前台服务权限。`ForegroundServices` 等五个服务声明 `foregroundServiceType=0x8`，对应 Android 的[定位型前台服务](https://developer.android.com/reference/android/content/pm/ServiceInfo#FOREGROUND_SERVICE_TYPE_LOCATION)。`k9.a2.P0` 与 `q9.k2.e1` 均引用 `ForegroundServices`（`00405a16`、`004cfc54`），并调用 `startForegroundService`（`00405a8c`、`004cfcf6`）。对应的销毁方法调用 `stopService`（`00405cf6`、`004d0040`）。在 **`classes.dex`** 里，`ForegroundServices.onStartCommand` 调用 `Service.startForeground`（`00521fba`），`ForegroundServices.a` 调用 `stopForeground`（`005220cc`）。这些声明和调用不足以保证锁屏后的持续定位及语音表现。
- **播报入口。** 百度引导页 `q9.k2.a1` 调用 `ba.g0.setOnAddPlayTTSTextListener` 与 `IBNTTSManager.initTTS`（`004cf92c`、`004cf93e`）。**`classes.dex`** 内的 `AimlessModeServices.r` 也调用了 `initTTS`（`00521468`）。另可见 `ba.c0` 调 Android `TextToSpeech.setSpeechRate`、`speak`（`001c9e54`、`001ca3e6`），`ba.k.c` 调百度 `SpeechSynthesizer.speak`（`001c826e`）。尚未确认不同场景的引擎选择、离线可用性或音频抢占策略。

## 复核方法与边界

使用 Android SDK Build-Tools 36.0.0 的 `aapt2` 查看清单，用 ZIP 目录核对库名。按 DEX 的类型表、类定义、方法表和指令偏移定位应用调用，再用 `dexdump` 对独立 DEX 文件交叉核对 58 处指令及引用符号。复核时应先比对样本哈希，不同版本或重打包后的偏移可能变化。

本文只记录界面、组件与 API 调用结构。没有验证 SDK 的运行时授权、各分支的实际触发条件、联网行为、定位精度或导航可靠性。不能据此推断应用是否依赖其他服务，也不能据此判断 Web 服务密钥的权限范围。
