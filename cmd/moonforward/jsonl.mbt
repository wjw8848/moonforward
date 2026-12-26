///|
suberror InputError {
  BadJson(String)
  TooDeep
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
  // Reject excessive depth before JSON allocation and recursive conversion.
  let mut depth = 0
  let mut quoted = false
  let mut escaped = false
  for byte in line {
    if escaped {
      escaped = false
    } else if quoted && byte == b'\\' {
      escaped = true
    } else if byte == b'"' {
      quoted = !quoted
    } else if !quoted {
      if byte == b'{' || byte == b'[' {
        depth += 1
        if depth > 128 {
          raise TooDeep
        }
      } else if byte == b'}' || byte == b']' {
        if depth == 0 {
          raise ExpectedObject
        }
        depth -= 1
      }
    }
  }
  let text = @utf8.decode(line)
  let parsed = @json.parse(
    text,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    err =>
      raise BadJson(
        err.to_string().replace(old="at line 1, column", new="at column"),
      )
  }
  match parsed {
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
    BadJson(detail) => raise InvalidLine(line, detail)
    TooDeep => raise InvalidLine(line, "JSON nesting exceeds 128 containers")
    ExpectedObject => raise InvalidLine(line, "expected a JSON object")
    NumberOutOfRange => raise InvalidLine(line, "number out of range")
    _ => raise InvalidLine(line, "invalid UTF-8")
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
    @tcp.EventTooLarge =>
      raise InvalidLine(line, "encoded event exceeds --batch-bytes")
    _ => raise InvalidLine(line, "event cannot be encoded")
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
