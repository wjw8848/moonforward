# Changelog

## 0.2.1

- Bound JSON Lines input to 128 containers including the root before recursive conversion. A deeper record now reports its line and drains earlier events.
- Request and validate three chunk ACKs for five demo records. The 0.2.0 demo requested two ACKs covering three records, although it reported all five.
- Validate configuration before opening files. Missing files and misplaced options exit 2. Prefix a filename beginning with `--` with `./`. Inspect pending after a close timeout (exit 1).
- Add `Config::validate()` for preflight checks, shared by the CLI and TCP client. Update diagnostics and installation checks for a fresh Mooncakes index.

## 0.2.0

### Upgrade from 0.1.0

Calls to `Config::defaults` and `with_client` keep their existing arguments.
The `Stats` struct and CLI JSON gain four peak counters. Allow additional keys in
strict JSON readers. Revisit exhaustive error matches for the new endpoint and
encoding errors. Oversized or deeply nested records can fail during admission.
With ACK off, the sender reconnects per batch. For receiver confirmation, enable ACK.

### Changes

- Cross-check three wire modes against Ruby MessagePack. Require 90% protocol and TCP line coverage in CI.
- Exercise delayed ACKs, partial TCP reads followed by resets, in-flight receiver restarts and 10,000 concurrently produced events.
- Verify the installed CLI with an ordered 10,000-event input, a batch import and a disk alert stream.
- Add English installation instructions, a troubleshooting guide and a test index.

- Verify Windows native Ctrl+C with a private console, including drain completion and deadline expiry against Fluent Bit.

- Verify flush boundaries, byte-based batch splitting, ACK connection reuse, and ordering under concurrent producers.

- Parse complete JSON Lines directly from input chunks and buffer only split lines. Verify boundary cases and file-delivery error handling.

- Use compact MessagePack integer encodings and verify signed 64-bit bounds through Fluent Bit.

- Report peak queued and in-flight event counts and encoded bytes. Check the reported capacity during restart and sustained-delivery tests.

- Verify library and CLI delivery over an isolated IPv6 Docker network and apply consistent port validation to bracketed addresses.

- Expose waiting, rejection and oldest-event eviction through the CLI with overflow statistics and a nonzero exit status.

- Measure per-batch ACK latency with a monotonic clock and report P50, P95 and P99 for both single-event and packed frames.

- Add a standalone MoonBit request logging example and test it as an external consumer of both the registry package and source.

- Exercise multiple input bursts through one CLI process with exact receiver-side ID verification and RSS samples.

- Drain accepted CLI events on interruption, report unfinished work at the deadline, and exercise SIGINT with a live receiver.

- Expose batching, queue, retry and shutdown limits as CLI options with input validation.

- Reproduce a real Fluent Bit restart in CI and verify reconnect, queue rejection and final event IDs.

- Resolve hostnames and container service names for one-shot and queued delivery. Verify both receiver deployments over Docker DNS.

- Write PackedForward entries directly to the request buffer. Verify bin8, bin16 and bin32 boundaries and reject oversized frames before copying entries.

- Enforce the entry byte budget during encoding and reject records deeper than 128 containers.

- Open a new TCP connection for each batch when ACK is disabled, so receivers can close after every frame.
- Cover delayed and oversized ACKs, byte-based admission, timed batching and close timeout recovery.

## 0.1.0

- Message, Forward and PackedForward frames with EventTime and chunk options.
- Native TCP client with ACK, finite reconnect and retry, bounded batching, backpressure, flush and close.
- JSON Lines CLI for files and standard input, with delivery totals and exit codes.
- Reproducible interoperability verification for Fluent Bit and Fluentd, plus a throughput benchmark.
