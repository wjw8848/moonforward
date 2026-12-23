///|
test "CLI maps numeric limits and wire settings to the client config" {
  let (config, file) = parse_options(
    [
      "--mode=forward", "--no-ack", "--batch-events=3", "--batch-bytes=64", "--queue-events=5",
      "--queue-bytes=128", "--flush-ms=0", "--timeout-ms=450", "--retries=0", "--close-timeout-ms=5000",
      "--", "forward-receiver:24224", "cli.test", "events.jsonl",
    ][:],
  )
  assert_eq(file, "events.jsonl")
  assert_eq(config.address, "forward-receiver:24224")
  assert_eq(config.tag, "cli.test")
  assert_true(config.mode is Forward)
  assert_false(config.ack)
  assert_eq(config.max_batch_events, 3)
  assert_eq(config.max_batch_bytes, 64)
  assert_eq(config.max_queue_events, 5)
  assert_eq(config.max_queue_bytes, 128)
  assert_eq(config.batch_wait_ms, 0)
  assert_eq(config.timeout_ms, 450)
  assert_eq(config.retries, 0)
  assert_eq(config.close_timeout_ms, 5000)
}

///|
test "invalid CLI sizes, strings, overflow and inconsistent budgets fail" {
  for
    argument in [
      "--batch-events=0", "--flush-ms=-1", "--timeout-ms=", "--retries=+2", "--queue-events=2147483648",
      "--queue-bytes=128", "--unknown=1", "--retries", "--mode=compressed",
    ] {
    let result = Ok(parse_options([argument, "localhost:24224", "test"][:])) catch {
      err => Err(err)
    }
    assert_true(result is Err(UsageError(_)))
  }
}

///|
test "CLI retains default ACK batching and standard input" {
  let (config, file) = parse_options(["127.0.0.1:24224", "test"][:])
  assert_eq(file, "-")
  assert_true(config.ack)
  assert_true(config.mode is PackedForward)
  assert_eq(config.max_batch_events, 128)
}

///|
test "CLI selects queue overflow policies and rejects unknown values" {
  let (wait, _) = parse_options(
    ["--backpressure=wait", "localhost:24224", "test"][:],
  )
  assert_true(wait.backpressure is Wait)
  let (reject, _) = parse_options(
    ["--backpressure=reject", "localhost:24224", "test"][:],
  )
  assert_true(reject.backpressure is Reject)
  let (drop, _) = parse_options(
    ["--backpressure=drop-oldest", "localhost:24224", "test"][:],
  )
  assert_true(drop.backpressure is DropOldest)
  let result = Ok(
    parse_options(["--backpressure=unlimited", "localhost:24224", "test"][:]),
  ) catch {
    err => Err(err)
  }
  assert_true(result is Err(UsageError(_)))
}
