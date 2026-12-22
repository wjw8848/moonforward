///|
pub(all) enum Mode {
  Message
  Forward
  PackedForward
}

///|
/// An immutable, encoded [timestamp, record] pair.
struct EncodedEntry {
  bytes : Bytes
}

///|
pub fn EncodedEntry::encode(event : Event) -> EncodedEntry raise EncodeError {
  EncodedEntry::encode_bounded(event, max_bytes=0x7fffffff)
}

///|
/// Encodes an entry while enforcing its MessagePack byte budget. The tag and
/// surrounding request frame are not part of this budget.
pub fn EncodedEntry::encode_bounded(
  event : Event,
  max_bytes~ : Int32,
) -> EncodedEntry raise EncodeError {
  if max_bytes <= 0 {
    raise EncodedEntryTooLarge(max_bytes)
  }
  let out = Buffer()
  write_array_header(out, 2)
  write_time(out, event.time)
  let encoder : RecordEncoder = { output: out, limit: max_bytes, }
  encoder.reserve(0)
  encoder.record(event.record, 1)
  { bytes: out.to_bytes(), }
}

///|
pub fn EncodedEntry::size(self : EncodedEntry) -> Int32 {
  self.bytes.length()
}

///|
pub fn encode_entries(
  tag : String,
  entries : Array[EncodedEntry],
  mode : Mode,
  chunk? : String,
) -> Bytes raise EncodeError {
  let extra = if chunk is Some(_) { 1 } else { 0 }
  let out = Buffer()
  match mode {
    Message => {
      if entries.length() != 1 {
        raise MessageEntryCount
      }
      write_array_header(out, 3 + extra)
      write_string(out, tag)
      out.write_bytesview(entries[0].bytes[1:])
    }
    Forward => {
      write_array_header(out, 2 + extra)
      write_string(out, tag)
      write_array_header(out, entries.length())
      for entry in entries {
        out.write_bytesview(entry.bytes[:])
      }
    }
    PackedForward => {
      write_array_header(out, 2 + extra)
      write_string(out, tag)
      let packed = Buffer()
      for entry in entries {
        packed.write_bytesview(entry.bytes[:])
      }
      write_binary(out, packed.to_bytes()[:])
    }
  }
  write_chunk(out, chunk)
  out.to_bytes()
}
