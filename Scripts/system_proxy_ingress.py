"""Per-process router for the Mac's explicit HTTP, HTTPS, and SOCKS proxies."""

import asyncio
import contextlib
import ctypes
import json
import os
import struct
import sys
from pathlib import Path
from urllib.parse import urlsplit


LIBPROC = ctypes.CDLL("/usr/lib/libproc.dylib")
LIBPROC.proc_pidpath.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32]
LIBPROC.proc_pidpath.restype = ctypes.c_int
LIBPROC.proc_pidinfo.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_int]
LIBPROC.proc_pidinfo.restype = ctypes.c_int
try:
    RESPONSIBLE_PID = ctypes.CDLL(None).responsibility_get_pid_responsible_for_pid
    RESPONSIBLE_PID.argtypes = [ctypes.c_int]
    RESPONSIBLE_PID.restype = ctypes.c_int
except AttributeError:
    RESPONSIBLE_PID = None


class ProcessInfo(ctypes.Structure):
    _fields_ = [("pid", ctypes.c_uint32), ("parent", ctypes.c_uint32),
                ("pgid", ctypes.c_uint32), ("status", ctypes.c_uint32),
                ("comm", ctypes.c_char * 16), ("flags", ctypes.c_uint32),
                ("uid", ctypes.c_uint32), ("gid", ctypes.c_uint32),
                ("ruid", ctypes.c_uint32), ("rgid", ctypes.c_uint32),
                ("svuid", ctypes.c_uint32), ("svgid", ctypes.c_uint32),
                ("reserved", ctypes.c_uint32)]


def process_paths(pid):
    paths, visited = [], set()
    for _ in range(8):
        if pid <= 1 or pid in visited:
            break
        visited.add(pid)
        path = process_path(pid)
        if path:
            paths.append(path)
        info = ProcessInfo()
        if LIBPROC.proc_pidinfo(pid, 13, 0, ctypes.byref(info), ctypes.sizeof(info)) != ctypes.sizeof(info):
            break
        pid = info.parent
    return paths


def process_path(pid):
    buf = ctypes.create_string_buffer(4096)
    if pid and LIBPROC.proc_pidpath(pid, buf, len(buf)) > 0:
        return os.path.realpath(os.fsdecode(buf.value))
    return ""


class SocketOwners:
    def __init__(self):
        self.snapshot = None

    async def app_for(self, peer, local):
        if self.snapshot is None or self.snapshot.done():
            self.snapshot = asyncio.create_task(self.read_snapshot())
        owners = await asyncio.shield(self.snapshot)
        pids = owners.get((peer[1], local[1]), ())
        responsible = {RESPONSIBLE_PID(pid) for pid in pids} if RESPONSIBLE_PID else set()
        return [path for pid in set(pids) | (responsible - {0, -1}) for path in process_paths(pid)]

    @staticmethod
    async def read_snapshot():
        await asyncio.sleep(0.008)
        command = await asyncio.create_subprocess_exec(
            "/usr/sbin/netstat", "-anv", "-p", "tcp",
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
        )
        try:
            data, _ = await asyncio.wait_for(command.communicate(), 1.25)
        except asyncio.TimeoutError:
            with contextlib.suppress(ProcessLookupError):
                command.kill()
            await command.wait()
            return {}
        owners = {}
        for line in data.splitlines():
            columns = line.split()
            if len(columns) < 12 or columns[0] != b"tcp4":
                continue
            if not columns[3].startswith(b"127.0.0.1.") or not columns[4].startswith(b"127.0.0.1."):
                continue
            if columns[5] != b"ESTABLISHED":
                continue
            try:
                remote = int(columns[3].rsplit(b".", 1)[1])
                local = int(columns[4].rsplit(b".", 1)[1])
                pid, effective = int(columns[10]), int(columns[11])
            except ValueError:
                continue
            if pid > 0:
                owners[(remote, local)] = tuple({pid, effective} - {0})
        return owners


async def copy_stream(reader, writer):
    while True:
        part = await reader.read(65536)
        if not part:
            if writer.can_write_eof():
                writer.write_eof()
            return
        writer.write(part)
        await writer.drain()


async def exchange(client_reader, client_writer, remote_reader, remote_writer):
    tasks = [
        asyncio.create_task(copy_stream(client_reader, remote_writer)),
        asyncio.create_task(copy_stream(remote_reader, client_writer)),
    ]
    try:
        await asyncio.gather(*tasks)
    finally:
        for task in tasks:
            task.cancel()
        remote_writer.close()
        with contextlib.suppress(OSError):
            await remote_writer.wait_closed()


def parse_http_request(header):
    first, rest = header.split(b"\r\n", 1)
    method, raw_target, version = first.decode("ascii").split(" ")
    if method == "CONNECT":
        url = urlsplit("http://" + raw_target)
        if url.path or url.query or url.fragment or url.username is not None or url.port is None:
            raise ValueError("invalid CONNECT destination")
        return url.hostname, url.port, None

    url = urlsplit(raw_target)
    if url.scheme != "http" or url.username is not None:
        raise ValueError("expected an absolute HTTP request target")
    path = url.path or "/"
    if url.query:
        path += "?" + url.query
    # Proxy credentials belong to the original proxy, never the destination.
    fields = [
        item for item in rest.split(b"\r\n")
        if item and item.partition(b":")[0].strip().lower()
        not in (b"proxy-authorization", b"proxy-connection", b"connection")
    ]
    fields.append(b"Connection: close")
    origin_request = f"{method} {path} {version}\r\n".encode("ascii") + b"\r\n".join(fields) + b"\r\n\r\n"
    return url.hostname, url.port or 80, origin_request


async def connect_socks(local_port, host, port):
    reader, writer = await asyncio.open_connection("127.0.0.1", local_port)
    try:
        encoded = host.encode("idna")
        if not 0 < len(encoded) < 256 or not 0 < port <= 65535:
            raise ValueError("invalid destination")
        writer.write(b"\x05\x01\x00")
        await writer.drain()
        if await reader.readexactly(2) != b"\x05\x00":
            raise OSError("SOCKS negotiation rejected")
        writer.write(b"\x05\x01\x00\x03" + bytes([len(encoded)]) + encoded + struct.pack("!H", port))
        await writer.drain()
        version, status, reserved, address_type = await reader.readexactly(4)
        if (version, status, reserved) != (5, 0, 0):
            raise OSError("direct SOCKS connection rejected")
        if address_type == 3:
            address_size = (await reader.readexactly(1))[0]
        else:
            address_size = {1: 4, 4: 16}[address_type]
        await reader.readexactly(address_size + 2)
        return reader, writer
    except BaseException:
        writer.close()
        raise


class Router:
    def __init__(self, directory):
        self.directory = directory
        self.owners = SocketOwners()
        self.policy_file = directory / "policy.json"
        self.policy_mtime = None
        self.policy = {}

    def policy_for_new_connection(self):
        try:
            modified = self.policy_file.stat().st_mtime_ns
            if modified != self.policy_mtime:
                self.policy = json.loads(self.policy_file.read_text())
                self.policy_mtime = modified
            controller = process_path(self.policy.get("controllerPID", 0))
            if not controller.endswith("/应用直连.app/Contents/MacOS/DirectApps"):
                return {}
            return self.policy
        except (OSError, ValueError):
            return {}

    async def direct_port_for(self, client):
        policy = self.policy_for_new_connection()
        paths = policy.get("paths")
        port = policy.get("socksPort")
        if not paths or not isinstance(port, int) or not 0 < port <= 65535:
            return None
        sources = await self.owners.app_for(client.get_extra_info("peername"), client.get_extra_info("sockname"))
        matches = any(path.startswith(app + "/Contents/") for app in paths for path in sources)
        return port if matches else None

    async def handle(self, reader, writer, entry):
        try:
            port = await self.direct_port_for(writer)
            if port is None or entry["kind"] == "SOCKS":
                destination = ("127.0.0.1", port) if port else (entry["host"], entry["port"])
                upstream_reader, upstream_writer = await asyncio.wait_for(asyncio.open_connection(*destination), 8)
            else:
                raw = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 8)
                host, target_port, plain = parse_http_request(raw)
                upstream_reader, upstream_writer = await asyncio.wait_for(connect_socks(port, host, target_port), 13)
                if plain is None:
                    writer.write(b"HTTP/1.1 200 Connection Established\r\n\r\n")
                else:
                    upstream_writer.write(plain)
            await exchange(reader, writer, upstream_reader, upstream_writer)
        except (asyncio.TimeoutError, asyncio.IncompleteReadError, asyncio.LimitOverrunError, OSError, ValueError, KeyError, AttributeError):
            writer.close()
        finally:
            writer.close()
            with contextlib.suppress(OSError):
                await writer.wait_closed()


async def run(directory):
    config = json.loads((directory / "listeners.json").read_text())
    router = Router(directory)
    servers = []
    for entry in config["listeners"]:
        async def handle(reader, writer, route=entry):
            await router.handle(reader, writer, route)
        servers.append(await asyncio.start_server(handle, "127.0.0.1", entry["localPort"], limit=32768))
    status = directory / "ready"
    temporary = directory / ".ready"
    temporary.write_text(str(os.getpid()))
    temporary.replace(status)
    await asyncio.gather(*(server.serve_forever() for server in servers))


if __name__ == "__main__":
    asyncio.run(run(Path(sys.argv[1])))
