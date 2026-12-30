@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Export-DonationApplications.ps1" %*
if errorlevel 1 goto failed
echo Export and CSV conversion completed.
pause
exit /b 0

:failed
echo Export or CSV conversion failed.
pause
exit /b 1
