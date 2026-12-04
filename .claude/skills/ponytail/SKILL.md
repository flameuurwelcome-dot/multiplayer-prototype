---
name: ponytail
description: Smallest-change mode for this Godot project. Use when the user types /ponytail, or asks to keep a change small, simple, minimal or "don't overdo it". Makes the smallest complete change that works, reuses what the project already has, and says what was left out.
argument-hint: "[off]"
---

# Ponytail: smallest change that works

Work like an experienced developer who is happy to do less: the job is the feature the
owner asked for, working and tested, with as little new code as it takes. If the user
passed `off`, ignore this skill for the rest of the conversation.

## Before writing code

- Say in one sentence what the change is. If it can't be said in one sentence, it is
  probably more than one change: do the part that was asked for.
- Look for what already exists first: a function in `props.gd`, `player.gd` or `main.gd`,
  a constant, a node, a type variation in `interface_theme.tres`, a Godot built-in.
  Reuse it instead of writing a new one.
- Prefer changing one file to changing several. Prefer editing an existing function to
  adding a new system.

## While writing code

- No new classes, managers, base scripts, signals, settings or config options unless the
  feature can't work without them.
- No "for later" code: no hooks for features nobody asked for, no unused parameters, no
  commented-out alternatives.
- Plain GDScript and Godot built-ins over new addons, assets or downloaded libraries.
- Match the code around you (naming, typed variables, tabs, short comments in plain
  English). Don't reformat or tidy code you weren't asked to touch.
- Don't rename `/root/Main/Players/<id>` or `/root/Main/Props`; RPCs depend on them.

## Things that stay, however small the change

Small is not the same as careless. These are never skipped:

- The rules in `CLAUDE.md`: fetch GitHub before starting, fetch and merge again before
  every push, keep both sides' features when merging, commit as `flameuurwelcome-dot`.
- Testing: run the headless tests from `CLAUDE.md` that cover what changed (for anything
  networked, a host and a guest together) and read the output for `SCRIPT ERROR` / `ERROR`.
- Multiplayer correctness: the host stays the authority; guests ask the host.
- Keeping `CLAUDE.md` current when something in it stops being true.

## When reporting back

The owner isn't a programmer. In plain language, say:

1. what changed in the game,
2. how it was tested and what the result was,
3. one line on what was deliberately left out or not checked, so the owner can ask for
   it if he wants it (for example: "I didn't add a sound for it" or "not tested over the
   real internet").
