# MoonForward

[中文](README.md) · [Native example](examples/request-logging/main.mbt) · [Test results](integration/result.md) · [License](LICENSE)

MoonForward sends structured MoonBit events and JSON Lines to an existing Fluent Bit or Fluentd Forward input over plain TCP. Use a trusted network. Each client uses a single tag and an in-memory queue and retries a finite number of times. If an ACK gets lost, the receiver can see the same event twice. Use an application event ID for deduplication.

The CLI and `@tcp.Config::defaults` enable ACK by default. For a single frame, `@tcp.send` returns after the local write unless you pass `ack=true`.

## Try both receivers

With Git, Docker running Linux containers and PowerShell 7.4+, run the following in a fresh directory. The build downloads MoonBit, its dependencies and receiver images.

```powershell
git clone https://github.com/wjw8848/moonforward.git
cd moonforward
pwsh -NoProfile -File integration/verify.ps1 -Receiver Both
pwsh -NoProfile -File integration/consumer.ps1 -SkipBuild
```

Expect five verified events per receiver in three frames. The consumer check builds an independent MoonBit app against Mooncakes and local source, runs the Chinese README example and checks 10,000 sequential IDs from the installed CLI. It also checks a [Moonlog warning](examples/moonlog/) at Fluent Bit. Use the scripts on main to refresh cached registry indexes before resolving 0.2.0.

## Use an existing receiver

The following POSIX shell commands need a MoonBit Native toolchain and a Forward listener on loopback. On Windows use the x64 Native Tools command prompt with MSVC and the Windows SDK for Native compilation. The [Docker build](integration/Dockerfile) includes the Linux C compiler settings used in CI.

```sh
moon update
moon install wjw8848/moonforward/cmd/moonforward@0.2.0
printf '%s\n' '{"id":1,"path":"/health"}' | moonforward 127.0.0.1:24224 app.web
cd examples/batch-import
sh run.sh
sh ../ops-alerts/run.sh
```

Check the JSON summary on stdout. With ACK enabled, compare acknowledged with the number of records sent and check pending, rejected, dropped, failed and uncertain. Exit status 1 signals delivery trouble. Status 2 signals invalid arguments or input. An ACK confirms receipt at the Forward input. Storage and downstream routing depend on the receiver.

To use the library, run `moon add wjw8848/moonforward@0.2.0` in an existing module or run these commands from the repository root with a running local receiver.

```sh
cd examples/request-logging
moon update
moon run --target native .
```

The example checks three HTTP requests and exits with a failure status if any confirmation is missing. For long-running apps, keep a client inside `with_client`, call `enqueue` for each event, and use `flush` at a checkpoint. Check the cumulative counters from `close` before exiting.

Run `moonforward --version` to confirm 0.2.0. Use `moonforward --help` for DNS, batching and queue controls. See the [upgrade notes](CHANGELOG.md) before migrating from 0.1.0.

## Troubleshooting

- **Connection refused** — check the input port and the address from the sender's own network namespace. Inside Docker, loopback refers to that container.
- **Uncertain delivery** — inspect the receiver for the original event ID before replay. Run `pwsh -File integration/inflight.ps1` to see ACK loss during a real restart.
- **Rejected records** — compare the encoded event size to both batch and queue budgets. Slow down producers or choose a queue policy explicitly.
- **Malformed input** — send one UTF-8 JSON object per line. The current CLI accepts up to 256 KiB before LF. Check stderr for the line number and the summary for preceding records already sent.
