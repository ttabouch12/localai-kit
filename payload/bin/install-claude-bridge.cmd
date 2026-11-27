@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-claude-bridge.ps1" %*
pause
