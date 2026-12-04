---
name: lh2-profiler
description: Profile a company's code repositories on GitHub, GitLab or Bitbucket for LH2 Data Partners, and make the report-card zip (raw-extract-<org>-<time>.zip) the company uploads in the LH2 Data Partners app. Use when the user asks to profile their repositories for LH2, make or redo their LH2 report card, or run the LH2 codebase profiler. It runs on the user's computer with their own read-only token; nothing is uploaded.
---

# LH2 profiler

This skill runs LH2's open-source codebase profiler (https://github.com/lh2-tech/codebase-profiler, pinned to one commit) on the user's computer, without Docker. It reads the repositories straight from GitHub, GitLab or Bitbucket with the user's read-only token. It clones each one, measures it, deletes the clone, and writes the same zip the Docker route makes:
- `summary.csv`, `summary.xlsx`, `manifest.json`, `job.json`, `repos.json`;
- `duplicates.csv` and `INTEGRITY.json`;
- `api/`, `git/` and `logs/`.

The zip holds measurements, commit and pull-request metadata, and file paths. It never holds source code.

## Rules

- **The token is the user's.** Never ask them to paste it into the chat. Never read, print or copy the tokens file. `token.sh open` opens it for the user to fill in, and `token.sh check` tests it without showing it. If a token appears in the chat anyway, tell the user to delete it on their Git host and make a new one.
- Never open, read, summarise or print the code being profiled. Only run the scripts below.
- Never upload the zip or send it anywhere. The user uploads it in the LH2 Data Partners app.
- Never use the profiler's `--llm` option. It sends code excerpts to OpenAI.

## Steps

1. **Explain in two sentences** what will happen. The profiler reads your repositories from your Git host with a read-only token, on this computer. It measures size, languages, history, contributors and merged pull requests, and writes a zip of those numbers to upload in the app, with no source code.

2. **Ask where the code is:**
   - which host: GitHub, GitLab or Bitbucket Cloud;
   - the organisation, group or workspace name (or self-managed host, if any);
   - all of its repositories, or only some (`owner/name`).

   If the code is somewhere else (Perforce, Subversion, Mercurial, Plastic, or only on this computer), point them to the Docker route in the app.

3. **Set up, once per computer:**

   ```bash
   bash ~/.claude/skills/lh2-profiler/scripts/setup.sh
   ```

   It needs `git` and Python 3.10 or newer, and installs the rest into `~/.lh2-profiler`. It ends with `READY` or a clear error.
   - If Python is missing or too old: on macOS use python.org or `brew install python@3.12`; on Ubuntu, `sudo apt install python3.12 python3.12-venv`.
   - On Windows, use WSL or the Docker route.

4. **Get a read-only key**, in one click. Run this with the user's host (`github`, `gitlab` or `bitbucket`):

   ```bash
   bash ~/.claude/skills/lh2-profiler/scripts/token.sh open github
   ```

   It opens two things: the host's "new key" page in the browser (GitHub and GitLab arrive with the name and the right permissions already ticked), and the key file in a text editor. Walk the user through it one step at a time, in plain words:
   1. Log in to GitHub, with an account that belongs to the company's organisation (otherwise the organisation won't be visible).
   2. If GitHub emails a code, open that email and type the code on the page.
   3. Review the page: the note says *LH2 profiler*, and **repo** and **read:org** are ticked. Leave them. Choose how long the key lasts, e.g. 30 days.
   4. Scroll to the bottom and click **Generate token** (GitLab: **Create token**).
   5. Copy the key. It starts with `ghp_`, and GitHub shows it only once.
   6. Paste it right after `github=` in the file that opened, then save and close the file, and say *done*.

   On Bitbucket the page can't be pre-filled. Tell them to choose **Create API token with scopes → Bitbucket**, tick `read:repository:bitbucket` and `read:pullrequest:bitbucket`, and also put their Atlassian email after `bitbucket_email=`.

   Wait until they say it's done, then check it:

   ```bash
   bash ~/.claude/skills/lh2-profiler/scripts/token.sh check github
   ```

   If the check fails, say why in plain words and run `token.sh open github` again.

5. **Run the profiler**, in the background. Large organisations take a long time.

   ```bash
   bash ~/.claude/skills/lh2-profiler/scripts/profile.sh github --org YourCompany
   bash ~/.claude/skills/lh2-profiler/scripts/profile.sh github --org YourCompany --repo YourCompany/api --repo YourCompany/web
   bash ~/.claude/skills/lh2-profiler/scripts/profile.sh gitlab --group your-group
   bash ~/.claude/skills/lh2-profiler/scripts/profile.sh bitbucket --workspace your-workspace
   ```

   For self-managed GitHub or GitLab, set `GITHUB_HOST` or `GITLAB_HOST` first. `--all-accessible` profiles every repository the token can reach. While it runs, report progress from the lines it prints (`Found N repositories`, `OK <repo>`, `FAIL <repo>`).

6. **Report the result.** `profile.sh` ends by checking the zip. Tell the user:
   - where the zip is (`~/LH2-report-card/`);
   - how many repositories were measured and how many failed, with the reason given for each failure;
   - that the next step is to upload the zip as it is on the **Generate your data report card** page of the LH2 Data Partners app.

   Offer to show it in Finder: `open -R <zip>` on macOS.

## Big organisations and failed repositories

A large run can lose a few repositories without stopping:
- A slow clone is tried 3 times, then once more with a 20-minute limit.
- Timeouts, network errors and rate limits are retried once more at the end of the run.
- `profile.sh` gives big repositories the same limits as the Docker route (1 hour per git history step).
- Anything still failing is recorded in the zip with its reason, and `check_zip.py` ends with `PARTIAL` instead of `READY`.

When the result is `PARTIAL`:

1. Read the reason printed for each failed repository and tell the user in plain words.
   - Timeouts, network, rate limits: nothing to fix. A rate limit needs an hour's wait first.
   - Token can't read it: give the token access, e.g. add `read:org`, or Reporter role on GitLab.
   - Not found: the repository was renamed or deleted. If it's gone, leave it out.
   - Disk full: free some space.
2. Re-measure only the failed repositories into the same zip:

   ```bash
   bash ~/.claude/skills/lh2-profiler/scripts/profile.sh retry          # timeouts, network, rate limits
   bash ~/.claude/skills/lh2-profiler/scripts/profile.sh retry --all    # every failed repository
   ```

   It picks the newest run in `~/LH2-report-card/`, or pass the run folder or zip. Repositories already measured are kept, and the zip is rewritten.
3. If the run was interrupted (laptop asleep, terminal closed), carry it on with `profile.sh resume` instead of starting again.
4. If a repository can't be fixed, the user can still upload the zip. The app keeps what it has, and a newer zip can be uploaded later.

## If something fails before the zip

- **`HTTP 401` / `Bad credentials`:** the token is wrong or expired. Make a new one (step 4).
- **`HTTP 403` or 404 on the organisation:** the token can't see it. GitHub needs `read:org`, and the user must be a member. GitLab needs Reporter or higher.
- **`setup.sh` can't download something:** setup needs internet access.
- **Anything else:** send the user to partners@lh2.ai with `logs/extract.log` from the run folder.
