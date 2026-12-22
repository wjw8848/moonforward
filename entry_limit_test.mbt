///|
test "bounded entry accepts its exact byte count with a multibyte key and value" {
  let event : @moonforward.Event = {
    time: EventTime(42U, 123U),
    record: { "月": Text("日志🙂"), "nested": List([Integer(7), Null]) },
  }
  let entry = @moonforward.EncodedEntry::encode(event)
  let bytes = entry.size()
  let same = @moonforward.EncodedEntry::encode_bounded(event, max_bytes=bytes)
  assert_eq(
    @moonforward.encode_entries("t", [entry], PackedForward),
    @moonforward.encode_entries("t", [same], PackedForward),
  )
  let result = Ok(
    @moonforward.EncodedEntry::encode_bounded(event, max_bytes=bytes - 1),
  ) catch {
    err => Err(err)
  }
  assert_true(result is Err(@moonforward.EncodedEntryTooLarge(_)))
}

///|
test "an impossible byte budget rejects even an empty record" {
  let event : @moonforward.Event = { time: Seconds(0), record: Map([]), }
  for max_bytes in [0, 2, -2147483648] {
    let result = Ok(
      @moonforward.EncodedEntry::encode_bounded(event, max_bytes~),
    ) catch {
      err => Err(err)
    }
    assert_true(result is Err(@moonforward.EncodedEntryTooLarge(_)))
  }
}

///|
test "nested containers stop at the configured depth limit" {
  let mut value : @moonforward.Value = Text("end")
  for _ in 0..<127 {
    value = List([value])
  }
  let edge : @moonforward.Event = {
    time: Seconds(0),
    record: { "value": value },
  }
  ignore(@moonforward.EncodedEntry::encode(edge))
  let too_deep : @moonforward.Event = {
    time: Seconds(0),
    record: { "value": Object({ "a": value }) },
  }
  let result = Ok(@moonforward.EncodedEntry::encode(too_deep)) catch {
    err => Err(err)
  }
  assert_true(result is Err(@moonforward.RecordNestingLimit))
}
