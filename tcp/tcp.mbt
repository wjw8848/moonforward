///|
pub using @moonforward {type Mode}

///|
pub suberror SendError {
  MessageNeedsOneEvent
  EmptyBatch
  InvalidTimeout
}

///|
/// Sends one frame over plain TCP. If ack is enabled, success means that the
/// receiver replied with the matching chunk ID.
pub async fn send(
  address : String,
  tag : String,
  events : Array[@moonforward.Event],
  mode~ : Mode,
  timeout_ms~ : Int32 = 5000,
  ack~ : Bool = false,
) -> Unit {
  if timeout_ms <= 0 {
    raise InvalidTimeout
  }
  if events.is_empty() {
    raise EmptyBatch
  }
  if mode is Message && events.length() != 1 {
    raise MessageNeedsOneEvent
  }
  let chunk = if ack { Some(new_chunk_id()) } else { None }
  let entries = events.map(@moonforward.EncodedEntry::encode)
  let bytes = @moonforward.encode_entries(tag, entries, mode, chunk?)
  let peer = @socket.Addr::parse(address)
  transmit(peer, bytes, chunk, timeout_ms)
}

///|
async fn transmit(
  peer : @socket.Addr,
  bytes : Bytes,
  chunk : String?,
  timeout_ms : Int32,
) -> Unit {
  @async.with_timeout(timeout_ms, () => {
    let conn = @socket.Tcp::connect(peer)
    defer conn.close()
    conn.write(bytes)
    if chunk is Some(id) {
      read_ack(conn, id)
    }
  })
}
