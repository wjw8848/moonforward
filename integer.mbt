///|
fn write_integer(out : Buffer, value : Int64) -> Unit {
  if value >= -32L && value <= 127L {
    out.write_byte(value.to_byte())
  } else if value >= 0L {
    if value <= 255L {
      out.write_byte(0xcc)
      out.write_byte(value.to_byte())
    } else if value <= 65535L {
      out.write_byte(0xcd)
      out.write_uint16_be(value.to_uint16())
    } else if value <= 0xffffffffL {
      out.write_byte(0xce)
      out.write_uint_be(value.to_uint())
    } else {
      out.write_byte(0xd3)
      out.write_int64_be(value)
    }
  } else if value >= -128L {
    out.write_byte(0xd0)
    out.write_byte(value.to_byte())
  } else if value >= -32768L {
    out.write_byte(0xd1)
    out.write_uint16_be(value.to_uint16())
  } else if value >= -2147483648L {
    out.write_byte(0xd2)
    out.write_int_be(value.to_int())
  } else {
    out.write_byte(0xd3)
    out.write_int64_be(value)
  }
}
