///|
suberror RecoveryDemoError {
  InitialDeliveryFailed
  MissingOutageSignal
  ExpectedQueueRejection
  UnexpectedDeliveryTotals
}

///|
fn recovery_event(id : Int64) -> @moonforward.Event {
  { time: Seconds(1_766_000_000L), record: { "id": Integer(id) }, }
}

///|
async fn run_recovery_demo(address : String) -> Unit {
  let config = {
    ..@tcp.Config::defaults(address, "moonforward.recovery"),
    mode: Message,
    max_queue_events: 2,
    backpressure: Reject,
    timeout_ms: 500,
    retries: 20,
    close_timeout_ms: 40000,
  }
  @tcp.with_client(config, client => {
    client.enqueue(recovery_event(1L))
    if client.flush().acknowledged != 1L {
      raise InitialDeliveryFailed
    }
    @stdio.stdout.write("INITIAL_ACK\n")
    if @stdio.stdin.read_until("\n") is None {
      raise MissingOutageSignal
    }
    client.enqueue(recovery_event(2L))
    client.enqueue(recovery_event(3L))
    let rejected = Ok(client.enqueue(recovery_event(4L))) catch {
      err => Err(err)
    }
    if !(rejected is Err(@tcp.QueueFull)) {
      raise ExpectedQueueRejection
    }
    @async.with_timeout(10000, () => {
      while client.stats().retries == 0L {
        @async.sleep(20)
      }
    })
    @stdio.stdout.write("OUTAGE_RETRY\n")
    let stats = client.close()
    @stdio.stdout.write(@json.to_json(stats).stringify() + "\n")
    if stats.accepted != 3L ||
      stats.acknowledged != 3L ||
      stats.rejected != 1L ||
      stats.pending != 0 ||
      stats.failed != 0L ||
      stats.uncertain != 0L ||
      stats.dropped != 0L ||
      stats.peak_queued_events != 2 ||
      stats.peak_in_flight_events != 1 {
      raise UnexpectedDeliveryTotals
    }
  })
}
