@echo off
rem Pi coding agent on the local model. Extra args pass through (e.g. pi-local -c to continue).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0start-llm.ps1" -Background -IfNotRunning -Quiet
call pi %*
