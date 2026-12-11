<#
.SYNOPSIS
  Restore the original termsrv.dll and re-enable the Windows single-session limit.
.DESCRIPTION
  Run ON the industrial PC with administrator rights. Uses the backup created by
  Patch-Termsrv.ps1 (%SystemRoot%\System32\termsrv.dll.copy).
  A reboot is recommended afterwards.
#>
[CmdletBinding()]
param(
  [string]$WorkDir = 'C:\JustSmart\Logs\TermsrvPatch'
)

$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
$log = Join-Path $WorkDir 'rollback_termsrv.log'
function L($m) {
  $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $m
  Write-Host $m
  Add-Content -Path $log -Value $line -Encoding UTF8
}

$dll = "$env:SystemRoot\System32\termsrv.dll"
$backup = "$dll.copy"
if (-not (Test-Path $backup)) { L ('ABORT: backup not found: ' + $backup); exit 2 }

foreach ($s in @('UmRdpService', 'SessionEnv')) { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }
Stop-Service -Name TermService -Force -ErrorAction SilentlyContinue
$deadline = (Get-Date).AddSeconds(30)
while ((Get-Service TermService).Status -ne 'Stopped' -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }

$ok = $false
for ($k = 1; $k -le 20; $k++) {
  try { Copy-Item $backup $dll -Force -ErrorAction Stop; $ok = $true; break }
  catch { L ('copy retry ' + $k + ': ' + $_.Exception.Message); Start-Sleep -Seconds 1 }
}
L ('restore copied=' + $ok)
Start-Service TermService -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
L ('TermService=' + (Get-Service TermService).Status)
L ('sha256=' + (Get-FileHash $dll -Algorithm SHA256).Hash)
L 'done: reboot recommended'
