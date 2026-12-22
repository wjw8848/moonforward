///|
fn write_chunk(out : Buffer, chunk : String?) -> Unit {
  if chunk is Some(id) {
    write_map_header(out, 1)
    write_string(out, "chunk")
    write_string(out, id)
  }
}

///|
pub fn encode_message(
  tag : String,
  event : Event,
  chunk? : String,
) -> Bytes raise EncodeError {
  encode_entries(tag, [EncodedEntry::encode(event)], Message, chunk?)
}

///|
pub fn encode_forward(
  tag : String,
  events : Array[Event],
  chunk? : String,
) -> Bytes raise EncodeError {
  encode_entries(tag, events.map(EncodedEntry::encode), Forward, chunk?)
}

///|
pub fn encode_packed_forward(
  tag : String,
  events : Array[Event],
  chunk? : String,
) -> Bytes raise EncodeError {
  encode_entries(tag, events.map(EncodedEntry::encode), PackedForward, chunk?)
}
