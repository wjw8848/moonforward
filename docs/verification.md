# 如何复查 MoonForward

[扩展测试首次运行](https://github.com/wjw8848/moonforward/actions/runs/51794839344) · [详细实测数据](../integration/result.md) · [运行边界](delivery.md)

## 快速检查

从 [README](../README.md) 的双接收端命令开始。核对公开提交和开发过程时可从 [首次任务](https://github.com/wjw8848/moonforward/issues/1) 进入。对照 [投递语义](delivery.md) 复查三个设计问题。

- 为什么重试沿用 chunk？客户端需要校验同一批次的确认。代理丢弃 ACK 后，接收端仍可能看到两份相同记录，业务去重应使用稳定的事件 ID。
- 为什么分开限制队列和在途批次？写入中的数据需要保留到确认或耗尽重试。运行 [持续断连测试](../integration/result.md) 可以分别查看两组峰值，并按接纳、拒绝、失败和确认核对总数。
- 为什么同时测独立解码器和接收端？Ruby 可逐字节定位格式差异，Fluent Bit 和 Fluentd 能检验实际插件能否识别时间、字段并返回确认。

在仓库根目录打开 PowerShell 7.4+，Docker 使用 Linux 容器。第一行构建发送镜像。其余脚本复用该镜像，源码变化后重新构建。可在独立终端执行每一行。出现非零退出码时先检查该行。

```powershell
pwsh -NoProfile -File integration/verify.ps1 -Receiver Both
pwsh -NoProfile -File integration/contract.ps1 -SkipBuild
pwsh -NoProfile -File integration/consumer.ps1 -SkipBuild -SourceOnly
pwsh -NoProfile -File integration/recovery.ps1 -SkipBuild
pwsh -NoProfile -File integration/inflight.ps1 -SkipBuild
docker run --rm -v "${PWD}/integration/cli_faults.py:/faults.py:ro" --entrypoint python3 moonforward-smoke:local /faults.py
docker run --rm -v "${PWD}/integration/coverage.sh:/coverage.sh:ro" --entrypoint sh moonforward-smoke:local /coverage.sh
```

协议比对使用 Fluentd 镜像自带的 Ruby MessagePack。它从 TCP 读取原始字节，按预期 ID 和字段逐条验证，再用收到的时间、标签及 chunk 独立编码参考帧，要求字节完全相等。参考实现还生成 ACK。对固定时间的交叉检查由两个真实接收端完成。测试工具里的 Ruby 和 Python 只在集成测试中使用。

在分支推送和拉取请求中，工作流使用 `-SourceOnly`。版本标签与手动触发的工作流默认从 Mooncakes 安装 CLI 和库，并在独立目录核对示例。检查时请核对脚本打印的 source 或 registry。用 `moon test --target wasm-gc .` 验证纯协议包。Windows x64 Native Tools 中用下列命令复跑发布构建。

```powershell
moon test --target native
moon build --target native --release cmd/moonforward
python integration/input_limits.py _build/native/release/build/cmd/moonforward/moonforward.exe
```

[JSON 输入测试](../integration/input_limits.py)覆盖深层对象、数组、转义字符串、字节边界、非法参数和关闭超时。[独立接收端](../integration/contract.rb)检查三帧的 chunk，模拟缺失和错误 ACK，要求 Demo 在这两种情况下均报错退出。

### 首轮问题复查

| 首轮发现 | 复查入口 | 可观察结果 |
| --- | --- | --- |
| 交付版本错配 | [消费方脚本](../integration/consumer.ps1)、[构建脚本](../integration/verify.ps1) | 模块、外部应用、安装说明和 CLI 版本一致。历史结果按当次版本查阅。 |
| 第三帧遗漏 ACK | [Demo](../cmd/demo/main.mbt)、[反例](../integration/contract.ps1) | 三帧覆盖五条。PackedForward 缺少 ACK 或收到旧 ACK 时退出失败。 |
| 深层输入崩溃 | [进程回归](../integration/input_limits.py)、[转换边界](../cmd/moonforward/jsonl_wbtest.mbt) | 128 层可发送，129、5000 和 40000 层退出 2 并打印行号和统计。 |
| 参数、文件及错误提示 | [CLI 回归](../integration/input_limits.py)、[用法](../README.md) | 先检查地址与配置，再打开文件。缺文件和选项位置错误均退出 2。 |
| 中断和关闭 | [Windows 测试](../integration/windows-interrupt.py)、[投递语义](delivery.md) | 排空和超时分别检查 pending。输入错误同时遇到排空失败时保留两个诊断并退出 1。 |

## 48 个原始场景

场景编号沿用立项时的测试清单。一个测试可以覆盖多个场景。Native 测试按文件定位，表中脚本均在上面的命令中执行。

| 场景 | 观察点 | 代码或脚本 |
| --- | --- | --- |
| P01 | Message 单条解码、独立重编码和 ACK | [contract.rb](../integration/contract.rb) |
| P02 | Forward 单帧 100 条，逐个核对 ID、字段及顺序 | [contract.ps1](../integration/contract.ps1) |
| P03 | PackedForward 二进制载荷解出 100 条连续事件 | [contract.rb](../integration/contract.rb) |
| P04、P05 | 中文、月亮 Emoji、制表符、引号、反斜杠、数组与嵌套对象 | [参考接收端](../integration/contract.rb) · [字段类型](../record_wbtest.mbt) |
| P06 | 整数正负分界、字符串 UTF-8 长度及容器边界 | [整数](../integer_wbtest.mbt) · [字符串](../string_wbtest.mbt) · [容器](../container_wbtest.mbt) |
| P07、P08 | 零纳秒、999999999 纳秒与越界，比较大端字节 | [时间编码](../time_wbtest.mbt) |
| P09 | 每个 chunk 解码为 16 字节，再编码与原串相同 | [Chunk 与故障测试](../tcp/faults_wbtest.mbt) |
| P10 | 截断、错误映射、错误键、超长前缀。超大长度在读取正文前拒绝 | [异常帧](../tcp/faults_wbtest.mbt) · [长度限制](../tcp/reliability_wbtest.mbt) |
| R01、R02、R03 | 接受分段匹配的 ACK，错误 ID 进入结果不确定计数 | [可控接收端](../tcp/client_wbtest.mbt) |
| R04 | 对方已读完但不回 ACK，检查重连后帧和 chunk 一致 | [超时重试](../tcp/reliability_wbtest.mbt) |
| R05 | 读取 1024 字节后断开，复查第二次尝试及未获 ACK 的终态 | [TCP 故障注入](../integration/cli_faults.py) |
| R06、R08 | 先拒绝连接再启动监听。另测持续拒绝时有限重试、failed 和 pending | [启动时序与故障](../tcp/faults_wbtest.mbt) |
| R07 | 确认 ID 1，停机后收下 2、3，拒绝 4，重启后核对 1、2、3 | [恢复](../integration/recovery.ps1) |
| R09 | 旧连接迟到 ACK，当前批次收到前一批的 ACK，均不能误确认 | [过期连接](../tcp/faults_wbtest.mbt) · [错批](../integration/cli_faults.py) |
| R10 | 关闭 ACK 后只统计本地写完，每批新建连接 | [无 ACK](../tcp/reliability_wbtest.mbt) |
| Q01、Q12 | 100 条队列拒绝第 101 条，连接持续被拒时继续生产，检查峰值、失败与重试 | [队列压力](../tcp/faults_wbtest.mbt) |
| Q02、Q03、Q04 | 等待者恢复、拒绝新事件、淘汰最旧待发事件，核对实际接收 ID | [策略](../tcp/client_wbtest.mbt) · [CLI](../integration/verify.ps1) |
| Q05、Q07 | 编码超限立即拒绝，小批次到时自动发出 | [批次限制](../tcp/reliability_wbtest.mbt) |
| Q06 | 4 个生产者各发 2500 条，3 条队列，检查每个来源的顺序及全部 ID | [并发](../tcp/concurrency_wbtest.mbt) |
| Q08 | 同一地址、两个不同 Tag 的客户端交替写入，分别核对两个批次。Tag 为客户端配置项 | [标签隔离](../tcp/faults_wbtest.mbt) |
| Q09 | 控制 ACK，刷新只等待调用时已接受的前缀 | [刷新](../tcp/concurrency_wbtest.mbt) |
| Q10、Q11 | 重复关闭，唤醒被阻塞的生产者，关闭超时后再次等待 | [关闭竞争](../tcp/faults_wbtest.mbt) · [关闭期限](../tcp/reliability_wbtest.mbt) |
| C01、C02、C03 | 文件、标准输入、EOF、跨块、错误行号和此前事件排空 | [CLI 验证](../integration/verify.ps1) |
| C04 | 非法端口和队列配置以 2 退出 | [地址](../integration/cli_faults.py) · [配置](../integration/verify.ps1) |
| C05、C08 | 空输入计数为 0。在 48 MiB 容器中读超过 64 MiB 的文件，确认 65,536 条 | [文件测试](../integration/verify.ps1) |
| C06 | 第一条确认，第二条收到过期 ACK，退出 1，确认和不确定各 1 | [部分成功](../integration/cli_faults.py) |
| C07 | 中断后排空成功或关闭期限耗尽，检查退出码和剩余计数 | [Linux](../integration/verify.ps1) · [Windows](../integration/windows-interrupt.ps1) |
| I01、I02、I04、I05 | Fluent Bit 和 Fluentd 各自核对三帧五条、纳秒及真实 ACK | [互操作](../integration/verify.ps1) |
| I03、I08 | 独立项目使用 Mooncakes 与本地源码，安装 CLI 后逐条检查 10,000 个顺序 ID、时间和来源 | [消费方](../integration/consumer.ps1) |
| I06 | 停机、积压、队列满、恢复、排空 | [重启](../integration/recovery.ps1) |
| I07 | 转发事件后暂扣真实 ACK，重启 Fluent Bit，断开原连接，检查相同帧、同一 chunk、两份接收记录和一次确认 | [在途重启](../integration/inflight.ps1) · [代理](../integration/restart_proxy.rb) |

## 核心质量门槛

[覆盖率脚本](../integration/coverage.sh)在同一镜像中重新执行带插桩的 Native 测试，打印每个源文件的结果。核心定义为根目录协议包和 tcp 包。测试要求两个包都有可执行行，合计行覆盖率至少 95%。CLI 进程和演示程序在容器中单独运行，集成测试的进程数据没有合入 Native 单测的覆盖率。

2026-12-26 的 0.2.1 结果见[本轮记录](../integration/result.md)。Linux 和 Windows Native 各通过 54 项，Wasm GC 协议包 19 项。协议与 TCP 核心行覆盖率为 428/448（95.54%），全仓为 542/743（72.95%）。

2026-12-25 Linux Native 和 Windows MSVC 各通过 52 项。Linux Native 插桩得到核心库 422/444（95.05%），整个仓库 518/713（72.65%）。独立检查见 [CI 工作流](../.github/workflows/check.yml)。四个生产者并发共 10,000 条与独立 CLI 发送 10,000 条分属两个测试。

## 现场演示

运行 consumer.ps1 查看安装、业务字段和万条确认。运行 recovery.ps1 查看重启时积压及背压的统计。最后执行 inflight.ps1，观察两次相同 chunk 和接收端重复的业务 ID。三个脚本各自使用独立容器，方便单独重跑。演示中的代理仅用于控制 ACK 返回时机。下游如需去重，应使用应用层稳定事件 ID。

## 复查范围与依赖

- [编码](../forward.mbt)使用 MoonBit 核心库的 Buffer 直接构建 MessagePack。协议需要精确区分二进制载荷、EventTime 和整数宽度，也需要在写入前检查预算。独立 Ruby 实现用于校验字节。运行库通过 MoonBit 包管理器引入异步网络能力。
- [项目清单](../moon.mod)和[许可证](../LICENSE)采用 Apache-2.0。直接依赖 moonbitlang/async 0.22.4 的模块清单声明 Apache-2.0。参考 fluent-logger-golang 的客户端使用场景，Forward 编码、队列和重试由 MoonBit 实现。构建镜像中的 GCC 和真实接收端用于开发验证。
- 请求日志、订单文件、告警及 [Moonlog](../examples/moonlog/) 示例覆盖库、文件和管道。已部署 Forward 输入的系统可直接沿用已有的路由和存储配置。
- 本轮排查先用独立解码器重建整帧，再核对接收端输出。重启代理验证了原接收端已确认但客户端仍可能重发的情况。复现时同时看接收端 ID 和发送端统计，单独查看任一侧都会遗漏信息。

## 技术选择与生态复核

| 候选方案 | 本项目实际需要 | 选择 |
| --- | --- | --- |
| [moonbitstack/moonlog](https://mooncakes.io/docs/moonbitstack/moonlog) | 保留调用方原有日志级别、上下文及输出策略 | 把应用字段映射为 Event，协议层独立处理批次、重试和确认。 |
| [moonbit-community/serde.mbt](https://mooncakes.io/docs/moonbit-community/serde.mbt) 的 MessagePack 能力 | Forward 的 EventTime 扩展、PackedForward 的连续条目、编码时限制字节预算 | 保留专用编码器。用 Ruby MessagePack 作为交叉验证工具，降低编码器与自测共享同一错误的风险。 |
| [moonbitlang/async](https://github.com/moonbitlang/async) | Native TCP、任务取消、计时器和等待队列 | 复用异步运行时，在其上实现批次序号、背压和交付统计。 |

复核范围为包目录可查询的项目与本仓库的直接依赖。定位依据是外部应用能将日志送到已有的两个 Forward 接收端。实际接入时可从独立请求示例开始。新增依赖前应同时验证 Native 支持、编码边界、许可证、独立调用和镜像构建。

## 可追溯的开发记录

| 现象 | 处理 | 复查 |
| --- | --- | --- |
| Windows 全新克隆时嵌入 Linux 的命令含 CR，文件场景退出 127 | [固定换行策略](../.gitattributes)，脚本和示例统一 LF | [全新克隆记录](../integration/result.md)，再跑 verify.ps1 |
| 手写文档片段容易与真实调用方式偏离 | consumer.ps1 从中文首页提取源码，分别使用注册表和仓库编译 | 比较两条 req-42 的状态与纳秒值 |
| 重试与接收端重复写入的关系无法只从计数看出 | 增加可暂停 ACK 的测试代理，读取两次接收端输出 | 在途重启测试比较原始帧、chunk 与业务 ID |
| 一个客户端持续多生产者写入时，队列很小 | 让四个生产者竞争三个槽位，按来源记录最后一个 ID | 检查越界、重复、乱序、遗漏和关闭后的 pending |

## 验收复查记录

| 复查入口 | 对应交付 | 观察结果 |
| --- | --- | --- |
| [协议、架构与 API](guide.md) | 三种模式、纳秒时间、有界队列、ACK 和有限重试 | 用 Ruby MessagePack 核对 201 条记录。两个真实接收端另验固定时间。 |
| [命令行](../cmd/moonforward/) | 文件和标准输入，诊断与统计分流 | 空文件、坏行、大文件、部分失败、背压、Ctrl+C 均有断言。 |
| [版本变化](../CHANGELOG.md) | 记录版本及实现边界 | 对照 0.2.0 和 0.2.1，按首页安装 0.2.1 并检查版本。 |
| [安装与复用](../integration/consumer.ps1) | 发布库、发布 CLI、独立模块 | 独立示例、首页程序、Moonlog 和两个业务脚本逐项核对。 |
| [投递与恢复](../integration/result.md) | 重启、延迟、吞吐、队列、RSS | 24 小时投递与服务端故障分别测量。重启时在途日志可能重复。 |
| [授权](../LICENSE) | 项目清单、依赖声明与参考范围 | 核对根模块、直接依赖及参考来源，详见上节。 |

可通过[仓库任务](https://github.com/wjw8848/moonforward/issues/1)、提交记录、变更日志和 CI 对照开发过程。CI 运行短时持续投递。手工重跑 24 小时场景需执行 `pwsh -NoProfile -File integration/soak.ps1 -Rounds 1441 -EventsPerRound 128 -PauseSeconds 60`，并保持 Docker 与计算机处于运行状态。
