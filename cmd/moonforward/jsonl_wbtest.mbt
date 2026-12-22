///|
test "JSONL keeps large signed integers and rejects overflow" {
  let record = parse_record(b"{\"id\":9223372036854775807, \"value\":1.5}")
  assert_true(record.get("id") is Some(Integer(9223372036854775807L)))
  assert_true(record.get("value") is Some(Float(1.5)))
  let overflow = Ok(parse_record(b"{\"id\":9223372036854775808}")) catch {
    e => Err(e)
  }
  assert_true(overflow is Err(NumberOutOfRange))
}

///|
test "JSONL rejects top-level arrays" {
  let result = Ok(parse_record(b"[1]")) catch { e => Err(e) }
  assert_true(result is Err(ExpectedObject))
}
