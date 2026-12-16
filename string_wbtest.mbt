///|
test "string header counts UTF-8 bytes" {
  let out = Buffer()
  write_string(out, "月")
  assert_eq(out.to_bytes(), b"\xa3\xe6\x9c\x88")
}

///|
test "string switches to str8 at 32 bytes" {
  let out = Buffer()
  write_string(out, "12345678901234567890123456789012")
  assert_eq(out.to_bytes(), b"\xd9\x2012345678901234567890123456789012")
}
