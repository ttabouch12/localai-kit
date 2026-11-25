@echo off
setlocal
set "LAI=%~dp0.."
call "%~dp0llm-start.cmd" || (echo Local model failed to start. Run llm-serve to see the error. & exit /b 1)
set "CLAUDE_CONFIG_DIR=%LAI%\claude-home"
set "ANTHROPIC_BASE_URL=http://127.0.0.1:8089"
set "ANTHROPIC_AUTH_TOKEN=local"
set "ANTHROPIC_API_KEY="
claude %*
