<#
.SYNOPSIS
  Prepare a concurrent-session user on a Windows 10/11 industrial PC.
.DESCRIPTION
  Run ON the industrial PC (e.g. via the http-shell 10022 channel, admin rights).
  Creates the user, grants Administrators + Remote Desktop Users, relaxes the
  single-session policies, adds firewall rules, and installs two logon tasks for
  the new user: TightVNC in application mode (own port) and a hidden HTTP shell
  server (own port, avoids 10022).
  The termsrv.dll patch (multiple concurrent RDP sessions) is a separate script:
  .\Patch-Termsrv.ps1
.PARAMETER UserName
  Local account to create, default "User".
.PARAMETER Password
  Password for the account (plain text on purpose, internal offline PC).
.PARAMETER VncPort
  Application-mode TightVNC port inside the user session, default 5902.
.PARAMETER ShellPort
  First port for the hidden HTTP shell server in the user session, default 10023.
.PARAMETER ShellPortEnd
  Last probed port for the shell server, default 10040.
.PARAMETER MaxSessions
  Policy "Limit number of connections", default 2.
.PARAMETER ShellServerExe
  Existing http shell server executable to copy, default the 10022 one.
.EXAMPLE
  .\Setup-MultiUser.ps1 -UserName User -Password Jiesi6697
#>
[CmdletBinding()]
param(
  [string]$UserName = 'justsmart',
  [string]$Password = 'justsmart',
  [int]$VncPort = 5902,
  [int]$ShellPort = 10023,
  [int]$ShellPortEnd = 10040,
  [int]$MaxSessions = 2,
  [string]$ShellServerExe = 'D:\JustSmartAuto\http_shell_cli_vnc_20260519_134037.exe'
)

$ErrorActionPreference = 'Stop'
$computer = $env:COMPUTERNAME
$vncExe = 'C:\Program Files\TightVNC\tvnserver.exe'
$scriptDir = 'C:\JustSmart\Scripts'
$logDir = 'C:\JustSmart\Logs'
$shellDir = 'C:\JustSmart\Scripts\RemoteShell'
New-Item -ItemType Directory -Force -Path $scriptDir, $logDir, $shellDir | Out-Null

# 1. account ---------------------------------------------------------------
$sec = ConvertTo-SecureString $Password -AsPlainText -Force
if (-not (Get-LocalUser -Name $UserName -ErrorAction SilentlyContinue)) {
  New-LocalUser -Name $UserName -Password $sec -FullName $UserName -Description 'Concurrent remote user' -PasswordNeverExpires | Out-Null
  Write-Host "account created: $UserName"
} else {
  Set-LocalUser -Name $UserName -Password $sec
  Write-Host "account exists, password reset: $UserName"
}
Enable-LocalUser -Name $UserName
Set-LocalUser -Name $UserName -PasswordNeverExpires $true

foreach ($g in @((Get-LocalGroup -SID 'S-1-5-32-544'), (Get-LocalGroup -SID 'S-1-5-32-555'))) {
  $has = Get-LocalGroupMember -Group $g | Where-Object { $_.Name -like "*\$UserName" }
  if (-not $has) { Add-LocalGroupMember -Group $g -Member "$computer\$UserName"; Write-Host "added to $($g.Name)" }
}

# 2. session policies ------------------------------------------------------
$ts = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
Set-ItemProperty -Path $ts -Name fSingleSessionPerUser -Value 0 -Type DWord
$pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
if (-not (Test-Path $pol)) { New-Item -Path $pol -Force | Out-Null }
Set-ItemProperty -Path $pol -Name fSingleSessionPerUser -Value 0 -Type DWord
Set-ItemProperty -Path $pol -Name MaxInstanceCount -Value $MaxSessions -Type DWord
Write-Host "policies: fSingleSessionPerUser=0 MaxInstanceCount=$MaxSessions"

# 3. firewall --------------------------------------------------------------
$rules = @(
  @{ n = 'RDP 3389 Inbound'; p = '3389' },
  @{ n = "TightVNC $VncPort Inbound"; p = "$VncPort" },
  @{ n = "HTTP Shell User $ShellPort-$ShellPortEnd"; p = "$ShellPort-$ShellPortEnd" }
)
foreach ($r in $rules) {
  if (-not (Get-NetFirewallRule -DisplayName $r.n -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName $r.n -Direction Inbound -Action Allow -Protocol TCP -LocalPort $r.p -Profile Any | Out-Null
    Write-Host "firewall added: $($r.n)"
  }
}

# 4. TightVNC application mode inside the user session ---------------------
$vncCmd = Join-Path $scriptDir "StartTightVNC-$VncPort.cmd"
$vncBody = @"
@echo off
echo %DATE% %TIME% start TightVNC $VncPort >> $logDir\TightVNC-$VncPort.log
reg add "HKCU\Software\TightVNC\Server" /v RfbPort /t REG_DWORD /d $VncPort /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v HttpPort /t REG_DWORD /d $($VncPort - 100) /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v AcceptRfbConnections /t REG_DWORD /d 1 /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v AcceptHttpConnections /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v UseVncAuthentication /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v LoopbackOnly /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v DisconnectClients /t REG_DWORD /d 0 /f >nul 2>&1
start "" "$vncExe" -run
exit
"@
[IO.File]::WriteAllText($vncCmd, ($vncBody -replace "`r?`n", "`r`n"), [Text.Encoding]::ASCII)

$vncTask = "TightVNC-$VncPort-$UserName"
$vncAction = New-ScheduledTaskAction -Execute 'C:\Windows\System32\cmd.exe' -Argument ('/c "' + $vncCmd + '"')
$vncTrigger = New-ScheduledTaskTrigger -AtLogOn -User "$computer\$UserName"
$vncTrigger.Delay = 'PT5S'
$vncPrincipal = New-ScheduledTaskPrincipal -UserId "$computer\$UserName" -LogonType Interactive -RunLevel Highest
$vncSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit 0 -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName $vncTask -Action $vncAction -Trigger $vncTrigger -Principal $vncPrincipal -Settings $vncSettings -Force | Out-Null
Write-Host "task registered: $vncTask"

# 5. hidden HTTP shell server inside the user session ----------------------
if (Test-Path $ShellServerExe) {
  $shellExe = Join-Path $shellDir 'http_shell_cli_vnc_server.exe'
  Copy-Item $ShellServerExe $shellExe -Force
} else {
  Write-Warning "shell server exe not found: $ShellServerExe (skip step 5)"
  $shellExe = $null
}

if ($shellExe) {
  $vbs = @"
Option Explicit
Dim fso, sh, exePath, logPath, port, p
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
exePath = "$shellExe"
logPath = "$shellDir\server.log"
port = 0
For p = $ShellPort To $ShellPortEnd
  If Not IsListening(p) Then
    port = p
    Exit For
  End If
Next
If port = 0 Then
  AppendLog "no free port in $ShellPort-$ShellPortEnd"
  WScript.Quit 1
End If
AppendLog "start port=" & port & " user=" & sh.ExpandEnvironmentStrings("%USERNAME%")
sh.Run """" & exePath & """ -role server -host 0.0.0.0 -port " & port, 0, False
AppendLog "launched port=" & port
WScript.Quit 0

Sub AppendLog(msg)
  On Error Resume Next
  Dim f
  Set f = fso.OpenTextFile(logPath, 8, True)
  f.WriteLine Now & "  " & msg
  f.Close
  On Error GoTo 0
End Sub

Function IsListening(p)
  Dim svc, col
  IsListening = False
  On Error Resume Next
  Set svc = GetObject("winmgmts:\\.\root\StandardCimv2")
  Set col = svc.ExecQuery("SELECT * FROM MSFT_NetTCPConnection WHERE LocalPort=" & p & " AND State=2")
  If Err.Number = 0 Then
    If col.Count > 0 Then IsListening = True
  End If
  On Error GoTo 0
End Function
"@
  $vbsPath = Join-Path $shellDir 'StartRemoteShellServer.vbs'
  [IO.File]::WriteAllText($vbsPath, ($vbs -replace "`r?`n", "`r`n"), [Text.Encoding]::ASCII)

  $shellTask = "RemoteShell-$UserName-$ShellPort"
  $shellAction = New-ScheduledTaskAction -Execute 'C:\Windows\System32\wscript.exe' -Argument ('//B "' + $vbsPath + '"')
  $shellTrigger = New-ScheduledTaskTrigger -AtLogOn -User "$computer\$UserName"
  $shellTrigger.Delay = 'PT10S'
  Register-ScheduledTask -TaskName $shellTask -Action $shellAction -Trigger $shellTrigger -Principal $vncPrincipal -Settings $vncSettings -Force | Out-Null
  Write-Host "task registered: $shellTask"
}

# 6. summary ---------------------------------------------------------------
Write-Host ''
Write-Host '=== result ==='
Get-LocalUser -Name $UserName | Select-Object Name, Enabled, PasswordExpires | Format-List
Get-LocalGroupMember -Group (Get-LocalGroup -SID 'S-1-5-32-544') | Select-Object Name | Format-Table -AutoSize
Get-ItemProperty -Path $ts -Name fSingleSessionPerUser | Select-Object fSingleSessionPerUser | Format-List
Get-ItemProperty -Path $pol -Name fSingleSessionPerUser, MaxInstanceCount | Select-Object fSingleSessionPerUser, MaxInstanceCount | Format-List
Write-Host 'Next: .\Patch-Termsrv.ps1 (if termsrv.dll is not patched yet), then reboot or restart TermService.'
