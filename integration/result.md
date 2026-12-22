# 投递与验收验证

2026-12-22 在 Linux 容器中验证，使用 MoonBit Native 0.1.20261207、moonbitlang/async 0.22.4、Fluent Bit 4.2.3 和 Fluentd 1.19。Native 静态检查、构建和 18 项测试均通过。

```powershell
pwsh -NoProfile -File integration/verify.ps1 -Receiver Both
pwsh -NoProfile -File integration/benchmark.ps1 -Events 10000
```

两个接收端均返回三种模式的匹配 ACK。下列是从两个真实接收端分别解析并核验的结果：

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
