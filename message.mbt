///|
pub(all) struct Event {
  time : Timestamp
  record : Map[String, Value]
}

///|
pub fn encode_message(tag : String, event : Event) -> Bytes raise EncodeError {
  let out = Buffer()
  write_array_header(out, 3)
  write_string(out, tag)
  write_time(out, event.time)
  write_record(out, event.record)
  out.to_bytes()
}
