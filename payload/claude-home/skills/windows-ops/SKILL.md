---
name: windows-ops
description: Use for any Windows task - files, processes, services, installs (winget), network, registry, scheduled tasks, system info, PowerShell or cmd scripting on this PC.
---

# Windows operations

## Tool choice
- PowerShell tool for Windows work. Git Bash only for Unix-style text pipelines.
- cmd built-ins: `cmd /c "dir /s /b *.log"`.
- Elevation: ask the user first, then `Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-Command','<cmd>'`. The user must click the UAC prompt.

## Common recipes
- System info: `Get-ComputerInfo | Select-Object OsName,OsVersion,CsTotalPhysicalMemory`
- Disk: `Get-PSDrive -PSProvider FileSystem`
- Top processes: `Get-Process | Sort-Object WS -Descending | Select-Object -First 15 Name,Id,@{n='MB';e={[int]($_.WS/1MB)}}`
- Kill: `Stop-Process -Name <name> -Force` (ask if it is not something you started)
- Services: `Get-Service <name>`, `Restart-Service <name>` (admin)
- Ports: `Get-NetTCPConnection -State Listen | Sort-Object LocalPort | Select-Object LocalPort,OwningProcess`
- Install apps: `winget search <x>`, `winget install --id <Id> -e --silent --accept-package-agreements --accept-source-agreements`
- Env var (persistent): `[Environment]::SetEnvironmentVariable('NAME','value','User')`, then open a new shell.
- Find files: `Get-ChildItem -Recurse -Filter *.py -ErrorAction SilentlyContinue | Select-Object -First 50 FullName`
- Search text: `Select-String -Path .\**\*.cs -Pattern 'TODO' | Select-Object -First 50`
- Scheduled task: `Register-ScheduledTask` with `New-ScheduledTaskAction` / `New-ScheduledTaskTrigger`.
- Download: `curl.exe -L -o out.zip <url>`; unzip: `Expand-Archive out.zip -DestinationPath .\out`.

## Writing scripts
- Save reusable scripts in `__ROOT__\tools\` with a header comment: purpose, usage, example.
- Target Windows PowerShell 5.1 unless the script starts with `#Requires -Version 7` (then run with `pwsh`).
- Quote paths with spaces. Use `-LiteralPath` for paths with brackets.
- Write files without BOM for JSON consumed by Node: `[IO.File]::WriteAllText($p, $text)`.

## Examples

User: what's using my RAM?
```
Get-Process | Sort-Object WS -Descending | Select-Object -First 10 Name,Id,@{n='MB';e={[int]($_.WS/1MB)}}
```
Reply with the top 5 and total used: `(Get-CimInstance Win32_OperatingSystem) | % { [int](($_.TotalVisibleMemorySize-$_.FreePhysicalMemory)/1MB) }` GB.

User: install VLC
```
winget search vlc | Select-Object -First 5
winget install --id VideoLAN.VLC -e --silent --accept-package-agreements --accept-source-agreements
```

User: what's listening on port 3000?
```
Get-NetTCPConnection -LocalPort 3000 -State Listen | Select-Object OwningProcess
Get-Process -Id <pid> | Select-Object Name,Path
```

User: make a script that backs up Documents to D:\backup every night
1. Write `__ROOT__\tools\backup-docs.ps1` (robocopy /MIR with log). 2. Test it once with `-WhatIf`-style `robocopy /L`. 3. Register-ScheduledTask daily 02:00. 4. Show `Get-ScheduledTask backup-docs`.

## Confirm in chat first
Deleting the user's personal files or folders, turning off Defender or the firewall, reboot/shutdown (it ends your session).
