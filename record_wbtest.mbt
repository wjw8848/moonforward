///|
test "nested fields retain null, bool, integer, double and text types" {
  let out = Buffer()
  write_record(out, {
    "x": List([
      Null,
      Bool(false),
      Integer(-1),
      Float(1.5),
      Object({ "t": Text("a") }),
    ]),
  })
  assert_eq(
    out.to_bytes(),
    b"\x81\xa1x\x95\xc0\xc2\xff\xcb\x3f\xf8\x00\x00\x00\x00\x00\x00\x81\xa1t\xa1a",
  )
}
