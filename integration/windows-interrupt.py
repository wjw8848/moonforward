"""Exercise Ctrl+C in a private Windows console against a test receiver."""

import ctypes
from ctypes import wintypes
import json
import os
import re
import subprocess
import sys
import time


EXIT_CONTROL_C = 0xC000013A


def receiver_ids(receiver, tag, expected_count):
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline:
        logs = subprocess.check_output(
            ["docker", "logs", receiver],
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            creationflags=subprocess.CREATE_NO_WINDOW,
            timeout=5,
        )
        ids = re.findall(re.escape(tag) + r': .*"id"=>(\d+)\}', logs)
        if len(ids) >= expected_count:
            return [int(value) for value in ids]
        time.sleep(0.2)
    raise RuntimeError(f"Fluent Bit did not emit {expected_count} records")


def attached_processes(kernel):
    pids = (wintypes.DWORD * 32)()
    count = kernel.GetConsoleProcessList(pids, len(pids))
    if not 0 < count <= len(pids):
        raise RuntimeError("Could not verify private console membership")
    return set(pids[:count])


def run_sender(cli, address, receiver, scenario):
    tag = f"moonforward.windows.interrupt.{scenario}"
    close_timeout = 350 if scenario == "timeout" else 5000
    paused = False
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    if attached_processes(kernel) != {os.getpid()}:
        raise RuntimeError("The controller is not alone in a private Windows console")
    if not kernel.SetConsoleCtrlHandler(None, False):
        raise ctypes.WinError(ctypes.get_last_error())

    with subprocess.Popen(
        [cli, "--batch-events=2", "--flush-ms=60000", f"--close-timeout-ms={close_timeout}",
         address, tag],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    ) as sender:
        try:
            sender.stdin.write(b'{"id":701}\n{"id":702}\n{"id":703}\n')
            sender.stdin.flush()
            if receiver_ids(receiver, tag, 2) != [701, 702]:
                raise RuntimeError("Expected two delivered records before Ctrl+C")

            if scenario == "timeout":
                subprocess.run(
                    ["docker", "pause", receiver], check=True, timeout=10,
                    creationflags=subprocess.CREATE_NO_WINDOW, stdout=subprocess.DEVNULL,
                )
                paused = True

            # Windows broadcasts CTRL_C_EVENT to the console. Confirm that
            # only the two fixture processes can receive it.
            if attached_processes(kernel) != {os.getpid(), sender.pid}:
                raise RuntimeError("Refusing to signal an unexpected console member")
            callback_type = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.DWORD)
            handler = callback_type(lambda event: event == 0)
            if not kernel.SetConsoleCtrlHandler(handler, True):
                raise ctypes.WinError(ctypes.get_last_error())
            try:
                if not kernel.GenerateConsoleCtrlEvent(0, 0):
                    raise ctypes.WinError(ctypes.get_last_error())
                status = sender.wait(timeout=12)
            finally:
                kernel.SetConsoleCtrlHandler(handler, False)

            raw_stats = sender.stdout.read().decode("utf-8")
            diagnostic = sender.stderr.read().decode("utf-8")
            if status != EXIT_CONTROL_C or "interrupted; draining accepted logs" not in diagnostic:
                raise RuntimeError(f"Unexpected interrupt status {status}: {raw_stats} {diagnostic}")
            stats = json.loads(raw_stats)
            if scenario == "timeout":
                if (int(stats["acknowledged"]) != 2 or stats["pending"] != 1
                        or "interrupted before draining finished" not in diagnostic):
                    raise RuntimeError(f"Unexpected drain timeout stats: {stats} {diagnostic}")
                print("PASS Windows native Ctrl+C reported one unfinished event at the deadline")
                return
            if int(stats["acknowledged"]) != 3 or stats["pending"] != 0:
                raise RuntimeError(f"Unexpected drain stats: {stats}")
            if receiver_ids(receiver, tag, 3) != [701, 702, 703]:
                raise RuntimeError("The receiver did not get the final pending record")
            print(raw_stats.strip())
            print("PASS Windows native Ctrl+C drained the final record")
        finally:
            if sender.poll() is None:
                sender.kill()
                sender.wait()
            if paused:
                subprocess.run(
                    ["docker", "unpause", receiver], check=True, timeout=10,
                    creationflags=subprocess.CREATE_NO_WINDOW, stdout=subprocess.DEVNULL,
                )


def main():
    if os.name != "nt":
        raise SystemExit("This check requires Windows.")
    if (len(sys.argv) != 6 or sys.argv[1] not in {"launch", "controller"}
            or sys.argv[5] not in {"drain", "timeout"}):
        raise SystemExit("Usage: windows-interrupt.py launch CLI ADDRESS TEST_RECEIVER drain|timeout")
    if sys.argv[1] == "controller":
        run_sender(*sys.argv[2:])
        return
    startup = subprocess.STARTUPINFO()
    startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    startup.wShowWindow = subprocess.SW_HIDE
    result = subprocess.run(
        [sys.executable, __file__, "controller", *sys.argv[2:]],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        startupinfo=startup,
        creationflags=subprocess.CREATE_NEW_CONSOLE,
        timeout=40,
    )
    sys.stdout.buffer.write(result.stdout)
    sys.stderr.buffer.write(result.stderr)
    raise SystemExit(result.returncode)


if __name__ == "__main__":
    main()
