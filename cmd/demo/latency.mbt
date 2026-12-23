///|
suberror LatencyError {
  InvalidLatencyArguments
  LatencyBatchUnconfirmed
}

///|
#derive(ToJson)
priv struct LatencySummary {
  mode : String
  samples : Int32
  batch_events : Int32
  warmup_batches : Int32
  acknowledged : Int64
  p50_us : Double
  p95_us : Double
  p99_us : Double
}

///|
fn nearest_rank(sorted : Array[Double], percentile : Int32) -> Double {
  sorted[(percentile * sorted.length() + 99) / 100 - 1]
}

///|
async fn run_latency_demo(
  address : String,
  label : String,
  count_text : String,
) -> Unit {
  let count = @string.parse_int(count_text) catch {
    _ => raise InvalidLatencyArguments
  }
  if count < 1 || count > 5000 {
    raise InvalidLatencyArguments
  }
  let (mode, batch_size) : (@tcp.Mode, Int32) = match label {
    "message" => (Message, 1)
    "packed" => (PackedForward, 64)
    _ => raise InvalidLatencyArguments
  }
  let events : Array[@moonforward.Event] = Array::makei(batch_size, index => {
    time: Seconds(1_766_000_000L),
    record: {
      "id": Integer(index.to_int64()),
      "message": Text("latency sample"),
    },
  })
  let warmup = 10
  let config = {
    ..@tcp.Config::defaults(address, "moonforward.latency.\{label}"),
    mode,
    max_batch_events: batch_size,
    batch_wait_ms: 0,
    retries: 0,
  }
  let samples : Array[Double] = []
  let stats = @tcp.with_client(config, client => {
    for batch in 0..<(count + warmup) {
      let start = @bench.monotonic_clock_start()
      for event in events {
        client.enqueue(event)
      }
      let snapshot = client.flush()
      let elapsed_us = @bench.monotonic_clock_end(start)
      if snapshot.acknowledged != ((batch + 1) * batch_size).to_int64() {
        raise LatencyBatchUnconfirmed
      }
      if batch >= warmup {
        samples.push(elapsed_us)
      }
    }
    client.close()
  })
  samples.sort()
  let report : LatencySummary = {
    mode: label,
    samples: count,
    batch_events: batch_size,
    warmup_batches: warmup,
    acknowledged: stats.acknowledged,
    p50_us: nearest_rank(samples, 50),
    p95_us: nearest_rank(samples, 95),
    p99_us: nearest_rank(samples, 99),
  }
  println(@json.to_json(report).stringify())
}
