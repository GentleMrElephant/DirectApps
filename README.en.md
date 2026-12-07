# DirectApps · 应用直连

English · **[简体中文](README.md)**

Route selected Mac applications directly through a physical Wi-Fi or Ethernet interface while other applications continue using their existing proxy. Useful when a VPN or TUN client is active and a remote-control app or browser needs a direct physical-interface connection.

Current version: **0.3.7 (unnotarized community build)**. The application UI is in Chinese; this guide includes the labels needed to operate it. Strict full-tunnel VPN policies may prevent direct connections. Verify the actual exit address on your network.

## Requirements

- macOS 13 or later. The current tested environment is an Apple silicon Mac running macOS 15.4.1.
- Apple Xcode Command Line Tools to build from source. The build script targets the architecture of the Mac running it; Intel builds have not been verified here.
- `/usr/bin/python3` for the system-proxy ingress worker. macOS may prompt you to install Apple's Command Line Tools.
- [ProxyBridge](https://github.com/InterceptSuite/ProxyBridge/releases), installed in `/Applications` with its network extension approved, for system routing. The integrated installer version is 4.1.3. Browser proxy mode does not require ProxyBridge.

## Install and start

1. Download a DMG for your architecture from this repository's **Releases**, if available. Read **00-开始安装.html** in the disk image, then drag `应用直连.app` to `Applications`. Alternatively, build from source below.
2. For system routing, install ProxyBridge from its official release and follow its [macOS installation guide](https://proxybridge.interceptsuite.com/docs/installation-macos/). Approve its network extension and network configuration when prompted. Quit its main window so DirectApps can control the extension through its CLI.
3. Open DirectApps, select the physical Wi-Fi or Ethernet interface connected to your network, and add the applications to route directly.
4. In **系统分流** (System routing), click **打开直连** (Enable direct) beside an application. Multiple applications can be enabled independently. New rules apply to new connections; reconnect existing sessions in the target app.
   **一键直连** (Enable all) above the list enables every added application. It becomes **全部断开** (Stop all); click again to stop all direct routing. A partial selection is expanded to include the remaining apps, and individual controls remain available.
5. If **系统代理入口未接入** (System proxy ingress not connected) appears while a system proxy is active, click **接入系统代理** (Connect system proxy) and authorize the network-setting change in macOS.
6. Use **对比代理出口** (Compare exit addresses) and verify connections inside the target application.

Personal builds are not Developer ID signed or Apple notarized. If macOS blocks a downloaded build, verify its source and use System Settings → Privacy & Security to allow it.

**Community distribution:** the offline guide and the in-app **安装与验证** (Installation and checks) page explain first-launch approval, required runtime components and network-extension setup. They cannot approve macOS security prompts or installation agreements for the user. Ad-hoc integrity checks do not mean Apple notarization, and this build does not guarantee a warning-free installation on another Mac. If macOS reports a damaged app and offers no override, stop, re-download from a trusted Release, compare its separate `.sha256` file, and report the error. Disabling system-wide security is not a normal installation step.

When available at build time, the official ProxyBridge installer is also embedded in the app so the setup page can open it after the DMG is ejected. Missing Python 3 is detected before running the ingress script; the user may request Apple's runtime installer from the setup page. Setup checks themselves do not change network settings. Actual compatibility must be tested on clean machines before claiming broader support.

## System routing

Click **一键直连** (Enable all) above the application list to enable every added application. The button becomes **全部断开** (Disconnect all) and stops all direct sessions when clicked again. If only some applications are active, Enable all starts the remaining ones. Individual controls remain available.

DirectApps generates TCP and UDP rules for selected applications and their embedded helper signing identifiers. ProxyBridge's signed extension redirects matching traffic to a loopback SOCKS5 server. Outbound connections bind to the chosen physical interface. Unmatched traffic returns to macOS.

**通过扩展恢复域名** (Recover domain names through the extension) is enabled by default. The extension identifies domains from ordinary DNS queries; DirectApps then uses encrypted queries to AliDNS through the selected interface. Turn this option off if another network extension owns DNS proxying. Cached fake IPs, an application's encrypted DNS, shared network processes, and forced full-tunnel policies can affect individual connections. See [ProxyBridge DNS and UDP behavior](https://proxybridge.interceptsuite.com/docs/macos-how-it-works/) and [Apple VPN routing](https://developer.apple.com/documentation/networkextension/routing-your-vpn-network-traffic).

For applications using macOS system proxies, a local ingress worker chooses the route using process identity and responsibility information. Selected apps use the direct interface; other apps are forwarded to the saved original proxy. Connecting ingress saves the original proxy addresses and replaces enabled HTTP, HTTPS and SOCKS endpoints with local ones, keeping their enable switches on. PAC and automatic proxy discovery are not supported by this ingress workflow.

Closing the main window hides it while routing continues. Click or right-click the menu-bar icon to reopen it or quit. On quit, DirectApps clears its routing rules, stops the direct proxy, closes existing direct connections, and waits for ProxyBridge to stop. The per-user LaunchAgent continues forwarding ordinary traffic to the original proxy. If your VPN rewrites macOS proxy endpoints, reconnect ingress from the UI.

Process responsibility lookup uses an internal macOS interface and may change between OS versions. Shared processes that cannot be attributed to the selected app may retain the original proxy route. Chrome, Safari, and Foundation requests were previously verified on macOS 15.4.1; other apps and VPN combinations require testing.

## Browser proxy mode

1. Select **浏览器代理** (Browser proxy), choose the physical interface, and add Chrome, Chromium, Edge, Brave, or Vivaldi.
2. Click **打开直连** (Enable direct) beside the browser. DirectApps starts the proxy and opens a separate browser profile. Your usual browser profile and login sessions are not copied.
3. The same button becomes **停止直连** (Stop direct) and closes that browser instance. When the last direct browser exits, a proxy automatically started for browsers also stops. A manually started proxy can be stopped with **停止代理** (Stop proxy).
4. For Firefox or another app with SOCKS5 settings, click **启动代理** (Start proxy), then enter the displayed host and port in that app. Enable proxy-side DNS when available.
5. **对比代理出口** compares requests through the local proxy and the system-default route using `https://checkip.amazonaws.com/`. Open the same page inside the browser window to verify that window's actual exit address. Diagnostics also count as proxy connections.

Safari uses macOS proxy settings; use system routing for Safari and apps without an application-level proxy setting. See [Safari proxy settings](https://support.apple.com/guide/safari/ibrw1053/mac). Chromium launch options are described in the [Chromium proxy documentation](https://chromium.googlesource.com/chromium/src/%2Bshow/main/net/docs/proxy.md).

Browser mode accepts SOCKS5 TCP connections with IPv4, IPv6 or domain destinations. It uses DNS scoped to the selected interface, with AliDNS fallback for public names when resolution fails or returns only fake IPs. Chromium instances disable QUIC and restrict non-proxied WebRTC UDP. Stopping the proxy interrupts connections using it.

## Build from source

No Swift Package Manager dependencies are required.

```sh
xcode-select --install
git clone https://github.com/GentleMrElephant/DirectApps.git
cd DirectApps
bash Scripts/build.sh
open build/应用直连.app
```

The script builds the application and a bundled network-settings helper into `build/应用直连.app`. It does not install or approve ProxyBridge or change network settings.

## Test

Build and run the existing proxy smoke test on macOS. Replace `en1` with your active physical interface, such as `en0` or `en1`.

```sh
xcrun swiftc -O -import-objc-header Config/DNSBridge.h \
  Sources/Shared/*.swift Sources/Proxy/*.swift Tests/ProxyHarness.swift -o build/proxy-smoke
python3 Tests/smoke.py build/proxy-smoke en1
```

The test checks loopback-only listening, SOCKS5 negotiation, rejection of unsupported commands, failure without fallback when an interface is unavailable, remote DNS, and HTTPS forwarding to Apple's connectivity test page. It does not validate every system-routing, UDP, or VPN configuration.

`Tests/LifecycleHarness.swift` is a separate machine-specific integration test. It changes application preferences and starts/stops the installed ProxyBridge. It assumes Chrome, Safari and `en1`; adapt those assumptions and quit the main app before running it.

For live bulk-routing regression tests, quit the main app and run `bash Tests/test-bulk-routing.sh en1` with proxy ingress already connected. It uses isolated preferences and two temporary Foundation apps to query the AWS public-IP endpoint, checking bulk enable/stop, individual toggles, startup cancellation, shutdown, and preservation of unselected traffic and macOS proxy settings. Test applications and logs remain under `build/.bulk-qa.*`.

## Create a DMG

Build the app, download `ProxyBridge-v4.1.3-Universal-Installer.pkg` from the [official ProxyBridge releases](https://github.com/InterceptSuite/ProxyBridge/releases), and put it in `build/`. Then run:

```sh
bash Scripts/package.sh
```

The script checks the pinned installer SHA-256 and stops on a mismatch. The DMG contains the app, an Applications shortcut, Chinese and English first-run instructions, the DirectApps license, and the official ProxyBridge installer with its license. Build output is excluded from the source repository.

## Stop, restore and uninstall

1. Click **停止直连** (Stop direct) for each application.
2. If you connected system proxy ingress, click **恢复原代理** (Restore original proxy) and wait for successful restoration before removing the app.
3. Quit DirectApps from its menu-bar menu, then remove the application.
4. Runtime data is stored under `~/Library/Application Support/DirectApps/`. The ingress LaunchAgent is `~/Library/LaunchAgents/local.directapps.proxy-ingress.plist`. After restoring the original proxy endpoints, you can stop any remaining worker with `launchctl bootout gui/$(id -u)/local.directapps.proxy-ingress` and manually remove these files. Removing browser profiles also removes the separate browser windows' local data.

Quitting alone leaves the ingress worker forwarding to the saved original proxy; it does not restore the system proxy addresses. Restore them before uninstalling or deleting worker files.

## Compatibility and data flow

| Area | Behavior |
| --- | --- |
| System routing | ProxyBridge extension; per-app TCP and UDP rules |
| Browser mode | SOCKS5 TCP; separate Chromium profiles |
| Missing interface | Direct proxy fails instead of falling back to the default route |
| DNS | Interface-scoped resolution; AliDNS fallback or encrypted queries as described above |
| Exit check | Requests to `https://checkip.amazonaws.com/` |
| Known limitations | Forced full tunnels, fake IP caches, app-specific proxies, encrypted DNS, shared processes and competing DNS extensions |

DirectApps does not provide a VPN server or proxy subscription and cannot override every VPN routing policy. ProxyBridge traffic logging is disabled in generated profiles. The code has no separate telemetry service. DNS and exit checks send their requests to the services listed above.

## Source layout

```text
Sources/App/       macOS UI, lifecycle, ProxyBridge and system proxy ingress
Sources/Proxy/     Interface-bound SOCKS5, UDP and DNS
Sources/Shared/    Physical interface discovery and network parameters
Scripts/           Build, DMG packaging and system proxy helpers
Config/            App metadata, icons and DNS bridging header
Tests/             Proxy smoke tests and local lifecycle integration test
Packaging/         First-run instructions and third-party license
```

## License and contributions

DirectApps is available under the [MIT License](LICENSE). ProxyBridge is a separate third-party project; its license is preserved in [Packaging/ProxyBridge-LICENSE.txt](Packaging/ProxyBridge-LICENSE.txt). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Issues and pull requests are welcome. Include your macOS version, Mac architecture, routing mode, VPN/proxy type and reproduction steps. Remove private addresses, account details and network configuration from public logs.
