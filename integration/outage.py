"""Start a Forward peer only after sustained connection refusals (Linux)."""
import json
import socket
import subprocess
import sys
import time
from pathlib import Path

seconds = int(sys.argv[1]) if len(sys.argv) > 1 else 180
assert seconds >= 3
cli = "/work/_build/native/debug/build/cmd/moonforward/moonforward.exe"


def receive(conn, size):
    data = bytearray()
    while len(data) < size:
        block = conn.read(size - len(data))
        if not block:
            raise EOFError("incomplete frame")
        data.extend(block)
    return bytes(data)


with socket.socket() as peer:
    peer.bind(("127.0.0.1", 0))
    peer.settimeout(10)
    address = "127.0.0.1:%d" % peer.getsockname()[1]
    with subprocess.Popen(
        [cli, "--mode=message", "--batch-events=1", "--queue-events=32",
         "--batch-bytes=512", "--queue-bytes=4096", "--backpressure=reject",
         "--flush-ms=0", "--retries=1", address, "fault.cli"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    ) as sender:
        try:
            rss = []
            start = time.monotonic()
            sent = 0
            while time.monotonic() - start < seconds:
                sender.stdin.write(b'{"id":1}\n' * 100)
                sender.stdin.flush()
                sent += 100
                for line in Path(f"/proc/{sender.pid}/status").read_text().splitlines():
                    if line.startswith("VmRSS:"):
                        rss.append(int(line.split()[1]))
                time.sleep(0.1)
            # Keep stdin open while the same process drains its backlog.
            peer.listen()
            recovered = 0
            with peer.accept()[0] as conn:
                conn.settimeout(10)
                stream = conn.makefile("rb")
                with stream:
                    while stream.peek(1):
                        assert receive(stream, 13) == b"\x94\xa9fault.cli\xd7\x00"
                        receive(stream, 8)
                        assert receive(stream, 5) == b"\x81\xa2id\x01"
                        assert receive(stream, 8) == b"\x81\xa5chunk\xb8"
                        conn.sendall(b"\x81\xa3ack\xb8" + receive(stream, 24))
                        recovered += 1
                        if recovered == 1:
                            sender.stdin.close()
            sender.wait(timeout=10)
            stats = json.load(sender.stdout)
            print(sent, "submitted,", recovered, "recovered,", stats)
            print("RSS KiB first/peak/last", rss[0], max(rss), rss[-1])
            assert sender.returncode == 1 and stats["pending"] == 0
            assert int(stats["accepted"]) + int(stats["rejected"]) == sent
            assert int(stats["accepted"]) == int(stats["failed"]) + recovered
            assert int(stats["acknowledged"]) == recovered > 0
            assert all(int(stats[key]) == 0 for key in ("dropped", "uncertain", "written"))
            assert int(stats["retries"]) >= int(stats["failed"])
            assert int(stats["failed"]) > 0 and int(stats["rejected"]) > 0
            assert stats["peak_queued_events"] == 32 and stats["peak_queued_bytes"] <= 4096
            assert stats["peak_in_flight_events"] == 1 and stats["peak_in_flight_bytes"] <= 512
        finally:
            if sender.poll() is None:
                sender.kill()
