# 在手机上接入高德或百度

择途 **0.4.0+4** 让手机直接访问高德或百度的 Web 服务。每人用自己的账号申请密钥和管理配额，无需部署服务、填写服务器地址或重新打包。可以只配置一家，也可以各保存一个密钥，按需切换。

**先看底图来源。** 两种配置都使用 MapLibre GL 渲染 OpenFreeMap 提供的 OpenStreetMap 矢量地图。高德或百度提供地点、坐标转换和驾车路线。更换平台后，底图不会变成该平台的地图。此版本没有调用两家的静态图接口或移动导航 SDK。相关技术差异见 [Bmap Android 实现分析](bmap-analysis.md)。

<p>
  <img src="welcome.png" width="30%" alt="首次打开选择添加地图服务">
  <img src="services.png" width="30%" alt="选择高德地图或百度地图">
  <img src="key.png" width="30%" alt="填写高德 Web 服务 Key 并确认检测">
</p>

## 1. 申请个人密钥

| 平台 | 申请方式 | App 输入框 | 费用和限制 |
| --- | --- | --- | --- |
| 高德 | [控制台](https://console.amap.com/dev/key/app) → 创建应用 → 添加 Key → 选择「Web 服务」。[官方步骤](https://lbs.amap.com/api/webservice/create-project-and-key) | Web 服务 Key | [费用](https://lbs.amap.com/pages/base_service_price) · [IP 白名单](https://lbs.amap.com/faq/webservice/webservice-api/basic-configuration/43238) |
| 百度 | [控制台](https://lbsyun.baidu.com/apiconsole/key) → 创建应用 → 选择「服务端」。[官方步骤](https://lbsyun.baidu.com/faq/details?id=2298&title=2639) | 服务端 AK | [配额](https://lbsyun.baidu.com/cashier/quota) · [鉴权说明](https://lbsyun.baidu.com/docs/webapi/directionlite/guide/webservice-lwrouteplanapi) |

这里使用 Web 服务 HTTP 接口，Android、iOS SDK 及浏览器 JavaScript API 的凭据不能互换。请勿输入 SK、签名私钥、平台密码或他人的密钥。当前版本仅支持单个 Key 或 AK，无法完成额外的数字签名或 SN 校验。

**先核对授权范围。** 请确认个人账号、应用归属和具体用途允许在手机上直连、将地点和路线叠加到第三方底图、处理坐标以及提供本机引导。密钥检测只能判断接口能否响应。如果尚未确认适用许可，可先体验免密钥模拟。详细边界见本页末尾。

**留意网络变化。** 平台看到的是手机当前网络的公网出口 IP。若应用启用了 IP 白名单，请确认实际出口已获授权。切换 Wi-Fi、移动网络或运营商分配新地址后，原配置可能失效。请保留必要的访问限制。如果账号或网络条件不适合直连，可以选择「先体验」使用离线模拟。

## 2. 检测并启用

1. 首次打开选择「添加地图服务」。已进入应用时，从「设置 → 地图服务」进入。
2. 选择平台，输入或粘贴对应密钥。输入框会遮住密钥。请使用可信输入法并注意剪贴板隐私。确认平台授权、OpenFreeMap 数据用途及费用后，勾选同意并点「检测服务」。
3. 应用分别请求地点搜索、坐标转换和驾车路线，使用北京站、天坛公园等公开样例，不读取设备位置。每次检测会尝试发出三个请求，可能消耗配额或产生费用。
4. 查看分项结果，点「启用服务」或「仅启用可用功能」才会保存。地图首页先显示北京示例区域。矢量底图的网络可用性需在打开地图时单独验证。
5. 点顶部搜索框，用普通键盘输入城市和地点。可长按地图选点或改用数字键盘输入当前平台坐标。手动输入时请将经度、纬度分别填入对应字段。

| 功能 | 高德 GCJ-02 | 百度 BD-09 |
| --- | --- | --- |
| 地点搜索 | [搜索 POI](https://lbs.amap.com/api/webservice/guide/api-advanced/search) | [地点检索 2.0](https://lbsyun.baidu.com/docs/webapi/placev3/guide/webservice-placeapiV3/interfaceDocumentV2) |
| 驾车路线 | [路径规划 2.0](https://lbs.amap.com/api/webservice/guide/api/newroute) | [轻量级驾车路线](https://lbsyun.baidu.com/docs/webapi/directionlite/guide/webservice-lwrouteplanapi/dirve) |
| 坐标转换 | [坐标转换](https://lbs.amap.com/api/webservice/guide/api/convert)，`coordsys=gps` | [坐标转换 v2](https://lbsyun.baidu.com/docs/webapi/geoconv/guide/changeposition-base)，`model=2` |

## 3. 定位与导航

### 使用精确位置

点定位键并允许使用期间的精确位置，地图即可跟随手机。点停止键、离开地图浏览页或切后台会停止普通定位。选择「从我的位置出发」只取一次有效位置。拒绝系统授权后，仍可手选起点和终点预览路线。

手机将有效的系统 WGS-84 定位发给当前平台，使用返回的 GCJ-02 或 BD-09 坐标匹配路线。按定位样本时间每秒最多转换一次。连续运行一小时可能产生约 3,600 次转换请求，另有搜索或算路用量。网络慢时应用不会积压待发送的旧坐标。

### 每次出发选择运行方式

- 导航需要驾车规划、坐标转换、系统精确定位和连续的分段路线。手选起点仅用于预览。点「开始导航」后，会从实际位置重新规划手选起点的行程。
- 每次点「开始导航」时，核对「后台与锁屏导航」选项，再点「同意并开始」。取消勾选后仅限前台，锁屏或切换应用会暂停导航。返回后可点「重新定位并算路」。如选择后台与锁屏引导，须在前台获得精确位置并完成系统授权。确认导航界面显示「锁屏引导已开启」后再锁屏。
- 后台模式会持续发送定位坐标给所选平台，必要时重新请求驾车路线。请留意流量、配额与电量。应用被系统终止、手动关闭或被撤销权限后，行程可能中断。重新启动应用不会自动恢复行程。
- 在界面中结束导航会停止本次定位和播报。主动结束不会播放到达语。切换服务、编辑密钥或修改素材需先结束本次导航。

| 系统 | 锁屏导航的工作方式 | 无法启用时 |
| --- | --- | --- |
| Android 10+ | 在应用可见时启动[定位型前台服务](https://developer.android.com/develop/background-work/services/fgs/service-types#location)。点导航通知返回，或点「结束导航」。未申请 `ACCESS_BACKGROUND_LOCATION`。 | Android 13+ 会按需申请[通知权限](https://developer.android.com/develop/ui/compose/notifications/notification-permission)。若拒绝通知、禁用导航通知渠道或系统拒绝启动服务，本应用仅提供前台引导。 |
| iOS 15.5+ | 以使用期间的精确授权启动 [Core Location 后台更新](https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates)，使用 `location` 和 `audio` 后台模式并显示系统定位指示。不请求「始终」授权。 | 先核对系统定位服务和 App 的「精确位置」开关。若本次未能开启后台更新，请保持应用在前台。 |

### 精度和局限

本机引导使用完整的路段坐标估算进度、转向距离和到达时间。定位精度不足、位置过期或路线无法确认时停止转向提示。连续偏离路线后向当前平台重新算路，失败时提供手动重试。

地图渲染层会近似换算平台坐标与底图坐标，便于显示车标、路线和长按选点。道路数据源、更新时间和换算误差均可能造成偏移。底图道路与规划线路可能不重合。实验性引导无法可靠区分平行路、立交上下层或临时道路变化，尚未经过真机道路验证，请勿作为驾驶依据。

## 4. 升级、切换与删除

- 从 0.2 或 0.3 升级后，应用保留已保存的密钥，暂停自动选择原服务。在「地图服务」找到标有「矢量地图待重新确认」的平台，点「重新确认」，阅读新数据源说明，留空密钥并同意后重新检测。确认结果后重新启用。每个平台分别确认。
- 对已启用的平台，点「编辑与重检」可再次检测或填写新密钥。检测失败或取消不会覆盖原配置。
- 切换平台会丢弃之前的搜索结果、选点与路线，保留车标和语音偏好。应用不会自动切换密钥或跨平台发送查询。
- 在「地图服务」中选择删除可清除本机密钥并撤回同意。如要停用密钥，请另在对应平台控制台撤销。若怀疑密钥泄露，请立即在控制台撤销并检查用量。
- 从 0.1 升级时，默认版会移除旧版保存在本机的中转地址和连接令牌。原令牌不会发给地图平台。升级不影响用户自己部署过的服务或平台账号。

## 5. 排查问题

| 检测结果 | 建议 |
| --- | --- |
| 鉴权失败 | 检查应用类型、复制内容和密钥状态。请勿把两家平台的凭据填反。 |
| 出口 IP 未获授权 | 核对网络和控制台白名单。高德 10005、百度 210 表示 IP 校验失败。 |
| 需要额外签名 | 高德 10007、百度 211 涉及签名校验。请核对账号的鉴权方式，保管好签名私钥。 |
| 部分接口未开通 | 在控制台逐项确认上表中的服务已授权，或仅启用检测通过的功能。 |
| 额度或并发受限 | 检查平台用量、限额和计费情况，避免连续检测。 |
| 网络错误或超时 | 确认能访问对应平台后手动重试。高德和百度 Web 接口的单次请求超时为 8 秒。 |
| 接口正常，底图空白 | 检查手机能否访问 OpenFreeMap 的瓦片和字体服务，恢复网络后点重试。更换高德或百度密钥无法解决底图网络故障。 |
| 可规划，不能导航 | 检查精确位置、坐标转换检测结果和路线详情。未返回连续路段或分步指引时请重算或更换方案。 |
| 锁屏后暂停 | 确认本次出发已选后台导航，并在锁屏前启用成功。检查通知、系统定位、节电与后台运行限制。 |

具体含义可查[高德错误码](https://lbs.amap.com/api/webservice/guide/tools/info)和[百度接口错误](https://lbsyun.baidu.com/faq/details?id=2273&title=2484)。

## 6. 数据流与本机存储

| 接收方 | 接收内容 |
| --- | --- |
| 高德 `restapi.amap.com` 或百度 `api.map.baidu.com` | 所选平台的 Key 或 AK，以及检测样例或本次操作所需的城市、关键词、定位坐标或起终点。通过 HTTPS 请求固定接口，不跟随重定向。 |
| OpenFreeMap `tiles.openfreemap.org` | 瓦片和字体请求，可反映公网 IP、浏览区域及缩放级别。应用不会把平台密钥、原始搜索词或整条路线附加到这些请求。 |
| 设备和系统 | 本机渲染路线和车标、处理语音。Android 导航通知可显示转向和距离，实际可见内容由系统通知隐私设置决定。地图组件可能缓存已访问的底图资源。 |

应用不记录完整 Web 请求地址，不持久化搜索历史、路线或定位轨迹。启用后的密钥通过 Android 加密存储或 iOS Keychain 保存在本机，列表只显示末四位。设备被控制、第三方输入法、调试抓包或共享完整请求链接仍可能暴露密钥。请勿在代码、截图、日志或 GitHub Issue 中提交凭据。

## 7. 使用与发布边界

[高德服务协议](https://lbs.amap.com/pages/terms/)第 4.12、14.2 条及[百度服务条款](https://lbsyun.baidu.com/docs/pcsa/law/open/law)第 3.3、3.5 条涉及内容使用、封装、展示和发布限制。项目尚未核实将平台结果与第三方底图组合、坐标处理、自行提供导航或公开分发的授权。请在适用许可范围内使用，公开发布前另行核对所在地区的地图审核、测绘、隐私和分发要求。

底图由 [OpenFreeMap](https://openfreemap.org/) 提供，使用 [OpenMapTiles](https://openmaptiles.org/) 及 [© OpenStreetMap 贡献者的数据](https://www.openstreetmap.org/copyright)。请保留地图署名，按 ODbL 等适用许可处理数据。应用自有代码的 Apache-2.0 许可不涵盖平台数据或第三方服务授权。
