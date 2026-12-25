# Maps the boniato Samba share to a drive letter when the server is reachable.
# Safe to run repeatedly: the scheduled task created by setup-windows.ps1 runs
# it at logon, whenever a network connects, and every 2 minutes.
#
# Credentials come from Windows Credential Manager (setup-windows.ps1 stores
# them with cmdkey), so no password lives in this file.
param(
    [string]$Server       = "boniato.ln",   # or the server's IP
    [string]$Share        = "dropbin",
    [string]$DriveLetter  = "Z:",
    [int]   $TimeoutMs    = 2000
)

$ErrorActionPreference = "Stop"
$remote = "\\$Server\$Share"
$logFile = Join-Path $PSScriptRoot "mount-boniato.log"

function Log($msg) {
    "$(Get-Date -Format s) $msg" | Add-Content -Path $logFile
}

function Test-ServerUp {
    # SMB listens on TCP 445; opening the port is the real test.
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync($Server, 445)
        return ($task.Wait($TimeoutMs) -and $client.Connected)
    } catch {
        return $false
    } finally {
        $client.Dispose()
    }
}

$mapping = Get-SmbMapping -LocalPath $DriveLetter -ErrorAction SilentlyContinue

if (-not (Test-ServerUp)) {
    # Leave an existing mapping alone: Windows shows it as disconnected and
    # reconnects it by itself. Nothing else to do while the server is down.
    exit 0
}

if ($mapping -and $mapping.Status -eq "OK" -and $mapping.RemotePath -eq $remote) {
    exit 0
}

if ($mapping) {
    Log "Removing stale mapping $DriveLetter -> $($mapping.RemotePath) ($($mapping.Status))"
    Remove-SmbMapping -LocalPath $DriveLetter -Force -UpdateProfile
}

try {
    # /persistent:no: this script owns the mapping, so Windows does not try
    # (and fail, with a pop-up) to restore it at logon when the server is off.
    net use $DriveLetter $remote /persistent:no | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "net use exited with $LASTEXITCODE" }
    Log "Mapped $DriveLetter -> $remote"
} catch {
    Log "Failed to map $DriveLetter -> ${remote}: $_"
    exit 1
}
