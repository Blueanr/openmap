# 择途 Rust 核心

核心不读写文件、不联网，不保留跨请求的全局状态。Flutter 持有当前行程，按顺序将快照交回核心处理，退出后丢弃快照。模拟路网只表示虚构场景，禁止将真实地点坐标送入模拟器。

在仓库根目录运行以下命令可生成桌面端调试动态库并执行跨 C 接口的测试。

```powershell
cargo build --locked --manifest-path native/Cargo.toml
cargo test --locked --manifest-path native/Cargo.toml
cargo clippy --locked --manifest-path native/Cargo.toml --all-targets -- -D warnings
```

## C 接口

[头文件](include/zetu_core.h) 声明了两个符号。传给 `zetu_call` 的请求是以 NUL 结尾、最长 64 KiB 的 UTF-8 JSON。返回值也是 UTF-8 JSON，调用方读取后用 `zetu_free` 恰好释放一次。失败返回 `{"error":"中文提示"}`，不会回显请求。Dart 封装见 [core.dart](../lib/core.dart)。

## 模拟行程

1. `{"op":"plan","from":[500,900],"to":[800,600]}` 返回 `routes`，每条含 `service`、`crs`、`name`、`points`、`meters`、`seconds`。模拟服务为 `demo`，坐标系为 `local-grid`，以左上角为原点，横轴 0–1200，纵轴 0–1600。起终点重合返回空数组。
2. 发出 `op=start`，指定本次唯一的正整数 `trip` 和所选的完整 `route`。返回 `state`、`cancel` 和 `speech`。每次新行程的 `revision` 从 1 开始。
3. 发出 `op=event`，附上最近一次返回的完整 `state`、事件产生时捕获的 `trip` 与 `revision` 及下表的 `action`。可选参数 `sequence` 为行程内递增的正整数，供可能重复投递的事件使用。旧编号、旧版本、重复序号和显式传入的错误 `service`、`crs` 均不产生副作用。

| action | 行为 |
| --- | --- |
| `tick` | 前进 `seconds` 个模拟秒，默认 15。到达后不再推进。 |
| `reroute` | 立即撤销旧指令，增加路线版本并进入重算。 |
| `success` / `failure` | 当前重算成功时更换路线，失败时暂停。 |
| `weak` / `offline` / `pause` | 模拟定位失效、断网或前台中断，暂停并清空转向信息。 |
| `resume` | 普通暂停恢复模拟。重算暂停则增加版本并等待新的重算结果。 |
| `mute` / `unmute` | 静音或解除静音，跳过已失效的播报。 |
| `interrupt` / `ready` | 供音频焦点失效、重新确认输出设备后使用，保留用户静音偏好。 |
| `end` | 主动结束并停止播报，不发出到达语。 |

显示字段由路线及剩余时间重算。`heading` 表示从正北起顺时针的角度，`distance` 表示距下一动作的米数，`meters` 和 `seconds` 是剩余量。只在 `phase=guiding` 时显示转向指令。`cancel=true` 要求先停止当前音频，再处理非空的 `speech`。起步和到达时允许用自录提示替换合成语音。

## 能力和素材

- `op=capabilities` 取 `installed`、`licensed`、`verified`、`permitted` 四个字符串数组的交集，返回 `enabled`。已定义能力包括 `map`、`locate`、`search`、`plan`、`navigation`、`marker`、`voice`、`background`。
- `op=asset` 检查解码器给出的元数据，成功返回 `{"valid":true}`。`kind=image` 需要 `format`、`bytes`、`width`、`height`、`frames`、`visible`。`kind=audio` 需要 `format`、`bytes`、`durationMs`。调用者仍需在解码前限制文件大小，校验文件内容并处理解码失败。
