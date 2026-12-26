# 把支付耗时告警发送到 Fluent Bit

在本机 24224 端口启动 Forward 输入，安装 MoonBit Native 工具链和 MoonForward CLI。在仓库根目录用 Bash 执行以下命令。

```bash
set -eo pipefail
moon update
moon install wjw8848/moonforward/cmd/moonforward@0.2.1
cd examples/moonlog
moon run --target native . | moonforward 127.0.0.1:24224 moonforward.checkout
```

[应用](main.mbt)通过 Moonlog 0.7.1 的 Pino 布局向标准输出写一条 JSON。时钟固定便于核对。实际服务应传入系统时钟，诊断输出走 stderr，避免混入 JSON Lines。接收端应看到 `level=40`、`msg="slow payment"`、`elapsed_ms=1200` 和原始毫秒字段 `time=1766000000123`。Forward 帧时间取 CLI 读取时的系统时间。发送统计应为 acknowledged 1、pending 0。

该示例通过进程管道衔接两个独立模块。每条日志在管道中经过 JSON 序列化和解析。需要原始纳秒时间或由应用管理连接时，参考[直接调用库](../request-logging/)。只有示例依赖 Apache-2.0 许可的 [Moonlog](https://github.com/moonbitstack/moonlog)。

使用 Docker 时从仓库根目录执行 `pwsh -NoProfile -File integration/consumer.ps1`，脚本会自动启动 Fluent Bit 并检查收到的字段。
