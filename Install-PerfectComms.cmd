@echo off
rem (Old name kept so existing links keep working.)
rem Among Us Mod AIO installer: double-click to install or update Among Us mods.
rem Runs Install-AmongUsMods.ps1 from this folder, or downloads it from GitHub when this file is used alone.
setlocal
rem A PowerShell 7 module path breaks built-in modules in Windows PowerShell 5.1; let it rebuild the default.
set "PSModulePath="
set "AIO_PS1=%~dp0Install-AmongUsMods.ps1"
if exist "%AIO_PS1%" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%AIO_PS1%" -PauseAtEnd %*
) else (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; & ([scriptblock]::Create((Invoke-RestMethod -UseBasicParsing 'https://raw.githubusercontent.com/noeklk/among-us-mod-aio/main/Install-AmongUsMods.ps1'))) -PauseAtEnd"
)
exit /b %ERRORLEVEL%
