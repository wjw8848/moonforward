///|
pub(all) enum Mode {
  Message
  Forward
  PackedForward
}

///|
pub suberror SendError {
  MessageNeedsOneEvent
  EmptyBatch
  InvalidTimeout
}

///|
/// Sends one frame over plain TCP with a shared connect/write deadline in
/// milliseconds. Completion means the bytes were written locally.
pub async fn send(
  address : String,
  tag : String,
  events : Array[@moonforward.Event],
  mode~ : Mode,
  timeout_ms~ : Int32 = 5000,
) -> Unit {
  if timeout_ms <= 0 {
    raise InvalidTimeout
  }
  if events.is_empty() {
    raise EmptyBatch
  }
  let bytes = match mode {
    Message => {
      if events.length() != 1 {
        raise MessageNeedsOneEvent
      }
      @moonforward.encode_message(tag, events[0])
    }
    Forward => @moonforward.encode_forward(tag, events)
    PackedForward => @moonforward.encode_packed_forward(tag, events)
  }
  let peer = @socket.Addr::parse(address)
  @async.with_timeout(timeout_ms, () => {
    let connection = @socket.Tcp::connect(peer)
    defer connection.close()
    connection.write(bytes)
  })
}
