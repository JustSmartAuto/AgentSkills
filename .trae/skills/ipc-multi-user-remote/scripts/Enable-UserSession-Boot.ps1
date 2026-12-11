<#
.SYNOPSIS
  Create the secondary user session silently at boot (no manual RDP).
.DESCRIPTION
  Runs as SYSTEM from Task Scheduler "At startup" (delay ~90 s, console keeps its
  own auto-logon desktop) or manually for testing.
  If the target user has no session, it performs ONE RDP login to the loopback
  address with saved credentials, waits for the session and for the user's logon
  tasks (TightVNC application mode + hidden HTTP shell), then closes mstsc.
  The session stays in "Disc" state, so VNC / remote shell keep working while
  the console keeps the admin auto-logon desktop.

  Notes learned on 192.168.1.99 (19041.4522):
  - RDP loopback works from an interactive session and from session 0 (SYSTEM).
  - Do NOT use an .rdp file with "authentication level:i:0" for loopback: mstsc
    aborts before opening a session. Plain "/v:127.0.0.2" with cmdkey works.
  - The console session must stay Active; verify with qwinsta afterwards.
.PARAMETER TargetHost
  Loopback address used for the RDP login, default 127.0.0.2.
.PARAMETER UserName
  Account to log on, default <COMPUTERNAME>\User.
.PARAMETER Password
  Account password.
.PARAMETER WaitSeconds
  Max wait for the session to appear, default 150.
.PARAMETER SettleSeconds
  Extra wait after the session appears, lets logon tasks start, default 25.
#>
[CmdletBinding()]
param(
  [string]$TargetHost = '127.0.0.2',
  [string]$UserName = "$env:COMPUTERNAME\User",
  [string]$Password = 'Jiesi6697',
  [int]$WaitSeconds = 150,
  [int]$SettleSeconds = 25
)

$ErrorActionPreference = 'Continue'
$logDir = 'C:\JustSmart\Logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$log = Join-Path $logDir 'Enable-UserSession-Boot.log'
function L($m) {
  $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $m
  Add-Content -Path $log -Value $line -Encoding UTF8
}

$shortUser = ($UserName -split '\\')[-1]
$pattern = '\b' + [regex]::Escape($shortUser) + '\b'

function Test-UserSession {
  $out = (& qwinsta 2>&1 | Out-String)
  return ($out -match $pattern)
}

L '=== boot enable start ==='

if (Test-UserSession) { L "session for $shortUser already exists, skip"; exit 0 }

cmdkey.exe /generic:"TERMSRV/$TargetHost" /user:$UserName /pass:$Password | Out-Null
L "credential saved for $TargetHost / $UserName"

$launch = Get-Date
$mstsc = Start-Process mstsc.exe -ArgumentList "/v:$TargetHost /w:1024 /h:768" -PassThru -WindowStyle Hidden
L ("mstsc started pid=" + $mstsc.Id + " target=" + $TargetHost)

$deadline = (Get-Date).AddSeconds($WaitSeconds)
$found = $false
while ((Get-Date) -lt $deadline) {
  Start-Sleep -Seconds 5
  if (Test-UserSession) { $found = $true; break }
}

if ($found) {
  L 'session detected, waiting for logon tasks'
  Start-Sleep -Seconds $SettleSeconds
} else {
  L 'ERROR: session did not appear within timeout'
}

Get-Process mstsc -ErrorAction SilentlyContinue | Where-Object { $_.StartTime -ge $launch } | Stop-Process -Force -ErrorAction SilentlyContinue
cmdkey.exe /delete:"TERMSRV/$TargetHost" | Out-Null

L '--- sessions ---'
L ((& qwinsta 2>&1 | Out-String).Trim())
L '=== boot enable end ==='

if ($found) { exit 0 } else { exit 1 }
