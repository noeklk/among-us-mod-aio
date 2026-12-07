@echo off
rem Perfect Comms installer launcher: double-click to install or update Perfect Comms in Among Us.
rem Runs Install-PerfectComms.ps1 from this folder, or downloads it from GitHub when this file is used alone.
setlocal
rem A PowerShell 7 module path breaks built-in modules in Windows PowerShell 5.1; let it rebuild the default.
set "PSModulePath="
set "PC_PS1=%~dp0Install-PerfectComms.ps1"
if exist "%PC_PS1%" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PC_PS1%" -PauseAtEnd %*
) else (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; & ([scriptblock]::Create((Invoke-RestMethod -UseBasicParsing 'https://raw.githubusercontent.com/noeklk/among-us-vc-installer/main/Install-PerfectComms.ps1'))) -PauseAtEnd"
)
exit /b %ERRORLEVEL%
