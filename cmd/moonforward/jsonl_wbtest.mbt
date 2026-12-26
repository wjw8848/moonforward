///|
test "JSONL keeps large signed integers and rejects overflow" {
  let record = parse_record(b"{\"id\":9223372036854775807, \"value\":1.5}"[:])
  assert_true(record.get("id") is Some(Integer(9223372036854775807L)))
  assert_true(record.get("value") is Some(Float(1.5)))
  let overflow = Ok(parse_record(b"{\"id\":9223372036854775808}"[:])) catch {
    e => Err(e)
  }
  assert_true(overflow is Err(NumberOutOfRange))
}

///|
test "JSONL rejects top-level arrays" {
  let result = Ok(parse_record(b"[1]"[:])) catch { e => Err(e) }
  assert_true(result is Err(ExpectedObject))
}

///|
async test "a line can span input chunks and the final line needs no newline" {
  let payload = "x".repeat(9000)
  let reader = @io.MemoryReader(writer => {
    writer.write("{\"id\":1}\r\n{\"message\":\"" + payload + "\"}\n{\"id\":3}")
  })
  defer reader.close()
  let ids : Array[Int64] = []
  read_json_lines(reader, (line, number) => {
    let record = parse_record(line)
    if number == 2L {
      assert_true(
        record.get("message") is Some(Text(message)) && message == payload,
      )
    } else {
      assert_true(record.get("id") is Some(Integer(id)) && id == number)
    }
    ids.push(number)
  })
  assert_eq(ids, [1L, 2L, 3L])
}

///|
async test "the raw byte limit is enforced across chunks with the right line number" {
  let full = "x".repeat(256 * 1024)
  let reader = @io.MemoryReader(writer => {
    writer.write(full + "\n" + full + "x\n")
  })
  defer reader.close()
  let sizes : Array[Int32] = []
  let result = Ok(
    read_json_lines(reader, (line, _) => sizes.push(line.length())),
  ) catch {
    err => Err(err)
  }
  assert_eq(sizes, [256 * 1024])
  assert_true(result is Err(InvalidLine(2L, _)))
}

///|
test "rejects malformed UTF-8 and duplicate JSON object keys" {
  let malformed = Ok(parse_record(b"{\"x\":\"\xff\"}"[:])) catch {
    err => Err(err)
  }
  let duplicate = Ok(parse_record(b"{\"x\":1,\"x\":2}"[:])) catch {
    err => Err(err)
  }
  assert_true(malformed is Err(_))
  assert_true(duplicate is Err(_))
}

///|
test "JSONL counts the root and ignores delimiters in escaped strings" {
  let quoted = Json::string("[{\\\"".repeat(300)).stringify()
  let edge = "{\"x\":" + "[".repeat(127) + quoted + "]".repeat(127) + "}"
  ignore(parse_record(@utf8.encode(edge)[:]))
  for n in [128, 5000, 40000] {
    for (prefix, suffix) in [("[", "]"), ("{\"a\":", "}")] {
      let line = "{\"k\":" + prefix.repeat(n) + "0" + suffix.repeat(n) + "}"
      let result = Ok(parse_record(@utf8.encode(line)[:])) catch {
        err => Err(err)
      }
      assert_true(result is Err(TooDeep))
    }
  }
}
