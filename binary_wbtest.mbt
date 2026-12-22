///|
test "MessagePack bin headers expand at 256 and 65536 bytes" {
  let out = Buffer()
  for length in [0, 255, 256, 65535, 65536] {
    write_binary_header(out, length)
  }
  assert_eq(
    out.to_bytes(),
    b"\xc4\x00\xc4\xff\xc5\x01\x00\xc5\xff\xff\xc6\x00\x01\x00\x00",
  )
}
