///|
fn binary_header_size(length : Int64) -> Int32 {
  if length <= 255L {
    2
  } else if length <= 65535L {
    3
  } else {
    5
  }
}

///|
fn write_binary_header(out : Buffer, length : Int32) -> Unit {
  match binary_header_size(length.to_int64()) {
    2 => {
      out.write_byte(0xc4)
      out.write_byte(length.to_byte())
    }
    3 => {
      out.write_byte(0xc5)
      out.write_uint16_be(length.to_uint16())
    }
    _ => {
      out.write_byte(0xc6)
      out.write_uint_be(length.reinterpret_as_uint())
    }
  }
}
