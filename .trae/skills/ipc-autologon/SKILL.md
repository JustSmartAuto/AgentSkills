---
name: ipc-autologon
description: 给工控机/测试机配置 Windows 开机自动登录（AutoAdminLogon），无人值守时保证控制台会话存在，配合 ipc-multi-user-remote 的 AtLogOn 任务自动拉起第二用户会话。内置 Sysinternals Autologon 资产，并提供可远程执行的注册表配置/回滚脚本（空密码与非空密码两种场景）。
---

# 工控机开机自动登录（AutoAdminLogon）

## 0. 适用场景

- 现场没人按键盘，但机器重启后必须自动进桌面：检测软件自启、计划任务（AtLogOn）触发、VNC/远程 Shell 需要会话存在。
- 典型组合：`ipc-multi-user-remote` 技能里 `EnableUserSession-Boot` 是 **AtLogOn <控制台用户>** 触发，只有控制台先自动登录，才会回环 RDP 创建第二个 `User` 会话。
- 本机实测：`192.168.1.251`（主机名 `5CG1028MGP`，Windows 11 24H2 26100.9949），控制台账户 `EDY`，密码为空。

## 1. 资产与原理

- `assets/autologon.exe`：Sysinternals **Autologon v1.0.0.0** 单文件 GUI（本地留存版本，运行后填入用户名/域/密码，点 Enable 即写入）。
- `assets/AutoLogon/`：**官方发行包（失败回退用）**，含 `Autologon.exe`（x86）、`Autologon64.exe`（x64）、`Autologon64a.exe`（ARM64）与 `Eula.txt`（Sysinternals EULA，7490 字节）。
  - 现场机器多为 x64，优先 `Autologon64.exe`；ARM 设备用 `Autologon64a.exe`。
  - 包内二进制与单文件版不同（单文件 949,760 字节，官方 x64 为 441,224 字节），两者不要混用，按场景选一个。
- 它最终落到的位置与手工配置一致：
  - `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon`
    - `AutoAdminLogon`（REG_SZ）= `1`
    - `DefaultUserName`（REG_SZ）= 登录账户
    - `DefaultDomainName`（REG_SZ）= 计算机名（本地账户）
    - 非空密码时把密码存入 LSA 私有数据 `DefaultPassword`（`autologon.exe` 负责加密）
- 空密码账户（`net user <user>` 显示 `Password required No`）**只需三个注册表值**即可自动登录，不需要密码密文。

> Autologon 是 GUI 程序，命令行带参数运行也会弹出提示框；通过 HTTP Shell / 计划任务远程执行时会卡住。远程场景优先用 `scripts/Setup-Autologon.ps1`，本地有人在机器前时再用 exe。

## 2. 先确认（远程实读）

```powershell
$exe = 'd:\JustSmart\261010优易达松原安全带\工具软件\http_shell_cli_vnc_20260519_134037.exe'
& $exe -role client -url "http://192.168.1.251:10022" -timeout 30 -c @'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
net user EDY
Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name AutoAdminLogon,DefaultUserName,DefaultDomainName -ErrorAction SilentlyContinue
qwinsta
'@
```

要点：

- `Password required No` = 空密码，可直接注册表方式；`Yes` 则需要密码（且要确认系统不是 Microsoft 账户登录）。
- 记录当前控制台会话用户名（`qwinsta` 里 console 一行），自动登录的账户必须与它一致，否则多用户任务会错位。
- 域账户/微软账户要用 `DefaultDomainName` 填域名或 `MicrosoftAccount`，本技能只覆盖本地账户。

## 3. 配置（远程脚本，推荐）

把 `scripts/Setup-Autologon.ps1` 上传到工控机 ASCII 路径（如 `C:\JustSmart\Scripts\`），再执行：

```powershell
# 空密码账户
& 'C:\JustSmart\Scripts\Setup-Autologon.ps1' -UserName EDY

# 非空密码，且接受明文写入注册表（仅限离线内网；更推荐用 exe 写 LSA 密文）
& 'C:\JustSmart\Scripts\Setup-Autologon.ps1' -UserName EDY -Password 'xxxx' -PlaintextPassword
```

脚本动作：

1. 校验账户存在、已启用、是否空密码；
2. 写 `AutoAdminLogon=1`、`DefaultUserName`、`DefaultDomainName=<计算机名>`；
3. 空密码时删除残留 `DefaultPassword`；`-PlaintextPassword` 时写 `DefaultPassword`；
4. 打印结果并提示「重启后生效」。

## 4. 配置（本机 GUI，exe）

1. 将 `assets/autologon.exe` 或官方包 `assets/AutoLogon/Autologon64.exe`（x86 用 `Autologon.exe`，ARM64 用 `Autologon64a.exe`）拷到工控机（如 `C:\JustSmart\Scripts\AutoLogon\`）。
2. 在控制台会话双击运行，首次会弹出 EULA，勾选同意后填 `UserName=EDY`、`Domain=5CG1028MGP`、`Password=空`，点 **Enable**。
3. 出现 `Autologon successfully configured` 即完成；同一界面的 **Disable** 可回滚。

## 4.1 失败回退：官方 AutoLogon 包

脚本方式（§3）失败时按下面的顺序处理，**不要**反复重试同一条注册表命令：

| 失败现象 | 处理 |
| --- | --- |
| `Setup-Autologon.ps1` 报账户不存在/被禁用/密码校验不通过 | 先用 `net user <账户>` 核实；账户确实不可用时换账户，不要硬写注册表 |
| 注册表值写进去了但重启不自动登录 | 删除 `AutoLogonSID`，改用官方包 `Autologon64.exe` 重新 Enable（它会重建 LSA 密文并纠正值类型） |
| 密码非空且不接受明文 `DefaultPassword` | 用官方包写 LSA 密文（`-PlaintextPassword` 只作临时排查，验证后应改回密文） |
| 有组策略/安全软件拦截注册表写入 | 官方包以管理员运行可绕过部分策略；若仍被拦截，需先让现场确认策略来源 |
| 账户是 Microsoft 账户或域账户 | 本技能不覆盖，改用官方包并填正确 `Domain`（`MicrosoftAccount` / AD 域名） |

回退操作步骤：

1. 上传 `assets/AutoLogon/` 整个目录到 `C:\JustSmart\Scripts\AutoLogon\`（ASCII 路径）。
2. 在**控制台会话**（不是 HTTP Shell 的 session 0）以管理员运行 `Autologon64.exe`，接受 `Eula.txt` 后 Enable。
3. 重新核对 §5 的注册表值，并确认 `DefaultPassword` 已由官方包写成密文（存在且不可读明文）。

> 官方包是 GUI 程序，经 HTTP Shell 远程执行会弹框阻塞；回退动作需要现场人员在控制台点一次，或改用 `ipc-multi-user-remote` 的 VNC/5902 进入桌面后操作。

## 5. 验证

```powershell
$w='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
Get-ItemProperty $w -Name AutoAdminLogon,DefaultUserName,DefaultDomainName,AutoLogonSID -ErrorAction SilentlyContinue
```

| 项目 | 期望 |
| --- | --- |
| `AutoAdminLogon` | `1` |
| `DefaultUserName` | 控制台账户（如 `EDY`） |
| `DefaultDomainName` | 计算机名（如 `5CG1028MGP`） |
| 空密码账户 | 不应存在 `DefaultPassword` |
| 重启后 | 控制台直接进桌面；`EnableUserSession-Boot` 在 90 秒后创建 `User` 会话；`5902`/`10023` 自动监听 |

> 注册表改了不会影响当前已登录会话，**必须重启**才能验证；重启前先在控制台确认没有未保存工作。

## 6. 与多用户远程的联动

- 自动登录账户 = `EnableUserSession-Boot` 任务的触发账户（`AtLogOn <账户>`）。
- 开机顺序：自动登录 → 用户桌面 → 90 秒后任务回环 RDP 创建 `User` 会话 → `TightVNC-5902-User` / `RemoteShell-User-10023` 启动。
- 若自动登录账户被改掉，务必同步改三个计划任务的 `UserId`，否则 5902/10023 不会出现。

## 7. 回滚

```powershell
& 'C:\JustSmart\Scripts\Setup-Autologon.ps1' -Disable
# 或 GUI：autologon.exe → Disable
```

等价手工操作：`AutoAdminLogon=0`，删除 `DefaultUserName` / `DefaultDomainName` / `DefaultPassword`。

## 8. 坑与边界

- **密码改了就失效**：`net user <user> 新密码` 后必须重新配置（LSA 密文/明文都失效）。
- **明文风险**：`DefaultPassword` 是明文，任何管理员可读；非空密码优先用 `autologon.exe` 写 LSA 密文。
- **空密码策略**：`LimitBlankPasswordUse=1` 只限制网络登录，控制台自动登录不受影响；但空密码账户不能用于 RDP。
- **Microsoft 账户**：`DefaultUserName` 要填邮箱、`DefaultDomainName=MicrosoftAccount`，且首次需联网验证，离线工控机不要用。
- **Sysinternals EULA**：首次运行需接受；`autologon.exe /accepteula` 可跳过 GUI 弹窗（自动化仍可能弹提示框）。
- **安全边界**：自动登录意味着物理接触机器即可进入桌面，仅用于产线/测试内网，不要用于存放敏感数据的机器。
- **快速启动/休眠**：休眠唤醒不触发登录流程，只有完整重启/关机再开机才验证得到。
