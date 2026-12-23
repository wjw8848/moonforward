///|
test "nonnegative integers use the shortest standard representation" {
  let cases : Array[(Int64, Bytes)] = [
    (0L, b"\x00"),
    (127L, b"\x7f"),
    (128L, b"\xcc\x80"),
    (255L, b"\xcc\xff"),
    (256L, b"\xcd\x01\x00"),
    (65535L, b"\xcd\xff\xff"),
    (65536L, b"\xce\x00\x01\x00\x00"),
    (4294967295L, b"\xce\xff\xff\xff\xff"),
    (4294967296L, b"\xd3\x00\x00\x00\x01\x00\x00\x00\x00"),
    (9223372036854775807L, b"\xd3\x7f\xff\xff\xff\xff\xff\xff\xff"),
  ]
  for item in cases {
    let (value, expected) = item
    let out = Buffer()
    write_integer(out, value)
    assert_eq(out.to_bytes(), expected)
  }
}

///|
test "negative integer boundaries retain the sign in each format" {
  let cases : Array[(Int64, Bytes)] = [
    (-1L, b"\xff"),
    (-32L, b"\xe0"),
    (-33L, b"\xd0\xdf"),
    (-128L, b"\xd0\x80"),
    (-129L, b"\xd1\xff\x7f"),
    (-32768L, b"\xd1\x80\x00"),
    (-32769L, b"\xd2\xff\xff\x7f\xff"),
    (-2147483648L, b"\xd2\x80\x00\x00\x00"),
    (-2147483649L, b"\xd3\xff\xff\xff\xff\x7f\xff\xff\xff"),
    (-9223372036854775808L, b"\xd3\x80\x00\x00\x00\x00\x00\x00\x00"),
  ]
  for item in cases {
    let (value, expected) = item
    let out = Buffer()
    write_integer(out, value)
    assert_eq(out.to_bytes(), expected)
  }
}
