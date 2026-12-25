///|
test "EventTime type zero with maximum seconds and nanoseconds" {
  let out = Buffer()
  write_time(out, EventTime(0xffffffffU, 999_999_999U))
  assert_eq(out.to_bytes(), b"\xd7\x00\xff\xff\xff\xff\x3b\x9a\xc9\xff")
}

///|
test "reject out-of-range EventTime nanoseconds" {
  let result = Ok(write_time(Buffer(), EventTime(1U, 1_000_000_000U))) catch {
    e => Err(e)
  }
  assert_true(result is Err(InvalidNanoseconds(1_000_000_000U)))
}

///|
test "EventTime preserves zero nanoseconds" {
  let out = Buffer()
  write_time(out, EventTime(1U, 0U))
  assert_eq(out.to_bytes(), b"\xd7\x00\x00\x00\x00\x01\x00\x00\x00\x00")
}
