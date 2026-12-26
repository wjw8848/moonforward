# Request logging example

This independent MoonBit module consumes the public MoonForward library from Mooncakes. It sends three sample HTTP request records with request ID, path, status, duration in milliseconds, and EventTime.

With a Fluent Bit or Fluentd Forward input listening on port 24224 and a working MoonBit Native toolchain, run this from the example folder:

```sh
moon update
moon run --target native .
```

The program expects all three records to receive an ACK. The receiver should show the `app.requests` tag and IDs `req-1`, `req-2`, and `req-3`. To override the address and tag, append `-- 127.0.0.1:24224 my.requests`.

The [repository integration script](../../integration/consumer.ps1) reproduces this against Fluent Bit in a Linux container.
