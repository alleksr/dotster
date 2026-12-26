@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "APP=%LOCALAPPDATA%\Programs\Dotster\Dotster.exe"
if not exist "%APP%" (
    call "%~dp0Setup.cmd"
    exit /b
)
start "" "%APP%"
exit /b 0
