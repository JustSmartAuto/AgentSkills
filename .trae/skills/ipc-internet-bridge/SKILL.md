---
name: ipc-internet-bridge
description: 让同一网段的终端电脑（如 192.168.1.251）通过工控机（192.168.1.99）访问互联网，只用 Windows 自带功能：ICS 共享 + ScopeAddress 覆盖 + 终端持久默认路由。用于现场网段没有出口、只有工控机 WLAN 能上网的场景，含 WinNAT 不可用的判定与踩坑记录。
---

# 终端经工控机桥接上网（ICS）

## 0. 适用场景

- 现场设备网段（如 `192.168.1.0/24`）是孤立小交换机，没有路由器/网关，终端电脑无法上网。
- 工控机同时接着该网段和一条能上网的链路（WLAN 或第二条以太网）。
- 要求**只用 Windows 自带功能**，不装第三方 NAT/代理软件，不改 PLC 与相机的既有 IP。

## 1. 先确认（远程实读，别假设）

```powershell
# 工控机：网卡、默认路由、是否能上网
Get-NetIPConfiguration | ForEach-Object { $_.InterfaceAlias + " | " + ($_.IPv4Address.IPAddress -join ",") + " | GW=" + ($_.IPv4DefaultGateway.NextHop -join ",") }
Get-NetRoute -DestinationPrefix "0.0.0.0/0" | Select-Object InterfaceAlias, NextHop, RouteMetric
Test-NetConnection 223.5.5.5 -InformationLevel Quiet

# 终端：当前网关/DNS
Get-NetIPConfiguration; Get-NetRoute -DestinationPrefix "0.0.0.0/0"; Get-DnsClientServerAddress -AddressFamily IPv4
```

判定要点：

- 终端与工控机**必须同网段且二层可达**（`Test-NetConnection <工控机IP>`）。
- 工控机出口网段不能与终端网段重叠（本例内网 `192.168.1.0/24`，出口 `10.0.9.0/24`）。

## 2. 关键结论：WinNAT 在 Win10 IoT LTSC 上不可用

`New-NetNat` 这条常规路子在 **Windows 10 IoT Enterprise LTSC 2021（19044）** 上会失败：

```powershell
New-NetNat -Name "X" -InternalIPInterfaceAddressPrefix "192.168.1.0/24"
# → New-NetNat : 无效类  (HRESULT: 0x80041010)
```

诊断命令：

```powershell
Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetNat   # 该查询失败即不可用
Get-CimClass   -Namespace root/StandardCimv2 | Where-Object { $_.CimClassName -match "Nat" }  # 只剩 NetNatTransition*
Test-Path C:\Windows\System32\wbem\NetNatWmi.dll                        # False
Test-Path C:\Windows\System32\wbem\netnat.mof                           # False
```

只要 `MSFT_NetNat` 类缺失，`Get-NetNat / New-NetNat` 全部不可用（cmdlet 存在只是 CDXML 壳）。此时改走 **ICS（`ipnat.sys` + `SharedAccess`）**，它只依赖 `ipnathlp.dll`、`ipnat.sys`，LTSC 上都在。

## 3. 工控机侧：启用 ICS 且不改内网 IP

ICS 默认会把「专用（内网）网卡」改成 `192.168.137.1`，这会直接毁掉 PLC 通信。解决办法：**启用前先改 `ScopeAddress`**，ICS 就会沿用该地址。

```powershell
$reg = "HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters"
# 备份
Get-ItemProperty $reg | Select-Object ScopeAddress, ScopeAddressBackup |
  Out-File "D:\JustSmartAuto\ics_backup.txt" -Encoding ascii
# 覆盖为内网网卡现有地址（网段保持不变）
Set-ItemProperty $reg -Name ScopeAddress       -Value "192.168.1.99" -Type String
Set-ItemProperty $reg -Name ScopeAddressBackup -Value "192.168.1.99" -Type String

# 用内置 COM 启用共享：公网侧=0，专用侧=1
$m = New-Object -ComObject HNetCfg.HNetShare
$pub = $null; $prv = $null
foreach ($c in $m.EnumEveryConnection) {
  $n = $m.NetConnectionProps($c).Name
  if ($n -eq "WLAN") { $pub = $c }
  if ($n -eq "PLC")  { $prv = $c }
}
$m.INetSharingConfigurationForINetConnection($pub).EnableSharing(0)
$m.INetSharingConfigurationForINetConnection($prv).EnableSharing(1)

Set-Service SharedAccess -StartupType Automatic
```

启用瞬间会重置共享网卡绑定，HTTP Shell 可能短暂超时（10 秒内自恢复，IP 不变），远程执行不要以为失败了就回滚。

自检：

```powershell
Get-NetIPAddress -InterfaceAlias "PLC" -AddressFamily IPv4     # 必须仍是 192.168.1.99/24
Get-Service SharedAccess                                        # Running
$m = New-Object -ComObject HNetCfg.HNetShare
foreach ($c in $m.EnumEveryConnection) {
  $p = $m.NetConnectionProps($c); $cfg = $m.INetSharingConfigurationForINetConnection($c)
  if ($cfg.SharingEnabled) { "{0} type={1}" -f $p.Name, $cfg.SharingConnectionType }  # WLAN=0, PLC=1
}
```

## 4. 终端侧：持久默认路由 + DNS 指向工控机

```powershell
route -p add 0.0.0.0 mask 0.0.0.0 192.168.1.99 metric 10
Set-DnsClientServerAddress -InterfaceAlias "以太网" -ServerAddresses 192.168.1.99
```

- 用 `route -p`，不要用 `New-NetRoute -PolicyStore Persistent`（部分网卡报 **Error 87 参数错误**，实测在 Win11 有线网卡上必现）。
- ICS 自带 DNS 代理，DNS 直接指工控机；不需要公共 DNS。
- 只加默认路由，`192.168.1.0/24` 仍直连，PLC/相机访问不受影响。

## 5. 验证清单

```powershell
ping 192.168.1.99
ping 223.5.5.5            # 第一步验证 SNAT
ping 8.8.8.8
tracert -d -h 3 223.5.5.5 # 第 1 跳必须是工控机
curl.exe -4 -sS -m 20 -o NUL -w "HTTP=%{http_code}`n" https://www.baidu.com
Resolve-DnsName www.baidu.com -Server 192.168.1.99 -Type A
Test-NetConnection 192.168.1.88 -Port 502   # PLC 仍可连，确认没破坏现场通信
```

实测通过值：`ping 223.5.5.5` 通、`tracert` 首跳 `.99`、`curl baidu=200`、`curl bing=302`、DNS 正常、PLC 502 = True。

注意 `ping -4 www.baidu.com` 偶尔报「找不到主机」但 `curl` 正常，属于名称解析缓存/双栈问题，以 `curl` 与 `Resolve-DnsName` 为准。

## 6. 回滚

```powershell
# 工控机
$m = New-Object -ComObject HNetCfg.HNetShare
foreach ($c in $m.EnumEveryConnection) {
  $cfg = $m.INetSharingConfigurationForINetConnection($c)
  if ($cfg.SharingEnabled) { $cfg.DisableSharing() }
}
$reg = "HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters"
Set-ItemProperty $reg -Name ScopeAddress       -Value "192.168.137.1" -Type String
Set-ItemProperty $reg -Name ScopeAddressBackup -Value "192.168.137.1" -Type String
Set-Service SharedAccess -StartupType Manual

# 终端
route delete 0.0.0.0 mask 0.0.0.0 192.168.1.99
Set-DnsClientServerAddress -InterfaceAlias "以太网" -ResetServerAddresses
```

## 7. 踩坑记录

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| `New-NetNat` 报「无效类 0x80041010」 | LTSC/IoT SKU 缺 `MSFT_NetNat` WMI 提供程序 | 改用 ICS |
| 启用共享后 PLC 网卡变成 `192.168.137.1` | 未改 `ScopeAddress` 或改了没生效 | 先改注册表再 `EnableSharing`，改完读回确认 |
| `New-NetRoute -PolicyStore Persistent` 报 Error 87 | 网卡不支持持久策略存储 | 用 `route -p add` |
| 启用共享时远程命令超时 | ICS 重绑网卡导致连接瞬断 | 等 10 秒重连，别急着重启/回滚 |
| 终端能 ping 通 IP 但打不开网页 | DNS 没指向工控机 | `Set-DnsClientServerAddress ... 192.168.1.99` |
| 网段里出现 DHCP 分配 | ICS 会在内网网段起 DHCP（池约 `.100~.254`） | 现场设备用静态 IP；新增设备避开动态池 |
| 工控机重启后上网失效 | `SharedAccess` 是 Manual | `Set-Service SharedAccess -StartupType Automatic` |
| WLAN 掉线后断网 | 公网侧固定为 WLAN | 公网侧切到备用有线网卡：先 `DisableSharing()` 再对备用卡 `EnableSharing(0)` |

## 8. 边界

- ICS 是单向出站 NAT，外网无法主动连入；不要在此之上做端口映射。
- 相机专用网段不参与共享，终端无法穿透工控机访问相机。
- 本技能只解决「上网」；若是要让工控机本身走代理访问外网，用 `proxy-joint-debug`。
- 远程执行全部依赖 `http-shell-ipc-powershell`（`/exec`、`/rfb/file/upload`）。
