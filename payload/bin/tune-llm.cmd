@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tune-llm.ps1" %*
