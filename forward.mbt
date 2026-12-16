///|
fn write_entry(out : Buffer, event : Event) -> Unit raise EncodeError {
  write_array_header(out, 2)
  write_time(out, event.time)
  write_record(out, event.record)
}

///|
pub fn encode_forward(
  tag : String,
  events : Array[Event],
) -> Bytes raise EncodeError {
  let out = Buffer()
  write_array_header(out, 2)
  write_string(out, tag)
  write_array_header(out, events.length())
  for event in events {
    write_entry(out, event)
  }
  out.to_bytes()
}
