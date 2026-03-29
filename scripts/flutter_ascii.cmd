@echo off
setlocal

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ensure_ascii_workspace.ps1" >nul
if errorlevel 1 exit /b %errorlevel%

pushd C:\lockin
if errorlevel 1 exit /b %errorlevel%

if exist "C:\flutter\bin\flutter.bat" (
  call "C:\flutter\bin\flutter.bat" %*
) else (
  call flutter %*
)

set "EXIT_CODE=%ERRORLEVEL%"
popd
exit /b %EXIT_CODE%
