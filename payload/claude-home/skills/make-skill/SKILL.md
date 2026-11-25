---
name: make-skill
description: Use when the user asks to create, save, improve or fix a skill, or after finishing a workflow the user will repeat and wants remembered.
---

# Make or update a skill

A skill is a folder `__ROOT__\claude-home\skills\<kebab-name>\SKILL.md`, optionally with helper scripts beside it. OpenCode reads copies from `%USERPROFILE%\.config\opencode\skills` (run `skills-sync`).

## Steps
1. Pick a kebab-case name. Check it does not exist: list `__ROOT__\claude-home\skills`.
2. Write SKILL.md:
   ```
   ---
   name: <kebab-name>
   description: Use when <concrete triggers: tasks, words, file types>. One or two sentences.
   ---
   # Title
   ## When to use
   ## Steps          (numbered, imperative, exact commands)
   ## Gotchas        (errors seen and fixes)
   ## Ask first      (destructive or risky actions)
   ```
3. Keep it under ~150 lines. Put long reference material or scripts in extra files in the same folder and link them.
4. Prefer commands that worked in this session. Do not include secrets.
5. Run `skills-sync` so OpenCode gets it too.
6. Tell the user the skill name and that it loads in new sessions.

Every new skill must have an `## Examples` section: 2-3 real requests with the exact commands that worked.

## Improving
Read the current SKILL.md first. Change only what the user asked or what failed. Keep the description trigger-focused.
