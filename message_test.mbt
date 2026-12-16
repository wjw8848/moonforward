///|
test "Message carries tag, timestamp and record" {
  let event : @moonforward.Event = {
    time: Seconds(42),
    record: { "id": Integer(7) },
  }
  assert_eq(
    @moonforward.encode_message("log", event),
    b"\x93\xa3log\x2a\x81\xa2id\x07",
  )
}
