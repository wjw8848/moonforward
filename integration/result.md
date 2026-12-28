# 投递与验收验证

## 2026-12-28 · 0.2.1 编译器复核

Windows x64 MSVC 与 Linux x86_64 容器均使用 `moonc v1.0.0-rc3+59b6157b9`。在仓库根目录执行 `moon version --all`，查看 `moonc` 行。[版本检查脚本](check_moonc.py)在 Windows 和容器构建时执行，要求至少 1.0.0-rc3。可从 [Actions](https://github.com/wjw8848/moonforward/actions/workflows/check.yml) 搜索 `Verified moonc`。手动选择默认参数运行可复查已发布的 Mooncakes 库与 CLI。

| 场景 | 本地复核结果 |
| --- | --- |
| Native 与 Wasm GC | Windows 与 Linux 各 54/54，Wasm GC 根包 19/19。协议与 TCP 共 428/448 行（95.54%）。两端 CLI 通过输入限制测试。 |
| 双接收端 | Fluent Bit、Fluentd 和 Fluent Bit IPv6 各核对 5 条事件、3 个 ACK。Ruby MessagePack 解码三种模式，第三帧缺失 ACK 与错误 ACK 均按预期失败。 |
| 故障及恢复 | 重启后核对 3 条日志和 1 条拒绝。在途 ACK 丢失时 ID 701 出现两次，客户端重试 1 次，确认 1 次。另验证了持续断连、背压、过期 ACK 和半帧断线。 |
| 间歇投递 | 4 轮各 64 条，接收端核对 256 条。下方 24 小时数据采自 12 月 26 日至 27 日的独立长测。 |

## 0.2.1 复测记录

[首轮整改与双平台 CI](https://github.com/wjw8848/moonforward/actions/runs/51932259458) 对应代码提交 [15b6fe5](https://github.com/wjw8848/moonforward/tree/15b6fe5)。用 [复查指南](../docs/verification.md) 定位命令和场景。Windows Release 版在首轮主评审的原始网络脚本中通过 22/22，输入脚本通过 12/13。失败组检查旧版本号、批次预算提示和缺失文件退出码。在副本中只更新版本号、提示匹配和缺失文件预期后，输入脚本通过 13/13。两次均由维护者复跑。

Windows x64 使用 MSVC，Linux 使用 Docker Desktop、Native 调试构建和 Fluent Bit 4.2.3。以下是本轮 0.2.1 源码结果。后续按日期排列的历史测量保留当时版本和输入规模。

| 复查内容 | 观测结果 |
| --- | --- |
| Native 与 Wasm GC | Windows MSVC 和 Linux 各 54/54，根包 Wasm GC 19/19。核心 428/448（95.54%），全仓插桩 542/743（72.95%）。独立 CLI 和容器进程另计。 |
| Demo | Fluent Bit、Fluent Bit IPv6、Fluentd 各收齐 5 条，三帧各获一个匹配 ACK。Message 1 条，Forward 2 条，PackedForward 2 条。 |
| [独立解码](contract.rb) | 检查 Demo 三个 chunk 的唯一性和解码长度。第三帧连接在确认前断开或返回第一帧的旧 ACK 时，进程都以非零退出且没有成功摘要。另核对 CLI 201 条的 MessagePack 字节。 |
| [异常输入](input_limits.py) | Windows Release 和 Linux Native 测试了 128/129 层、五千及四万层、混合数组对象、转义和截断。超深行报告行号，退出 2。前一条停在等待 ACK 时，第二行错误和排空超时同时可见，退出 1、pending 为 1。 |
| [故障恢复](recovery.ps1) | 3 条确认、1 条拒绝、pending 为 0。[在途重启](inflight.ps1)复现 ID 701 收到两次、客户端确认一次。 |
| [持续断线](outage.py) | 180 秒内输入 178,900 条，拒绝 177,279 条，失败 1,588 条，恢复后确认 33 条，待处理为 0。队列峰值 32，在途峰值 1，RSS 采样峰值 3200 KiB。 |
| [持续批量](soak.ps1) | 每轮 1000 条共 120 轮，每轮间隔 1 秒，核对 120,000 个 ID。RSS 峰值及末值 3456 KiB，耗时 120.31 秒。 |
| 外部调用 | `consumer.ps1 -SkipBuild -SourceOnly` 编译独立调用方和首页示例，核对 4 条请求记录、订单、磁盘告警、Moonlog 警告和 10,000 条顺序记录。默认模式另在新容器下载 Mooncakes 0.2.1，安装 CLI 并编译外部应用。Fluent Bit 核对两种来源合计 8 条请求记录，安装版 CLI 通过 10,000 条顺序检查及三个业务示例。 |

### 吞吐与延迟

同一台 Windows 主机的 Docker Desktop Linux 容器。本轮沿用下方 12 月 25 日的 benchmark 和 latency 实现，吞吐改用 100,000 条。两个模式逐条核对 ID，重试均为零。各模式预热 10 批，随后按批计时 500 次，延迟单位为微秒。

| 版本与模式 | 耗时 | 条/秒 | P50 | P95 | P99 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 0.2.0 Message | 14.023 s | 7,131 | 124.697 | 202.952 | 242.601 |
| 0.2.1 Message | 13.328 s | 7,503 | 130.395 | 202.340 | 251.772 |
| 0.2.0 PackedForward | 1.315 s | 76,072 | 201.984 | 301.683 | 430.355 |
| 0.2.1 PackedForward | 1.224 s | 81,725 | 203.427 | 319.172 | 361.285 |

同机对照取 v0.2.0 与 0.2.1 源码，先跑旧版，随后跑新版。旧版只替换脚本里的本地镜像名以隔离构建。吞吐测量中 Message 每批 1 条，PackedForward 每批至多 128 条。延迟测量中两者每批分别为 1、64 条。按相同的 120 轮持续投递脚本，两版都逐条确认 120,000 个 ID，采样 RSS 峰值分别为 3584 和 3456 KiB。

每版各跑一组，吞吐数字含容器启动和主机调度。另一轮 0.2.1 开发构建分别测得 6,188 和 74,272 条/秒。单次测量无法区分机器负载与多一次深度扫描带来的影响。0.2.1 的长测见[12 月 27 日记录](#soak-021)。

```powershell
pwsh -NoProfile -File integration/benchmark.ps1 -Events 100000
pwsh -NoProfile -File integration/latency.ps1 -Samples 500 -SkipBuild
pwsh -NoProfile -File integration/soak.ps1 -Rounds 120 -EventsPerRound 1000 -PauseSeconds 1 -SkipBuild
docker run --rm -v "${PWD}/integration/input_limits.py:/limits.py:ro" --entrypoint python3 moonforward-smoke:local /limits.py /work/_build/native/debug/build/cmd/moonforward/moonforward.exe
```

## 2026-12-26 发布包与独立应用

Windows PowerShell 7、Docker Desktop Linux 容器、Moon 0.1.20261207。全新克隆 v0.2.0 后，旧版 consumer 脚本在存在旧索引的镜像中找不到刚发布的包。主分支从 b02d37b 开始在解析依赖前刷新索引。复查使用 main 上的脚本和 Mooncakes 0.2.0。

执行 `pwsh -NoProfile -File integration/consumer.ps1`。发布库和本地源码各确认 3 条请求及 1 条 README 示例。独立安装 CLI 后核对版本，Fluent Bit 4.2.3 收到两条订单、两条告警、1 条 Moonlog 记录和 10,000 个有序 ID。Moonlog 记录的 level 为 40、elapsed_ms 为 1200，原始毫秒字段和消息与输入相符。

## 2026-12-26 持续拒绝连接后恢复

在 verify.ps1 构建的 Linux 镜像中运行下列命令。脚本绑定回环端口，等待 180 秒才开始监听，随后模拟 Forward 接收端逐帧回复 ACK。每 100 ms 写入 100 条相同的探测记录，使用 reject、单条 Message 和一次重试。这里核对帧数和发送端计数，唯一业务 ID 的核验见下方长测。

```powershell
docker run --rm -v "${PWD}/integration/outage.py:/outage.py:ro" --entrypoint python3 moonforward-smoke:local /outage.py
```

共尝试 179,100 条，拒绝 177,475 条，接纳 1,625 条。连接重试耗尽导致 1,593 条失败，恢复后确认 32 条，pending、uncertain 和 dropped 均为 0。CLI 因拒绝和失败返回 1，脚本核对账目后返回 0。队列峰值 32 条 / 512 字节，在途峰值 1 条 / 16 字节，分别受限于 32 条 / 4096 字节和 1 条 / 512 字节。发送进程 RSS 采样峰值和末值均为 3200 KiB。CI 将断连时间缩短到 5 秒，具体拒绝数取决于调度和重试抖动。

## 2026-12-25 吞吐与 ACK 延迟复测

本次环境为 AMD Ryzen 7 8845H、Docker Desktop Linux x86_64（16 个逻辑 CPU，容器引擎可用内存约 15.3 GiB）、Debian 12、MoonBit Native 0.1.20261207 debug、Fluent Bit 4.2.3。发送端和接收端共享网络命名空间。两组启用 ACK。下表取同机各一次运行。

```powershell
pwsh -NoProfile -File integration/benchmark.ps1 -Events 10000
pwsh -NoProfile -File integration/latency.ps1 -Samples 500 -SkipBuild
```

吞吐输入为 `{"id":1,"message":"benchmark"}` 到 ID 10000，每行 JSON 正文 30 至 34 字节，另加行尾换行符。Message 每帧一条，PackedForward 每批至多 128 条、512 KiB。两组逐条核对 10,000 个 ID，重试均为 0。

| 模式 | 耗时 | 吞吐 |
| --- | ---: | ---: |
| Message | 2.012 s | 4,970 条/s |
| PackedForward | 0.579 s | 17,271 条/s |

同一连接每次等待一个 ACK。批量模式减少了每万条日志等待 ACK 的次数，本次吞吐比值约为 3.48。两种模式同时改变了编码和批量大小，无法单独归因于编码速度。测量包括输入和 Docker 发送容器启动。单机数据适合在相同配置下复测。

延迟测量使用固定秒时间戳、id 与文本 latency sample。两个模式各预热 10 批后测 500 批。下表按每批计算，单位 µs，计时范围从入队到收到 ACK。

| 每批 | P50 | P95 | P99 |
| --- | ---: | ---: | ---: |
| Message × 1 | 139.429 | 211.774 | 282.325 |
| PackedForward × 64 | 219.174 | 327.132 | 419.922 |

## 2026-12-25 有在途批次时重启

运行 `pwsh -NoProfile -File integration/inflight.ps1`。代理先看到了 Fluent Bit 对 ID 701 的 ACK，等 stdout 出现记录后重启接收端，随后丢弃 ACK、断开客户端。重试的帧与首次逐字节相同，第二次 ACK 转交给客户端。接收端出现两次 ID 701，发送端只有一条已确认记录、一次重试、零待处理。业务侧需要按 ID 去重。其他故障和协议测试见[场景索引](../docs/verification.md)。

<a id="soak-021"></a>

## 2026-12-27 · 0.2.1 间歇投递 24 小时

12 月 26 日 20:50 至 27 日 20:50（北京时间），单个 Linux Native 调试版 CLI 进程以 PackedForward 模式向 Fluent Bit 4.2.3 发送 1,441 轮日志，每轮 128 条，轮间休眠 60 秒。发送容器运行 86,401.11 秒，计时包含轮间等待，接收端停止和 ID 比对在计时结束后执行。

[发送脚本](soak-sender.sh)记录投递统计和进程内存，[核对脚本](soak.ps1)检查客户端计数，再遍历 Fluent Bit 输出。ID 1 至 184,448 各出现一次。全部事件收到匹配 ACK，失败、结果不确定、丢弃、重试和待处理计数均为 0。ACK 丢失时重试仍可能产生重复，见[故障实测](inflight.ps1)。

| 观测项 | 本次结果 |
| --- | --- |
| 待发队列峰值 | 128 条、4,224 字节，上限 512 条、32 KiB |
| 在途批次峰值 | 128 条、4,224 字节，上限 128 条、8 KiB |
| 发送端 VmRSS | 425,481 次采样，首次 2,944 KiB，第 10 次、峰值和末次均为 3,456 KiB（3.375 MiB） |

[原始汇总 JSON](soak-0.2.1.json) 保留脚本输出。采样间隔约 200 ms，可能漏掉瞬时峰值。本场景检验间歇投递与连接复用，持续高负载见上方批量测试。

从仓库根目录执行以下命令可重建镜像并复跑。本轮使用已核对版本的 0.2.1 镜像，启动时加了 `-SkipBuild`。

```powershell
pwsh -NoProfile -File integration/soak.ps1 -Rounds 1441 -EventsPerRound 128 -PauseSeconds 60
```

## 2026-12-24 持续投递 24 小时（历史记录）

12 月 23 日至 24 日在 Docker Desktop 的 Linux 容器中运行。单个 MoonForward Native CLI 进程使用 PackedForward 和 ACK，向 Fluent Bit 4.2.3 每轮发送 128 条，轮间等待 60 秒，共 1,441 轮。测试覆盖间歇投递和空闲连接复用。计时覆盖发送和轮间等待。

```powershell
pwsh -NoProfile -File integration/soak.ps1 -Rounds 1441 -EventsPerRound 128 -PauseSeconds 60
```

脚本返回 PASS。客户端接受并确认 184,448 条，失败、结果不确定、丢弃、重试和待处理计数均为 0。脚本读取接收端输出，核对 ID 从 1 到 184,448，每个恰好出现一次。ACK 丢失后重试仍可能造成重复，详见[投递语义](../docs/delivery.md)。

| 指标 | 实测峰值 | 配置上限 |
| --- | ---: | ---: |
| 待发队列 | 128 条 / 4,224 字节 | 512 条 / 32 KiB |
| 在途批次 | 128 条 / 4,224 字节 | 128 条 / 8 KiB |

每约 200 ms 采样一次发送进程的 VmRSS，共 425,503 个样本。首样本为 1,536 KiB，第 10 个样本为 3,456 KiB，采样峰值与末样本均为 3,584 KiB（3.5 MiB）。该数据只覆盖发送进程，采样间隔内的瞬时变化可能遗漏。

脚本输出的原始统计如下。

```json
{"rounds":1441,"eventsPerRound":128,"seconds":86401.02,"confirmed":184448,"peakQueuedEvents":128,"peakQueuedBytes":4224,"peakInFlightEvents":128,"peakInFlightBytes":4224,"senderRssKiB":{"samples":425503,"firstKiB":1536,"tenthKiB":3456,"peakKiB":3584,"lastKiB":3584}}
```

## 2026-12-24 Windows 全新克隆复测

启用 Git 的 `core.autocrlf=true`，从提交 `9458353` 全新克隆，在 PowerShell 7.7 和 Docker Desktop 的 Linux 容器中运行。仓库通过 `.gitattributes` 保留脚本中的 LF，避免内嵌的 Linux 命令读到额外的回车符。

- `verify.ps1 -Receiver Both` 通过 44 项 Native 测试。Fluent Bit 和 Fluentd 各确认 5 条，CLI 文件输入、背压和中断场景均通过。
- `consumer.ps1 -SkipBuild` 分别从 Mooncakes 0.1.0 和本地源码构建独立示例。Fluent Bit 收到 6 条，字段和时间戳全部匹配。
- `recovery.ps1 -SkipBuild` 重启接收端后确认 ID 1、2、3，拒绝 ID 4，待处理为 0。

## 2026-12-22 初次双接收端验证

2026-12-22 在 Linux 容器中验证，使用 MoonBit Native 0.1.20261207、moonbitlang/async 0.22.4、Fluent Bit 4.2.3 和 Fluentd 1.19。Native 静态检查、构建和 18 项测试均通过。

```powershell
pwsh -NoProfile -File integration/verify.ps1 -Receiver Both
pwsh -NoProfile -File integration/benchmark.ps1 -Events 10000
```

历史更正：当时接收端输出了五条记录。旧 Demo 只有 Message 和 Forward 请求了 ACK，覆盖三条记录。PackedForward 的两条记录仅核对了接收内容。下列是从两个真实接收端分别解析并核验的结果：

```text
moonforward.message|1766000000.123456789|1|request complete
moonforward.forward|1766000000.123456789|1|request complete
moonforward.forward|1766000001.987654321|2|worker complete
moonforward.packed|1766000000.123456789|1|request complete
moonforward.packed|1766000001.987654321|2|worker complete
```

CLI 通过标准输入读取两条日志，确认 2 条，关闭后待处理数为 0。可控 TCP 测试分别验证了断线后复用同一 Chunk ID 重试、分段 ACK、错误 ACK、队列满的三种策略和关闭后拒绝入队。

## 万条日志对比

同一台机器、Docker 本地网络、同一 Fluent Bit 配置，开启 ACK。Message 和 PackedForward 各发送 10,000 条。计时包含启动发送容器和读取输入，排除接收端启动与测试镜像构建。接收端逐条核对 ID，均无缺失、重复或重试。

| 模式 | 用时 | 吞吐量 | 接收端唯一 ID |
| --- | ---: | ---: | ---: |
| Message | 1.811 s | 5,521 条/s | 10,000 |
| PackedForward | 0.647 s | 15,465 条/s | 10,000 |

这是单机单次采样，覆盖正常投递吞吐，未测长时间资源增长或跨网络延迟。

## 主分支的 Fluent Bit 重启实测

2026-12-22 运行 `pwsh -NoProfile -File integration/recovery.ps1`。测试脚本确认 ID 1 已在 Fluent Bit 输出后停止接收端。此时客户端仍在运行，接收两条待发记录，并因队列达到两条上限而拒绝 ID 4。脚本等待客户端进入重试后才启动接收端，最后停止容器并核对完整接收日志。

连续两次复测均收到 ID 1、2、3，各一次。客户端均报告接受 3、确认 3、拒绝 1、待处理 0，重试次数分别为 3 和 2。两次从发出重启命令到发送进程退出分别用时 1049 ms 和 928 ms，这些数据包含 Docker 启动开销，仅代表本地容器测试。

## 主分支的 CLI 中断实测

通过 `integration/verify.ps1` 保持 CLI 的标准输入管道打开。收到前两条日志后给真实发送进程发送 SIGINT。接收端正常时，第三条不足一批的日志也收到 ACK，CLI 输出确认 3、待处理 0，随后以 130 退出。第二个场景在发送信号前暂停接收端，CLI 在 350 ms 排空期限耗尽后报告确认 2、待处理 1，并以 130 退出。容器启用 Docker init 转发信号。

## 2026-12-23 持续投递和内存采样

运行 `pwsh -NoProfile -File integration/soak.ps1 -Rounds 120 -EventsPerRound 1000`。同一个 Linux Native CLI 进程每轮读取 1000 条 JSON Lines，轮间间隔 1 秒，启用 ACK 和 PackedForward。总用时 120.31 秒，Fluent Bit 4.2.3 收到 120,000 条带唯一 ID 的日志。发送端确认 120,000 条，无失败、重试或未完成事件。

每约 200 ms 读取发送进程的 `/proc/<pid>/status` 中的 `VmRSS`，共 589 个样本。启动阶段首样本为 256 KiB，第 10 个样本、采样峰值和末样本均为 3328 KiB。该短测仅采样发送进程。

## 2026-12-23 独立 MoonBit 调用方验证（历史版本 0.1.0）

运行 `pwsh -NoProfile -File integration/consumer.ps1`。脚本在独立目录分别使用 Mooncakes 的 `wjw8848/moonforward@0.1.0` 和通过 `moon.work` 引入的当前源码。每种依赖都先运行请求日志示例，再从 README 提取 MoonBit 代码块，替换入口并重新编译运行。

两次运行各确认 3 条示例日志和 1 条首页日志。脚本核对 Fluent Bit 输出的 8 条记录，包括标签、纳秒时间戳、请求 ID、状态码和示例中的请求路径。首页示例的 `req-42` 使用固定时间戳 `1766000000.123456789`，便于检查纳秒精度。

## 2026-12-23 ACK 延迟

运行 `pwsh -NoProfile -File integration/latency.ps1 -Samples 500`。在同一台机器的 Docker 本地网络使用 Fluent Bit 4.2.3。每种模式先预热 10 批，再按顺序测量 500 批。每批在第一条日志入队前开始计时，调用 `flush()` 获得整批 ACK 后结束计时。每次测量都核对累计确认数。

| 每批发送方式 | P50 | P95 | P99 |
| --- | ---: | ---: | ---: |
| Message × 1 | 128.165 µs | 200.978 µs | 233.516 µs |
| PackedForward × 64 | 206.765 µs | 338.380 µs | 404.037 µs |

分位数按最近秩计算。两组分别确认 510 条和 32,640 条（含预热）。结果为每批耗时的单机采样。计时包含编码和等待接收端 ACK，排除启动和预热，也不衡量最终存储延迟。

## CLI 队列满策略

在 `integration/verify.ps1` 中把待发队列设为 1 条，保持 60 秒合批等待窗口并输入 ID 401、402、403。配置 `reject` 时，Fluent Bit 只收到 ID 401，统计拒绝 2 条。配置 `drop-oldest` 时，Fluent Bit 只收到 ID 403，统计淘汰 2 条。两次均确认 1 条、待处理为 0，并以状态 1 退出。测试保留了 `wait` 模式用同样大小的队列完整发送的场景。

## IPv6 端到端

运行 `pwsh -NoProfile -File integration/verify.ps1 -Receiver Both -IncludeIPv6`。IPv6 子场景让发送端与 Fluent Bit 4.2.3 运行在不同容器，通过独立 Docker 网络通信。脚本从接收端获取实际 IPv6 地址，使用 `[IPv6]:24224` 连接。库的三种帧共确认 5 条，接收端核对标签、消息字段及纳秒时间戳。CLI 同样通过该地址确认 2 条 JSON Lines 记录，Fluent Bit 输出的 ID 为 101、102。

## 队列峰值验证

运行 `pwsh -NoProfile -File integration/soak.ps1 -Rounds 40 -EventsPerRound 1000`。Fluent Bit 在约 40 秒内收到 40,000 条唯一记录，无缺失、重复或重试。实际待发队列峰值为 512 条、18,944 字节，配置上限为 512 条、32 KiB。在途批次峰值为 128 条、4,736 字节，配置上限为 128 条、8 KiB。字节数只计算编码后的事件。

重启恢复场景还核对了待发队列峰值为 2 条、在途峰值为 1 条，和该场景的配置一致。

## 紧凑整数编码

字节级测试覆盖正、负整数在 MessagePack 各长度之间的边界。CLI 向真实 Fluent Bit 发送 64 位有符号整数两端，以及 -32769 和 4294967295。接收端逐项核对，四个值保持精确。

按前一节相同配置复测 40,000 条，确认数一致，仍无缺失、重复或重试。队列和在途批次仍分别达到 512 和 128 条，编码后字节峰值从 18,944 降到 15,872、从 4,736 降到 3,968，两者约下降 16%。发送进程的 RSS 采样峰值仍为 3584 KiB。

## JSON Lines 文件流

集成测试用实际 CLI 读取两份文件。第一份含一条超过 8192 字节读取块且没有末尾换行的记录，Fluent Bit 完整接收了 ID 501 和全部 9000 个载荷字符。第二份使用 CRLF 且第 2 行有语法错误，CLI 报告行号、以 2 退出，并在退出前确认第 1 行的 ID 502；第 3 行没有投递。本地另有跨读取块的 256 KiB 边界、无效 UTF-8 和重复键测试。

## 并发客户端回归

`tcp/concurrency_wbtest.mbt` 用本地 TCP 接收端控制 ACK 时机。测试证明较晚入队的日志不会延长正在等待的 `flush()`，并逐帧核对按字节拆成的两个批次继续使用同一条连接。4 个生产任务在 3 条待发队列上限下并发投递 100 条，接收端核对了每个生产任务的顺序和全部 ID，最终未拒绝或丢弃记录。

在 Linux Native 容器中连续运行该文件 10 次，三项测试共 30 次均通过。

## 2026-12-24 Windows 原生验证

在 Windows x64 使用 MSVC 14.44.35207、Windows SDK 10.0.26100.0 和 MoonBit 0.1.20261126 构建。原生静态检查及 44 项测试通过，CLI 实际运行并向通过本机端口访问的 Fluent Bit 4.2.3 投递 2 条记录，接收端核对 ID 为 601、602，发送端确认 2 条，待处理为 0。异步依赖编译时报告一条 EINVAL 宏重定义警告。中断退出行为见下节。

## Windows 原生 Ctrl+C

在 x64 Native Tools 命令行运行 `pwsh -NoProfile -File integration/windows-interrupt.ps1`。验证脚本在独立 Windows 控制台中运行原生 CLI，保持标准输入打开，收到两条已发送记录后发送真正的 Ctrl+C 控制事件。接收端可用时，第三条待发日志在退出前获得 ACK，统计为确认 3 条、待处理 0 条。人为暂停接收端后，350 ms 的关闭期限触发，统计为确认 2 条、待处理 1 条。两种情况均使用 Windows 中断退出状态 0xC000013A。
