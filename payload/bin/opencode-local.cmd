@echo off
setlocal
set "LAI=%~dp0.."
call "%~dp0llm-start.cmd" || (echo Local model failed to start. Run llm-serve to see the error. & exit /b 1)
set "OPENCODE_CONFIG=%LAI%\config\opencode.json"
opencode %*
