///|
let usage = "Usage: moonforward [--no-ack] [--mode=message|forward|packed] HOST:PORT TAG [FILE|-]"

///|
async fn deliver_input(config : @tcp.Config, input : &@io.Reader) -> Int32 {
  @tcp.with_client(config, client => {
    let input_ok = try {
      ingest(client, input)
      true
    } catch {
      InvalidLine(line, detail) => {
        @stdio.stderr.write("line \{line}: \{detail}\n")
        false
      }
      err => {
        @stdio.stderr.write("input: \{err}\n")
        false
      }
    }
    let stats = {
      errdefer println(@json.to_json(client.stats()).stringify())
      client.close()
    }
    println(@json.to_json(stats).stringify())
    if !input_ok {
      2
    } else if stats.failed + stats.uncertain + stats.dropped + stats.rejected >
      0L {
      1
    } else {
      0
    }
  })
}

///|
async fn main {
  let args = @env.args()[1:]
  if args is ["--help"] || args is ["-h"] {
    println(usage)
    return
  }
  if args is ["--version"] {
    println("moonforward 0.1.0")
    return
  }
  let mut ack = true
  let mut mode : @tcp.Mode = PackedForward
  let mut index = 0
  while index < args.length() {
    match args[index] {
      "--no-ack" => ack = false
      "--mode=message" => mode = Message
      "--mode=forward" => mode = Forward
      "--mode=packed" => mode = PackedForward
      option if option.has_prefix("--") => {
        @stdio.stderr.write("Unknown option: \{option}\n" + usage + "\n")
        @env.exit(2)
      }
      _ => break
    }
    index += 1
  }
  let args = args[index:]
  let (address, tag, file) = match args {
    [address, tag] => (address, tag, "-")
    [address, tag, file] => (address, tag, file)
    _ => {
      @stdio.stderr.write(usage + "\n")
      @env.exit(2)
    }
  }
  let config = { ..@tcp.Config::defaults(address, tag), ack, mode, }
  let status = try {
    if file == "-" {
      deliver_input(config, @stdio.stdin)
    } else {
      let input = @fs.open(file, mode=ReadOnly)
      defer input.close()
      deliver_input(config, input)
    }
  } catch {
    @tcp.InvalidEndpoint(address) => {
      @stdio.stderr.write(
        "invalid endpoint \{address}; use HOST:PORT or [IPv6]:PORT\n",
      )
      2
    }
    err => {
      @stdio.stderr.write("moonforward: \{err}\n")
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
