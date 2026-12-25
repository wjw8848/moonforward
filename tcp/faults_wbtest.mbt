///|
test "chunk IDs carry 16 bytes in canonical padded Base64" {
  for _ in 0..<100 {
    let id = new_chunk_id()
    let decoded = @base64.decode(id)
    assert_eq(decoded.length(), 16)
    assert_eq(@base64.encode(decoded[:], padding=true), id)
  }
}

///|
async test "malformed and truncated ACKs cannot settle a batch" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let config = {
    ..Config::defaults(server.addr.to_string(), "fault"),
    retries: 0,
  }
  let reference = @moonforward.encode_packed_forward(
    config.tag,
    [sample_event(1)],
    chunk=fixture_chunk,
  )
  @async.with_timeout(5000, () => {
    for
      invalid in [
        b"\x81\xa3ack\xb8short", b"\xc0", b"\x80", b"\x81\xa3bad\xb8", b"\x81\xa3ack\xa1x",
      ] {
      @async.with_task_group(group => {
        group.spawn_bg(() => {
          let (socket, _) = server.accept()
          defer socket.close()
          ignore(socket.read_exactly(reference.length()))
          socket.write(invalid)
        })
        with_client(config, client => {
          client.enqueue(sample_event(1))
          let stats = client.close()
          assert_eq(stats.acknowledged, 0L)
          assert_eq(stats.uncertain, 1L)
          assert_eq(stats.pending, 0)
        })
      })
    }
  })
}

///|
async test "100 queued records stay bounded through repeated connection refusals" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  let address = server.addr.to_string()
  server.close()
  let config = {
    ..Config::defaults(address, "offline"),
    max_queue_events: 100,
    max_batch_events: 20,
    backpressure: Reject,
    retries: 1,
    timeout_ms: 300,
  }
  @async.with_timeout(10000, () => {
    with_client(config, client => {
      for id in 1..<101 {
        client.enqueue(sample_event(id.to_int64()))
      }
      let overflow = Ok(client.enqueue(sample_event(101))) catch {
        err => Err(err)
      }
      assert_true(overflow is Err(QueueFull))
      for _ in 0..<20 {
        @async.sleep(10)
        let result = Ok(client.enqueue(sample_event(102))) catch {
          err => Err(err)
        }
        assert_true(result is Ok(_) || result is Err(QueueFull))
      }
      let stats = client.close()
      assert_eq(stats.accepted + stats.rejected, 121L)
      assert_eq(stats.failed, stats.accepted)
      assert_eq(stats.uncertain, 0L)
      assert_eq(stats.pending, 0)
      assert_eq(stats.peak_queued_events, 100)
      assert_true(stats.peak_in_flight_events <= 20)
      assert_true(stats.retries >= 5L)
      assert_true(stats.last_error is Some(_))
      assert_eq(client.close().failed, stats.failed)
    })
  })
}

///|
async test "a listener starting during retry accepts the original event" {
  let probe = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  let addr = probe.addr
  probe.close()
  let config = { ..Config::defaults(addr.to_string(), "late"), retries: 3, }
  let frame = @moonforward.encode_packed_forward(
    config.tag,
    [sample_event(1)],
    chunk=fixture_chunk,
  )
  @async.with_timeout(6000, () => {
    with_client(config, client => {
      client.enqueue(sample_event(1))
      @async.with_task_group(group => {
        group.spawn_bg(() => {
          while client.stats().retries == 0 {
            @async.sleep(5)
          }
          let server = @socket.TcpServer(addr)
          defer server.close()
          let (socket, _) = server.accept()
          defer socket.close()
          let actual = socket.read_exactly(frame.length())
          assert_frame_prefix(actual, frame)
          ack_for_frame(socket, actual)
        })
        let stats = client.close()
        assert_eq(stats.acknowledged, 1L)
        assert_true(stats.retries >= 1L)
        assert_eq(stats.pending, 0)
      })
    })
  })
}

///|
async test "close releases a blocked producer and settles only admitted records" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let config = {
    ..Config::defaults(server.addr.to_string(), "close.wait"),
    max_queue_events: 1,
    max_batch_events: 1,
    retries: 0,
  }
  let arrived : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
  let release : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (socket, _) = server.accept()
        defer socket.close()
        for id in [1L, 2L] {
          let expected = @moonforward.encode_packed_forward(
            config.tag,
            [sample_event(id)],
            chunk=fixture_chunk,
          )
          let frame = socket.read_exactly(expected.length())
          assert_frame_prefix(frame, expected)
          if id == 1L {
            arrived.put(())
            release.get()
          }
          ack_for_frame(socket, frame)
        }
      })
      with_client(config, client => {
        client.enqueue(sample_event(1))
        arrived.get()
        client.enqueue(sample_event(2))
        @async.with_task_group(body => {
          let started : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
          let blocked = body.spawn(() => {
            started.put(())
            try {
              client.enqueue(sample_event(3))
              false
            } catch {
              ClientClosed => true
              err => raise err
            }
          })
          started.get()
          let closing = body.spawn(() => client.close())
          assert_true(blocked.wait())
          assert_eq(client.stats().pending, 2)
          release.put(())
          assert_eq(closing.wait().acknowledged, 2L)
          assert_eq(client.close().pending, 0)
        })
      })
    })
  })
}

///|
async test "alternating tags use isolated batches on the same endpoint" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let address = server.addr.to_string()
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let mut seen_a = false
        let mut seen_b = false
        for _ in 0..<2 {
          let (socket, _) = server.accept()
          defer socket.close()
          let a = @moonforward.encode_packed_forward(
            "app.a",
            [sample_event(1), sample_event(3)],
            chunk=fixture_chunk,
          )
          let b = @moonforward.encode_packed_forward(
            "app.b",
            [sample_event(2), sample_event(4)],
            chunk=fixture_chunk,
          )
          let frame = socket.read_exactly(a.length())
          if frame[6] == b'a' {
            assert_frame_prefix(frame, a)
            seen_a = true
          } else {
            assert_frame_prefix(frame, b)
            seen_b = true
          }
          ack_for_frame(socket, frame)
        }
        assert_true(seen_a && seen_b)
      })
      with_client(Config::defaults(address, "app.a"), a => {
        with_client(Config::defaults(address, "app.b"), b => {
          a.enqueue(sample_event(1))
          b.enqueue(sample_event(2))
          a.enqueue(sample_event(3))
          b.enqueue(sample_event(4))
          assert_eq(a.close().acknowledged, 2L)
          assert_eq(b.close().acknowledged, 2L)
        })
      })
    })
  })
}

///|
async test "an expired connection cannot settle a retry with a late ACK" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let config = {
    ..Config::defaults(server.addr.to_string(), "fault.late"),
    timeout_ms: 500,
    retries: 1,
  }
  let reference = @moonforward.encode_packed_forward(
    config.tag,
    [sample_event(1)],
    chunk=fixture_chunk,
  )
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (old, _) = server.accept()
        defer old.close()
        let first = old.read_exactly(reference.length())
        let (retry, _) = server.accept()
        defer retry.close()
        assert_eq(retry.read_exactly(first.length()), first)
        // The client has timed out and disconnected. The OS may reject the write.
        ack_for_frame(old, first) catch {
          _ => ()
        }
        retry.write(b"\x81\xa3ack\xb8ABCDEFGHIJKLMNOPQRSTUV==")
      })
      with_client(config, client => {
        client.enqueue(sample_event(1))
        let stats = client.close()
        assert_eq(stats.acknowledged, 0L)
        assert_eq(stats.retries, 1L)
        assert_eq(stats.uncertain, 1L)
      })
    })
  })
}
