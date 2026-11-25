---
name: device-control
description: Use to control other devices - Android phones/TVs via adb, Linux/Mac/Raspberry Pi/servers via ssh, routers or legacy gear via telnet. Covers the dev helper, registering devices, running commands, file transfer, screenshots and writing new device helpers.
---

# Device control

Always go through the `dev` helper first (`__ROOT__\bin\dev.ps1`, on PATH as `dev`).

## Fastest path for an IP
`dev connect <ip> [user]` probes ports, picks ssh/adb/telnet, registers and tests. Act on its result line: CONNECTED / NEED_USER / NEED_KEY / NEED_AUTH / UNREACHABLE. After that, `dev run <name or ip> "<cmd>"`.

## Discover and register
1. `dev list` - known devices.
2. `dev scan` - adb devices and LAN neighbours.
3. Register:
   - `dev add tv adb 192.168.1.40:5555`
   - `dev add phone adb R5CT1234ABC`
   - `dev add pi ssh 192.168.1.50 pi`
   - `dev add router telnet 192.168.1.1 admin 23 ROUTER_PASS`
4. SSH keys: ask the user to run `dev keysetup <name>` themselves (it asks for the device password once). Never ask for or type passwords.
5. adb over Wi-Fi: user enables Wireless debugging and runs `adb pair <ip:port>` with the code shown on the phone. Then `dev adbconnect <ip:port>`.

## Use
- `dev run <name> <command>` - one command, output returned.
- `dev push|pull <name> <src> <dst>` - files (adb push/pull or scp).
- `dev screencap <name> out.png` - Android screenshot, then Read the png to see it (needs llm started with -Vision).
- `dev ping <name>` - reachability.
- `dev shell <name>` is interactive: do not use it yourself; tell the user to run it.

## adb recipes
- Apps: `pm list packages -3`, `am start -n pkg/.Activity`, `am force-stop pkg`, `monkey -p pkg 1`
- Input: `input tap X Y`, `input swipe X1 Y1 X2 Y2 300`, `input text 'hello'`, `input keyevent KEYCODE_HOME`
- UI tree (better than screenshots): `uiautomator dump /sdcard/ui.xml` then pull and search for text/bounds.
- Logs: `logcat -d -t 200` (always limit).
- Info: `getprop ro.product.model`, `dumpsys battery`, `wm size`
- Install: `adb -s <serial> install -r app.apk`

## ssh recipes
- `dev run pi "uname -a; df -h; free -m"`
- Long jobs: `dev run pi "nohup ./job.sh > job.log 2>&1 &"` then poll `tail -n 30 job.log`.
- Use `sudo -n` only; if it needs a password, stop and ask the user.

## telnet
Line-based. `dev run router "show version"`. Password comes from the env var in `passEnv`; if missing, tell the user to set it: `[Environment]::SetEnvironmentVariable('ROUTER_PASS','...','User')`.

## New helpers
For repeated workflows, write a script in `__ROOT__\tools\` that calls `dev`, and document it in this skill under "Custom helpers".

## Confirm in chat first
Factory reset, flashing firmware, `rm -rf` of user data, changing network config that could cut you off from the device.

## Examples

User: ssh to 192.168.1.50 and check the disk
```
dev connect 192.168.1.50
-> NEED_USER: ssh is open on 192.168.1.50 ...
```
Reply: "ssh is open on 192.168.1.50. Which username?"  User: "pi"
```
dev connect 192.168.1.50 pi
-> CONNECTED: host-192-168-1-50 (pi@192.168.1.50). Linux raspberrypi 6.6 ...
dev run host-192-168-1-50 "df -h / | tail -1"
mem add devices "192.168.1.50 is a Raspberry Pi, ssh user pi"
```
Reply with the disk line, short.

User: connect to 10.0.0.12 as root, it says permission denied
```
dev connect 10.0.0.12 root
-> NEED_KEY: root@10.0.0.12 needs a password ...
```
Reply: "It needs a password. Run `dev keysetup host-10-0-0-12` in your terminal and type it once, then tell me." Do not try passwords.

User: take a screenshot of my phone
```
adb devices            (or read [status] adb attached)
dev list               (find the adb device name; if missing: dev add phone adb <serial>)
dev screencap phone __ROOT__\workspace\phone.png
```
Then Read the png if vision is on; otherwise give the path.

User: open YouTube on the TV at 192.168.1.40
```
dev connect 192.168.1.40
-> CONNECTED: host-192-168-1-40 (adb 192.168.1.40:5555, SHIELD Android TV)
dev run host-192-168-1-40 "monkey -p com.google.android.youtube.tv 1"
```

User: what's on my network?
```
dev scan
dev probe 192.168.1.1
```
List hosts with open ssh/adb/telnet/http, one line each.

## Custom helpers
(none yet)
