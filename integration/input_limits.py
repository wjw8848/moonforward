"""Run against the Native CLI on Windows and Linux."""
import json
import random
import socket
import subprocess
import sys

cli = sys.argv[1]
endpoint = "127.0.0.1:1"


def check(args, code, detail, data=b""):
    result = subprocess.run([cli, *args], input=data, capture_output=True, timeout=10)
    assert result.returncode == code, (args, result.returncode, result.stderr)
    assert detail in result.stderr, (args, detail, result.stderr)
    if detail == b"line 2:" and code == 1:
        assert b"drain failed" in result.stderr
    assert b"wjw8848/" not in result.stderr and b"OSError(" not in result.stderr
    return result.stdout


for args, detail in [
    (["bad:0", "t", "missing.file"], b"invalid endpoint"),
    ([endpoint, "t", "missing.file"], b"cannot open input file"),
    ([endpoint, "t", "--no-ack"], b"before"),
    ([endpoint, "--no-ack"], b"before"),
    (["--", endpoint, "t", "--no-ack"], b"cannot open input file"),
    (["--queue-bytes=1000", endpoint, "t"], b"524288"),
    (["--help", "x"], b"alone"),
    (["--version", "x"], b"alone"),
    ([endpoint, "x"*1025], b"1024"),
]:
    check(args, 2, detail)
assert check(["--help"], 0, b"").startswith(b"Usage:")
args = ["--retries=0", "--timeout-ms=200", endpoint, "t"]
for left, right in [(b'{"a":', b'}'), (b'[', b']')]:
    for n in [129, 5000, 40000]:
        data = b'{"a":' + left*(n-1) + b'0' + right*(n-1) + b'}'
        assert len(data) < 262144
        stats = json.loads(check(args, 2, b"line 1: JSON nesting exceeds 128", data))
        assert stats["pending"] == 0 and int(stats["accepted"]) == 0

rng = random.Random(8848)
for i in range(30):
    depth = rng.choice([127, 128, 129, 400, 5000])
    left = [rng.choice([b'{"k":', b'[']) for _ in range(depth-1)]
    tail = b"".join(b"]" if item == b"[" else b"}" for item in reversed(left))
    line = b'{"a":' + b"".join(left) + json.dumps('{"[\\]'*40).encode() + tail + b'}'
    truncated = i % 3 == 0
    if truncated:
        line = line[:-1]
    invalid = truncated or depth > 128
    stats = json.loads(check(args, 2 if invalid else 1, b"line 1:" if invalid else b"", line))
    assert int(stats["accepted"]) == int(not invalid) and stats["pending"] == 0
    outcomes = sum(int(stats[field]) for field in ("acknowledged", "written", "failed", "uncertain", "dropped"))
    assert int(stats["accepted"]) == outcomes

for data in [b'\n', b'\xef\xbb\xbf{}', b'{"x":1,"x":2}', b'\xff', b'{"x":9223372036854775808}']:
    check(args, 2, b"line 1:", data)
tiny = json.loads(check(["--batch-bytes=10", *args], 2, b"line 1: encoded event exceeds", b'{"value":1}'))
assert int(tiny["rejected"]) == 1 and int(tiny["accepted"]) == 0
for size in (262144, 262145):
    data = b'{"x":"' + b'a'*(size-8) + b'"}'
    check(args, 1 if size == 262144 else 2, b"" if size == 262144 else b"256 KiB", data)
stats = json.loads(check(args, 2, b"line 2:", b'{}\n' + b'{"a":'*5000 + b'0' + b'}'*5000 + b'\n{}'))
assert int(stats["accepted"]) == int(stats["failed"]) == 1 and stats["pending"] == 0
# A valid first line blocks on ACK. Parsing line 2 fails while close times out.
with socket.socket() as server:
    server.bind(("127.0.0.1", 0))
    server.listen()
    address = "127.0.0.1:%d" % server.getsockname()[1]
    data = b'{"id":7}\n{\n{"id":8}\n'
    stats = json.loads(check(["--close-timeout-ms=200", "--flush-ms=0", address, "t"],
                             1, b"line 2:", data))
    assert int(stats["accepted"]) == stats["pending"] == 1
    assert int(stats["acknowledged"]) == 0
print("PASS depth, escapes, malformed input, byte limits, prior delivery failure and usage")
