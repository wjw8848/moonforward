///|
let fixture_chunk = "0123456789012345678901=="

///|
fn assert_frame_prefix(frame : Bytes, expected : Bytes) -> Unit raise {
  let end = expected.length() - 24
  assert_eq(frame.length(), expected.length())
  assert_eq(frame[:end].to_owned(), expected[:end].to_owned())
}

///|
async test "flush waits for its accepted prefix and leaves later events pending" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let config = {
    ..Config::defaults(server.addr.to_string(), "test.flush-prefix"),
    batch_wait_ms: 60000,
    retries: 0,
  }
  let first_read : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
  let release_ack : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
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
            first_read.put(())
            release_ack.get()
          }
          ack_for_frame(socket, frame)
        }
      })
      with_client(config, client => {
        client.enqueue(sample_event(1))
        @async.with_task_group(body => {
          let flushing = body.spawn(() => client.flush())
          // With the long batch timer, this marker also proves that flush has
          // captured its prefix and made the first event ready to send.
          first_read.get()
          client.enqueue(sample_event(2))
          release_ack.put(())
          let first = flushing.wait()
          assert_eq(first.acknowledged, 1L)
          assert_eq(first.pending, 1)
          let second = client.flush()
          assert_eq(second.acknowledged, 2L)
          assert_eq(second.pending, 0)
        })
      })
    })
  })
}

///|
async test "the byte budget splits an ordered batch and keeps the ACK connection open" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let entry_size = @moonforward.EncodedEntry::encode(sample_event(1)).size()
  let config = {
    ..Config::defaults(server.addr.to_string(), "test.batch-bytes"),
    max_batch_bytes: 2 * entry_size,
    batch_wait_ms: 60000,
    retries: 0,
  }
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (socket, _) = server.accept()
        defer socket.close()
        for entries in [[sample_event(1), sample_event(2)], [sample_event(3)]] {
          let expected = @moonforward.encode_packed_forward(
            config.tag,
            entries,
            chunk=fixture_chunk,
          )
          let frame = socket.read_exactly(expected.length())
          assert_frame_prefix(frame, expected)
          ack_for_frame(socket, frame)
        }
      })
      with_client(config, client => {
        // A producer can reuse its map as soon as enqueue returns.
        let event = sample_event(1)
        for id in [1L, 2L, 3L] {
          event.record["id"] = Integer(id)
          client.enqueue(event)
        }
        event.record["id"] = Integer(999L)
        let stats = client.close()
        assert_eq(stats.acknowledged, 3L)
        assert_eq(stats.peak_in_flight_events, 2)
        assert_eq(stats.peak_in_flight_bytes, 2 * entry_size)
      })
    })
  })
}

///|
async test "four producers under wait backpressure preserve each producer's order and all IDs" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let config = {
    ..Config::defaults(server.addr.to_string(), "test.concurrent"),
    mode: Message,
    max_queue_events: 3,
    retries: 0,
  }
  let id_offset = @moonforward.encode_message(config.tag, sample_event(10000)).length() -
    1
  let prototype = @moonforward.encode_message(
    config.tag,
    sample_event(10000),
    chunk=fixture_chunk,
  )
  @async.with_timeout(60000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (socket, _) = server.accept()
        defer socket.close()
        let last = [9999, 12499, 14999, 17499]
        for _ in 0..<10000 {
          let frame = socket.read_exactly(prototype.length())
          let id = frame[id_offset - 1].to_int() * 256 +
            frame[id_offset].to_int()
          assert_true(id >= 10000 && id < 20000)
          let producer = (id - 10000) / 2500
          assert_eq(id, last[producer] + 1)
          last[producer] = id
          let expected = @moonforward.encode_message(
            config.tag,
            sample_event(id.to_int64()),
            chunk=fixture_chunk,
          )
          assert_frame_prefix(frame, expected)
          ack_for_frame(socket, frame)
        }
        assert_eq(last, [12499, 14999, 17499, 19999])
      })
      with_client(config, client => {
        @async.with_task_group(producers => {
          for producer in 0..<4 {
            let first = 10000 + producer * 2500
            producers.spawn_bg(() => {
              for id in first..<(first + 2500) {
                client.enqueue(sample_event(id.to_int64()))
              }
            })
          }
        })
        let stats = client.close()
        assert_eq(stats.accepted, 10000L)
        assert_eq(stats.acknowledged, 10000L)
        assert_eq(stats.rejected, 0L)
        assert_eq(stats.dropped, 0L)
        assert_eq(stats.pending, 0)
        assert_true(stats.peak_queued_events <= 3)
      })
    })
  })
}
