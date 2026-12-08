@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\seminar\present.ps1" %*
exit /b %errorlevel%
