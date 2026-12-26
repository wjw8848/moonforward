# 从采集到确认

Web 应用通常已经有日志框架。保留它的级别、过滤和上下文字段，把最终记录交给 [MoonBit 客户端](../examples/request-logging/main.mbt) 即可。批处理任务可直接读文件，告警脚本可从管道逐条写入。三种路径共用同一套编码与 TCP 逻辑。

## 三个可运行场景

先在 127.0.0.1 的 24224 端口准备 Forward 输入。目录均相对仓库根目录。使用 Docker 时可直接运行 `pwsh -NoProfile -File integration/consumer.ps1 -SourceOnly`，脚本会创建临时接收端并核对实际数据。

| 场景 | 操作 | 核对内容 |
| --- | --- | --- |
| Web 请求 | 进入 [request-logging](../examples/request-logging/)，执行 `moon update` 和 `moon run --target native .` | 依次查看 /health、/orders、/unknown 的状态码和请求 ID。示例用固定时间验证纳秒精度。 |
| 订单导入 | 安装 CLI 后进入 [batch-import](../examples/batch-import/)，执行 `sh run.sh`。另一个文件可用 `sh run.sh 127.0.0.1:24224 orders.jsonl` | Forward 一批传入两笔订单，核对金额分值、商品和数量。退出成功后才推进导入进度。 |
| 磁盘告警 | 从根目录执行 `sh examples/ops-alerts/run.sh` | Message 分别发送磁盘使用率 91% 的告警和 67% 的恢复事件。检查两条记录的主机名和等级。 |

## 代码路径

```mermaid
flowchart LR
  A[MoonBit Event] --> E[编码快照]
  B[JSON Lines] --> A
  E --> Q[有界队列]
  Q --> W[单个异步发送任务]
  W --> F[组帧]
  F --> S[TCP 写入]
  S --> D[匹配 ACK]
  D --> T[累计统计]
  S -->|写入完成且关闭 ACK| T
  D -->|超时或错配| R[断开连接并退避]
  R -->|复用原帧| S
  R -->|耗尽次数| T
```

编码器在根包中，依赖 MoonBit 核心库。TCP 包用 moonbitlang/async 的任务组管理生命周期。一个客户端固定一个地址和 Tag。多 Tag 服务按 Tag 复用不同客户端，各自拥有队列、连接和计数。限制客户端总数可以避免动态 Tag 消耗过多资源。

## API 与配置

| 调用 | 使用时机 | 可观察结果 |
| --- | --- | --- |
| `@tcp.send` | 发送单帧，明确选择模式 | 默认关闭 ACK，要求接收端确认时传 `ack=true`。Message 仅接受一条。 |
| `Config::defaults` 和 `with_client` | 在服务启动时建立客户端作用域 | 默认 PackedForward，开启 ACK。正常返回时排空。异常路径见[关闭语义](delivery.md)。 |
| `enqueue` | 单条入队，循环调用可合批 | 返回后可复用原字段表。超过预算会拒绝，等待策略可能挂起生产者。 |
| `flush` | 在提交任务进度前等待已接纳记录 | 以调用时的序号为界，检查返回的累计统计。 |
| `stats` 和 `close` | 采样，或停止接收并等待排空 | 查看 pending、uncertain、failed 和峰值。单个事件可能被重复接收。 |

完整接口见[协议包](../pkg.generated.mbti)和 [TCP 包](../tcp/pkg.generated.mbti)。[默认值](../tcp/client.mbt)包括队列 1024 条 / 4 MiB，批次 128 条 / 512 KiB，最长等批 100 ms，单次尝试 3 秒，最多再试 2 次，关闭期限 30 秒。编码后的记录以入队快照保存。队列与在途批次分别计量。

## 协议兼容范围

| 模式 | 线上内容 | 实际检查 |
| --- | --- | --- |
| Message | Tag、时间、字段对象、可选参数 | Ruby 解码并重新编码一条记录 |
| Forward | Tag、有序事件数组、可选参数 | 100 条逐字段、逐字节比较 |
| PackedForward | Tag、连续事件的二进制内容、可选参数 | 逐个解码内部事件，重建整帧并比较 |

三种模式均通过 Fluent Bit 和 Fluentd 的真实 Forward 输入验证。时间支持整数秒以及 EventTime 扩展类型 0，后者由两个大端 32 位无符号数保存秒和纳秒。纳秒有效范围为 0 到 999,999,999。每个事件使用字符串键。CLI 的 JSON 对象会保留有符号 64 位整数，拒绝重复键。单行输入上限为 256 KiB。

默认批量客户端将 16 字节随机数编码为 24 字符 Base64 chunk。确认解析器接受单键映射，键为 ack，值等于本批 chunk。重试沿用原帧，等待从约 100 ms 起指数增长，基础延时封顶 2 秒，另加至多四分之一抖动。普通 TCP 只适用于可信网络。压缩、TLS、共享密钥握手、磁盘队列和后端查询均在本版范围外。

## CLI 排查

运行 `moon run cmd/moonforward --target native -- --help` 查看[完整选项](../cmd/moonforward/options.mbt)。标准输出是统计，标准错误用于诊断。读取统计时将 64 位十进制字符串转换为整数。

| 现象 | 先检查什么 | 处理 |
| --- | --- | --- |
| 退出 2 | 地址、标签、批次与队列大小、输入行号 | 在容器中使用目标服务名。检查每行都是单个 UTF-8 JSON 对象。修复坏行后按 ID 续传。 |
| 退出 1 且 failed 增长 | 接收端是否监听，服务名是否解析，重试是否耗尽 | 从发送端所在网络核对地址和端口，恢复服务后按原始记录重放。 |
| uncertain 增长 | 接收端已有的业务 ID、ACK 以及重启日志 | 先核对再补发，按业务 ID 去重。运行 inflight.ps1 复现。 |
| rejected 或 dropped 增长 | 峰值、批次字节上限和背压配置 | 调低生产速率。可等待时用 wait，需快速返回时用 reject，容许淘汰历史记录时用 drop-oldest。 |
| Ctrl+C 后 pending 大于零 | 关闭期限和 ACK 超时 | 保留输入源，核对未确认 ID。进程强制终止会丢失内存队列。 |
