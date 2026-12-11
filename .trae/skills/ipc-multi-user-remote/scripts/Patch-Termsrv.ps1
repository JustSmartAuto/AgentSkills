<#
.SYNOPSIS
  Patch termsrv.dll so a Windows client allows multiple simultaneous sessions.
.DESCRIPTION
  Version independent: locates the single-session check by byte pattern
  (39 81 3C 06 00 00 0F ?? ?? ?? ?? 00) and replaces it with
  B8 00 01 00 00 89 81 38 06 00 00 90.
  Works when rdpwrap.ini has no section for the installed build
  (e.g. LTSC build 10.0.19041.4522).
  Run ON the industrial PC with administrator rights. TermService is stopped
  and started automatically; console session stays logged on.
.PARAMETER WorkDir
  Folder for backups and the log, default C:\JustSmart\Logs\TermsrvPatch.
.NOTES
  Backup: %SystemRoot%\System32\termsrv.dll.copy and <WorkDir>\termsrv.dll.orig
  Rollback: .\Rollback-Termsrv.ps1
  A Windows update that replaces termsrv.dll requires running this again.
#>
[CmdletBinding()]
param(
  [string]$WorkDir = 'C:\JustSmart\Logs\TermsrvPatch'
)

$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
$log = Join-Path $WorkDir 'patch_termsrv.log'
function L($m) {
  $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $m
  Write-Host $m
  Add-Content -Path $log -Value $line -Encoding UTF8
}

$dll = "$env:SystemRoot\System32\termsrv.dll"
$backup = "$dll.copy"
$origCopy = Join-Path $WorkDir 'termsrv.dll.orig'
$patchedTmp = "$env:SystemRoot\System32\termsrv.dll.patched"

L ('=== start, dll=' + $dll)
L ('file version=' + (Get-Item $dll).VersionInfo.FileVersion + ' size=' + (Get-Item $dll).Length)

$b = [IO.File]::ReadAllBytes($dll)
$prefix = [byte[]](0x39, 0x81, 0x3C, 0x06, 0x00, 0x00, 0x0F)
$replacement = [byte[]](0xB8, 0x00, 0x01, 0x00, 0x00, 0x89, 0x81, 0x38, 0x06, 0x00, 0x00, 0x90)

$markerFound = $false
for ($i = 0; $i -le $b.Length - 12; $i++) {
  if ($b[$i] -eq 0xB8 -and $b[$i + 1] -eq 0x00 -and $b[$i + 2] -eq 0x01 -and $b[$i + 3] -eq 0x00 -and $b[$i + 4] -eq 0x00 -and
      $b[$i + 5] -eq 0x89 -and $b[$i + 6] -eq 0x81 -and $b[$i + 7] -eq 0x38 -and $b[$i + 8] -eq 0x06 -and
      $b[$i + 9] -eq 0x00 -and $b[$i + 10] -eq 0x00 -and $b[$i + 11] -eq 0x90) { $markerFound = $true; break }
}
if ($markerFound) { L 'already patched, nothing to do'; exit 0 }

$hits = New-Object 'System.Collections.Generic.List[int]'
for ($i = 0; $i -le $b.Length - 12; $i++) {
  if ($b[$i] -ne 0x39) { continue }
  $ok = $true
  for ($j = 0; $j -lt 7; $j++) { if ($b[$i + $j] -ne $prefix[$j]) { $ok = $false; break } }
  if (-not $ok) { continue }
  if ($b[$i + 11] -eq 0x00) { $hits.Add($i) }
}
L ('pattern hits=' + $hits.Count + ' -> ' + (($hits | ForEach-Object { '0x' + $_.ToString('X') }) -join ','))
if ($hits.Count -ne 1) {
  L 'ABORT: expected exactly 1 hit. Use RDPWrap + matching rdpwrap.ini instead.'
  exit 2
}

$idx = $hits[0]
L ('original bytes: ' + (($b[$idx..($idx + 11)] | ForEach-Object { $_.ToString('X2') }) -join ' '))

if (-not (Test-Path $backup)) { Copy-Item $dll $backup -Force; L ('backup: ' + $backup) }
if (-not (Test-Path $origCopy)) { Copy-Item $dll $origCopy -Force; L ('orig copy: ' + $origCopy) }
L ('orig sha256=' + (Get-FileHash $dll -Algorithm SHA256).Hash)

$acl = Get-Acl $dll
L ('owner=' + $acl.Owner)

foreach ($s in @('UmRdpService', 'SessionEnv')) { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }
Stop-Service -Name TermService -Force -ErrorAction SilentlyContinue
$deadline = (Get-Date).AddSeconds(30)
while ((Get-Service TermService).Status -ne 'Stopped' -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
if ((Get-Service TermService).Status -ne 'Stopped') { L 'ABORT: TermService did not stop'; exit 4 }
L 'TermService stopped'

try {
  takeown.exe /F $dll | Out-Null
  icacls.exe $dll /grant '*S-1-5-32-544:(F)' | Out-Null

  $new = [byte[]]$b.Clone()
  for ($j = 0; $j -lt 12; $j++) { $new[$idx + $j] = $replacement[$j] }
  [IO.File]::WriteAllBytes($patchedTmp, $new)

  $copied = $false
  for ($k = 1; $k -le 20; $k++) {
    try { Copy-Item $patchedTmp $dll -Force -ErrorAction Stop; $copied = $true; break }
    catch { L ('copy retry ' + $k + ': ' + $_.Exception.Message); Start-Sleep -Seconds 1 }
  }
  if (-not $copied) { throw 'could not overwrite termsrv.dll' }
  L 'termsrv.dll patched'
}
catch {
  L ('PATCH ERROR: ' + $_.Exception.Message)
  try { Copy-Item $backup $dll -Force; L 'restored from backup' } catch { L ('restore failed: ' + $_.Exception.Message) }
}
finally {
  try { Set-Acl -Path $dll -AclObject $acl; L 'ACL restored' } catch { L ('ACL restore failed: ' + $_.Exception.Message) }
  Remove-Item $patchedTmp -Force -ErrorAction SilentlyContinue
  Start-Service TermService -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 2
}

L ('TermService=' + (Get-Service TermService).Status)
L ('bytes after patch: ' + ((([IO.File]::ReadAllBytes($dll))[$idx..($idx + 11)]) | ForEach-Object { $_.ToString('X2') }) -join ' ')
L ('new sha256=' + (Get-FileHash $dll -Algorithm SHA256).Hash)
L 'done'
