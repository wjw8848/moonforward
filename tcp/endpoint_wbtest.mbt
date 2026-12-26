///|
test "endpoint parser separates numeric addresses from DNS and service names" {
  assert_true(Endpoint::parse("127.0.0.1:24224") is Numeric(_))
  assert_true(Endpoint::parse("[::1]:24224") is Numeric(_))
  assert_true(Endpoint::parse("localhost:24224") is Named("localhost", 24224))
  assert_true(Endpoint::parse("logs_1:65535") is Named("logs_1", 65535))
  assert_true(
    Endpoint::parse("logs.example.org.:1") is Named("logs.example.org.", 1),
  )
}

///|
test "malformed targets are rejected before network I/O" {
  for
    target in [
      "localhost", ":24224", "logs:", "localhost:0", "localhost:+1", "localhost:65536",
      "localhost:80:90", "localhost: 24224", "http://logs:80", "999.0.0.1:24224",
      "[::1]", "[::1]:0", "[::1]:-1", "[::1]:+42", "[::1]:65536", "[::1]: 24224",
      "[::1]:24224:9", "::1:24224", "a..b:24224",
    ] {
    let result = Ok(Endpoint::parse(target)) catch { err => Err(err) }
    assert_true(result is Err(InvalidEndpoint(_)))
  }
}

///|
async test "one-shot TCP send resolves localhost" {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  let event = sample_event(1)
  let reference = @moonforward.encode_message("localhost.test", event)
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (socket, _) = listener.accept()
        defer socket.close()
        assert_eq(socket.read_exactly(reference.length()), reference)
      })
      send(
        "localhost:\{listener.addr.port()}",
        "localhost.test",
        [event],
        mode=Message,
      )
    })
  })
}

///|
test "configuration preflight checks syntax before opening files or connecting" {
  Config::defaults("logs.example:24224", "service").validate()
  for
    address in [
      "[::1:24224",
      "[nope]:24224",
      ":24224",
      "a..b:1",
      "127.0.0.1:x",
      "127.0.0.1:0",
      "x".repeat(255) + ":1",
    ] {
    let result = Ok(Config::defaults(address, "service").validate()) catch {
      e => Err(e)
    }
    assert_true(result is Err(InvalidEndpoint(_)))
  }
  let bad_tag = Ok(
    Config::defaults("localhost:24224", "\u{754c}".repeat(342)).validate(),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_tag is Err(InvalidConfig))
}
