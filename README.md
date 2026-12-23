# MoonForward

MoonBit Native 的 Fluent Forward v1 日志投递库和 JSON Lines 命令行工具。适合把 Web 请求日志、批处理结果和运维事件送入可信网络内已有的 Fluent Bit 或 Fluentd。

## 验收与复现

可从 [最新 CI](https://github.com/wjw8848/moonforward/actions/workflows/check.yml)、[0.1.0 发布版](https://github.com/wjw8848/moonforward/releases/tag/v0.1.0)和[投递语义](docs/delivery.md)核对当前主分支与发布状态。

安装 Docker（Linux 容器）和 PowerShell 7，在仓库根目录执行：

```powershell
pwsh -NoProfile -File integration/verify.ps1 -Receiver Both
```

脚本在 Linux 容器中构建、运行测试，并启动 Fluent Bit 4.2.3 和 Fluentd 1.19。发送器通过 Docker 网络中的服务名连接。两个接收端都要确认三种帧，并输出匹配的五条日志。Fluent Bit 还会接收 CLI 通过标准输入读取的日志。容器监听端口仅用于本次测试。追加 `-IncludeIPv6` 可在启用 IPv6 的独立 Docker 网络中检查方括号地址下的三种帧和 CLI 投递。详见[实测记录](integration/result.md)。

主分支可以单独复现接收端中断。脚本只启动和重启它自己创建的 Fluent Bit 容器。首条日志确认后停止接收端，保持发送客户端运行，填满两条的队列并确认第三条入队请求被拒绝，再重启接收端核对未发送的两条日志。

```powershell
pwsh -NoProfile -File integration/recovery.ps1
```

使用以下命令可让同一个 CLI 进程分轮发送日志。脚本从 Fluent Bit 的输出逐个核对事件 ID，检查队列和在途批次的峰值是否在配置上限内，并采集 Linux 发送进程的 RSS 样本。

```powershell
pwsh -NoProfile -File integration/soak.ps1 -Rounds 120 -EventsPerRound 1000
```

ACK 延迟测试用单调时钟统计从入队到一批日志全部收到 ACK 的时间，并输出 P50、P95 和 P99，单位为微秒。逐条 Message 与 64 条 PackedForward 各自统计；计时不包含 Docker 启动、接收端持久化或后端查询。

```powershell
pwsh -NoProfile -File integration/latency.ps1 -Samples 500
```

## 安装和使用

需要 MoonBit Native 工具链。Linux 容器是已验证的环境。Windows 原生构建已用 MSVC 14.44 与 Windows SDK 10.0.26100 验证。请从 Visual Studio 的 x64 Native Tools 命令行执行；MinGW 不支持本项目采用的异步依赖。使用较新的 GCC 时如果遇到 `posix_spawn_file_actions_addchdir_np` 未声明，参考 [Dockerfile 中的编译器配置](integration/Dockerfile)。

```sh
moon add wjw8848/moonforward@0.1.0
moon install wjw8848/moonforward/cmd/moonforward@0.1.0
printf '%s\n' '{"id":1,"status":200}' | moonforward 127.0.0.1:24224 app.requests
moonforward --mode=forward 127.0.0.1:24224 app.jobs results.jsonl
```

主分支接受 IPv4 地址、方括号内的 IPv6 地址以及域名或容器服务名，例如 `fluent-bit:24224`。安装已发布的 0.1.0 时请使用示例中的 IP 地址。CLI 默认启用 ACK 和 PackedForward。输入行必须是 UTF-8 JSON 对象，每行在 LF 之前最多 256 KiB。支持 CRLF 和无末尾换行的最后一条记录。遇到无效行时报告行号，停止读取并尝试投递此前已入队的事件。CLI 用当前系统时间为事件打时间戳，系统时钟精度为毫秒。统计写到 stdout，诊断写到 stderr。统计中 64 位整数使用十进制字符串，以免 JSON 使用者丢失精度。退出码 `0` 为成功，`1` 为连接、投递或关闭失败，`2` 为用法或 JSON Lines 输入错误。

### 调整 CLI 投递策略

在主分支源码目录运行 `moon run cmd/moonforward --target native -- --help` 可查看全部参数。例如，将每批限制为 32 条，待发队列限制为 256 条，每次投递最多等待 2 秒，失败后再尝试一次：

```sh
moon run cmd/moonforward --target native -- \
  --batch-events=32 --queue-events=256 --timeout-ms=2000 --retries=1 \
  forward-receiver:24224 app.requests events.jsonl
```

`--batch-bytes` 和 `--queue-bytes` 按编码后的事件字节计量，前者必须小于等于后者。`--flush-ms=0` 关闭等待合批的延时，`--close-timeout-ms` 控制输入结束后的排空期限。

队列满时，CLI 默认 `--backpressure=wait`，有空位后才继续读入。`reject` 跳过无法入队的新记录，`drop-oldest` 淘汰最旧的待发记录。后两种策略继续读取其余输入，出现拒绝或淘汰时在统计中计数，并返回退出码 1。

主分支 CLI 在 Linux 和 Windows 上按 Ctrl+C 会停止读入，并按 `--close-timeout-ms` 尝试排空已接纳日志。结束前会输出统计。在 Linux 容器中运行 CLI 时建议添加 `--init`，以保留正常的中断退出状态。Windows 可从 x64 Native Tools 命令行运行 `pwsh -NoProfile -File integration/windows-interrupt.ps1` 复现两种中断场景，需要 Python 3 和 Docker 的 Linux 容器模式。

### MoonBit 库

[请求日志示例](examples/request-logging/)是一个独立 MoonBit 项目。运行 `pwsh -NoProfile -File integration/consumer.ps1`，可以分别用 Mooncakes 发布包和当前仓库源码编译示例，并从 Fluent Bit 核对实际接收的请求日志。

在调用方的包中导入 `wjw8848/moonforward` 和 `wjw8848/moonforward/tcp`：

```moonbit
async fn emit_request() -> Unit {
  let config = @tcp.Config::defaults("127.0.0.1:24224", "app.requests")
  @tcp.with_client(config, client => {
    let event : @moonforward.Event = {
      time: EventTime(1766000000U, 123456789U),
      record: { "request_id": Text("req-42"), "status": Integer(200) },
    }
    client.enqueue(event)
    let stats = client.close()
    println(stats.acknowledged)
  })
}
```

`@tcp.send` 适合单次投递。连续投递时使用 `with_client` 复用 ACK 连接、按条数/编码后大小/等待时间分批，并按配置处理队列已满。每个客户端配置一个 Tag。队列及在途批次分别有界。详见[交付语义和运行边界](docs/delivery.md)。

## 协议与许可

按 [Forward v1 规范](https://github.com/fluent/fluentd/wiki/Forward-Protocol-Specification-v1) 原创实现其普通 TCP 日志投递子集。以 [fluent-logger-golang](https://github.com/fluent/fluent-logger-golang)（Apache-2.0）作为设计参考。项目为 [Apache-2.0](LICENSE)，TCP 依赖 [moonbitlang/async](https://github.com/moonbitlang/async)（Apache-2.0）。
