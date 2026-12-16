///|
test "array and map headers use fix, 16-bit and 32-bit lengths" {
  let out = Buffer()
  for length in [15, 16, 65536] {
    write_array_header(out, length)
    write_map_header(out, length)
  }
  assert_eq(
    out.to_bytes(),
    b"\x9f\x8f\xdc\x00\x10\xde\x00\x10\xdd\x00\x01\x00\x00\xdf\x00\x01\x00\x00",
  )
}
