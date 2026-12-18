# MoonForward

MoonForward 是面向 Fluent Bit 和 Fluentd 的 MoonBit 日志投递客户端。报名 MVP 已能通过普通 TCP 将 Message、Forward 和未压缩的 PackedForward 三种帧发给 Fluent Bit。

## 复现 Fluent Bit 投递

需要运行 Linux 容器的 Docker 和 PowerShell 7。在仓库根目录运行：

```powershell
pwsh -NoProfile -File integration/verify.ps1
```

脚本在 Linux 容器中用 MoonBit Native 检查、构建并测试客户端，然后启动 Fluent Bit 4.2.3。MoonBit 示例通过容器内的 TCP 端口发送三帧。脚本从 Fluent Bit 的输出中核对五条事件的标签、ID、消息和纳秒时间戳，缺失或多出记录均会失败。接收端不会开放宿主机端口。

如果已具备能编译 MoonBit Native 异步库的工具链和 Forward 接收端，也可以直接运行示例：

```sh
moon update
moon run cmd/demo --target native -- 127.0.0.1:24224
```

库入口在 `wjw8848/moonforward/tcp`。调用 `send` 可选择消息模式和连接/写入超时。一次调用打开一条 TCP 连接，写出一个帧后关闭。成功返回表示本地写入完成，接收结果以 Fluent Bit 的输出为准。传输错误会返回给调用方。ACK、连接复用、重试、有界队列和 JSON Lines CLI 属于后续交付。

## 协议与许可

按 [Forward v1 规范](https://github.com/fluent/fluentd/wiki/Forward-Protocol-Specification-v1) 原创实现。以 [fluent-logger-golang](https://github.com/fluent/fluent-logger-golang)（Apache-2.0）作为客户端行为的参考，不移植其源码。本项目采用 Apache-2.0。
