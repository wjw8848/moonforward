///|
test "PackedForward binary contains consecutive entries without an array wrapper" {
  let events : Array[@moonforward.Event] = [
    { time: Seconds(1), record: {}, },
    { time: Seconds(2), record: {}, },
  ]
  assert_eq(
    @moonforward.encode_packed_forward("x", events),
    b"\x92\xa1x\xc4\x06\x92\x01\x80\x92\x02\x80",
  )
}
