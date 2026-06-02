# CLAUDE.md

Guidance for Claude (and other agents) working in or with this repository.

## What this is

`teams-deploy-notify` is a zero-dependency notifier that posts **rich Adaptive
Card** notifications (deploys, errors, alerts) to a Microsoft Teams channel. It
ships two interchangeable surfaces backed by **one script**:

- **GitHub Action** (`action.yml`) — a composite action for CI/CD workflows.
- **Standalone CLI** (`scripts/notify-teams.sh`) — for apps, cron jobs, servers.

`action.yml` is a thin wrapper: it maps inputs + `github.*` context into env
vars and runs `scripts/notify-teams.sh`. **All real logic lives in the script.**
If you change behavior, change the script; only touch `action.yml` for new
inputs or context plumbing.

## Critical platform fact

Microsoft **retired the legacy Office 365 "Incoming Webhook" connectors**. This
project targets the current supported path: a **Power Automate "Workflows"
webhook** (Teams channel → ••• → Workflows → "Post to a channel when a webhook
request is received"). The payload is an **Adaptive Card** inside a `message`
attachment envelope — NOT a Discord-style `embeds` array, and NOT the old
`MessageCard` connector format. Do not "simplify" the payload back to either.

## How to use it in another project (wire up the Action)

There is a Claude skill, **`teams-deploy-notify`**, that automates this. Prefer
it. Manually, the steps are:

1. Add the secret(s). Each Teams channel = its own Workflow webhook = its own
   secret. Convention: `TEAMS_WEBHOOK_DEPLOYS`, `TEAMS_WEBHOOK_ERRORS`, etc.
   ```sh
   gh secret set TEAMS_WEBHOOK_DEPLOYS --body "<workflow-webhook-url>"
   ```
2. Add this as the **last** step of the deploy job (so `job.status` is accurate):
   ```yaml
   - name: Notify Teams
     if: always()
     uses: jasonpjohnson/teams-deploy-notify@v1
     with:
       webhook-url: ${{ secrets.TEAMS_WEBHOOK_DEPLOYS }}
       status: ${{ job.status }}
   ```
3. Commit + push — the notification only takes effect once the workflow change
   is on the default branch (or the branch that runs the deploy).

## Inputs / flags

Action inputs and CLI flags map 1:1 (see `README.md` for the full tables). Key
ones: `severity` (info|success|warning|error), `status` (job.status → severity),
`title`, `message`, `log`/`--log-file`, `facts` (newline `Key: Value`),
`buttons`/`--button "Label|url"`. In CI the card auto-adds repo/branch/commit/
actor/workflow facts and View Run / View Commit buttons.

## Testing without a webhook

`scripts/notify-teams.sh --dry-run ...` prints the exact JSON payload instead of
POSTing. Pipe through `jq .` to inspect. This is the right way to verify card
changes — do this before sending anything live.

```sh
./scripts/notify-teams.sh --dry-run --severity error --title "x" --log "boom" | jq .
```

## Conventions & invariants (don't break these)

- **Security:** user-supplied text (title/message/log/facts) is ALWAYS passed to
  `jq --arg`, never interpolated into shell or jq program text. Keep it that way
  — it's what makes arbitrary log content / quotes / `$()` safe.
- **Severity enum** is validated before use; only `info|success|warning|error`.
- **Log size:** trimmed to the last `--log-lines` (default 20) then capped
  (~3000 chars) to stay under Teams' ~28 KB message limit. Don't remove the cap.
- **Webhook is a secret.** Never commit a real webhook URL. The placeholder in
  `README.md` is fake. CI passes it via `secrets.*`; the CLI via env/flag.
- **202 ≠ rendered.** The Workflows webhook returns `202 Accepted` before the
  card renders and reports no downstream errors. A 2xx means "accepted," not
  "displayed." Verify visually in the channel when it matters.

## Releasing

Consumers pin `@v1`. After a backward-compatible change, move the `v1` tag:
```sh
git tag -f v1 && git push -f origin v1
```
For breaking changes, cut `v2` and update docs/examples.

## File map

- `scripts/notify-teams.sh` — the engine + CLI (all logic).
- `action.yml` — composite Action wrapper.
- `examples/deploy.yml` — Actions usage (deploy preset + channel routing).
- `examples/runtime-error.sh` — standalone CLI usage.
- `README.md` — human-facing docs.
