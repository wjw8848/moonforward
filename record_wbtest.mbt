///|
test "nested fields retain null, bool, integer, double and text types" {
  let out = Buffer()
  let writer : RecordEncoder = { output: out, limit: 128, }
  writer.record(
    {
      "x": List([
        Null,
        Bool(false),
        Integer(-1),
        Float(1.5),
        Object({ "t": Text("a") }),
      ]),
    },
    1,
  )
  assert_eq(
    out.to_bytes(),
    b"\x81\xa1x\x95\xc0\xc2\xff\xcb\x3f\xf8\x00\x00\x00\x00\x00\x00\x81\xa1t\xa1a",
  )
}
