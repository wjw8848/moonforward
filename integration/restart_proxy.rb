require "socket"
require "msgpack"
require "timeout"

def read_frame(socket)
  decoder = MessagePack::Unpacker.new(allow_unknown_ext: true)
  raw = +"".b
  loop do
    part = socket.readpartial(8192)
    raw << part
    raise "frame too large" if raw.bytesize > 8192
    decoder.feed_each(part) { |frame| return [raw, frame] }
  end
end

STDOUT.sync = true
Timeout.timeout(60) do
  listener = TCPServer.new("0.0.0.0", 24225)
  puts "READY"
  original = nil
  2.times do |attempt|
    client = listener.accept
    raw, frame = read_frame(client)
    raise "different retry" if original && raw != original
    original = raw
    chunk = frame.last.fetch("chunk")
    TCPSocket.open("forward-receiver", 24224) do |upstream|
      upstream.write(raw)
      ack, response = read_frame(upstream)
      raise "ACK mismatch" unless response.fetch("ack") == chunk
      if attempt.zero?
        puts "ACK_HELD #{chunk}"
        # The harness stops the real receiver while the sender awaits this ACK.
        sleep 0.1 until File.exist?("/tmp/release")
      else
        client.write(ack)
        puts "ACK_RELAYED #{chunk}"
      end
    end
    client.close
  end
end
