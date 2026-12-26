///|
priv enum InputStatus {
  Finished
  InvalidInput
  Interrupted
}

///|
async fn read_input(client : @tcp.Client, input : &@io.Reader) -> InputStatus {
  try {
    ingest(client, input)
    Finished
  } catch {
    InvalidLine(line, detail) => {
      @stdio.stderr.write("line \{line}: \{detail}\n")
      InvalidInput
    }
    _ => {
      @stdio.stderr.write(
        "input: cannot read JSON Lines. Check file type and permissions\n",
      )
      InvalidInput
    }
  }
}

///|
async fn deliver_input(
  config : @tcp.Config,
  input : &@io.Reader,
  stop : @async.Queue[Unit],
) -> Int32 {
  @tcp.with_client(config, client => {
    let input_status = @async.any([
      () => read_input(client, input),
      () => {
        stop.get()
        Interrupted
      },
    ])
    if input_status is Interrupted {
      @stdio.stderr.write("interrupted; draining accepted logs\n")
    }
    let closed = Ok(client.close()) catch { err => Err(err) }
    let stats = match closed {
      Ok(stats) => stats
      Err(_) => {
        if input_status is Interrupted {
          @stdio.stderr.write("interrupted before draining finished\n")
        }
        @stdio.stdout.write(@json.to_json(client.stats()).stringify() + "\n")
        @stdio.stderr.write(
          "drain failed. Check pending and --close-timeout-ms\n",
        )
        return 1
      }
    }
    if stats.rejected > 0L || stats.dropped > 0L {
      @stdio.stderr.write(
        "queue pressure: \{stats.rejected} rejected, \{stats.dropped} dropped\n",
      )
    }
    @stdio.stdout.write(@json.to_json(stats).stringify() + "\n")
    if input_status is InvalidInput {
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
async fn run_sender(config : @tcp.Config, file : String) -> Int32 {
  let stop : @async.Queue[Unit] = @async.Queue(kind=Unbounded)
  @async.with_task_group(group => {
    let sender = group.spawn(allow_failure=true, () => {
      // Keep the sender alive until closing or its own deadline. The signal
      // cancels the waiter below, which stops admission without aborting TCP.
      @async.protect_from_cancel(() => {
        if file == "-" {
          deliver_input(config, @stdio.stdin, stop)
        } else {
          let input = @fs.open(file, mode=ReadOnly) catch {
            _ =>
              raise UsageError(
                "cannot open input file \{file} (check path and permissions)",
              )
          }
          defer input.close()
          deliver_input(config, input, stop)
        }
      })
    })
    match @async.handle_cancellation(() => sender.wait()) {
      Some(status) => status
      None =>
        @async.protect_from_cancel(() => {
          stop.put(())
          sender.wait()
        })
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
    println("moonforward 0.2.1")
    return
  }
  let status = try {
    let (config, file) = parse_options(args)
    config.validate()
    run_sender(config, file)
  } catch {
    UsageError(detail) => {
      @stdio.stderr.write(detail + "\n" + usage + "\n")
      2
    }
    @tcp.InvalidConfig => {
      @stdio.stderr.write(
        "invalid client configuration. Tag must contain 1 to 1024 UTF-8 bytes\n",
      )
      2
    }
    @tcp.InvalidEndpoint(address) => {
      @stdio.stderr.write(
        "invalid endpoint \{address}. Use HOST:PORT or [IPv6]:PORT\n",
      )
      2
    }
    _ => {
      @stdio.stderr.write(
        "moonforward: delivery failed. Check the receiver and timeout settings\n",
      )
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
