# Sets up a Windows computer to map the boniato share automatically whenever
# the server is reachable. Run in a normal (NOT administrator) PowerShell, from
# this folder:
#   powershell -ExecutionPolicy Bypass -File .\setup-windows.ps1
#
# What it does:
#   1. Stores the Samba user and password in Windows Credential Manager.
#   2. Copies mount-boniato.ps1 to %LOCALAPPDATA%\boniato.
#   3. Registers a scheduled task "Mount boniato share" that runs it at logon,
#      when a network connects (NetworkProfile event 10000) and every 2 minutes.
param(
    [string]$Server      = "boniato.ln",
    [string]$Share       = "dropbin",
    [string]$DriveLetter = "Z:"
)

$ErrorActionPreference = "Stop"
$taskName  = "Mount boniato share"
$installTo = Join-Path $env:LOCALAPPDATA "boniato"

Write-Host "==> Storing credentials for $Server in Credential Manager"
$user = Read-Host "Samba user on boniato [dropbin]"
if (-not $user) { $user = "dropbin" }
$pass = Read-Host "Samba password" -AsSecureString
$plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
    [Runtime.InteropServices.Marshal]::SecureStringToBSTR($pass))
cmdkey /add:$Server /user:$user /pass:$plain | Out-Null
Remove-Variable plain

Write-Host "==> Installing script to $installTo"
New-Item -ItemType Directory -Force -Path $installTo | Out-Null
Copy-Item (Join-Path $PSScriptRoot "mount-boniato.ps1") $installTo -Force
$script = Join-Path $installTo "mount-boniato.ps1"

Write-Host "==> Registering scheduled task '$taskName'"
$action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument (
    "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass " +
    "-File `"$script`" -Server $Server -Share $Share -DriveLetter $DriveLetter")

$atLogon = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"

$every2min = New-ScheduledTaskTrigger -Once -At (Get-Date) `
    -RepetitionInterval (New-TimeSpan -Minutes 2)

# "A network was connected" (Wi-Fi joined, cable plugged in, VPN up...).
$eventClass = Get-CimClass -ClassName MSFT_TaskEventTrigger `
    -Namespace Root/Microsoft/Windows/TaskScheduler
$onNetwork = $eventClass | New-CimInstance -ClientOnly
$onNetwork.Enabled = $true
$onNetwork.Subscription = @"
<QueryList><Query Id="0" Path="Microsoft-Windows-NetworkProfile/Operational">
<Select Path="Microsoft-Windows-NetworkProfile/Operational">*[System[EventID=10000]]</Select>
</Query></QueryList>
"@

# Runs as you, in your session, so the drive shows up in Explorer.
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" `
    -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries -StartWhenAvailable `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 1) -MultipleInstances IgnoreNew

Register-ScheduledTask -TaskName $taskName -Action $action `
    -Trigger @($atLogon, $every2min, $onNetwork) `
    -Principal $principal -Settings $settings -Force | Out-Null

Write-Host "==> Running it once now"
Start-ScheduledTask -TaskName $taskName
Start-Sleep -Seconds 4
Get-SmbMapping -LocalPath $DriveLetter -ErrorAction SilentlyContinue |
    Format-Table LocalPath, RemotePath, Status
Write-Host "Log: $(Join-Path $installTo 'mount-boniato.log')"
