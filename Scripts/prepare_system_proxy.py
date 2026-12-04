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
    if settings.exists():
        config = json.loads(settings.read_text())
        if config["service"] != service or config["interface"] != interface:
            raise SystemExit("Restore the previously saved service before connecting another.")
    else:
        config = read_service(service, interface)
        settings.write_text(json.dumps(config))
        settings.chmod(0o600)

    agent_running = subprocess.run(["/bin/launchctl", "print", f"{DOMAIN}/{AGENT}"],
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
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
        subprocess.run(["/bin/launchctl", "bootstrap", DOMAIN, str(PLIST)], check=True)
    for _ in range(32):
        if verify_ports(config):
            print("Pass-through agent ready:", ", ".join(f"{e['kind']}={e['localPort']}" for e in config["listeners"]))
            return
        time.sleep(0.15)
    raise SystemExit("The local worker could not bind all ports. System proxy settings were not changed.")


if __name__ == "__main__":
    main()
