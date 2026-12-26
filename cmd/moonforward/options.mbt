///|
let usage : String =
  #|Usage: moonforward [OPTIONS] HOST:PORT TAG [FILE|-]
  #|Reads UTF-8 JSON Lines from FILE or stdin. Statistics are written to stdout.
  #|
  #|TAG must contain 1 to 1024 UTF-8 bytes. Use --help or --version alone.
  #|  --mode=message|forward|packed  Select the wire format (default: packed).
  #|  --no-ack                       Report local writes without waiting for an ACK.
  #|  --batch-events=N               Maximum entries per batch.
  #|  --batch-bytes=N                Maximum encoded entry bytes per batch.
  #|  --backpressure=wait|reject|drop-oldest
  #|                                 Action when the queue is full (default: wait).
  #|  --queue-events=N               Maximum entries waiting in the queue.
  #|  --queue-bytes=N                Maximum encoded entry bytes waiting in the queue.
  #|  --flush-ms=N                   Send a partial batch after N ms (0 sends immediately).
  #|  --timeout-ms=N                 Timeout per connection/write/ACK attempt.
  #|  --retries=N                    Retry attempts after the initial one (0 disables retries).
  #|  --close-timeout-ms=N           Deadline for draining at end of input.
  #|  --help, -h                     Show this help.
  #|  --version                      Show the version.

///|
suberror UsageError {
  UsageError(String)
}

///|
fn unsigned_option(
  name : String,
  value : StringView,
  minimum : Int32,
) -> Int32 raise UsageError {
  for c in value {
    if !(c is ('0'..<='9')) {
      raise UsageError("\{name} requires an integer >= \{minimum}")
    }
  }
  let parsed = @string.parse_int(value) catch {
    _ =>
      raise UsageError(
        "\{name} requires an integer from \{minimum} to 2147483647",
      )
  }
  if parsed < minimum {
    raise UsageError("\{name} requires an integer >= \{minimum}")
  }
  parsed
}

///|
fn apply_option(
  config : @tcp.Config,
  argument : String,
) -> @tcp.Config raise UsageError {
  guard argument.split_once("=") is Some((key, value)) else {
    raise UsageError("expected --option=value, got \{argument}")
  }
  let name = key.to_owned()
  match name {
    "--mode" => {
      let mode : @tcp.Mode = match value.to_owned() {
        "message" => Message
        "forward" => Forward
        "packed" => PackedForward
        _ => raise UsageError("--mode requires message, forward, or packed")
      }
      { ..config, mode, }
    }
    "--backpressure" => {
      let backpressure : @tcp.Backpressure = match value.to_owned() {
        "wait" => Wait
        "reject" => Reject
        "drop-oldest" => DropOldest
        _ =>
          raise UsageError(
            "--backpressure requires wait, reject, or drop-oldest",
          )
      }
      { ..config, backpressure, }
    }
    "--batch-events" =>
      { ..config, max_batch_events: unsigned_option(name, value, 1), }
    "--batch-bytes" =>
      { ..config, max_batch_bytes: unsigned_option(name, value, 1), }
    "--queue-events" =>
      { ..config, max_queue_events: unsigned_option(name, value, 1), }
    "--queue-bytes" =>
      { ..config, max_queue_bytes: unsigned_option(name, value, 1), }
    "--flush-ms" =>
      { ..config, batch_wait_ms: unsigned_option(name, value, 0), }
    "--timeout-ms" => { ..config, timeout_ms: unsigned_option(name, value, 1), }
    "--retries" => { ..config, retries: unsigned_option(name, value, 0), }
    "--close-timeout-ms" =>
      { ..config, close_timeout_ms: unsigned_option(name, value, 1), }
    _ => raise UsageError("unknown option \{name}")
  }
}

///|
fn parse_options(
  args : ArrayView[String],
) -> (@tcp.Config, String) raise UsageError {
  let mut config = @tcp.Config::defaults("", "")
  let mut literal = false
  let mut index = 0
  while index < args.length() {
    match args[index] {
      "--" => {
        literal = true
        index += 1
        break
      }
      "--help" | "-h" | "--version" =>
        raise UsageError("use --help or --version alone")
      "--no-ack" => config = { ..config, ack: false, }
      option if option.has_prefix("--") => config = apply_option(config, option)
      _ => break
    }
    index += 1
  }
  if config.max_batch_bytes > config.max_queue_bytes {
    raise UsageError(
      "--batch-bytes must be at most --queue-bytes (batch \{config.max_batch_bytes}, queue \{config.max_queue_bytes}). Lower --batch-bytes or increase --queue-bytes",
    )
  }
  match args[index:] {
    [_, tag] | [_, tag, _] if !literal && (tag.has_prefix("--") || tag == "-h") =>
      raise UsageError(
        "place options before HOST:PORT. Use -- before the address for literal arguments",
      )
    [address, tag] => ({ ..config, address, tag, }, "-")
    [_, _, file] if !literal && (file.has_prefix("--") || file == "-h") =>
      raise UsageError(
        "place options before HOST:PORT. Use ./ for file names starting with --",
      )
    [address, tag, file] => ({ ..config, address, tag, }, file)
    _ => raise UsageError("expected HOST:PORT TAG and optionally FILE or -")
  }
}
