<#
.SYNOPSIS
  Create/enable the remote user session with one RDP login, then keep it for VNC.
.DESCRIPTION
  Run on the operator's Windows PC (needs mstsc.exe).
  Saves the credential with cmdkey, opens mstsc once, waits until the user's
  session shows up in "qwinsta" on the industrial PC, waits for logon tasks
  (TightVNC application mode and hidden HTTP shell) to start, then closes mstsc.
  The session stays in "Disc" state, so VNC keeps working without an RDP client.
.PARAMETER Ipc
  Industrial PC address, default 192.168.1.99.
.PARAMETER DomainUser
  Account to log in, default OPTPC\User.
.PARAMETER Password
  Account password.
.PARAMETER VncPort
  Application-mode TightVNC port to verify, default 5902.
.PARAMETER ShellPort
  Admin HTTP shell port used for polling, default 10022.
.PARAMETER WaitSeconds
  Max wait for the session to appear, default 120.
.EXAMPLE
  .\Enable-UserSession.ps1 -Ipc 192.168.1.99 -DomainUser OPTPC\User -Password Jiesi6697
#>
[CmdletBinding()]
param(
  [string]$Ipc = '192.168.1.99',
  [string]$DomainUser = 'OPTPC\User',
  [string]$Password = 'Jiesi6697',
  [int]$VncPort = 5902,
  [int]$ShellPort = 10022,
  [int]$WaitSeconds = 120
)

$ErrorActionPreference = 'Stop'
$base = "http://${Ipc}:$ShellPort"
$shortUser = ($DomainUser -split '\\')[-1]

function Invoke-Ipc {
  param([string]$Command, [int]$Timeout = 20)
  $payload = @{ command = $Command; timeout = $Timeout } | ConvertTo-Json -Compress
  Invoke-RestMethod -Uri "$base/exec" -Method Post -ContentType 'application/json; charset=utf-8' `
    -Body ([Text.Encoding]::UTF8.GetBytes($payload)) -TimeoutSec ($Timeout + 15)
}

function Get-Sessions {
  (Invoke-Ipc -Command 'qwinsta').stdout
}

function Test-TcpPort {
  param([string]$HostName, [int]$Port, [int]$TimeoutMs = 2000)
  $client = New-Object Net.Sockets.TcpClient
  try {
    $iar = $client.BeginConnect($HostName, $Port, $null, $null)
    if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
    $client.EndConnect($iar)
    return $true
  } catch { return $false } finally { $client.Close() }
}

Write-Host "health: $base"
$health = Invoke-RestMethod -Uri "$base/health" -TimeoutSec 8
if ($health.status -ne 'running') { throw "HTTP shell not running on $base" }

$sessions = Get-Sessions
if ($sessions -match [regex]::Escape($shortUser)) {
  Write-Host "session for $shortUser already exists, no RDP login needed"
} else {
  Write-Host "saving credential and opening one RDP login..."
  cmdkey.exe /generic:"TERMSRV/$Ipc" /user:$DomainUser /pass:$Password | Out-Null
  $rdp = Join-Path $env:TEMP ("enable_session_" + $Ipc + ".rdp")
  @(
    "full address:s:$Ipc",
    "username:s:$DomainUser",
    "prompt for credentials:i:0",
    "authentication level:i:0",
    "screen mode id:i:1",
    "desktopwidth:i:1280",
    "desktopheight:i:800",
    "session bpp:i:32",
    "enablecredsspsupport:i:1"
  ) | Set-Content -Path $rdp -Encoding ASCII

  $launch = Get-Date
  $mstsc = Start-Process mstsc.exe -ArgumentList "`"$rdp`"" -PassThru
  Write-Host "mstsc pid=$($mstsc.Id), waiting up to $WaitSeconds s for the session..."

  $deadline = (Get-Date).AddSeconds($WaitSeconds)
  $found = $false
  while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 5
    if (Get-Sessions -match [regex]::Escape($shortUser)) { $found = $true; break }
  }

  Start-Sleep -Seconds 20
  Get-Process mstsc -ErrorAction SilentlyContinue | Where-Object { $_.StartTime -ge $launch } | Stop-Process -Force -ErrorAction SilentlyContinue
  cmdkey.exe /delete:"TERMSRV/$Ipc" | Out-Null
  Remove-Item $rdp -Force -ErrorAction SilentlyContinue

  if (-not $found) { throw "session did not appear; check credentials / NLA / concurrent-session patch" }
  Write-Host "session created and left disconnected"
}

Start-Sleep -Seconds 3
$sessions = Get-Sessions
Write-Host '--- qwinsta ---'
Write-Host $sessions
Write-Host '--- port checks ---'
$vncOk = Test-TcpPort -HostName $Ipc -Port $VncPort
Write-Host ("TightVNC {0}:{1} = {2}" -f $Ipc, $VncPort, $vncOk)
if (-not $vncOk) { Write-Warning "VNC port not listening; check task TightVNC-$VncPort-$shortUser and C:\JustSmart\Logs\TightVNC-$VncPort.log" }
Write-Host 'done: connect VNC to the port above; the session persists after mstsc closes.'
