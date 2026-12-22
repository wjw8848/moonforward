///|
fn write_string(out : Buffer, value : String) -> Unit {
  write_string_bytes(out, @utf8.encode(value))
}

///|
fn write_string_bytes(out : Buffer, bytes : Bytes) -> Unit {
  let length = bytes.length()
  if length <= 31 {
    out.write_byte((0xa0 + length).to_byte())
  } else if length <= 255 {
    out.write_byte(0xd9)
    out.write_byte(length.to_byte())
  } else if length <= 65535 {
    out.write_byte(0xda)
    out.write_uint16_be(length.to_uint16())
  } else {
    out.write_byte(0xdb)
    out.write_uint_be(length.reinterpret_as_uint())
  }
  out.write_bytesview(bytes[:])
}
