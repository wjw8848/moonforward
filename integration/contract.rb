# Independent MessagePack decoder and ACK producer supplied by the Fluentd image.
require "socket"
require "msgpack"
require "base64"

server = TCPServer.new("0.0.0.0", 24224)

def accept_frame(server)
  raise "accept timeout" unless IO.select([server], nil, nil, 30)
  server.accept
end

puts "READY"
STDOUT.flush
modes = %w[message forward packed]
# The demo opens one connection per mode. Verify its own wire requests,
# then deliberately withhold and corrupt the last acknowledgement.
%w[ok missing wrong].each do |scenario|
  chunks = []
  modes.each do |mode|
    socket = accept_frame(server)
    begin
      frame = MessagePack::Unpacker.new(socket, allow_unknown_ext: true).read
      raise "demo tag" unless frame.first == "moonforward.#{mode}"
      chunk = frame.last.fetch("chunk")
      raise "demo chunk" unless Base64.strict_decode64(chunk).bytesize == 16
      raise "repeated demo chunk" if chunks.include?(chunk)
      chunks << chunk
      if mode == "packed"
        next if scenario == "missing"
        chunk = chunks.first if scenario == "wrong"
      end
      socket.write({"ack" => chunk}.to_msgpack)
    ensure
      socket.close
    end
  end
  puts "PASS demo #{scenario}"
end
modes.each do |mode|
  socket = accept_frame(server)
  begin
    decoder = MessagePack::Unpacker.new(allow_unknown_ext: true)
    raw = +''.b
    frames = []
    while frames.empty?
      part = socket.readpartial(8192)
      raw << part
      decoder.feed_each(part) { |value| frames << value }
    end
    raise "unexpected batch split" unless frames.size == 1
    frame = frames.first
    tag, payload = frame
    raise "tag" unless tag == "contract.#{mode}"
    entries = case mode
              when "message" then [[payload, frame.fetch(2)]]
              when "forward" then payload
              else
                raise "packed must be binary" unless payload.encoding == Encoding::BINARY
                decoder = MessagePack::Unpacker.new(allow_unknown_ext: true)
                decoder.feed(payload)
                decoder.each.to_a
              end
    count = mode == "message" ? 1 : 100
    raise "count" unless entries.size == count
    entries.each_with_index do |(time, record), i|
      raise "EventTime" unless time.type == 0 && time.payload.bytesize == 8
      seconds, nanos = time.payload.unpack("NN")
      raise "time" unless seconds > 0 && nanos < 1_000_000_000
      expected = {"id" => i, "text" => "中文🌙\t\"\\", "nested" => [nil, true, {"value" => -42}]}
      raise "record #{i}" unless record == expected
    end
    chunk = frame.last.fetch("chunk")
    raise "chunk" unless Base64.strict_decode64(chunk).bytesize == 16
    # Generate the reference frame independently and require byte equality.
    pairs = entries.map { |time, record| [time, record] }
    expected_wire = case mode
                    when "message" then [tag, *pairs.first, {"chunk" => chunk}]
                    when "forward" then [tag, pairs, {"chunk" => chunk}]
                    else [tag, pairs.map(&:to_msgpack).join.b, {"chunk" => chunk}]
                    end
    raise "wire mismatch" unless expected_wire.to_msgpack == raw
    socket.write({"ack" => chunk}.to_msgpack)
    puts "PASS #{mode} #{count}"
  ensure
    socket.close
  end
end
