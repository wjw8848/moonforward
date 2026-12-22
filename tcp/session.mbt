///|
priv struct Session {
  peer : @socket.Addr
  mut socket : @socket.Tcp?
}

///|
fn Session::disconnect(self : Session) -> Unit {
  if self.socket is Some(socket) {
    self.socket = None
    socket.close()
  }
}

///|
async fn Session::connect(self : Session) -> @socket.Tcp {
  match self.socket {
    Some(open) => open
    None => {
      let open = @socket.Tcp::connect(self.peer)
      self.socket = Some(open)
      open
    }
  }
}

///|
async fn Client::deliver(
  self : Client,
  session : Session,
  entries : Array[@moonforward.EncodedEntry],
) -> Unit {
  let count = entries.length().to_int64()
  let chunk = if self.config.ack { Some(new_chunk_id()) } else { None }
  let bytes = @moonforward.encode_entries(
    self.config.tag,
    entries,
    self.config.mode,
    chunk?,
  )
  let mut attempted_write = false
  let mut attempt = 0
  let mut delay_ms = 100
  while true {
    try {
      @async.with_timeout(self.config.timeout_ms, () => {
        let socket = session.connect()
        attempted_write = true
        socket.write(bytes)
        if chunk is Some(id) {
          read_ack(socket, id)
        }
      })
      if self.config.ack {
        self.stats = {
          ..self.stats,
          acknowledged: self.stats.acknowledged + count,
        }
      } else {
        // Receivers may close a connection after a frame without a chunk option.
        session.disconnect()
        self.stats = { ..self.stats, written: self.stats.written + count, }
      }
      return
    } catch {
      err => {
        session.disconnect()
        self.stats = { ..self.stats, last_error: Some(err.to_string()), }
        if attempt >= self.config.retries {
          if attempted_write {
            self.stats = {
              ..self.stats,
              uncertain: self.stats.uncertain + count,
            }
          } else {
            self.stats = { ..self.stats, failed: self.stats.failed + count, }
          }
          return
        }
        self.stats = { ..self.stats, retries: self.stats.retries + 1L, }
        @async.sleep(delay_ms + @random.int32(limit=delay_ms / 4 + 1))
        delay_ms = @cmp.minimum(delay_ms * 2, 2000)
        attempt += 1
      }
    }
  }
}
