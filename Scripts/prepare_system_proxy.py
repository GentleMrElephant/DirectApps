"""Stage and start the pass-through worker before any change to macOS proxies."""

import json
import os
import plistlib
import shutil
import socket
import subprocess
import sys
import time
from pathlib import Path

SUPPORT = Path.home() / "Library/Application Support/DirectApps/ProxyIngress"
AGENT = "local.directapps.proxy-ingress"
PLIST = Path.home() / "Library/LaunchAgents" / (AGENT + ".plist")
DOMAIN = f"gui/{os.getuid()}"
PROXIES = {"HTTP": "-getwebproxy", "HTTPS": "-getsecurewebproxy", "SOCKS": "-getsocksfirewallproxy"}


def read_service(service, interface):
    listing = subprocess.check_output(["/usr/sbin/networksetup", "-listnetworkserviceorder"], text=True)
    chunks = listing.splitlines()
    if not any(
        index and f"Device: {interface})" in line
        and chunks[index - 1].partition(") ")[2] == service
        for index, line in enumerate(chunks)
    ):
        raise SystemExit("The network service does not match the chosen physical interface.")

    listeners, unused_sockets = [], []
    try:
        for name, command in PROXIES.items():
            output = subprocess.check_output(["/usr/sbin/networksetup", command, service], text=True)
            properties = dict(line.split(": ", 1) for line in output.splitlines() if ": " in line)
            if properties.get("Enabled") != "Yes":
                continue
            host, port = properties.get("Server", ""), int(properties.get("Port", 0))
            if not host or not 0 < port <= 65535:
                raise SystemExit("The existing proxy is missing a host or port.")
            hold = socket.socket()
            hold.bind(("127.0.0.1", 0))
            unused_sockets.append(hold)
            listeners.append(dict(kind=name, host=host, port=port, localPort=hold.getsockname()[1]))
        if not listeners:
            raise SystemExit("No explicitly configured system proxies are enabled.")
        return dict(service=service, interface=interface, listeners=listeners)
    finally:
        for hold in unused_sockets:
            hold.close()


def verify_ports(config):
    entries = config["listeners"]
    if not (SUPPORT / "ready").is_file():
        return False
    try:
        for entry in entries:
            with socket.create_connection(("127.0.0.1", entry["localPort"]), 0.5):
                pass
        return True
    except OSError:
        return False


def is_ingress(host, port, entries):
    return host.lower() in ("localhost", "127.0.0.1", "::1") and any(
        port == item["localPort"] for item in entries)


def reconcile_config(saved, current):
    """Keep stable ingress ports, but refresh upstreams changed by the VPN."""
    if saved is None:
        return current
    if (saved["service"], saved["interface"]) != (current["service"], current["interface"]):
        raise SystemExit("请先恢复之前网卡的原代理地址，再接入另一张网卡。")
    old = {item["kind"]: item for item in saved["listeners"]}
    live = {item["kind"]: item for item in current["listeners"]}
    if old.keys() != live.keys():
        raise SystemExit("系统代理开关发生变化，请先恢复原代理地址，再重新接入。")
    entries = []
    for kind, previous in old.items():
        entry = dict(previous)
        now = live[kind]
        if is_ingress(now["host"], now["port"], saved["listeners"]):
            if now["port"] != entry["localPort"]:
                raise SystemExit("系统代理接到了错误的分流端口，请先恢复原代理地址。")
        else:
            entry.update(host=now["host"], port=now["port"])
        entries.append(entry)
    return dict(saved, listeners=entries)


def verify_upstreams(config):
    """Never connect system proxies to a dead or self-referencing upstream."""
    checked = set()
    for entry in config["listeners"]:
        host, port = entry["host"], entry["port"]
        if is_ingress(host, port, config["listeners"]):
            raise SystemExit("原代理地址指向了分流入口自身，已取消接入。请先恢复 VPN 的原代理地址。")
        if (host, port) in checked:
            continue
        try:
            with socket.create_connection((host, port), 1.5):
                pass
        except OSError:
            raise SystemExit(f"原代理 {host}:{port} 无法连接，已取消接入，系统代理地址未改动。请确认原代理正在运行。")
        checked.add((host, port))


def save_config(path, config):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(config))
    temporary.chmod(0o600)
    temporary.replace(path)


def main():
    if len(sys.argv) == 2:
        interface = sys.argv[1]
        listing = subprocess.check_output(["/usr/sbin/networksetup", "-listnetworkserviceorder"], text=True).splitlines()
        services = [listing[index - 1].partition(") ")[2] for index, line in enumerate(listing)
                    if index and f"Device: {interface})" in line]
        if len(services) != 1:
            raise SystemExit("无法确定所选网卡的网络服务，请检查 macOS 网络设置。")
        service = services[0]
    elif len(sys.argv) == 3:
        service, interface = sys.argv[1:]
    else:
        raise SystemExit("Usage: prepare_system_proxy.py [network-service] physical-interface")
    SUPPORT.mkdir(mode=0o700, parents=True, exist_ok=True)
    settings = SUPPORT / "listeners.json"
    saved = json.loads(settings.read_text()) if settings.exists() else None
    current = read_service(service, interface)
    config = reconcile_config(saved, current)
    verify_upstreams(config)

    agent_running = subprocess.run(["/bin/launchctl", "print", f"{DOMAIN}/{AGENT}"],
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
    changed = config != saved
    if agent_running and changed:
        # Restart only while macOS is using the original proxy addresses. This
        # avoids disconnecting clients whose system proxy still points at us.
        if saved and any(is_ingress(e["host"], e["port"], saved["listeners"]) for e in current["listeners"]):
            raise SystemExit("代理配置需要更新，请先恢复原代理地址，再重新接入。系统设置未改动。")
    if changed:
        if saved is not None:
            save_config(SUPPORT / "listeners.previous.json", saved)
        save_config(settings, config)
    if agent_running and changed:
        (SUPPORT / "ready").unlink(missing_ok=True)
        subprocess.run(["/bin/launchctl", "kickstart", "-k", f"{DOMAIN}/{AGENT}"], check=True)
    if not agent_running:
        worker = SUPPORT / "system_proxy_ingress.py"
        shutil.copyfile(Path(__file__).with_name(worker.name), worker)
        worker.chmod(0o600)
        PLIST.parent.mkdir(parents=True, exist_ok=True)
        with PLIST.open("wb") as output:
            plistlib.dump({
                "Label": AGENT,
                "ProgramArguments": ["/usr/bin/python3", str(worker), str(SUPPORT)],
                "RunAtLoad": True, "KeepAlive": True, "ThrottleInterval": 2,
                "StandardOutPath": "/dev/null", "StandardErrorPath": "/dev/null",
            }, output)
        PLIST.chmod(0o600)
        (SUPPORT / "ready").unlink(missing_ok=True)
        for _ in range(12):
            started = subprocess.run(["/bin/launchctl", "bootstrap", DOMAIN, str(PLIST)],
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            loaded = subprocess.run(["/bin/launchctl", "print", f"{DOMAIN}/{AGENT}"],
                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
            if started.returncode == 0 or loaded:
                break
            time.sleep(0.2)
        else:
            raise SystemExit("无法启动本地分流入口，系统代理设置未改动。")
    for _ in range(32):
        if verify_ports(config):
            print("Pass-through agent ready:", ", ".join(f"{e['kind']}={e['localPort']}" for e in config["listeners"]))
            return
        time.sleep(0.15)
    raise SystemExit("The local worker could not bind all ports. System proxy settings were not changed.")


if __name__ == "__main__":
    main()
