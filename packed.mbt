///|
pub fn encode_packed_forward(
  tag : String,
  events : Array[Event],
) -> Bytes raise EncodeError {
  let entries = Buffer()
  for event in events {
    write_entry(entries, event)
  }
  let out = Buffer()
  write_array_header(out, 2)
  write_string(out, tag)
  write_binary(out, entries.to_bytes()[:])
  out.to_bytes()
}
