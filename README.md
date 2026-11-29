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
| Secrets kept out of chats | The managed `deny` rules stop Claude's file tools reading `~/.ssh`, `~/.claude/.credentials.json`, the `gh` token and `~/.git-credentials`. This is defence in depth: it covers Claude's Read and Edit tools, not every shell command |
| No extra privileges | `--cap-drop=ALL --security-opt=no-new-privileges --pids-limit=2048` |
| Own network | Bridge networking. Outbound internet and LAN still work, but the container can't reach the server's `127.0.0.1`-only services or listen on the server's ports. Remote Control only connects outwards, so it needs no ports |
| Patched | Weekly full rebuild in GitHub Actions (`no-cache` on the scheduled run) |

**GitHub access (recommended):** use a fine-grained token limited to *selected repositories*, with **Contents: read and write** only. Sign in with `gh auth login` (paste the token), then run `gh auth setup-git`, so git gets the token from `gh` and never stores it as plain text. Don't set `credential.helper store`. With that token the container can't create, delete or reconfigure repos. To publish a new project:
1. Create the empty repo on github.com.
2. Tick it under the token's repository access.
3. Push.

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
- **New project:** ask the lobby chat in plain words, such as "Create a new project called plex-tools" or "Make a project for my seadex-scout repo". It runs `claude-new-project`, which creates or clones the folder, marks it trusted if it's yours, and starts its chat. You can also run it yourself: `ssh unraid docker exec claude-code claude-new-project <name> [git-url]`.
- **Restart project chats by hand:** `ssh unraid docker exec claude-code claude-projects`. Projects already running are skipped.
- **Settings:** the variables `AUTOSTART_PROJECTS` (`all`, `none` or a list), `AUTOSTART_EXCLUDE`, `REMOTE_CONTROL_NAME`, `GIT_USER_NAME` and `GIT_USER_EMAIL` are in the Unraid template.

## Folder trust

Claude asks **"Do you trust this folder?"** once for each git repository. That includes each project in `/workspace`: trust carries down to subfolders, but not into separate repositories. Trust lets a repo's own `.claude/` settings, such as allow rules, extra directories and some MCP setup, take effect. That's how a repo you didn't write could grant itself more access.

`claude-new-project` answers that question in advance **only for code that's yours**:

| Request | Trusted automatically? |
|---|---|
| `claude-new-project plex-tools` (new, empty) | Yes |
| `claude-new-project x https://github.com/frequencylost/x` | Yes, because it matches `TRUSTED_REPO_PREFIXES` |
| `claude-new-project y https://github.com/someone-else/y` | **No.** Answer the question in tmux |

It records trust where Claude itself does: `projects["/workspace/<name>"].hasTrustDialogAccepted` in `~/.claude.json`, written atomically. The Claude Code docs describe this key as the manual way to trust a folder. There's no official setting to pre-approve trust, so treat this as a narrow workaround. If a running chat ever drops the entry, the worst case is that the question appears again.

Trust isn't the only safeguard: the docs note a repo's hooks can run with only parent trust. Only auto-trust code you own.

## Adding software

| Need | How | Image rebuild? |
|---|---|---|
| A project's npm packages | `npm install` in the project | No |
| npm command-line tools | `npm install -g <pkg>`, which lands in `~/.npm-global` | No |
| Python packages | a virtual environment per project, or `pipx install <pkg>` | No |
| Single-file binaries | put them in `~/.local/bin` | No |
| Go | already in `~/.local/go`. Go downloads the version a project's `go.mod` asks for by itself. Debian's own Go package is far too old | No |
| System packages (`apt`) | add a line to the `Dockerfile`, push, wait for the build, then **Apply Update** in Unraid | Yes, a few minutes |

To try an apt package first, without rebuilding, run as root from the server: `ssh unraid docker exec -u 0 claude-code apt-get install -y <pkg>`. It's gone after the next image update.

## Which chat each project reopens

After a restart, `claude-projects` picks each project's chat with the **most recent real message**. It doesn't go by the most recently touched file, because reconnect status lines also touch files.

- **That message is less than `STALE_DAYS` old (default 7):** it reopens that exact chat with `claude --resume <id> --remote-control <name>`. A chat that already had Remote Control reattaches to its existing app entry, history included.
- **The message is older, or there's no chat:** it starts a **fresh chat**. That avoids the terminal-only **"Resume this conversation?"** question, and the cost of re-reading a long, idle chat. The old chat stays saved; reopen it with `/resume` in that project's tmux window.

To preview the choices without starting anything: `docker exec -e CLAUDE_PROJECTS_DRY_RUN=1 claude-code claude-projects`.

That question also seems to depend on a chat's size, so a very large chat idle for a few days can still ask. If that happens, lower `STALE_DAYS`, or `/compact` big chats.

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
3. **Snapshot first** (instant, and your rollback point). On Unraid, each app's appdata folder is often its own ZFS dataset, and a snapshot of `appdata` does **not** include child datasets. So find the dataset that actually holds the folder, and snapshot that one:
   ```bash
   zfs list -H -o name /mnt/supercache/appdata/claude-code      # e.g. supercache/appdata/claude-code
   zfs snapshot supercache/appdata/claude-code@before-claude-code-unraid
   ls /mnt/supercache/appdata/claude-code/.zfs/snapshot/before-claude-code-unraid   # should list home and workspace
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
4. If anything got damaged, restore it from `/mnt/supercache/appdata/claude-code/.zfs/snapshot/before-claude-code-unraid/`, or roll the whole dataset back with `zfs rollback supercache/appdata/claude-code@before-claude-code-unraid`.

## Verified behaviour

Checked on Unraid 7.3 on 2026-11-28:
- **The bypass lock holds.** Both `--dangerously-skip-permissions` and `--permission-mode bypassPermissions` start in `default` mode. Check with `claude -p "hi" --output-format stream-json --verbose`, whose first line shows `permissionMode`.
- **The deny rules hold.** Claude's Read tool is refused on `~/.claude/.credentials.json`.
- **Clean stop:** `docker stop` takes about 1s with exit code 0, and a restart brings back the lobby and every project chat without reinstalling Claude Code.
