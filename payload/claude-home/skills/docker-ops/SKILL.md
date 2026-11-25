---
name: docker-ops
description: Use for Docker work - running, building, inspecting, debugging, cleaning up containers, images, volumes, networks and docker compose stacks.
---

# Docker operations

## Before anything
1. `docker info --format '{{.ServerVersion}}'`. If it fails, start Docker Desktop: `Start-Process "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe"` and poll `docker info` every 5 s (max 2 min).
2. WSL/Docker RAM is capped in `~/.wslconfig` (6 GB) so the local model keeps its memory. Big builds may need more: ask the user.

## Inspect
- `docker ps -a --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'`
- `docker logs --tail 100 <name>` (always --tail)
- `docker inspect <name> --format '{{json .State}}'`
- `docker stats --no-stream`
- `docker exec <name> sh -c "<cmd>"` (non-interactive; never `-it` from the agent)

## Create / run
- `docker run -d --name <name> -p 8080:80 --restart unless-stopped <image>`
- Build: `docker build -t <tag> .` ; compose: `docker compose up -d --build`, `docker compose ps`, `docker compose logs --tail 100`
- Label what you create: add `--label created-by=local-agent` so cleanup is safe.
- Bind mounts on Windows: `-v "${PWD}:/app"` in PowerShell.

## Delete
- Your own containers: `docker rm -f <name>` is fine if you created them this session or they carry `created-by=local-agent`.
- Anything else, `docker system prune`, `docker volume rm`, `docker rmi`: list what will be removed, then ask the user.
- Safe agent cleanup: `docker ps -aq --filter label=created-by=local-agent | ForEach-Object { docker rm -f $_ }`

## Debug checklist
Container exits: `docker logs --tail 50`; port busy: `Get-NetTCPConnection -LocalPort <p>`; network: `docker network inspect bridge`.

## Examples

User: run nginx on port 8088
```
docker info --format '{{.ServerVersion}}'
docker run -d --name nginx-8088 --label created-by=local-agent -p 8088:80 nginx:alpine
docker ps --filter name=nginx-8088 --format '{{.Status}} {{.Ports}}'
curl.exe -s -o NUL -w "%{http_code}" http://localhost:8088
```
Reply: "nginx running on http://localhost:8088 (HTTP 200)."

User: why does my container keep restarting?
```
docker ps -a --format 'table {{.Names}}\t{{.Status}}'
docker logs --tail 50 <name>
docker inspect <name> --format '{{.State.ExitCode}} {{.State.Error}}'
```
Explain the error line and propose the fix.

User: clean up docker
```
docker system df
docker ps -aq --filter label=created-by=local-agent
```
Remove agent-labelled containers directly. For prune or volumes, list what would go and ask first.
