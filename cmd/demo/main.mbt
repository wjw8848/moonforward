///|
async fn main {
  let address = match @env.args() {
    [_] => "127.0.0.1:24224"
    [_, "--recovery", address] => {
      run_recovery_demo(address)
      return
    }
    [_, "--latency", address, mode, samples] => {
      run_latency_demo(address, mode, samples)
      return
    }
    [_, address] => address
    _ => {
      println("Usage: moon run cmd/demo --target native -- [HOST:PORT]")
      @env.exit(2)
    }
  }
  let request : @moonforward.Event = {
    time: EventTime(1_766_000_000U, 123_456_789U),
    record: { "id": Integer(1), "message": Text("request complete") },
  }
  let worker : @moonforward.Event = {
    time: EventTime(1_766_000_001U, 987_654_321U),
    record: { "id": Integer(2), "message": Text("worker complete") },
  }
  @tcp.send(address, "moonforward.message", [request], mode=Message, ack=true)
  @tcp.send(
    address,
    "moonforward.forward",
    [request, worker],
    mode=Forward,
    ack=true,
  )
  @tcp.send(
    address,
    "moonforward.packed",
    [request, worker],
    mode=PackedForward,
    ack=true,
  )
  println("Received 3 matching ACKs covering 5 events from \{address}.")
}
