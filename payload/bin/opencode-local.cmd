@echo off
setlocal
set "LAI=%~dp0.."
call "%~dp0llm-start.cmd" || (echo Local model failed to start. Run llm-serve to see the error. & exit /b 1)
set "OPENCODE_CONFIG=%LAI%\config\opencode.json"
rem own database: OpenWork's OpenCode 2 converted the shared one, which OpenCode 1 cannot open
set "OPENCODE_DB=opencode-v1.db"
opencode %*
