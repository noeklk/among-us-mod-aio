# Kept so older links keep working: forwards to the all-in-one installer (Install-AmongUsMods.ps1).
# All arguments are passed through. https://github.com/noeklk/among-us-mod-aio
$aio = $null
if ($PSScriptRoot) { $aio = Join-Path $PSScriptRoot 'Install-AmongUsMods.ps1' }
if ($aio -and (Test-Path -LiteralPath $aio)) {
    & $aio @args
} else {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    & ([scriptblock]::Create((Invoke-RestMethod -UseBasicParsing 'https://raw.githubusercontent.com/noeklk/among-us-mod-aio/main/Install-AmongUsMods.ps1'))) @args
}
