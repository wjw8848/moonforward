# MoonForward

[English](README.en.md) · [架构、接口、协议与排障](docs/guide.md) · [测试场景索引](docs/verification.md) · [在线演示](https://github.com/wjw8848/moonforward/actions/workflows/demo.yml)

MoonBit Native 的 Fluent Forward v1 日志投递库和 JSON Lines 命令行工具。适合把 Web 请求日志、批处理结果和运维事件送入可信网络内已有的 Fluent Bit 或 Fluentd。

CLI 和 `@tcp.Config::defaults` 默认启用 ACK。单次调用 `@tcp.send` 默认只等待 TCP 写入，需显式传入 `ack=true` 才等待确认。接收端收到日志后，如果 ACK 在途中丢失，客户端重试可能产生重复记录。ACK 只表示接收端确认，不能证明日志已持久化。队列保存在内存中，重试次数有限。详见[投递语义与失败计数](docs/delivery.md)。

| 版本 | 如何使用 | 功能范围 |
| --- | --- | --- |
| [0.2.1](https://github.com/wjw8848/moonforward/releases/tag/v0.2.1) | [Mooncakes](https://mooncakes.io/docs/wjw8848/moonforward) 或下载 Windows x64 程序 | 三种帧、纳秒时间戳、TCP 批量投递、ACK、重试、背压、域名、CLI 参数、Ctrl+C 排空和峰值统计 |
| [0.1.0](https://github.com/wjw8848/moonforward/releases/tag/v0.1.0) | 旧项目使用 IP 地址 | [升级说明](CHANGELOG.md)列出新增统计字段、错误类型和输入限制 |

0.2.1 在[24 小时间歇投递测试](integration/result.md#soak-021)中每分钟发送 128 条。Fluent Bit 收到 184,448 条，逐条核对 ID 无缺失或重复。发送端收到全部 ACK，重试 0 次，进程 RSS 采样峰值为 3.375 MiB。

**ACK 丢失时会怎样？** [接收端重启实测](integration/inflight.ps1)保留了同一个事件的两份接收记录，发送端报告一次重试和一次确认。用 `pwsh -NoProfile -File integration/inflight.ps1` 可单独复现。

应用示例包括 [Web 请求](examples/request-logging/)、[批量导入订单](examples/batch-import/)、[磁盘告警](examples/ops-alerts/)和 [Moonlog 结构化日志](examples/moonlog/)。[使用指南](docs/guide.md)列出了命令和预期结果。

## 快速复现

准备 Git、Docker（Linux 容器）和 PowerShell 7.4 或更高版本。首次构建需要联网下载镜像、MoonBit 工具链和依赖。脚本会启动并清理自己的接收端，无需在宿主机安装 MoonBit 或配置 Fluent Bit。

```powershell
git clone https://github.com/wjw8848/moonforward.git
cd moonforward
pwsh -NoProfile -File integration/verify.ps1 -Receiver Both
```

脚本构建并测试 Native 程序，通过 Docker 服务名连接 Fluent Bit 4.2.3 和 Fluentd 1.19。每个接收端都要分别确认 Message（1 条）、Forward（2 条）和 PackedForward（2 条），共 3 个匹配的 ACK，脚本还会核对接收端输出的日志字段和纳秒时间戳。成功时退出码为 0，输出中包含以下两行。

```text
PASS FluentBit verified five events and three matching ACKs
PASS Fluentd verified five events and three matching ACKs
```

在同一目录执行 `pwsh -NoProfile -File integration/consumer.ps1 -SkipBuild`，脚本会从 Mooncakes 安装 0.2.1，编译独立应用，并逐条核对 10,000 个 ID。仅测试本地源码时加 `-SourceOnly`。在 verify.ps1 的命令末尾可加 `-IncludeIPv6` 复查 IPv6。

### 故障恢复与性能复现

可以单独复现接收端中断。脚本只启动和重启它自己创建的 Fluent Bit 容器。首条日志确认后停止接收端，保持发送客户端运行，填满两条的队列并确认第三条入队请求被拒绝，再重启接收端核对未发送的两条日志。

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

当前稳定版为 [0.2.1](https://github.com/wjw8848/moonforward/releases/tag/v0.2.1)。Windows x64 用户可下载 [CLI](https://github.com/wjw8848/moonforward/releases/download/v0.2.1/moonforward-windows-x64.exe) 和同页的 SHA256SUMS，核对后执行 `.\moonforward-windows-x64.exe --version`。

从源码构建可运行 `moon build --target native cmd/moonforward`，程序位于 `_build/native/debug/build/cmd/moonforward/moonforward.exe`。安装后运行 `moonforward --version`，应打印 `moonforward 0.2.1`。

本项目验收要求 `moonc >= 1.0.0-rc3`。从源码构建或安装 Mooncakes 包需要 MoonBit Native 工具链。先用 `moon version --all` 查看 `moonc` 一行。在仓库根目录运行 `python integration/check_moonc.py` 可执行与 CI 相同的检查。

Linux 容器是已验证的环境。Windows 原生构建已用 MSVC 14.44 与 Windows SDK 10.0.26100 验证。请从 Visual Studio 的 x64 Native Tools 命令行执行；MinGW 不支持本项目采用的异步依赖。使用较新的 GCC 时如果遇到 `posix_spawn_file_actions_addchdir_np` 未声明，参考 [Dockerfile 中的编译器配置](integration/Dockerfile)。

```sh
# 在已有 MoonBit 模块中引入库
moon update
moon add wjw8848/moonforward@0.2.1

# 单独安装 CLI，以下示例使用 POSIX shell，需先在本机开启 Forward 输入
moon install wjw8848/moonforward/cmd/moonforward@0.2.1
printf '%s\n' '{"id":1,"status":200}' | moonforward 127.0.0.1:24224 app.requests
printf '%s\n' '{"id":2}' '{"id":3}' > results.jsonl
moonforward --mode=forward 127.0.0.1:24224 app.jobs results.jsonl
```

0.2.1 接受 IPv4 地址、方括号内的 IPv6 地址以及域名或容器服务名，例如 `fluent-bit:24224`。CLI 默认启用 ACK 和 PackedForward。输入行必须是 UTF-8 JSON 对象，每行在 LF 之前最多 256 KiB。支持 CRLF 和无末尾换行的最后一条记录。遇到无效行时报告行号，停止读取并尝试投递此前已入队的事件。CLI 用当前系统时间为事件打时间戳，系统时钟精度为毫秒。统计写到 stdout，诊断写到 stderr。统计中 64 位整数使用十进制字符串，以免 JSON 使用者丢失精度。退出码 `0` 为成功，`1` 为连接、投递或关闭失败，`2` 为用法或 JSON Lines 输入错误。

### 输入限制和退出状态

根对象计为第 1 层，数组和对象合计最多 128 层。空行、UTF-8 BOM、重复键和超限记录会触发输入错误。标签限定 1 至 1024 个 UTF-8 字节。选项写在地址前，以 `--` 开头的文件名可加 `./` 前缀。默认批次上限为 524288 字节，降低队列预算时请同步设置批次上限。

打开文件失败、JSON 无效或单条编码超过批次上限时退出 2。单条超限会增加 rejected 并停止读取。关闭超时优先返回 1，此时同时检查 stderr 的输入诊断和 stdout 的 pending。用法错误或文件打开失败时还没有发送统计。

### 调整 CLI 投递策略

在仓库根目录运行 `moon run cmd/moonforward --target native -- --help` 可查看全部参数。例如，将每批限制为 32 条，待发队列限制为 256 条，每次投递最多等待 2 秒，失败后再尝试一次：

```sh
moon run cmd/moonforward --target native -- \
  --batch-events=32 --queue-events=256 --timeout-ms=2000 --retries=1 \
  forward-receiver:24224 app.requests events.jsonl
```

`--batch-bytes` 和 `--queue-bytes` 按编码后的事件字节计量，前者必须小于等于后者。`--flush-ms=0` 关闭等待合批的延时，`--close-timeout-ms` 控制输入结束后的排空期限。

队列满时，CLI 默认 `--backpressure=wait`，有空位后才继续读入。`reject` 跳过无法入队的新记录，`drop-oldest` 淘汰最旧的待发记录。后两种策略继续读取其余输入，出现拒绝或淘汰时在统计中计数，并返回退出码 1。

Linux 中断退出码为 130，Windows 控制台中断状态为 `0xC000013A`（3221225786）。脚本应检查 acknowledged、failed、uncertain 和 pending 判断排空结果。0.2.1 CLI 在 Linux 和 Windows 上按 Ctrl+C 会停止读入，并按 `--close-timeout-ms` 尝试排空已接纳日志。结束前会输出统计。在 Linux 容器中运行 CLI 时建议添加 `--init`，以保留正常的中断退出状态。Windows 可从 x64 Native Tools 命令行运行 `pwsh -NoProfile -File integration/windows-interrupt.ps1` 复现两种中断场景，需要 Python 3 和 Docker 的 Linux 容器模式。

### MoonBit 库

[请求日志示例](examples/request-logging/)是一个独立 MoonBit 项目。运行 `pwsh -NoProfile -File integration/consumer.ps1`，可以分别用 Mooncakes 发布包和当前仓库源码编译示例，并从 Fluent Bit 核对实际接收的请求日志。

要发送单条请求日志，先在本机的 24224 端口启动 Forward 输入。把示例的 [moon.mod](examples/request-logging/moon.mod) 和 [moon.pkg](examples/request-logging/moon.pkg) 复制到仓库外的空目录，将下面的代码保存为该目录下的 `main.mbt`。在该目录执行 `moon update` 和 `moon run --target native .`。收到 ACK 后程序打印 `Acknowledged req-42`。

```moonbit
///|
async fn main {
  let config = @tcp.Config::defaults("127.0.0.1:24224", "moonforward.requests")
  let stats = @tcp.with_client(config, client => {
    let event : @moonforward.Event = {
      time: EventTime(1_766_000_000U, 123_456_789U),
      record: { "request_id": Text("req-42"), "status": Integer(200L) },
    }
    client.enqueue(event)
    client.close()
  })
  if stats.acknowledged != 1L {
    @env.exit(1)
  }
  println("Acknowledged req-42")
}
```

`@tcp.send` 适合单次投递。连续投递时使用 `with_client` 复用 ACK 连接、按条数/编码后大小/等待时间分批，并按配置处理队列已满。每个客户端配置一个 Tag。队列及在途批次分别有界。详见[交付语义和运行边界](docs/delivery.md)。

## 协议与许可

按 [Forward v1 规范](https://github.com/fluent/fluentd/wiki/Forward-Protocol-Specification-v1) 原创实现其普通 TCP 日志投递子集。以 [fluent-logger-golang](https://github.com/fluent/fluent-logger-golang)（Apache-2.0）作为设计参考。项目为 [Apache-2.0](LICENSE)，TCP 依赖 [moonbitlang/async](https://github.com/moonbitlang/async)（Apache-2.0）。
