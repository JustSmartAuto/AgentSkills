# Configure / disable Windows AutoAdminLogon for a local account.
# Run ON the target machine with administrator rights (HTTP Shell 10022 works).
# Blank-password accounts need only the three registry values; a non-empty
# password requires -PlaintextPassword (or use assets\autologon.exe, which
# stores it as an LSA secret).
#
#   .\Setup-Autologon.ps1 -UserName EDY
#   .\Setup-Autologon.ps1 -UserName EDY -Password 'xxxx' -PlaintextPassword
#   .\Setup-Autologon.ps1 -Disable
[CmdletBinding()]
param(
  [string]$UserName,
  [string]$Password,
  [switch]$PlaintextPassword,
  [switch]$Disable,
  [string]$Domain = $env:COMPUTERNAME
)

$ErrorActionPreference = 'Stop'
$w = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
function L($m) { Write-Host ((Get-Date -Format 'HH:mm:ss') + '  ' + $m) }

if ($Disable) {
  Set-ItemProperty $w -Name AutoAdminLogon -Value '0' -Type String
  foreach ($n in 'DefaultUserName', 'DefaultDomainName', 'DefaultPassword') {
    Remove-ItemProperty $w -Name $n -ErrorAction SilentlyContinue
  }
  L 'AutoAdminLogon disabled'
  Get-ItemProperty $w -Name AutoAdminLogon -ErrorAction SilentlyContinue | Select-Object AutoAdminLogon | Format-List
  exit 0
}

if (-not $UserName) { throw 'UserName is required (or use -Disable)' }
$u = Get-LocalUser -Name $UserName -ErrorAction SilentlyContinue
if (-not $u) { throw "local user not found: $UserName" }
if (-not $u.Enabled) { throw "local user is disabled: $UserName" }

if (-not $Password) {
  L "password not supplied: assuming blank password for $UserName"
  Remove-ItemProperty $w -Name DefaultPassword -ErrorAction SilentlyContinue
} elseif ($PlaintextPassword) {
  Set-ItemProperty $w -Name DefaultPassword -Value $Password -Type String
  L 'DefaultPassword written as plain text (readable by administrators)'
} else {
  throw 'non-empty password requires -PlaintextPassword, or use assets\autologon.exe to store an LSA secret'
}

Set-ItemProperty $w -Name AutoAdminLogon   -Value '1'         -Type String
Set-ItemProperty $w -Name DefaultUserName  -Value $UserName   -Type String
Set-ItemProperty $w -Name DefaultDomainName -Value $Domain    -Type String
Remove-ItemProperty $w -Name AutoLogonSID -ErrorAction SilentlyContinue

L "AutoAdminLogon=$((Get-ItemProperty $w).AutoAdminLogon) user=$UserName domain=$Domain"
Get-ItemProperty $w -Name AutoAdminLogon, DefaultUserName, DefaultDomainName, DefaultPassword -ErrorAction SilentlyContinue |
  Select-Object AutoAdminLogon, DefaultUserName, DefaultDomainName, DefaultPassword | Format-List
L 'take effect after a full reboot (not sleep/hibernate)'
