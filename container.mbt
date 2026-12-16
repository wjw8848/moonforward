///|
fn write_container(
  out : Buffer,
  length : Int32,
  fix_base : Int32,
  code16 : Byte,
  code32 : Byte,
) -> Unit {
  if length <= 15 {
    out.write_byte((fix_base + length).to_byte())
  } else if length <= 65535 {
    out.write_byte(code16)
    out.write_uint16_be(length.to_uint16())
  } else {
    out.write_byte(code32)
    out.write_uint_be(length.reinterpret_as_uint())
  }
}

///|
fn write_array_header(out : Buffer, length : Int32) -> Unit {
  write_container(out, length, 0x90, 0xdc, 0xdd)
}

///|
fn write_map_header(out : Buffer, length : Int32) -> Unit {
  write_container(out, length, 0x80, 0xde, 0xdf)
}
