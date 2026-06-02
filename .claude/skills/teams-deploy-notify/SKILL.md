---
name: teams-deploy-notify
description: Wire the jasonpjohnson/teams-deploy-notify GitHub Action into a repo's deploy workflow and create the Teams webhook secret with gh. Use when the user wants Microsoft Teams notifications when a project deploys (or fails).
---

# Teams deploy notifications

Adds a Microsoft Teams notification step to a repository's deploy workflow and
creates the GitHub Actions secret it depends on. Run this from inside the target
repository.

The action posts a rich Adaptive Card (color-coded by severity, with facts, an
optional log snippet, and link buttons) to a Teams channel via a **Power
Automate "Workflows" webhook** (the supported replacement for the retired
Office 365 connectors).

This skill is idempotent — re-running it on a repo that's already set up is safe
and just reports "already wired up."

> This skill ships **without** a stored webhook URL (it's a secret). It will ask
> for the webhook the first time, or read one you place in `webhook-url.txt`
> next to this file. Never commit that file.

## Steps

### 1. Verify the repo
Confirm the current directory is a git repo with a GitHub remote:

```sh
gh repo view --json nameWithOwner -q .nameWithOwner
```

If that fails, stop and tell the user (not a git repo, no GitHub remote, or
`gh` is not authenticated — in the last case tell them to run `gh auth login`).

### 2. Find the deploy workflow
List the workflow files in `.github/workflows/` (`*.yml` and `*.yaml`). Choose
the one that performs deployment:
- Prefer a filename containing `deploy` or `cd`.
- Otherwise pick the workflow whose job clearly deploys (pushes/builds to a
  host, Cloud Run, a server, etc.).

If there are multiple plausible candidates, ask the user which workflow file to
use. Do not guess.

### 3. Add the Notify Teams step
If the chosen workflow already contains `jasonpjohnson/teams-deploy-notify`,
skip this step and report that it's already wired up.

Otherwise append this step as the **last step** of the deploy job, using the
Edit tool. Match the indentation of the existing steps in that file (the snippet
below uses the conventional 6-space step indent):

```yaml
      - name: Notify Teams
        if: always()
        uses: jasonpjohnson/teams-deploy-notify@v1
        with:
          webhook-url: ${{ secrets.TEAMS_WEBHOOK_DEPLOYS }}
          status: ${{ job.status }}
```

`if: always()` makes it report on both success and failure. It must be the last
step so `job.status` reflects the real outcome of the deploy.

Optional richer variants the user may want (mention if relevant):
- `severity:` `info|success|warning|error` to force a color instead of `status`.
- `title:` / `message:` for custom text.
- `facts:` (multiline `Key: Value`) and `buttons:` (multiline `Label|https://url`).
- `log:` to show a log/code snippet in a monospace box.
- Route failures to a different channel via a second secret
  (e.g. `TEAMS_WEBHOOK_ERRORS`) on an `if: failure()` step.

### 4. Create the GitHub secret
Each Teams channel is its own Workflow webhook and its own secret. The default
secret name is `TEAMS_WEBHOOK_DEPLOYS`. Check whether it already exists, then set
it (setting it also overwrites an existing value, which is fine):

```sh
gh secret list
gh secret set TEAMS_WEBHOOK_DEPLOYS --body "<webhook-url>"
```

For the webhook URL: if a `webhook-url.txt` file sits next to this SKILL.md, use
its contents. Otherwise ask the user for the Teams Workflow webhook URL. To
create one: in Teams, the channel's ••• menu → **Workflows** → template
**"Post to a channel when a webhook request is received"** → copy the URL.

### 5. Report
State which workflow file was edited (or that it already had the step) and
whether the secret was created or updated. Committing and pushing the workflow
change is left to the user — remind them it must be committed and pushed before
the notification takes effect.

Note: the Workflows webhook returns `202 Accepted` before the card renders and
does not report downstream errors, so the only true confirmation is seeing the
card in the channel.

## Installing this skill globally (optional)

To make this skill available in every project, copy this directory to your user
skills folder, then add your webhook so it's used automatically:

```sh
cp -r .claude/skills/teams-deploy-notify ~/.claude/skills/
printf '%s' '<your-webhook-url>' > ~/.claude/skills/teams-deploy-notify/webhook-url.txt
```
