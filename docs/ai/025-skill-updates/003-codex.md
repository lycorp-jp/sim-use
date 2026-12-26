# 003 — Explicit installation for Codex

`init --client codex` installs in `~/.codex/skills/sim-use`. A fresh local
Codex CLI 0.179.0 app server listed this skill with `skills/list` in an isolated
home after a copy was placed there. It did not list it before the copy.

Keep automatic detection and migration limited to the original two clients.
Users may already share a copy through `.agents` or have installed the skill
manually in `.codex`. In particular, a legacy digest match is not permission
to manage a copy at the new path. A normal explicit install creates the same
receipt as the other clients. A custom `--dest` remains manual even if it points
to this directory. The flag selects the default location; use `--dest` for a
custom Codex home.
