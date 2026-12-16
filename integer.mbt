///|
fn write_integer(out : Buffer, value : Int64) -> Unit {
  if value >= -32 && value <= 127 {
    out.write_byte(value.to_byte())
  } else {
    out.write_byte(0xd3)
    out.write_int64_be(value)
  }
}
