# macOS 按应用直连规划

## 技术选择

目标是在 VPN 虚拟网卡运行时，让指定软件通过物理网卡出站。macOS 路由表按目标地址处理流量，单靠改路由无法在访问同一个目标时区分软件。系统代理会影响其他采用系统设置的应用。包隧道工作在 IP 层，不能可靠获得源应用身份。

系统级方案是以 `NETransparentProxyProvider` 获取源应用签名信息，匹配选定应用和内嵌辅助进程，再通过绑定物理网卡的连接转发 TCP 或 UDP。macOS 需要授权并签名的网络扩展来部署这种方案。Apple 的 `includeAllNetworks` 和 `enforceRoutes` 也可能阻止外部应用调整出口。 [Apple 透明代理](https://developer.apple.com/documentation/networkextension/netransparentproxyprovider) · [扩展部署](https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment) · [VPN 路由策略](https://developer.apple.com/documentation/networkextension/routing-your-vpn-network-traffic)

## 采用已签名的透明接管组件

1. 保留本机直连出口，使用 ProxyBridge 的已签名扩展接管已选应用的 TCP、UDP 流量。通过文档公开的配置格式和命令行接口管理扩展，不修改现有 VPN 的设置。 [ProxyBridge 命令行](https://proxybridge.interceptsuite.com/docs/macos-cli/)
2. 以应用及其包内辅助进程的签名标识生成精确规则。对共享网络服务和应用外部的辅助进程，需实测能否归属到所选应用。
3. 直连出口支持 SOCKS5 `CONNECT` 和 `UDP ASSOCIATE`。绑定同一网卡，连接失败不由本工具自动转至系统出口。
4. 以 VPN 开启时的出口为验收条件。在同一机器上对照已选应用、未选应用和停止分流后的测试。

## 浏览器代理回退方式

1. 本地程序在 `127.0.0.1` 监听 SOCKS5，出站连接明确绑定界面选中的 Wi‑Fi 或有线网卡。域名请求通过 `DNSServiceGetAddrInfo` 使用相同网卡的 DNS 作用域。选择的接口不可用时，代理返回连接失败。
2. Chrome、Chromium、Edge、Brave 和 Vivaldi 可从工具启动独立直连配置。支持手动 SOCKS5 的应用可以填写地址。仅接收应用明确交给本地代理的 TCP 流量。
3. 界面显示代理收到的连接数，以及本地代理和系统默认连接访问同一个测试服务时的公网出口。

## 验收

- 校验监听仅限回环、SOCKS5 协议错误正确返回、所选接口不可用时不走默认路由。
- 使用远端域名通过 SOCKS5 完成 HTTPS 请求。开启 VPN 后分别检测有无代理时的公网出口。
- 对可一键启动的浏览器验证实际网络请求是否经过指定网卡。应用自己的代理入口及接入情况逐个确认。
