///|
pub(all) enum Timestamp {
  Seconds(Int64)
  EventTime(UInt32, UInt32)
}

///|
pub suberror EncodeError {
  InvalidNanoseconds(UInt32)
  MessageEntryCount
  EncodedEntryTooLarge(Int32)
  RecordNestingLimit
  PackedFrameTooLarge(Int64)
}

///|
fn write_time(out : Buffer, time : Timestamp) -> Unit raise EncodeError {
  match time {
    Seconds(seconds) => write_integer(out, seconds)
    EventTime(seconds, nanos) => {
      if nanos >= 1_000_000_000U {
        raise InvalidNanoseconds(nanos)
      }
      out.write_byte(0xd7)
      out.write_byte(0x00)
      out.write_uint_be(seconds)
      out.write_uint_be(nanos)
    }
  }
}
