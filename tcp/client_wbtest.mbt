///|
fn sample_event(id : Int64) -> @moonforward.Event {
  { time: Seconds(42), record: { "id": Integer(id) }, }
}

///|
async test "lost ACK reconnects and resends the identical chunk; split ACK is accepted" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let config = {
    ..Config::defaults(server.addr.to_string(), "test.retry"),
    timeout_ms: 1500,
    retries: 1,
  }
  let reference = @moonforward.encode_packed_forward(
    config.tag,
    [sample_event(1)],
    chunk="0123456789012345678901==",
  )
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (first, _) = server.accept()
        let frame = {
          defer first.close()
          first.read_exactly(reference.length())
        }
        let (second, _) = server.accept()
        defer second.close()
        assert_eq(second.read_exactly(frame.length()), frame)
        second.write(b"\x81\xa3ack")
        @async.sleep(10)
        second.write(b"\xb8")
        second.write(frame[frame.length() - 24:].to_owned())
      })
      with_client(config, client => {
        client.enqueue(sample_event(1))
        let stats = client.flush()
        assert_eq(stats.acknowledged, 1L)
        assert_eq(stats.retries, 1L)
        assert_eq(stats.pending, 0)
      })
    })
  })
}

///|
async test "wrong chunk never becomes a successful delivery" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let config = {
    ..Config::defaults(server.addr.to_string(), "test.mismatch"),
    timeout_ms: 1000,
    retries: 0,
  }
  let frame = @moonforward.encode_packed_forward(
    config.tag,
    [sample_event(1)],
    chunk="0123456789012345678901==",
  )
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      let (conn, _) = server.accept()
      defer conn.close()
      ignore(conn.read_exactly(frame.length()))
      conn.write(b"\x81\xa3ack\xb8ABCDEFGHIJKLMNOPQRSTUV==")
    })
    with_client(config, client => {
      client.enqueue(sample_event(1))
      let stats = client.close()
      assert_eq(stats.acknowledged, 0L)
      assert_eq(stats.uncertain, 1L)
      assert_eq(stats.pending, 0)
      let closed = Ok(client.enqueue(sample_event(2))) catch { e => Err(e) }
      assert_true(closed is Err(ClientClosed))
    })
  })
}

///|
async test "bounded queues reject or drop only pending entries" {
  let config = {
    ..Config::defaults("127.0.0.1:1", "test.queue"),
    max_queue_events: 1,
    timeout_ms: 200,
    retries: 0,
    backpressure: Reject,
  }
  with_client(config, client => {
    client.enqueue(sample_event(1))
    let full = Ok(client.enqueue(sample_event(2))) catch { e => Err(e) }
    assert_true(full is Err(QueueFull))
    assert_eq(client.stats().pending, 1)
    assert_eq(client.stats().rejected, 1L)
  })
  with_client({ ..config, backpressure: DropOldest, }, client => {
    client.enqueue(sample_event(1))
    client.enqueue(sample_event(2))
    assert_eq(client.stats().accepted, 2L)
    assert_eq(client.stats().pending, 1)
    assert_eq(client.stats().dropped, 1L)
    let stats = client.close()
    assert_eq(stats.pending, 0)
    assert_eq(
      stats.failed + stats.uncertain + stats.written + stats.acknowledged,
      1L,
    )
  })
}

///|
async test "wait policy releases the producer when the sender takes an entry" {
  let config = {
    ..Config::defaults("127.0.0.1:1", "test.wait"),
    max_queue_events: 1,
    max_batch_events: 1,
    timeout_ms: 200,
    retries: 0,
  }
  with_client(config, client => {
    client.enqueue(sample_event(1))
    @async.with_timeout(1000, () => client.enqueue(sample_event(2)))
    assert_eq(client.close().accepted, 2L)
  })
}
