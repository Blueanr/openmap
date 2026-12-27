# 在手机上接入高德或百度

从择途 0.2.0 开始，手机直接请求所选地图平台。每人用自己的账号申请密钥和管理配额，无需部署服务、填写服务器地址或重新打包。可以只配置一家，也可以各保存一个密钥，按需切换。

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

请核对自己账号的使用范围、许可、接口权限与费用。这里使用 Web 服务 HTTP 接口，Android、iOS SDK 及浏览器 JavaScript API 的凭据不能互换。请勿输入 SK、签名私钥、平台密码或他人的密钥。当前版本仅支持单个 Key 或 AK，无法完成额外的数字签名或 SN 校验。

**留意网络变化。** 平台看到的是手机当前网络的公网出口 IP。若应用启用了 IP 白名单，请确认实际出口已获授权。切换 Wi-Fi、移动网络或运营商分配新地址后，原配置可能失效。请保留必要的访问限制。如果账号或网络条件不适合直连，可以选择「先体验」使用离线模拟。

## 2. 检测并启用

1. 首次打开选择「添加地图服务」。已进入应用时，从「设置 → 地图服务」进入。
2. 选择平台，粘贴对应密钥。确认授权、数据用途及费用后，勾选同意并点「检测服务」。
3. 应用分别请求静态地图、地点搜索和驾车路线，使用北京站、天坛公园等公开样例，不读取设备位置。每次检测都会发出三个请求，可能消耗配额或产生费用。
4. 查看分项结果，点「启用服务」或「仅启用可用功能」才会保存。地图首页先显示北京示例区域。点顶部搜索框输入城市和目的地，也可以长按地图或输入平台经纬度手动选点。

| 功能 | 高德 GCJ-02 | 百度 BD-09 |
| --- | --- | --- |
| 地点搜索 | [搜索 POI](https://lbs.amap.com/api/webservice/guide/api-advanced/search) | [地点检索 2.0](https://lbsyun.baidu.com/docs/webapi/placev3/guide/webservice-placeapiV3/interfaceDocumentV2) |
| 驾车路线 | [路径规划 2.0](https://lbs.amap.com/api/webservice/guide/api/newroute) | [轻量级驾车路线](https://lbsyun.baidu.com/docs/webapi/directionlite/guide/webservice-lwrouteplanapi/dirve) |
| 静态图 | [静态地图](https://lbs.amap.com/api/webservice/guide/api/staticmaps) | [高清地图](https://lbsyun.baidu.com/docs/webapi/static/heightStatic) · [折线](https://lbsyun.baidu.com/docs/webapi/static/polyineStatic) |
| 实时位置 | [坐标转换](https://lbs.amap.com/api/webservice/guide/api/convert)，`coordsys=gps` | [坐标转换 v2](https://lbsyun.baidu.com/docs/webapi/geoconv/guide/changeposition-base)，`model=2` |

### 实时定位与前台导航

从 0.3.0 开始，定位需要系统精确位置权限和所选平台的坐标转换服务。首次配置的三项检测不包含设备定位。可以在地图首页点击定位键验证第四项服务，无需重新填写 0.2.0 的密钥。

- 点定位键后确认授权可持续跟随，离开地图浏览页会停止。选择「从我的位置出发」只取一次定位，随后停止。拒绝授权仍可用搜索和手选起点规划。
- 手机将系统 WGS-84 定位发送给当前平台，使用返回的 GCJ-02 或 BD-09 坐标。定位与引导期间，按样本时间每秒最多转换一次。失效定位会被丢弃。网络慢时不堆积旧坐标。请留意频次和配额。
- 导航需要地图、驾车规划、精确位置、坐标转换和连续的分段路线。手选起点仅用于预览。点「开始导航」后会从实际位置重新规划。定位和重算仅使用当前平台。
- 前台引导在手机上根据完整路段匹配位置、估算剩余里程与时间。优先播报可识别的转向，动作不明确时显示平台原文。转向距离与到达时间为估算值。定位精度不足、位置过期或路线无法确认时停止转向提示。连续偏离后重新算路，失败时暂停并提供手动重试。
- 锁屏或切到后台时暂停定位和引导，回到前台须主动重新定位并算路。主动结束不会播放到达语。切换图源、编辑密钥和素材需先结束本次导航。
- 地图取整张官方静态图。跟随时根据移动距离刷新，连续自动刷新至少间隔 6 秒。手动拖动、缩放和切换路线会额外请求图片。图片上的折线最多使用 60 个原始顶点。百度屏幕投影采用局部近似，低倍长按选点可能有偏差。建议放大后核对。

本机引导处于实验阶段，无法可靠区分平行路、立交上下层或临时道路变化，尚未经过真机道路验证。请勿将本版本用作驾驶依据。使用或分发前请按实际产品核对[高德服务协议](https://lbs.amap.com/pages/terms/)与[百度服务条款](https://lbsyun.baidu.com/docs/pcsa/law/open/law)。

## 3. 重新检测、切换与删除

- 打开已配置的平台，留空输入框可重新检测。填写新密钥可替换原密钥。检测失败或取消不会覆盖原配置。
- 切换平台会丢弃之前的搜索结果、选点与路线，保留车标和语音偏好。应用不会自动切换密钥或跨平台发送查询。
- 在「地图服务」中选择删除可清除本机密钥并撤回同意。如要停用密钥，请另在对应平台控制台撤销。若怀疑密钥泄露，请立即在控制台撤销并检查用量。
- 从 0.1 升级时，默认版会移除旧版保存在本机的中转地址和连接令牌。原令牌不会发给地图平台。升级不影响用户自己部署过的服务或平台账号。

## 4. 排查问题

| 检测结果 | 建议 |
| --- | --- |
| 鉴权失败 | 检查应用类型、复制内容和密钥状态。请勿把两家平台的凭据填反。 |
| 出口 IP 未获授权 | 核对网络和控制台白名单。高德 10005、百度 210 表示 IP 校验失败。 |
| 需要额外签名 | 高德 10007、百度 211 涉及签名校验。请核对账号的鉴权方式，保管好签名私钥。 |
| 部分接口未开通 | 在控制台逐项确认上表中的服务已授权，或仅启用检测通过的功能。 |
| 额度或并发受限 | 检查平台用量、限额和计费情况，避免连续检测。 |
| 网络错误或超时 | 确认能访问对应平台后手动重试。每个请求的超时时间为 8 秒。 |

具体含义可查[高德错误码](https://lbs.amap.com/api/webservice/guide/tools/info)和[百度接口错误](https://lbsyun.baidu.com/faq/details?id=2273&title=2484)。

## 数据流与本机存储

请求仅通过 HTTPS 发往所选平台的固定域名 `restapi.amap.com` 或 `api.map.baidu.com`，不跟随重定向。请求参数包含对应凭据和本次操作所需的城市、关键词或坐标。平台对这些数据的处理以其条款为准。应用不记录完整请求地址，不持久化搜索记录、路线或轨迹。

启用后，密钥通过 Android 加密存储或 iOS Keychain 保存在本机。列表只显示末四位。设备被控制、调试抓包或共享完整请求链接仍可能暴露密钥。请勿在代码、截图、日志或 GitHub Issue 中提交凭据。
