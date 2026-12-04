"""Check loopback binding, SOCKS negotiation, interface failure and HTTPS forwarding."""

import select
import socket
import subprocess
import sys
from contextlib import contextmanager


@contextmanager
def running_proxy(executable, interface):
    with subprocess.Popen([executable, interface], stdout=subprocess.PIPE, text=True) as process:
        try:
            assert select.select([process.stdout], [], [], 8)[0], "SOCKS listener did not start"
            port = int(process.stdout.readline().strip())
            listeners = subprocess.check_output(
                ["/usr/sbin/lsof", "-a", "-p", str(process.pid), "-iTCP", "-sTCP:LISTEN", "-nP"],
                text=True,
            )
            assert f"127.0.0.1:{port} (LISTEN)" in listeners, listeners
            assert listeners.count("(LISTEN)") == 1, listeners
            yield port
        finally:
            process.terminate()
            process.wait(timeout=5)


def exchange(port, request, reply_size, methods=b"\x05\x01\x00"):
    with socket.create_connection(("127.0.0.1", port), timeout=5) as connection:
        with connection.makefile("rb") as replies:
            # Split the greeting to check that TCP framing does not depend on packet boundaries.
            connection.sendall(methods[:1])
            connection.sendall(methods[1:])
            method = replies.read(2)
            if not request:
                return method
            assert method == b"\x05\x00", method
            connection.sendall(request)
            return replies.read(reply_size)


executable, interface = sys.argv[1:]
with running_proxy(executable, "en999999") as port:
    assert exchange(port, b"", 0, methods=b"\x05\x01\x02") == b"\x05\xff"
    assert exchange(port, b"\x05\x03\x00\x01", 10)[1] == 7, "UDP must be rejected explicitly"
    request = b"\x05\x01\x00\x01\x01\x01\x01\x01\x01\xbb"
    assert exchange(port, request, 10)[1] == 3, "Unavailable interface must not fall back"
print("PASS loopback binding, SOCKS negotiation, unsupported commands, fail-closed routing")

with running_proxy(executable, interface) as port:
    output = subprocess.check_output(
        ["/usr/bin/curl", "-qfsS", "--max-time", "15", "--noproxy", "",
         "--proxy", f"socks5h://127.0.0.1:{port}",
         "https://www.apple.com/library/test/success.html"],
        text=True,
    )
    assert "Success" in output, output[:100]
print(f"PASS remote DNS and HTTPS via SOCKS5 on {interface}")
