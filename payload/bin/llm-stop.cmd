@echo off
taskkill /IM llama-server.exe /F >nul 2>&1 && echo llm stopped || echo llm not running
