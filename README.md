# claude-code-unraid

Always-on [Claude Code](https://claude.com/claude-code) in a container on Unraid. Open any chat from the Claude app on a Mac, iPhone or browser via [Remote Control](https://code.claude.com/docs/en/remote-control).

- **One chat per project:** each folder in `/workspace` gets its own chat, named after the folder, plus a lobby chat ("tower") in `/workspace` itself.
- **Comes back by itself:** after a container restart or server reboot, the lobby and every project chat restart automatically.
- **Stays current:** Claude Code installs into the persisted home and updates itself, so updates survive image updates. The image rebuilds weekly with OS security fixes.
- **Locked down:** a normal user, no extra privileges, bridge networking, and bypass mode disabled by an admin setting the user can't change.

## Security model

| Measure | How |
|---|---|
| Normal user, not root | `USER 99:100` (Unraid's nobody:users). No `sudo` |
| Bypass mode impossible | `/etc/claude-code/managed-settings.json` sets `disableBypassPermissionsMode: "disable"`. It's root-owned, so the `claude` user can't change it |
| Secrets kept out of chats | The managed `deny` rules stop Claude's file tools reading `~/.ssh`, `~/.claude/.credentials.json` and the `gh` token. This is defence in depth: it covers Claude's Read and Edit tools, not every shell command |
| No extra privileges | `--cap-drop=ALL --security-opt=no-new-privileges --pids-limit=2048` |
| Own network | Bridge networking. Outbound internet and LAN still work, but the container can't reach the server's `127.0.0.1`-only services or listen on the server's ports. Remote Control only connects outwards, so it needs no ports |
| Patched | Weekly full rebuild in GitHub Actions (`no-cache` on the scheduled run) |

What still depends on you:
- **Two-step verification on your Claude account.** Anyone who gets into it can drive these chats.
- **The permission prompts you approve.**
- **GitHub access in the container:** a fine-grained token limited to chosen repos, rather than a broad `gh auth login`.

## Layout

| Host (Unraid) | Container | Holds |
|---|---|---|
| `/mnt/supercache/appdata/claude-code/home` | `/home/claude` | Sign-in, chat history (`.claude/projects/-workspace-*`), `.claude.json`, SSH keys, `~/.local` (Claude Code itself, pipx/uv tools), `~/.npm-global` |
| `/mnt/supercache/appdata/claude-code/workspace` | `/workspace` | One subfolder per project |

Both host folders must be owned by `99:100`.

## Everyday use

- **Open a chat:** in the Claude app → Code, pick `tower` or a project name.
- **Attach in a terminal:** `ssh unraid -t docker exec -it claude-code tmux attach -t main`. Use **Ctrl-b w** to pick a window and **Ctrl-b d** to detach.
- **New project:**
  1. `ssh unraid "docker exec claude-code git clone https://github.com/<owner>/<repo> /workspace/<name>"`
  2. `ssh unraid docker exec claude-code claude-projects <name>`
  3. Answer the one-time folder-trust question in tmux.
- **Restart project chats by hand:** `ssh unraid docker exec claude-code claude-projects`. Projects already running are skipped.
- **Settings:** the variables `AUTOSTART_PROJECTS` (`all`, `none` or a list), `AUTOSTART_EXCLUDE`, `REMOTE_CONTROL_NAME`, `GIT_USER_NAME` and `GIT_USER_EMAIL` are in the Unraid template.

## Adding software

| Need | How | Image rebuild? |
|---|---|---|
| A project's npm packages | `npm install` in the project | No |
| npm command-line tools | `npm install -g <pkg>`, which lands in `~/.npm-global` | No |
| Python packages | a virtual environment per project, or `pipx install <pkg>` | No |
| Single-file binaries | put them in `~/.local/bin` | No |
| System packages (`apt`) | add a line to the `Dockerfile`, push, wait for the build, then **Apply Update** in Unraid | Yes, a few minutes |

To try an apt package first, without rebuilding, run as root from the server: `ssh unraid docker exec -u 0 claude-code apt-get install -y <pkg>`. It's gone after the next image update.

## Restarts: what to expect

- **What comes back:** the lobby and all project chats restart, each continuing its latest chat with full context.
- **What the app shows:** only **new** messages, because that's how Remote Control works. To see a chat's earlier messages in the app again:
  1. Attach to tmux and go to that window.
  2. Run `/exit`.
  3. Run `claude --resume <id>`, without `--remote-control`.
  4. Run `/remote-control <name>` and accept **Enable Remote Control**.
- **What waits for you:** a long chat that has been idle shows **Resume this conversation?**, and a new folder asks whether you trust it. Both wait in tmux for your answer.
- **Cost:** coming back to a long chat after a break re-reads it in full. Keep chats to one task each, and put lasting project knowledge in `CLAUDE.md`.

## Migrating from `louij2/claude-code`

The folders stay where they are, so sign-in and chat history carry over. History is filed by `/workspace/...`, which doesn't change. Run these on the Unraid server.

1. **Publish the image.** Push this repo to GitHub and let the workflow finish. In GitHub → Packages → `claude-code-unraid`, check the package is **public**, so Unraid can pull it without a login. A stale `docker login ghcr.io` on the server breaks pulls; `docker logout ghcr.io` fixes that.
2. **Stop the old container** in the Docker tab.
3. **Snapshot first** (instant, and your rollback point):
   ```bash
   zfs snapshot supercache/appdata@before-claude-code-unraid
   ```
4. **Hand the folders to the new user:**
   ```bash
   chown -R 99:100 /mnt/supercache/appdata/claude-code/home /mnt/supercache/appdata/claude-code/workspace
   ```
5. **Edit the container** (Docker → claude-code → Edit, Advanced View), matching `unraid/claude-code.xml`:
   - **Repository:** `ghcr.io/frequencylost/claude-code-unraid:latest`
   - **Network Type:** Bridge
   - **Home path:** container path `/home/claude` (was `/root`); host path unchanged
   - **Extra Parameters:** `--hostname=claude-code --memory=12g --cpus=8 --pids-limit=2048 --cap-drop=ALL --security-opt=no-new-privileges`
   - **Add variables:** `REMOTE_CONTROL_NAME=tower`, `AUTOSTART_PROJECTS=all`, `AUTOSTART_EXCLUDE`, `GIT_USER_NAME`, `GIT_USER_EMAIL`
   - Remove any leftover entrypoint override.
6. **Apply.** On first start Claude Code installs into `~/.local`, which takes about a minute. Tower and every project then start.
7. **Check:**
   - `docker exec claude-code id` shows uid 99.
   - `docker exec claude-code claude --version` works.
   - The chats appear in the app.
   - Attach to tmux and answer any **Resume this conversation?** prompts.

**Server SSH key (decision D2):** with bridge networking, the container reaches the server from the Docker network, not `127.0.0.1`. Restrict that key with `from="172.17.0.0/16"` instead.

### Rollback

1. Stop the container.
2. Set it back to `louij2/claude-code:latest`, host networking, Home → `/root`, and the old Extra Parameters (`--memory=2g --cpus=2`, or what you used).
3. Apply. That image runs as root, so file ownership doesn't matter.
4. If anything got damaged, restore it from `/mnt/supercache/appdata/.zfs/snapshot/before-claude-code-unraid/claude-code/`.
