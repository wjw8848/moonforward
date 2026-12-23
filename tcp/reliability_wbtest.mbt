///|
async fn ack_for_frame(socket : @socket.Tcp, frame : Bytes) -> Unit {
  let ack = Buffer()
  ack.write_bytesview(b"\x81\xa3ack\xb8"[:])
  ack.write_bytesview(frame[frame.length() - 24:])
  socket.write(ack.to_bytes())
}

///|
async test "missing ACK times out with the first connection still open" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let config = {
    ..Config::defaults(server.addr.to_string(), "test.ack-timeout"),
    timeout_ms: 250,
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
        defer first.close()
        let unacknowledged = first.read_exactly(reference.length())
        let (retry, _) = server.accept()
        defer retry.close()
        let resent = retry.read_exactly(reference.length())
        assert_eq(resent, unacknowledged)
        ack_for_frame(retry, resent)
      })
      with_client(config, client => {
        client.enqueue(sample_event(1))
        let stats = client.close()
        assert_eq(stats.retries, 1L)
        assert_eq(stats.acknowledged, 1L)
        assert_eq(stats.uncertain, 0L)
      })
    })
  })
}

///|
async test "unconfirmed frames get a new connection when the receiver closes after each frame" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let config = {
    ..Config::defaults(server.addr.to_string(), "test.noack"),
    mode: Message,
    ack: false,
    retries: 0,
  }
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        for id in [1L, 2L] {
          let (socket, _) = server.accept()
          defer socket.close()
          let expected = @moonforward.encode_message(
            config.tag,
            sample_event(id),
          )
          assert_eq(socket.read_exactly(expected.length()), expected)
        }
      })
      with_client(config, client => {
        for id in [1L, 2L] {
          client.enqueue(sample_event(id))
        }
        let stats = client.close()
        assert_eq(stats.written, 2L)
        assert_eq(stats.acknowledged, 0L)
        assert_eq(stats.pending, 0)
      })
    })
  })
}

///|
async test "byte limit rejects another event below the item limit" {
  let size = @moonforward.EncodedEntry::encode(sample_event(1)).size()
  let config = {
    ..Config::defaults("127.0.0.1:1", "test.bytes"),
    max_queue_events: 50,
    max_queue_bytes: size,
    max_batch_bytes: size,
    timeout_ms: 200,
    retries: 0,
    backpressure: Reject,
  }
  with_client(config, client => {
    client.enqueue(sample_event(1))
    let full = Ok(client.enqueue(sample_event(2))) catch { e => Err(e) }
    assert_true(full is Err(QueueFull))
    let bigger : @moonforward.Event = {
      time: Seconds(42),
      record: { "message": Text("this record exceeds the encoded byte budget") },
    }
    let oversized = Ok(client.enqueue(bigger)) catch { e => Err(e) }
    assert_true(oversized is Err(EventTooLarge))
    assert_eq(client.stats().accepted, 1L)
    assert_eq(client.stats().rejected, 2L)
    let queued = client.stats()
    assert_eq(queued.pending, 1)
    assert_eq(queued.peak_queued_events, 1)
    assert_eq(queued.peak_queued_bytes, size)
    assert_eq(queued.peak_in_flight_events, 0)
    assert_eq(queued.peak_in_flight_bytes, 0)
    let settled = client.close()
    assert_eq(settled.pending, 0)
    assert_eq(settled.peak_in_flight_events, 1)
    assert_eq(settled.peak_in_flight_bytes, size)
  })
}

///|
async test "close timeout stops admission and a later close can finish" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let config = {
    ..Config::defaults(server.addr.to_string(), "test.close"),
    close_timeout_ms: 100,
    timeout_ms: 3000,
    retries: 0,
  }
  let release_ack : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
  let acknowledged : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
  let reference = @moonforward.encode_packed_forward(
    config.tag,
    [sample_event(1)],
    chunk="0123456789012345678901==",
  )
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (socket, _) = server.accept()
        defer socket.close()
        let frame = socket.read_exactly(reference.length())
        release_ack.get()
        ack_for_frame(socket, frame)
        acknowledged.put(())
      })
      with_client(config, client => {
        client.enqueue(sample_event(1))
        let result = Ok(client.close()) catch { e => Err(e) }
        assert_true(result is Err(@async.TimeoutError))
        assert_eq(client.stats().pending, 1)
        let closed = Ok(client.enqueue(sample_event(2))) catch { e => Err(e) }
        assert_true(closed is Err(ClientClosed))
        release_ack.put(())
        acknowledged.get()
        ignore(client.flush(timeout_ms=1000))
        let stats = client.close()
        assert_eq(stats.acknowledged, 1L)
        assert_eq(stats.pending, 0)
      })
    })
  })
}

///|
async test "partial batch is dispatched by its timer without a producer flush" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let config = {
    ..Config::defaults(server.addr.to_string(), "test.batch-timer"),
    max_batch_events: 20,
    batch_wait_ms: 30,
    retries: 0,
  }
  let received : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
  let reference = @moonforward.encode_packed_forward(
    config.tag,
    [sample_event(1)],
    chunk="0123456789012345678901==",
  )
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (socket, _) = server.accept()
        defer socket.close()
        let frame = socket.read_exactly(reference.length())
        ack_for_frame(socket, frame)
        received.put(())
      })
      with_client(config, client => {
        client.enqueue(sample_event(1))
        received.get()
        assert_eq(client.close().acknowledged, 1L)
      })
    })
  })
}

///|
async test "oversized ACK length prefix fails without waiting for the claimed body" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let event = sample_event(1)
  let reference = @moonforward.encode_message(
    "test.large-ack",
    event,
    chunk="0123456789012345678901==",
  )
  let client_finished : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (socket, _) = server.accept()
        defer socket.close()
        ignore(socket.read_exactly(reference.length()))
        socket.write(b"\x81\xa3ack\xdb\xff\xff\xff\xff")
        client_finished.get()
      })
      let result = Ok(
        send(
          server.addr.to_string(),
          "test.large-ack",
          [event],
          mode=Message,
          ack=true,
        ),
      ) catch {
        err => Err(err)
      }
      assert_true(result is Err(MalformedAck))
      client_finished.put(())
    })
  })
}
