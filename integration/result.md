# Fluent Bit 投递验证记录

2026-12-18 在 Linux 容器中验证。发送端使用 MoonBit Native 0.1.20261207 和 moonbitlang/async 0.22.4，接收端为 Fluent Bit 4.2.3。

运行 `pwsh -NoProfile -File integration/verify.ps1`。Native 检查、构建和 11 项单元测试通过。发送端通过 TCP 写入三帧，验证脚本从接收端读取以下五条事件并逐条核对：

```text
[0] moonforward.message: [[1766000000.123456789, {}], {"id"=>1, "message"=>"request complete"}]
[0] moonforward.forward: [[1766000000.123456789, {}], {"id"=>1, "message"=>"request complete"}]
[1] moonforward.forward: [[1766000001.987654321, {}], {"id"=>2, "message"=>"worker complete"}]
[0] moonforward.packed: [[1766000000.123456789, {}], {"id"=>1, "message"=>"request complete"}]
[1] moonforward.packed: [[1766000001.987654321, {}], {"id"=>2, "message"=>"worker complete"}]
```

另外将发送目标改为同一容器网络内未监听的 `127.0.0.1:1`，命令以非零状态退出并报告连接被拒绝。
