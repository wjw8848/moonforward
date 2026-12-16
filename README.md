# MoonForward

MoonForward 是一个面向 Fluent Bit 和 Fluentd 的 MoonBit 日志投递客户端项目。首版的目标是让可信网络中的 MoonBit 服务通过 TCP 将结构化日志接入已有的 Forward 日志管道。

## 申报预研

目前可以编码 Forward v1 的 Message、Forward 和 PackedForward 帧，支持秒级时间戳和 EventTime。测试覆盖预期字节、嵌套字段、UTF-8 长度和时间戳范围。

```sh
moon check --target native --deny-warn
moon build --target wasm-gc
moon test --target wasm-gc
```

TCP 投递、批次确认、有界队列和 JSON Lines CLI 是后续交付。当前的 Wasm GC 测试只运行无网络的编码逻辑，客户端计划使用 Native 后端。

## 协议与许可

按 [Forward v1 规范](https://github.com/fluent/fluentd/wiki/Forward-Protocol-Specification-v1) 原创实现。以 [fluent-logger-golang](https://github.com/fluent/fluent-logger-golang)（Apache-2.0）作为客户端行为的参考，不移植其源码。本项目采用 Apache-2.0。
