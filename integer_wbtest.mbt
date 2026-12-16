///|
test "integer fixint boundaries and signed int64 fallback" {
  let out = Buffer()
  for value in [-32L, 127L, 128L, -33L] {
    write_integer(out, value)
  }
  assert_eq(
    out.to_bytes(),
    b"\xe0\x7f\xd3\x00\x00\x00\x00\x00\x00\x00\x80\xd3\xff\xff\xff\xff\xff\xff\xff\xdf",
  )
}
