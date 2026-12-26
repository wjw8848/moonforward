///|
fn main {
  let hub = @moonlog.Hub::new(clock=fn() { 1_766_000_000_123_456_789L })
  let stdout = @moonlog.Lines::new(fn(line) { println(line) })
  let _ = hub.add(
    @moonlog.Slot::new(stdout, name="forward").layout(
      @moonlog.JsonLine::new(@moonlog.Pino),
    ),
  )
  let log = hub.logger("checkout")
  log.warn("slow payment", fields=[("elapsed_ms", @moonlog.Value::of_int(1200))])
}
