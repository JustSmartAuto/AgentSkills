---
name: ipc-multi-user-remote
description: 给工控机（如 192.168.1.99）配置多用户并发登录：新建管理员同权用户、放开 Windows 单会话限制（优先 TermsrvPatcher 字节补丁，RDPWrap 作兜底）、在用户会话内以应用模式提供 TightVNC 5902 与隐藏 HTTP Shell 10023；首次用 RDP 激活一次会话后改用 VNC。技能内自带 RDPWrap 资源、rdpwrap.ini 与 TermsrvPatcher 脚本（现场访问 GitHub 受限）。
---

# 工控机多用户并发登录与远程接入

## 0. 适用场景与目标

- 现场控制台已登录 `admin` 并在跑检测软件，第二个人需要**同时**登录同一台工控机做调试、看日志、改配置，不能踢掉现场会话。
- Windows 10/11 客户端默认只允许一个交互式会话，直接用 RDP 会让控制台会话断开，所以必须放开单会话限制。
- 最终形态：
  - 现场：控制台 `admin` 会话（检测软件、相机 SDK、PLC 触发都在这）。
  - 远程：`User` 会话，可用 RDP 或 VNC 进入；互不影响。
  - VNC `5902` 与隐藏 HTTP Shell `10023` 都运行在 `User` 会话里，只在 `User` 会话存在时监听。
  - `User` 会话由开机任务自动静默创建（回环 RDP 一次，见 §6），控制台仍自动登录 `admin`，不需要人工用 RDP 激活。

> 本机实测环境：Windows 10 IoT 企业版 LTSC 19044，`termsrv.dll` = `10.0.19041.4522`，TightVNC 2.8.87，主机名 `OPTPC`，HTTP Shell 10022 跑在 `admin` 会话。

## 1. 先确认（远程实读，别假设）

```powershell
$exe = "d:\JustSmart\261010优易达松原安全带\工具软件\http_shell_cli_vnc_20260519_134037.exe"
& $exe -role client -url "http://192.168.1.99:10022" -timeout 30 -c @'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
(Get-CimInstance Win32_OperatingSystem).Caption
(Get-Item C:\Windows\System32\termsrv.dll).VersionInfo.FileVersion
Get-LocalUser | Select-Object Name, Enabled
qwinsta
(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server').fSingleSessionPerUser
Get-NetTCPConnection -State Listen -LocalPort 5900,5902,10022
'@
```

要点：

- `termsrv.dll` 版本决定 RDPWrap 能不能用；`fSingleSessionPerUser` 已存在且为 0 可跳过对应步骤。
- `qwinsta` 里记下控制台会话 ID（本机为 3，重启后会变），备用 `tscon <id> /dest:console` 抢回控制台。

## 2. 新建同权账户

本地化系统上不要用英文组名，统一用 SID：

| 组 | SID |
| --- | --- |
| Administrators | `S-1-5-32-544` |
| Remote Desktop Users | `S-1-5-32-555` |

```powershell
$user='User'; $pwd='Jiesi6697'
$sec = ConvertTo-SecureString $pwd -AsPlainText -Force
if (-not (Get-LocalUser -Name $user -ErrorAction SilentlyContinue)) {
  New-LocalUser -Name $user -Password $sec -PasswordNeverExpires -FullName $user
}
Enable-LocalUser -Name $user
Add-LocalGroupMember -Group (Get-LocalGroup -SID 'S-1-5-32-544') -Member "$env:COMPUTERNAME\$user"
Add-LocalGroupMember -Group (Get-LocalGroup -SID 'S-1-5-32-555') -Member "$env:COMPUTERNAME\$user"
```

密码与软件管理密码同源便于现场记忆，交付后应让使用人自行修改（`net user User 新密码`）。

## 3. 放开并发会话限制

### 3.1 组策略等价注册表（对应 CSDN 教程的三处设置）

| 组策略项 | 注册表值 | 本技能取值 |
| --- | --- | --- |
| 启用远程连接 | `HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server` → `fDenyTSConnections` | `0` |
| 限制连接的数量 | `HKLM\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services` → `MaxInstanceCount` | `2`（教程给 999999，按实际人数即可） |
| 将远程桌面服务用户限制到单独的会话 | 同上目录与 `HKLM\SYSTEM\...\Terminal Server` → `fSingleSessionPerUser` | `0` |

```powershell
$ts  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
$pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
Set-ItemProperty $ts  -Name fSingleSessionPerUser -Value 0 -Type DWord
New-Item $pol -Force | Out-Null
Set-ItemProperty $pol -Name fSingleSessionPerUser -Value 0 -Type DWord
Set-ItemProperty $pol -Name MaxInstanceCount      -Value 2 -Type DWord
```

### 3.2 方案 A：TermsrvPatcher 字节补丁（首选，与 build 无关）

原理：定位 `termsrv.dll` 里“单用户会话”判断（唯一 12 字节模式），改成直接返回 1。

```
原字节：39 81 3C 06 00 00 0F 84 67 58 01 00
补丁后：B8 00 01 00 00 89 81 38 06 00 00 90
```

- 供应商脚本：`assets/TermsrvPatcher.ps1`（fabianosrc/TermsrvPatcher，16 KB，含完整 switch）。
- 现场更推荐用本技能的 `scripts/Patch-Termsrv.ps1`：同样是字节补丁，但**先校验命中数必须为 1、已打补丁可幂等跳过、失败自动回滚**，日志写到 `C:\JustSmart\Logs\TermsrvPatch\patch_termsrv.log`。
- 备份：`C:\Windows\System32\termsrv.dll.copy` 与 `C:\JustSmart\Logs\TermsrvPatch\termsrv.dll.orig`。
- 补丁过程会停 `UmRdpService`、`SessionEnv`、`TermService`，**不影响已登录的控制台会话**。

```powershell
# 在工控机上以管理员执行
powershell -NoProfile -ExecutionPolicy Bypass -File D:\...\Patch-Termsrv.ps1
```

本机实测：命中 `0x1E855` 一处，补丁后 `TermService` 正常，控制台 `admin`（session 3）与 RDP `User`（session 4）同时 Active。

### 3.4 Windows 11 24H2/25H2（build 26100）实测：改用 Win24H2 模式

- 旧的 12 字节模式 `39 81 3C 06 00 00 0F ... 00` 在这类版本里虽然能匹配前缀，但末字节不是 `00`，`scripts/Patch-Termsrv.ps1` 会 0 命中并安全退出（不会误改）。
- 上游 `assets/TermsrvPatcher.ps1` 按 `DisplayVersion` 自动选族，build ≥ 26000 会选 `Win25H2`，实测该模式 0 命中；真正可用的是 **Win24H2** 族：
  - 原字节：`8B 81 38 06 00 00 39 81 3C 06 00 00 75 16`
  - 补丁后：`B8 00 01 00 00 89 81 38 06 00 00 90 EB 14`
- 实测 `10.0.26100.9949`（Win11 24H2/25H2）命中 1 处 `0x94A6F`，补丁后 `TermService` 正常，控制台会话与 RDP 会话并存。
- 脚本仍要求「命中数必须为 1」，并在替换前把 14 字节原样写入 `termsrv.dll.copy` 与 `C:\JustSmart\Logs\TermsrvPatch\termsrv.dll.orig`。

### 3.3 方案 B：RDPWrap（内置资源，仅在 ini 覆盖当前 build 时使用）

现场无法访问 GitHub，技能已内置：

- `assets/RDPWrap-master/`：SobieskiCodes 的 RDPWrap 分叉（`RDPW_Installer.exe`、`RDPW_Uninstaller.exe`、W10Privacy）。
- `assets/rdpwrap.ini`：sebaxakerhtc 维护的最新配置（2026-11-16，580 KB）。

使用步骤：

1. 把 `assets/RDPWrap-master` 复制到工控机 `C:\Program Files\RDPWrap`，右键 `RDPW_Installer.exe` → 管理员运行。
2. 把 `assets/rdpwrap.ini` 覆盖到 `C:\Program Files\RDP Wrapper\rdpwrap.ini`。
3. `Restart-Service TermService`，打开 `RDPConf.exe` 看状态。
4. 全绿即生效；出现红色 `not supported` 说明 ini 没有当前 build，**不要硬套别的 build 的偏移**（不同 build 偏移相差几十到上百字节，写错会打崩 termsrv），改用 3.2 的方案 A。
5. 卸载：`RDPW_Uninstaller.exe`。

注意：

- 本机 `10.0.19041.4522` 不在这份 ini 的 `[10.0.19041.*]` 列表里（4474 之后直接跳到 5674），因此本机实际采用方案 A。
- 方案 A 与方案 B 二选一，不要同时装；杀毒软件对 RDPWrap 常报毒，需加目录白名单。
- Windows 功能更新会替换 `termsrv.dll`，并发失效时重跑 `Patch-Termsrv.ps1`（或更新 ini 后重装 RDPWrap）。

## 4. 用户会话内的 TightVNC 5902

TightVNC **服务模式**只映射控制台会话，`ExtraPorts` 只能映射屏幕区域，不能映射到别的用户会话。所以第二个端口必须用**应用模式**：

```powershell
# 登录自启：计划任务 TightVNC-5902-User → C:\JustSmart\Scripts\StartTightVNC-5902.cmd
# 脚本内部先写 HKCU\Software\TightVNC\Server（RfbPort=5902、免密、LoopbackOnly=0），再 tvnserver.exe -run
```

要点：

- 应用模式读 **HKCU**，所以必须在目标用户会话里、以该用户身份写配置并启动；计划任务用 `-AtLogOn <用户>` + `Interactive` + `Highest`。
- 应用模式与服务模式可并存：本机实测 5900 仍是服务模式（session 3），5902 是应用模式（session 4）。
- 无密码与现有 5900 一致；仅限内网。需要口令时改 `UseVncAuthentication=1` 并用 `tvnserver -controlapp` 设密码。
- 开启 UAC 安全桌面会让 TightVNC 崩溃（`R6025`），确认 `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\PromptOnSecureDesktop=0`（本机已是 0）。

## 5. 用户会话内的隐藏 HTTP Shell 10023

不要把管理员实例的 10022 给第二个用户复用，按用户各开一个：

- 程序：复制现有 `http_shell_cli_vnc_*.exe` 到 `C:\JustSmart\Scripts\RemoteShell\http_shell_cli_vnc_server.exe`（纯 ASCII 路径）。
- 启动：`wscript.exe //B C:\JustSmart\Scripts\RemoteShell\StartRemoteShellServer.vbs`，VBS 内 `WScript.Shell.Run ..., 0, False` 隐藏窗口；端口从 10023 起探测到 10040，实际端口写 `server.log`。
- 计划任务：`RemoteShell-User-10023`，`-AtLogOn OPTPC\User`、`Interactive`、`Highest`、延时 10 秒。
- 防火墙放行 `TCP 10023-10040`。

验证：

```powershell
Invoke-RestMethod http://192.168.1.99:10023/health          # status=running
# whoami 应返回 optpc\user，MainWindowHandle=0
```

## 6. 会话自动使能（开机静默创建 User 会话）

Windows 无法从用户态凭空创建交互式会话，能自动建立会话的只有 RDP。做法是**开机后用回环地址 RDP 登录一次**，会话建立后立刻关掉客户端，会话保留为 `Disc`，`5902` / `10023` 随之自动监听；控制台的 `admin` 自动登录桌面完全不受影响。

- 脚本：`scripts/Enable-UserSession-Boot.ps1`（部署到 `C:\JustSmart\Scripts\`）。
- 计划任务：`EnableUserSession-Boot`，`AtStartup` + 延时 90 秒（等控制台自动登录完成）、`SYSTEM`、`Highest`、`ExecutionTimeLimit=10min`。
- 幂等：已存在同名会话时直接退出，不会每次开机多建会话。
- 日志：`C:\JustSmart\Logs\Enable-UserSession-Boot.log`。

```powershell
# 在工控机上以管理员注册（SYSTEM 身份可在 session 0 静默运行，不会在控制台弹窗）
$action = New-ScheduledTaskAction -Execute 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' `
  -Argument '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\JustSmart\Scripts\Enable-UserSession-Boot.ps1"'
$trigger = New-ScheduledTaskTrigger -AtStartup
$trigger.Delay = 'PT90S'
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName 'EnableUserSession-Boot' -Action $action -Trigger $trigger `
  -Principal $principal -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10) -MultipleInstances IgnoreNew) -Force
```

**关键坑（实测）**：回环 RDP 不要用 `.rdp` 文件 + `authentication level:i:0`，mstsc 会在握手前中止、不产生会话；必须用 `cmdkey` 存凭据 + `mstsc /v:127.0.0.2 /w:1024 /h:768`。SYSTEM（session 0）下同样可用，且窗口不可见，满足“静默”。

**Windows 11 26100 差异（实测 10.0.26100.9949）**：在 SYSTEM（session 0）里启动的 mstsc 会在 SSL/认证阶段被客户端中止（RDPClient 事件 1026，原因 2308/1800），不产生会话。此时把 `EnableUserSession-Boot` 注册为 **`AtLogOn <控制台用户>` + `Interactive` + `Highest`**（延时 90 秒）即可，由控制台已登录用户执行回环 RDP；控制台会话不受影响。

**证书前提**：回环用 IP（127.0.0.2）时，若 RDP 监听证书不含该 IP 的 SAN，客户端校验失败又无法弹证书对话框（session 0 / 隐藏窗口），会直接断开。可给 `RDP-Tcp` 换一张含 `DNS=<主机名>` 与 `IPAddress=127.0.0.1/127.0.0.2/<业务IP>` 的自签证书（写 `HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp\SSLCertificateSHA1Hash`），并把证书导入 `LocalMachine\Root`，同时给私钥文件 `C:\ProgramData\Microsoft\Crypto\Keys\<UniqueName>` 授予 `NETWORK SERVICE:(R)`，否则 TermService 无法完成 TLS 握手（表现为连上即断、无任何登录审计事件）。

本机实测（2026-12-11）：注销 User 会话后手动触发任务，60 秒内出现 `rdp-tcp#6 User Active`，控制台 `admin`(session 3) 保持 Active，任务结果 0，`5902` 返回 `RFB 003.008`、`10023` 返回 `status=running` 且 `whoami=optpc\user`。

手动/异地激活仍可用操作员电脑脚本（需要 `mstsc`，适合排查）：

```powershell
.\scripts\Enable-UserSession.ps1 -Ipc 192.168.1.99 -DomainUser OPTPC\User -Password Jiesi6697 -VncPort 5902
```

之后：

- VNC：`vncviewer 192.168.1.99:5902`（或任意 VNC/Web 客户端），看到的是 `User` 桌面；
- PowerShell：`Invoke-RemotePowerShell.ps1 -Url http://192.168.1.99:10023`。

会话丢失（注销、重启）后无需人工干预，下次开机会自动重建；临时排查可直接 `Start-ScheduledTask -TaskName EnableUserSession-Boot`。

## 7. 验证清单

| 项目 | 期望 |
| --- | --- |
| `qwinsta` | `console admin Active` 与 `User <id> Disc/Active` 同时存在 |
| `termsrv.dll` 字节 | `B8 00 01 00 00 89 81 38 06 00 00 90` |
| `Get-Service TermService` | `Running` |
| `5900` | 服务模式，控制台画面 |
| `5902` | 应用模式，`-run` 进程在 `User` 会话，`MainWindowHandle=0` |
| `10023` | `/health` = `running`，`whoami` = `optpc\user` |
| 计划任务 | `TightVNC-5902-User`、`RemoteShell-User-10023`、`EnableUserSession-Boot` 的 `LastTaskResult=0` |

## 8. 回滚

```powershell
# 1) 恢复单会话限制
powershell -NoProfile -ExecutionPolicy Bypass -File D:\...\Rollback-Termsrv.ps1
#    或 RDPWrap：RDPW_Uninstaller.exe

# 2) 删除用户与自启
Unregister-ScheduledTask -TaskName 'TightVNC-5902-User' -Confirm:$false
Unregister-ScheduledTask -TaskName 'RemoteShell-User-10023' -Confirm:$false
Unregister-ScheduledTask -TaskName 'EnableUserSession-Boot' -Confirm:$false
Remove-LocalUser -Name User
Remove-NetFirewallRule -DisplayName 'TightVNC 5902 Inbound'
Remove-NetFirewallRule -DisplayName 'HTTP Shell User 10023-10040'
```

回滚后建议重启。`termsrv.dll` 备份保留一段时间再清理。

## 9. 坑与边界

- **本地化组名**：中文系统 `net localgroup Administrators` 可能不认，统一用 SID 加组。
- **会话号会变**：`tscon <id> /dest:console` 前先 `qwinsta` 确认，别写死 3。
- **不要用 `Start-Process mstsc` 直接带密码参数**：mstsc 没有密码参数，必须 `cmdkey` + `.rdp`；NLA 开启时凭据不全会直接失败。
- **RDPWrap ini 缺 build 不要硬上**：偏移错会打崩 termsrv；优先 `Patch-Termsrv.ps1`。
- **Windows 更新**：会还原 `termsrv.dll`，并发能力消失，重跑补丁即可（本机已遇到过一次版本升级到 4522）。
- **检测软件与相机**：只在 `admin` 控制台会话运行；`User` 会话不要启动第二份检测软件，相机会被独占；需要看图请用「读图检测」。
- **VNC 无密码**：与现有 5900 一致，属于内网离线环境约定，不要暴露到公网。
- **UAC 安全桌面**：`PromptOnSecureDesktop=1` 时 TightVNC 抓屏会崩（`R6025`），保持为 0。
- **应用模式不是服务**：`User` 注销后 5902 消失，属预期；RDP 断开不影响。

## 10. 文件清单

```
.trae/skills/ipc-multi-user-remote/
├── SKILL.md
├── assets/
│   ├── RDPWrap-master/          # RDPWrap 分叉（Installer/Uninstaller/W10Privacy）
│   ├── rdpwrap.ini              # 最新 ini（2026-11-16，含 19041.5674~7811，缺 4522）
│   └── TermsrvPatcher.ps1       # 上游字节补丁脚本（fabianosrc/TermsrvPatcher）
└── scripts/
    ├── Setup-MultiUser.ps1      # 建账户/策略/防火墙/VNC 5902/HTTP Shell 10023（在工控机跑）
    ├── Patch-Termsrv.ps1        # termsrv.dll 单会话补丁（含备份、校验、失败回滚）
    ├── Rollback-Termsrv.ps1     # 还原 termsrv.dll
    ├── StartTightVNC-5902.cmd   # 用户会话内应用模式 VNC
    ├── StartRemoteShellServer.vbs # 用户会话内隐藏 HTTP Shell，端口 10023 起探测
    ├── Enable-UserSession-Boot.ps1  # 开机 SYSTEM 任务：回环 RDP 一次，静默创建 User 会话
    └── Enable-UserSession.ps1   # 操作员电脑：RDP 登录一次激活会话（手动/排障用）
```
