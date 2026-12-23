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
fn parse_record(line : BytesView) -> Map[String, @protocol.Value] raise {
  let text = @utf8.decode(line)
  match
    @json.parse(text, reject_duplicate_keys=true, preserve_number_repr=true) {
    Object(fields) => record_from_json(fields)
    _ => raise ExpectedObject
  }
}

///|
async fn enqueue_line(
  client : @tcp.Client,
  bytes : BytesView,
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
fn check_line_size(
  partial : Buffer,
  incoming : Int32,
  line : Int64,
) -> Unit raise InputError {
  if incoming > 256 * 1024 - partial.length() {
    raise InvalidLine(line, "input exceeds 256 KiB")
  }
}

///|
async fn read_json_lines(
  input : &@io.Reader,
  visit : async (BytesView, Int64) -> Unit,
) -> Unit {
  let partial = Buffer()
  let mut number = 1L
  while input.read_some(max_len=8192) is Some(chunk) {
    let mut unread = chunk[:]
    while unread.find(b"\n"[:]) is Some(end) {
      check_line_size(partial, end, number)
      let segment = unread[:end]
      if partial.length() == 0 {
        visit(segment, number)
      } else {
        partial.write_bytesview(segment)
        visit(partial.to_bytes()[:], number)
        partial.reset()
      }
      number += 1L
      unread = unread[end + 1:]
    }
    check_line_size(partial, unread.length(), number)
    partial.write_bytesview(unread)
  }
  if partial.length() > 0 {
    visit(partial.to_bytes()[:], number)
  }
}

///|
async fn ingest(client : @tcp.Client, input : &@io.Reader) -> Unit {
  read_json_lines(input, (line, number) => enqueue_line(client, line, number))
}
