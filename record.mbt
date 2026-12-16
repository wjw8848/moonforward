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
fn write_record(out : Buffer, record : Map[String, Value]) -> Unit {
  write_map_header(out, record.length())
  for key, value in record {
    write_string(out, key)
    write_value(out, value)
  }
}

///|
fn write_value(out : Buffer, value : Value) -> Unit {
  match value {
    Null => out.write_byte(0xc0)
    Bool(false) => out.write_byte(0xc2)
    Bool(true) => out.write_byte(0xc3)
    Integer(number) => write_integer(out, number)
    Float(number) => {
      out.write_byte(0xcb)
      out.write_double_be(number)
    }
    Text(text) => write_string(out, text)
    List(items) => {
      write_array_header(out, items.length())
      for item in items {
        write_value(out, item)
      }
    }
    Object(fields) => write_record(out, fields)
  }
}
