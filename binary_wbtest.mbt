///|
test "binary payload preserves non-text bytes" {
  let out = Buffer()
  write_binary(out, b"\x00\xff"[:])
  assert_eq(out.to_bytes(), b"\xc4\x02\x00\xff")
}
