@echo off
rem Foreground server with live log. Ctrl+C stops it.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0start-llm.ps1" %*
