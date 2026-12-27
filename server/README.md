# 择途个人 Web 服务

适用于已获准使用相应服务的个人部署。使用者自行管理一台服务端，每个平台最多保存一个凭据。手机仅保存 HTTPS 地址和个人连接令牌。独立演示版无需部署任何服务。

本模块支持静态地图、地点搜索和驾车路线预览。静态图保留原图和平台标识。路线折线只用于缩略预览，最多保留 60 个原始顶点，弯道可能简化。请勿用于行驶引导。

## 1. 准备平台凭据

在[高德控制台](https://console.amap.com/dev/key/app)申请 Web 服务 Key，或在[百度控制台](https://lbsyun.baidu.com/apiconsole/key)申请服务端 AK。选择服务器出口 IP 白名单校验，按需开通下面的接口。本实现不支持需要额外数字签名或 SN 的配置。申请前核对应用归属、展示权限、适用协议、价格和额度。请勿将个人服务开放给其他用户或用于汇集配额。

| 功能 | 高德 GCJ-02 | 百度 BD-09 |
| --- | --- | --- |
| 城市内搜索 | [搜索 POI](https://lbs.amap.com/api/webservice/guide/api-advanced/search) | [地点检索 2.0](https://lbsyun.baidu.com/docs/webapi/placev3/guide/webservice-placeapiV3/interfaceDocumentV2) |
| 驾车路线 | [路径规划 2.0](https://lbs.amap.com/api/webservice/guide/api/newroute) | [轻量级驾车路线](https://lbsyun.baidu.com/docs/webapi/directionlite/guide/webservice-lwrouteplanapi/dirve) |
| 静态图 | [静态地图](https://lbs.amap.com/api/webservice/guide/api/staticmaps) | [高清地图](https://lbsyun.baidu.com/docs/webapi/static/heightStatic) 和[折线](https://lbsyun.baidu.com/docs/webapi/static/polyineStatic) |
| 状态码 | [高德错误码](https://lbs.amap.com/api/webservice/guide/tools/info) | [百度接口错误](https://lbsyun.baidu.com/faq/details?id=2273&title=2484) |

## 2. 配置并启动

安装 Node.js 22 或更高版本，无需 npm 依赖。在仓库根目录执行以下 PowerShell 命令。已有 `.env` 时沿用原文件。

```powershell
Set-Location server
if (-not (Test-Path .env)) { Copy-Item .env.example .env }
node -p "require('node:crypto').randomBytes(32).toString('base64url')"
```

将生成的随机令牌写入本机私有文件 `.env` 的 `OPENMAP_TOKEN`，将高德 Web 服务 Key 填入 `AMAP_KEY`、百度服务端 AK 填入 `BAIDU_AK`，未启用的平台留空。令牌长度限 32–128 位，支持英文字母、数字、下划线和短横线。将文件权限限制为仅运行服务的用户可读，避免上传、同步或截图。不要把平台密钥填入手机端或提交到仓库。

用 Node.js 直接启动时，默认监听 `127.0.0.1:8787`。

```powershell
node --env-file=.env index.mjs
```

也可以在 `server` 目录使用 Docker 运行，将[端口发布](https://docs.docker.com/engine/network/port-publishing/)到宿主机的回环地址。两种启动方式任选一种。

```powershell
docker build -t zetu-relay .
docker run --rm --env-file .env -p 127.0.0.1:8787:8787 zetu-relay
```

**手机只接受 HTTPS**。在同一主机的反向代理上配置手机信任的有效证书，将域名转发到本机服务。以 [Caddy](https://caddyserver.com/docs/quick-starts/reverse-proxy) 为例，在已有 Caddyfile 中添加以下配置，并将示例域名换成自己的域名。

```caddyfile
maps.example.com {
    reverse_proxy 127.0.0.1:8787
}
```

禁止将明文 HTTP 端口直接暴露到公网。代理须保留 Authorization 请求头，关闭缓存及请求头、请求体、详细上游 URL 的日志。不要把请求转给第三方调试服务。

## 3. 手机接入与验证

1. 在[主项目](../README.md)完成本机 Rust 和 Flutter 环境准备后，在仓库根目录运行 `flutter run --dart-define=OPENMAP_WEB=true`。构建发布包时同样显式传入该开关。
2. 打开“设置 → 地图服务”，选择高德或百度。填写自己的 HTTPS 根地址（如 `https://maps.example.com`，不附加 `/v1`）和 `OPENMAP_TOKEN`。
3. 阅读数据用途，确认授权后点“检测服务”。客户端以公开地标为样例，分别请求三个接口，可能计入平台额度。确认分项结果，选择启用。只有已验证可用的项目才会开放。
4. 先用已知地点核对搜索地址，再检查静态图标识、起终点顺序、路线时间与分步指引。若平台返回错误，查看下表。自动化测试使用模拟上游，实际权限及计费以平台账户为准。

个人服务会接收到所选平台、城市、关键词、起终点和预览图所需的坐标。每次请求只发往所选平台，平台会收到自身密钥和该次请求必要的数据。服务不持久化查询、轨迹或图片，不打印请求详情。平台自身的数据处理规则请查阅其[高德服务协议](https://lbs.amap.com/pages/terms/)或[百度服务条款](https://lbsyun.baidu.com/docs/pcsa/law/open/law)。删除手机上的连接后，如需彻底停用，请停服、删除对应环境变量并在平台控制台撤销凭据。令牌泄露时更换令牌、重启服务并更新手机配置。

## 协议与排查

请求统一使用 `POST /v1/{amap|baidu}/{search|route|map}`、`Content-Type: application/json` 和 `Authorization: Bearer <OPENMAP_TOKEN>`。所有成功响应均包含 `service`、`crs`。点对象包含同样的两个字段及数值 `lng`、`lat`。不跨平台转换坐标。

| 操作 | 请求体字段 | 额外响应字段 |
| --- | --- | --- |
| search | `city`、`query` | `places`，每项包含名称、地址、经纬度 |
| route | `from`、`to` 两个同源点对象 | `routes`，最多三条，每条有 `meters`、`seconds`、`steps`、`points`，费用可用时有 `tolls` |
| map | `point`、`zoom`（4–17），可附带同源路线 `points`（2–60 对经纬度） | `image`，660 × 380 原图的 Base64 编码。传入折线时由平台适配视野 |

单进程按 60 秒固定窗口限制 60 次已认证请求，最多并发 4 次。请求体不超过 16 KiB，上游等待最多 6.5 秒。无自动重试、密钥轮换或跨平台回退。

| 返回的 error | 下一步 |
| --- | --- |
| token / missing | 核对手机令牌或个人服务的环境变量，修改配置后重启服务 |
| auth / permission | 检查平台密钥类型、服务器出口 IP、签名要求和对应接口权限 |
| quota | 核对个人服务限流、平台并发与账户配额 |
| invalid | 检查请求格式、城市、点位来源和坐标系 |
| network / timeout / unavailable | 检查证书、网络和平台服务状态，稍后手动重试 |

从仓库根目录运行 `node --test server/*.test.mjs` 可离线验证接口、坐标顺序、鉴权、限流、超时及错误映射。测试只在本机回环地址短暂监听随机端口。
