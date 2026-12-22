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
  let status = try {
    let (config, file) = parse_options(args)
    if file == "-" {
      deliver_input(config, @stdio.stdin)
    } else {
      let input = @fs.open(file, mode=ReadOnly)
      defer input.close()
      deliver_input(config, input)
    }
  } catch {
    UsageError(detail) => {
      @stdio.stderr.write(detail + "\n" + usage + "\n")
      2
    }
    @tcp.InvalidConfig => {
      @stdio.stderr.write("invalid client configuration or tag\n")
      2
    }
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
