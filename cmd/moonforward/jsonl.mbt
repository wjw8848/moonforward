///|
suberror InputError {
  ExpectedObject
  NumberOutOfRange
  InvalidLine(Int64, String)
}

///|
fn value_from_json(value : Json) -> @protocol.Value raise {
  match value {
    Null => Null
    True => Bool(true)
    False => Bool(false)
    String(text) => Text(text)
    Array(items) => List(items.map(value_from_json))
    Object(fields) => Object(record_from_json(fields))
    Number(number, repr~) =>
      if repr is Some(token) && !token.contains_any(chars=".eE") {
        Integer(
          @string.parse_int64(token) catch {
            _ => raise NumberOutOfRange
          },
        )
      } else {
        if !number.is_finite() {
          raise NumberOutOfRange
        }
        Float(number)
      }
  }
}

///|
fn record_from_json(
  fields : Map[String, Json],
) -> Map[String, @protocol.Value] raise {
  let record : Map[String, @protocol.Value] = Map([])
  for key, value in fields {
    record[key] = value_from_json(value)
  }
  record
}

///|
fn parse_record(line : Bytes) -> Map[String, @protocol.Value] raise {
  let text = @utf8.decode(line[:])
  match
    @json.parse(text, reject_duplicate_keys=true, preserve_number_repr=true) {
    Object(fields) => record_from_json(fields)
    _ => raise ExpectedObject
  }
}

///|
async fn enqueue_line(
  client : @tcp.Client,
  bytes : Bytes,
  line : Int64,
) -> Unit {
  let record = parse_record(bytes) catch {
    err => raise InvalidLine(line, err.to_string())
  }
  let now = @env.now()
  let timestamp : @protocol.Timestamp = if now / 1000UL <= 0xffffffffUL {
    EventTime((now / 1000UL).to_uint(), (now % 1000UL * 1000000UL).to_uint())
  } else {
    Seconds((now / 1000UL).reinterpret_as_int64())
  }
  client.enqueue({ time: timestamp, record, }) catch {
    // The client has counted this rejected record. Continue reading input.
    @tcp.QueueFull => ()
    err => raise InvalidLine(line, err.to_string())
  }
}

///|
async fn ingest(client : @tcp.Client, input : &@io.Reader) -> Unit {
  let mut line = Buffer()
  let mut size = 0
  let mut number = 1L
  while input.read_some(max_len=8192) is Some(bytes) {
    for byte in bytes {
      if byte == 0x0a {
        enqueue_line(client, line.to_bytes(), number)
        number += 1L
        line = Buffer()
        size = 0
      } else {
        if size == 256 * 1024 {
          raise InvalidLine(number, "input exceeds 256 KiB")
        }
        line.write_byte(byte)
        size += 1
      }
    }
  }
  if size > 0 {
    enqueue_line(client, line.to_bytes(), number)
  }
}
