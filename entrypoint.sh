#!/bin/bash
# Keeps a tmux server alive for the life of the container:
#   window 0  the lobby chat in /workspace (Remote Control name: REMOTE_CONTROL_NAME, default "tower")
#   window N  one chat per project folder in /workspace (see claude-projects)
# Every device signed in to the same Claude account can open these from the Claude app.
set -euo pipefail

SESSION="${TMUX_SESSION:-main}"
LOBBY="${REMOTE_CONTROL_NAME:-tower}"

mkdir -p "$HOME/.local/bin" "$HOME/.npm-global"

# The home folder is a bind mount, so anything baked into the image there is hidden.
# Seed defaults on first start only.
[ -f "$HOME/.tmux.conf" ] || cp /usr/local/share/claude-code/tmux.conf "$HOME/.tmux.conf"

# Git identity from the container template, if set (otherwise keep whatever is there).
if [ -n "${GIT_USER_NAME:-}" ];  then git config --global user.name  "$GIT_USER_NAME";  fi
if [ -n "${GIT_USER_EMAIL:-}" ]; then git config --global user.email "$GIT_USER_EMAIL"; fi

# OpenSSH refuses keys with loose permissions, and bind mounts don't always keep them.
if [ -d "$HOME/.ssh" ]; then
  chmod 700 "$HOME/.ssh" || true
  find "$HOME/.ssh" -type f ! -name '*.pub' -exec chmod 600 {} + 2>/dev/null || true
  find "$HOME/.ssh" -type f -name '*.pub' -exec chmod 644 {} + 2>/dev/null || true
fi

# Claude Code: install the native, self-updating build into the persisted home once.
# Its updates then survive image updates and container rebuilds.
if [ ! -x "$HOME/.local/bin/claude" ]; then
  echo "First start: installing Claude Code into $HOME/.local ..."
  if curl -fsSL https://claude.ai/install.sh -o /tmp/claude-install.sh && bash /tmp/claude-install.sh; then
    echo "Claude Code installed: $("$HOME/.local/bin/claude" --version 2>/dev/null || echo unknown)"
  else
    echo "WARNING: native install failed; using the image's bundled copy, which cannot self-update."
  fi
  rm -f /tmp/claude-install.sh
fi

# The lobby. --continue resumes its last chat; on the very first start there is none,
# so fall back to a new chat instead of stopping at a shell.
if ! tmux has-session -t "$SESSION" 2>/dev/null; then
  tmux new-session -d -s "$SESSION" -n "$LOBBY" -c /workspace
  tmux set-option -w -t "$SESSION:$LOBBY" automatic-rename off >/dev/null
  tmux set-option -w -t "$SESSION:$LOBBY" allow-rename off >/dev/null
  tmux send-keys -t "$SESSION:$LOBBY" \
    "claude --continue --remote-control '$LOBBY' || claude --remote-control '$LOBBY'" C-m
fi

# One chat per project folder, unless turned off.
if [ "${AUTOSTART_PROJECTS:-all}" != "none" ]; then
  claude-projects || echo "WARNING: some project sessions did not start (see above)."
fi

echo "tmux session '$SESSION' is up. Attach with:"
echo "  docker exec -it <container> tmux attach -t $SESSION"

# Stay in the foreground. On `docker stop`, close the Claude sessions cleanly so their
# chat logs are complete, instead of being killed after the stop timeout.
trap 'echo "Stopping: closing Claude sessions"; tmux kill-server 2>/dev/null || true; exit 0' TERM INT
while :; do
  sleep 86400 &
  wait $! || true
done
