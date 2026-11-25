---
name: schedule
description: Use when the user wants something done later, repeatedly or automatically - every day, every hour, at logon, reminders, recurring checks or reports.
---

# Scheduled agent tasks

Tool: `lai-schedule` (Windows Task Scheduler running the local agent). Results go to `__ROOT__\logs\scheduled\` and to the user's Telegram if it is set up.

## Commands
- `lai-schedule add <name> daily <HH:mm> "<prompt>"`
- `lai-schedule add <name> hourly "<prompt>"`
- `lai-schedule add <name> every <minutes> "<prompt>"` (minimum 15 is sensible)
- `lai-schedule add <name> logon "<prompt>"`
- `lai-schedule list`, `lai-schedule run <name>` (test now), `lai-schedule remove <name>`

## Steps
1. Turn the request into a self-contained prompt: the run has no memory of this chat. Include device names, paths, what to report.
2. Add it, then `lai-schedule run <name>` once to test, and show the result.
3. Confirm the schedule with `lai-schedule list`.

## Examples
- "Every morning at 8 check disk space on the pi and tell me" ->
  `lai-schedule add pi-disk daily 08:00 "Run: dev run pi \"df -h /\". Report used % in one line. Warn if above 85%."`
- "Every hour check if my website is up" ->
  `lai-schedule add site-up hourly "Check https://example.com with curl.exe -s -o NUL -w %{http_code}. Report only if not 200."`
- "Remind me at 17:30 to call mom" -> `lai-schedule add call-mom daily 17:30 "Reply exactly: Reminder - call mom."` then tell the user to remove it after.
