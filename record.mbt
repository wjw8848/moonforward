///|
pub(all) enum Value {
  Null
  Bool(Bool)
  Integer(Int64)
  Float(Double)
  Text(String)
  List(Array[Value])
  Object(Map[String, Value])
}

///|
priv struct RecordEncoder {
  output : Buffer
  limit : Int32
}

///|
fn RecordEncoder::reserve(
  self : RecordEncoder,
  size : Int32,
) -> Unit raise EncodeError {
  if size > self.limit - self.output.length() {
    raise EncodedEntryTooLarge(self.limit)
  }
}

///|
fn check_record_depth(depth : Int32) -> Unit raise EncodeError {
  if depth > 128 {
    raise RecordNestingLimit
  }
}

///|
fn RecordEncoder::text(
  self : RecordEncoder,
  value : String,
) -> Unit raise EncodeError {
  // The UTF-8 payload cannot be smaller than the source code-unit count.
  self.reserve(value.length())
  let bytes = @utf8.encode(value)
  let length = bytes.length()
  let header = if length <= 31 {
    1
  } else if length <= 255 {
    2
  } else if length <= 65535 {
    3
  } else {
    5
  }
  self.reserve(header)
  if length > self.limit - self.output.length() - header {
    raise EncodedEntryTooLarge(self.limit)
  }
  write_string_bytes(self.output, bytes)
}

///|
fn RecordEncoder::record(
  self : RecordEncoder,
  fields : Map[String, Value],
  depth : Int32,
) -> Unit raise EncodeError {
  check_record_depth(depth)
  write_map_header(self.output, fields.length())
  self.reserve(0)
  // Each field takes at least one key byte and one value byte.
  if fields.length() > (self.limit - self.output.length()) / 2 {
    raise EncodedEntryTooLarge(self.limit)
  }
  for key, value in fields {
    self.text(key)
    self.value(value, depth)
  }
}

///|
fn RecordEncoder::value(
  self : RecordEncoder,
  value : Value,
  depth : Int32,
) -> Unit raise EncodeError {
  let out = self.output
  match value {
    Null => out.write_byte(0xc0)
    Bool(false) => out.write_byte(0xc2)
    Bool(true) => out.write_byte(0xc3)
    Integer(number) => write_integer(out, number)
    Float(number) => {
      out.write_byte(0xcb)
      out.write_double_be(number)
    }
    Text(text) => self.text(text)
    List(items) => {
      check_record_depth(depth + 1)
      write_array_header(out, items.length())
      self.reserve(items.length())
      for item in items {
        self.value(item, depth + 1)
      }
    }
    Object(fields) => self.record(fields, depth + 1)
  }
  self.reserve(0)
}
