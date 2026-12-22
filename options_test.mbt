///|
test "chunk option is appended as a string in Message mode" {
  let event : @moonforward.Event = { time: Seconds(1), record: Map([]), }
  assert_eq(
    @moonforward.encode_message("t", event, chunk="x"),
    b"\x94\xa1t\x01\x80\x81\xa5chunk\xa1x",
  )
}
