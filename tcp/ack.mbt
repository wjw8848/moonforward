///|
pub suberror AckError {
  MalformedAck
  MismatchedAck
}

///|
pub fn new_chunk_id() -> String {
  let bytes = Buffer()
  bytes.write_uint64_be(@random.uint64())
  bytes.write_uint64_be(@random.uint64())
  @base64.encode(bytes.to_bytes()[:], padding=true)
}

///|
async fn read_length(conn : @socket.Tcp, family : Int32) -> Int32 {
  let code = conn.read_exactly(1)[0].to_int()
  if family == 0xa0 && code >= 0xa0 && code <= 0xbf {
    return code - 0xa0
  }
  if family == 0x80 && code >= 0x80 && code <= 0x8f {
    return code - 0x80
  }
  let width = match (family, code) {
    (0xa0, 0xd9) => 1
    (0xa0, 0xda) | (0x80, 0xde) => 2
    (0xa0, 0xdb) | (0x80, 0xdf) => 4
    _ => raise MalformedAck
  }
  let bytes = conn.read_exactly(width)
  let mut length = 0
  for byte in bytes {
    length = length * 256 + byte.to_int()
    if length > 24 {
      raise MalformedAck
    }
  }
  length
}

///|
async fn read_ack(conn : @socket.Tcp, chunk : String) -> Unit {
  if read_length(conn, 0x80) != 1 || read_length(conn, 0xa0) != 3 {
    raise MalformedAck
  }
  if conn.read_exactly(3) != b"ack" || read_length(conn, 0xa0) != 24 {
    raise MalformedAck
  }
  if conn.read_exactly(24) != @utf8.encode(chunk) {
    raise MismatchedAck
  }
}
