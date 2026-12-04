# lh2-profiler: Claude Code skill

Makes the LH2 data report card with Claude Code. It runs LH2's open-source [codebase profiler](https://github.com/lh2-tech/codebase-profiler) on your computer. The profiler reads your repositories from GitHub, GitLab or Bitbucket with your own read-only token and writes a zip of measurements, which you upload in LH2 Data Partners. No source code goes into the zip.

## Install

**Easiest:** in the Claude app's **Code** tab, paste:

> Install the LH2 profiler skill from https://github.com/shameerkhan005-dev/lh2-profiler-skill and use it to make our LH2 report card

**Claude Code, when asked to install this skill:**
1. Run `git clone https://github.com/shameerkhan005-dev/lh2-profiler-skill ~/.claude/skills/lh2-profiler`.
2. If that folder already exists, run `git -C ~/.claude/skills/lh2-profiler pull` instead.
3. Read `~/.claude/skills/lh2-profiler/SKILL.md` and follow it from step 1.

**By hand:**

Download `lh2-profiler.zip` from the [latest release](../../releases/latest), then in Terminal:

```bash
mkdir -p ~/.claude/skills && unzip ~/Downloads/lh2-profiler.zip -d ~/.claude/skills/
claude
```

Then ask Claude:

> Use the lh2-profiler skill to make our LH2 report card

## What it does

- **Setup.** Installs the profiler, its Python packages, scc 3.7.0 and the code grammars into `~/.lh2-profiler`. It updates to the latest profiler before every run.
- **Your token.** Opens a local file for your read-only token. The token never goes into the chat, and Claude never reads the file.
- **The run.** Profiles your repositories with the same limits as the Docker route, then checks the zip.
- **Failed repositories.** If some fail, `profile.sh retry` measures just those again into the same zip.

You need Claude Code, git, Python 3.10+, and macOS or Linux (on Windows, use WSL or the Docker route).

| Host | Token | Permissions |
|---|---|---|
| GitHub | Classic personal access token | `repo`, `read:org` |
| GitLab | Classic personal access token | `read_api`, `read_repository`, Reporter role or higher |
| Bitbucket Cloud | Scoped API token + Atlassian email | `read:repository:bitbucket`, `read:pullrequest:bitbucket` |

## Files

- `SKILL.md`: the instructions Claude follows.
- `scripts/setup.sh`: one-time setup, and the update before each run.
- `scripts/token.sh`: opens and checks the token file.
- `scripts/profile.sh`: runs the profiler, and handles `retry` and `resume`.
- `scripts/check_zip.py`: checks the zip before upload.
