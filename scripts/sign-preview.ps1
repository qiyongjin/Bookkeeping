param(
    [Parameter(Mandatory)][string]$Apk,
    [Parameter(Mandatory)][string]$OutFile
)
$ErrorActionPreference = 'Stop'
$homeDir = Join-Path $env:LOCALAPPDATA 'Qingji'
$tools = Join-Path $homeDir 'tools'
$java = (Get-ChildItem "$tools\jre" -Filter java.exe -Recurse | Select-Object -First 1).FullName
$signer = Join-Path $tools 'apksigner.jar'
$key = Join-Path $homeDir 'signing\preview.p12'
if (!(Test-Path -LiteralPath $key)) { throw 'Restore the original preview signing key first.' }
if (Test-Path -LiteralPath $OutFile) { throw 'Output file already exists.' }
$info = & "$tools\aapt.exe" dump badging $Apk | Select-Object -First 1
if ($info -notmatch "^package: name='com\.qiyongjin\.bookkeeping\.preview' versionCode='[0-9]+'") {
    throw 'Unexpected application ID.'
}
$secret = Get-Content -LiteralPath "$key.dpapi" | ConvertTo-SecureString
try {
    $env:QINGJI_PASS = [System.Net.NetworkCredential]::new('', $secret).Password
    & $java -jar $signer sign --ks $key --ks-key-alias qingji --ks-pass env:QINGJI_PASS --v4-signing-enabled false --out $OutFile $Apk
    if ($LASTEXITCODE) { throw 'APK signing failed.' }
} finally {
    Remove-Item Env:\QINGJI_PASS -ErrorAction SilentlyContinue
    $secret.Dispose()
}
& $java -jar $signer verify --verbose --print-certs $OutFile
if ($LASTEXITCODE) { throw 'Signature verification failed.' }
$info
