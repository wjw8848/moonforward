///|
fn write_binary(out : Buffer, bytes : BytesView) -> Unit {
  let length = bytes.length()
  if length <= 255 {
    out.write_byte(0xc4)
    out.write_byte(length.to_byte())
  } else if length <= 65535 {
    out.write_byte(0xc5)
    out.write_uint16_be(length.to_uint16())
  } else {
    out.write_byte(0xc6)
    out.write_uint_be(length.reinterpret_as_uint())
  }
  out.write_bytesview(bytes)
}
