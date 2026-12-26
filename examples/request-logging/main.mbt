///|
fn request_log(
  id : String,
  path : String,
  status : Int64,
  duration_ms : Int64,
  nanos : UInt32,
) -> @moonforward.Event {
  {
    time: EventTime(1_766_000_000U, nanos),
    record: {
      "request_id": Text(id),
      "path": Text(path),
      "status": Integer(status),
      "duration_ms": Integer(duration_ms),
    },
  }
}

///|
async fn main {
  let (address, tag) = match @env.args() {
    [_] => ("127.0.0.1:24224", "app.requests")
    [_, address, tag] => (address, tag)
    _ => {
      println("Usage: moon run --target native . -- [HOST:PORT TAG]")
      @env.exit(2)
    }
  }
  let events = [
    request_log("req-1", "/health", 200L, 3L, 100U),
    request_log("req-2", "/orders", 201L, 47L, 200U),
    request_log("req-3", "/unknown", 404L, 8L, 300U),
  ]
  let config = @tcp.Config::defaults(address, tag)
  let stats = @tcp.with_client(config, client => {
    for event in events {
      client.enqueue(event)
    }
    client.close()
  })
  println("Acknowledged \{stats.acknowledged}/\{events.length()} request logs")
  if stats.acknowledged != events.length().to_int64() || stats.pending != 0 {
    @env.exit(1)
  }
}
