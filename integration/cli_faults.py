"""Exercise the built Native executable with deterministic TCP peers."""
import json
import socket
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

CLI = Path("/work/_build/native/debug/build/cmd/moonforward/moonforward.exe")


def invoke(address, data, code, *flags):
    result = subprocess.run(
        [CLI, "--mode=message", "--flush-ms=0", *flags, address, "fault.cli"],
        input=data, capture_output=True, timeout=20
    )
    if result.returncode != code:
        raise RuntimeError((result.returncode, result.stdout, result.stderr))
    return json.loads(result.stdout)


def receive(conn, size):
    data = bytearray()
    while len(data) < size:
        block = conn.recv(size - len(data))
        if not block:
            raise EOFError("truncated frame")
        data.extend(block)
    return bytes(data)


def frame(conn):
    # Message, EventTime, a single field id encoded as a positive fixint.
    prefix = b"\x94\xa9fault.cli\xd7\x00"
    assert receive(conn, len(prefix)) == prefix
    receive(conn, 8)
    assert receive(conn, 4) == b"\x81\xa2id"
    event_id = receive(conn, 1)[0]
    assert receive(conn, 8) == b"\x81\xa5chunk\xb8"
    return event_id, receive(conn, 24)


def ack(conn, chunk):
    conn.sendall(b"\x81\xa3ack\xb8" + chunk)


def partial(server):
    with server.accept()[0] as conn:
        event_id, first = frame(conn)
        assert event_id == 1
        ack(conn, first)
        event_id, second = frame(conn)
        assert event_id == 2 and first != second
        ack(conn, first)  # delayed ACK from the preceding batch


def reset(server):
    with server.accept()[0] as conn:
        prefix = receive(conn, 1024)
        # Closing with unread bytes resets the stream mid-frame.
    with server.accept()[0] as conn:
        assert receive(conn, len(prefix)) == prefix
        # Check the replayed payload, then intentionally end before ACK.
        remainder = receive(conn, 240000 - len(prefix))
        assert remainder.endswith(b"x" * 1024)
        tail = receive(conn, 64)
        assert b'\x81\xa5chunk\xb8' in tail, tail


def exercise(peer, data, *flags):
    with socket.socket() as server:
        server.bind(("127.0.0.1", 0))
        server.listen()
        server.settimeout(10)
        address = "127.0.0.1:%d" % server.getsockname()[1]
        # Propagate peer assertions back to the runner.
        with ThreadPoolExecutor(max_workers=1) as pool:
            task = pool.submit(peer, server)
            stats = invoke(address, data, 1, *flags)
            task.result()
        return stats


stats = exercise(partial, b'{"id":1}\n{"id":2}\n', "--retries=0")
assert int(stats["acknowledged"]) == int(stats["uncertain"]) == 1 and stats["pending"] == 0, stats
print("PASS stale ACK, partial delivery, exit 1")

stats = exercise(reset, b'{"text":"' + b'x' * 240000 + b'"}\n', "--retries=1")
assert int(stats["uncertain"]) == int(stats["retries"]) == 1 and stats["pending"] == 0, stats
print("PASS interrupted frame, retry, uncertain outcome")

for address in ("127.0.0.1:65536", "invalid:0"):
    result = subprocess.run([CLI, address, "fault.cli"], input=b"", capture_output=True, timeout=5)
    assert result.returncode == 2 and b"invalid endpoint" in result.stderr, result
print("PASS invalid addresses and exit code 2")
