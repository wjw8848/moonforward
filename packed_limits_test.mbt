///|
test "PackedForward uses exact binary lengths and keeps chunk after the payload" {
  let cases : Array[(Int32, Bytes)] = [
    (248, b"\xc4\xff"),
    (249, b"\xc5\x01\x00"),
    (65527, b"\xc5\xff\xff"),
    (65528, b"\xc6\x00\x01\x00\x00"),
  ]
  for item in cases {
    let (length, header) = item
    let event : @moonforward.Event = {
      time: Seconds(0),
      record: { "x": Text("a".repeat(length)) },
    }
    let size = @moonforward.EncodedEntry::encode(event).size()
    let frame = @moonforward.encode_packed_forward("t", [event], chunk="x")
    let start = 3 + header.length()
    let end = start + size
    assert_eq(frame[0:3].to_owned(), b"\x93\xa1t")
    assert_eq(frame[3:start].to_owned(), header)
    assert_eq(frame[start:start + 5].to_owned(), b"\x92\x00\x81\xa1x")
    assert_eq(frame[end - 1], 0x61)
    assert_eq(frame[end:].to_owned(), b"\x81\xa5chunk\xa1x")
  }
}

///|
test "PackedForward rejects an oversized frame before copying the payload" {
  let event : @moonforward.Event = {
    time: Seconds(0),
    record: { "x": Text("a".repeat(32768)) },
  }
  let entry = @moonforward.EncodedEntry::encode(event)
  let entries = Array::make(65536, entry)
  let result = Ok(@moonforward.encode_entries("t", entries, PackedForward)) catch {
    err => Err(err)
  }
  assert_true(result is Err(@moonforward.PackedFrameTooLarge(_)))
}
