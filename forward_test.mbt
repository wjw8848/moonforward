///|
test "Forward preserves order in the batch" {
  let events : Array[@moonforward.Event] = [
    { time: Seconds(1), record: { "n": Integer(2) }, },
    { time: Seconds(3), record: { "n": Integer(4) }, },
  ]
  assert_eq(
    @moonforward.encode_forward("x", events),
    b"\x92\xa1x\x92\x92\x01\x81\xa1n\x02\x92\x03\x81\xa1n\x04",
  )
}
