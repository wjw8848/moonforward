///|
pub(all) enum Backpressure {
  Wait
  Reject
  DropOldest
}

///|
pub(all) struct Config {
  address : String
  tag : String
  mode : Mode
  ack : Bool
  max_queue_events : Int32
  max_queue_bytes : Int32
  max_batch_events : Int32
  max_batch_bytes : Int32
  batch_wait_ms : Int32
  timeout_ms : Int32
  retries : Int32
  close_timeout_ms : Int32
  backpressure : Backpressure
}

///|
pub fn Config::defaults(address : String, tag : String) -> Config {
  {
    address,
    tag,
    mode: PackedForward,
    ack: true,
    max_queue_events: 1024,
    max_queue_bytes: 4 * 1024 * 1024,
    max_batch_events: 128,
    max_batch_bytes: 512 * 1024,
    batch_wait_ms: 100,
    timeout_ms: 3000,
    retries: 2,
    close_timeout_ms: 30000,
    backpressure: Wait,
  }
}

///|
pub suberror ClientError {
  InvalidConfig
  ClientClosed
  QueueFull
  EventTooLarge
}

///|
#derive(ToJson)
pub struct Stats {
  accepted : Int64
  acknowledged : Int64
  written : Int64
  failed : Int64
  uncertain : Int64
  dropped : Int64
  rejected : Int64
  retries : Int64
  pending : Int32
  peak_queued_events : Int32
  peak_queued_bytes : Int32
  peak_in_flight_events : Int32
  peak_in_flight_bytes : Int32
  last_error : String?
}

///|
priv struct Queued {
  seq : Int64
  queued_at : Int64
  entry : @moonforward.EncodedEntry
}

///|
struct Client {
  config : Config
  peer : Endpoint
  queue : @deque.Deque[Queued]
  changed : @async.CondVar
  mut queue_bytes : Int32
  mut in_flight : Int32
  mut first_in_flight : Int64?
  mut urgent_until : Int64
  mut closing : Bool
  mut stopped : Bool
  mut stats : Stats
}

///|
fn Config::checked_endpoint(config : Config) -> Endpoint raise {
  if config.tag.is_empty() ||
    config.tag.length() > 1024 ||
    @utf8.encode(config.tag).length() > 1024 ||
    config.max_queue_events <= 0 ||
    config.max_queue_bytes <= 0 ||
    config.max_batch_events <= 0 ||
    config.max_batch_bytes <= 0 ||
    config.max_batch_bytes > config.max_queue_bytes ||
    config.batch_wait_ms < 0 ||
    config.timeout_ms <= 0 ||
    config.retries < 0 ||
    config.close_timeout_ms <= 0 {
    raise InvalidConfig
  }
  Endpoint::parse(config.address)
}

///|
/// Checks configuration and endpoint syntax without opening a connection.
pub fn Config::validate(config : Config) -> Unit raise {
  ignore(config.checked_endpoint())
}

///|
/// Runs a client and its single sender task. On normal return, drains the
/// queue within the configured close deadline.
pub async fn[R] with_client(config : Config, body : async (Client) -> R) -> R {
  let peer = config.checked_endpoint()
  let client : Client = {
    config,
    peer,
    queue: @deque.Deque([]),
    changed: @cond_var.Cond(),
    queue_bytes: 0,
    in_flight: 0,
    first_in_flight: None,
    urgent_until: 0L,
    closing: false,
    stopped: false,
    stats: {
      accepted: 0L,
      acknowledged: 0L,
      written: 0L,
      failed: 0L,
      uncertain: 0L,
      dropped: 0L,
      rejected: 0L,
      retries: 0L,
      pending: 0,
      peak_queued_events: 0,
      peak_queued_bytes: 0,
      peak_in_flight_events: 0,
      peak_in_flight_bytes: 0,
      last_error: None,
    },
  }
  @async.with_task_group(group => {
    group.spawn_bg(() => client.run())
    let result = body(client)
    ignore(client.close())
    result
  })
}

///|
pub fn Client::stats(self : Client) -> Stats {
  { ..self.stats, pending: self.in_flight + self.queue.length(), }
}

///|
/// Accepts a snapshot of an event for asynchronous delivery.
pub async fn Client::enqueue(self : Client, event : @moonforward.Event) -> Unit {
  if self.closing {
    raise ClientClosed
  }
  let entry = @moonforward.EncodedEntry::encode_bounded(
    event,
    max_bytes=self.config.max_batch_bytes,
  ) catch {
    @moonforward.EncodedEntryTooLarge(_) => {
      self.stats = { ..self.stats, rejected: self.stats.rejected + 1L, }
      raise EventTooLarge
    }
    err => raise err
  }
  let size = entry.size()
  while self.queue.length() >= self.config.max_queue_events ||
        size > self.config.max_queue_bytes - self.queue_bytes {
    if self.closing {
      raise ClientClosed
    }
    match self.config.backpressure {
      Reject => {
        self.stats = { ..self.stats, rejected: self.stats.rejected + 1L, }
        raise QueueFull
      }
      DropOldest =>
        if self.queue.pop_front() is Some(old) {
          self.queue_bytes -= old.entry.size()
          self.stats = { ..self.stats, dropped: self.stats.dropped + 1L, }
        }
      Wait => self.changed.wait()
    }
  }
  if self.closing {
    raise ClientClosed
  }
  let seq = self.stats.accepted + 1L
  self.queue.push_back({ seq, entry, queued_at: @async.now(), })
  self.queue_bytes += size
  self.stats = {
    ..self.stats,
    accepted: seq,
    peak_queued_events: @cmp.maximum(
      self.stats.peak_queued_events,
      self.queue.length(),
    ),
    peak_queued_bytes: @cmp.maximum(
      self.stats.peak_queued_bytes,
      self.queue_bytes,
    ),
  }
  self.changed.broadcast()
}

///|
/// Waits until all events accepted before this call have settled.
pub async fn Client::flush(self : Client, timeout_ms~ : Int32 = 30000) -> Stats {
  if timeout_ms <= 0 {
    raise InvalidTimeout
  }
  let target = self.stats.accepted
  if target > self.urgent_until {
    self.urgent_until = target
  }
  self.changed.broadcast()
  @async.with_timeout(timeout_ms, () => {
    while self.has_pending_through(target) {
      self.changed.wait()
    }
  })
  self.stats()
}

///|
fn Client::has_pending_through(self : Client, seq : Int64) -> Bool {
  match self.first_in_flight {
    Some(first) if first <= seq => true
    _ => self.queue.front() is Some(first) && first.seq <= seq
  }
}

///|
/// Stops admission and drains pending work. A timeout raises an error and
/// admission stays closed. The caller may await close again within the scope.
pub async fn Client::close(self : Client) -> Stats {
  self.closing = true
  self.changed.broadcast()
  @async.with_timeout(self.config.close_timeout_ms, () => {
    while !self.stopped {
      self.changed.wait()
    }
  })
  self.stats()
}

///|
async fn Client::run(self : Client) -> Unit {
  let connection : Session = { peer: self.peer, socket: None, }
  defer {
    connection.disconnect()
    self.closing = true
    self.stopped = true
    self.changed.broadcast()
  }
  while true {
    match self.queue.front() {
      None => {
        if self.closing {
          return
        }
        self.changed.wait()
      }
      Some(first) => {
        let limit = if self.config.mode is Message {
          1
        } else {
          self.config.max_batch_events
        }
        let wait = first.queued_at +
          self.config.batch_wait_ms.to_int64() -
          @async.now()
        if !self.closing &&
          first.seq > self.urgent_until &&
          self.queue.length() < limit &&
          self.queue_bytes < self.config.max_batch_bytes &&
          wait > 0L {
          ignore(
            @async.with_timeout_opt(wait.to_int(), () => self.changed.wait()),
          )
          continue
        }
        let entries : Array[@moonforward.EncodedEntry] = []
        let mut remaining = self.config.max_batch_bytes
        while entries.length() < limit {
          guard self.queue.front() is Some(next) else { break }
          let size = next.entry.size()
          if size > remaining {
            break
          }
          ignore(self.queue.pop_front())
          entries.push(next.entry)
          remaining -= size
          self.queue_bytes -= size
        }
        self.first_in_flight = Some(first.seq)
        self.in_flight = entries.length()
        self.stats = {
          ..self.stats,
          peak_in_flight_events: @cmp.maximum(
            self.stats.peak_in_flight_events,
            self.in_flight,
          ),
          peak_in_flight_bytes: @cmp.maximum(
            self.stats.peak_in_flight_bytes,
            self.config.max_batch_bytes - remaining,
          ),
        }
        self.changed.broadcast()
        self.deliver(connection, entries)
        self.first_in_flight = None
        self.in_flight = 0
        self.changed.broadcast()
      }
    }
  }
}
