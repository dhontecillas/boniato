# Makes this Windows computer trust Caddy's local CA on boniato, so that
# https://vw.boniato.ln (and any other "tls internal" site) is accepted.
# Run in a normal PowerShell (no administrator needed):
#   powershell -ExecutionPolicy Bypass -File .\trust-boniato-ca.ps1
#
# The CA goes into YOUR user's "Trusted Root Certification Authorities" store,
# which Edge, Chrome and the Bitwarden desktop app use. Windows shows a
# security warning asking you to confirm. To remove it later: certmgr.msc ->
# Trusted Root Certification Authorities -> "boniato local CA".
param(
    [string]$Url = "http://www.boniato.ln/boniato-ca.crt"
)
$ErrorActionPreference = "Stop"

$file = Join-Path $env:TEMP "boniato-ca.crt"
Write-Host "==> Downloading $Url"
Invoke-WebRequest -Uri $Url -OutFile $file -UseBasicParsing

$cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($file)
$sha = [System.Security.Cryptography.SHA256]::Create()
$fingerprint = ($sha.ComputeHash($cert.RawData) | ForEach-Object { $_.ToString("X2") }) -join ":"

Write-Host ""
Write-Host "    subject=$($cert.Subject)"
Write-Host "    notAfter=$($cert.NotAfter)"
Write-Host "    sha256 Fingerprint=$fingerprint"
Write-Host ""
Write-Host "It was downloaded over plain HTTP: compare the SHA256 fingerprint with the"
Write-Host "one printed by install/caddy/install.sh."
$answer = Read-Host "Does it match? Trust it? [y/N]"
if ($answer -notmatch '^[yY]') {
    Remove-Item $file
    Write-Host "Nothing installed."
    exit 1
}

Import-Certificate -FilePath $file -CertStoreLocation Cert:\CurrentUser\Root | Out-Null
Remove-Item $file

Write-Host ""
Write-Host "Done. Restart your browsers, then open https://vw.boniato.ln"
Write-Host "Firefox: if it still warns, set security.enterprise_roots.enabled = true in about:config."
