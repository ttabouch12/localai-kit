@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0agent-test.ps1" %*
