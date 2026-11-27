@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bench-models.ps1" %*
