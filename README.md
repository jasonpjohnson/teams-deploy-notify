# Teams Notify

Send **rich** developer notifications — deploys, errors, alerts — to a Microsoft
Teams channel. Adaptive Cards with a color-coded header, key/value facts, a
monospace log/code snippet, and link buttons. No dependencies, no Node runtime —
just `curl` + `jq`.

Works two ways from one script:

- **GitHub Action** — drop it into any workflow (deploys, CI failures).
- **Standalone CLI** — `scripts/notify-teams.sh` posts from a running app, cron
  job, or server.

> [!IMPORTANT]
> Microsoft **retired the old Office 365 "Incoming Webhook" connectors**. This
> action uses the current, supported path: a **Power Automate "Workflows"
> webhook**. If you still have an old `*.webhook.office.com` connector URL, it
> will stop working — follow the setup below to create a Workflow webhook.

## Quick start (GitHub Action)

```yaml
- name: Notify Teams
  if: always()
  uses: jasonpjohnson/teams-deploy-notify@v1
  with:
    webhook-url: ${{ secrets.TEAMS_WEBHOOK_DEPLOYS }}
    status: ${{ job.status }}
```

Success → green card, failure → red, cancelled → yellow.

## Setup

### 1. Create a Workflow webhook for the channel

1. In Teams, go to the channel you want (e.g. **Operations → Ops Engine**).
2. Click the **•••** next to the channel name → **Workflows**.
3. Pick the template **"Post to a channel when a webhook request is received."**
4. Confirm the team/channel, click through, and **copy the webhook URL**.

Each channel needs its own Workflow webhook. For routing different event types
to different channels, create one per channel (e.g. a deploys channel and an
errors channel) and use a separate secret for each.

### 2. Add the secret(s) in GitHub

**Settings → Secrets and variables → Actions → New repository secret**

- `TEAMS_WEBHOOK_DEPLOYS` → the deploys channel webhook
- `TEAMS_WEBHOOK_ERRORS` → the errors channel webhook (optional)

Set them at the **repo** or **org** level. (You can name secrets anything; the
examples use these.)

### 3. Use it

See [`examples/deploy.yml`](examples/deploy.yml) for a full workflow.

## Inputs (GitHub Action)

| Input | Required | Default | Description |
|-------|----------|---------|-------------|
| `webhook-url` | Yes | — | Teams Workflow webhook URL |
| `status` | No | — | Pass `${{ job.status }}`. Maps to severity (see below) |
| `severity` | No | `info` | `info` \| `success` \| `warning` \| `error`. Overrides `status` |
| `title` | No | per-severity | Notification title |
| `message` | No | — | Body text |
| `log` | No | — | Log/code snippet, shown in a monospace box (truncated) |
| `log-lines` | No | `20` | Trailing lines of the log to keep |
| `facts` | No | — | Extra rows, one per line: `Key: Value` |
| `buttons` | No | — | Extra link buttons, one per line: `Label\|https://url` |

### Severity

| `severity` | Header color | Emoji | When `status` is… |
|------------|--------------|-------|-------------------|
| `info`     | blue/accent  | 🔵    | (default)         |
| `success`  | green        | ✅    | `success`         |
| `warning`  | amber        | ⚠️    | `cancelled`       |
| `error`    | red          | ❌    | `failure`         |

When run inside GitHub Actions, the card auto-adds Repository / Branch /
Triggered by / Commit / Workflow facts and **View Run** / **View Commit**
buttons from the workflow context.

## Examples

### Deploy with extra facts

```yaml
- name: Notify Teams
  if: always()
  uses: jasonpjohnson/teams-deploy-notify@v1
  with:
    webhook-url: ${{ secrets.TEAMS_WEBHOOK_DEPLOYS }}
    status: ${{ job.status }}
    title: 'Production deploy'
    message: 'API server deployed to the prod cluster.'
    facts: |
      Environment: production
      Region: us-east-1
```

### Post a log snippet on failure

```yaml
- name: Capture logs
  if: failure()
  run: tail -n 30 build.log > snippet.txt

- name: Notify Teams (failure)
  if: failure()
  uses: jasonpjohnson/teams-deploy-notify@v1
  with:
    webhook-url: ${{ secrets.TEAMS_WEBHOOK_ERRORS }}
    severity: error
    title: 'Build failed'
    message: 'See the last lines of the build log:'
    log: ${{ ... your snippet ... }}   # or pass via the CLI's --log-file
```

## Standalone CLI

`scripts/notify-teams.sh` is fully usable outside GitHub. Every flag has an
env-var equivalent (handy in containers).

```bash
export TEAMS_WEBHOOK_URL="https://prod-XX.westus.logic.azure.com/workflows/..."

./scripts/notify-teams.sh \
  --severity error \
  --title "Nightly ETL failed" \
  --message "The 02:00 run exited non-zero." \
  --log-file /var/log/myapp/worker.log \
  --log-lines 25 \
  --fact "Job: nightly-etl" \
  --fact "Host: $(hostname)" \
  --button "Logs|https://logs.example.com/myapp"
```

Test without sending — print the payload instead:

```bash
./scripts/notify-teams.sh --dry-run --severity success --title "Hello" | jq .
```

| Flag | Env var | Description |
|------|---------|-------------|
| `--webhook` | `TEAMS_WEBHOOK_URL` | Workflow webhook URL (required unless `--dry-run`) |
| `--severity` | `SEVERITY` | `info\|success\|warning\|error` |
| `--status` | `STATUS` | GitHub `job.status`; maps to severity |
| `--title` | `TITLE` | Title |
| `--message` | `MESSAGE` | Body text |
| `--log` | `LOG` | Snippet text |
| `--log-file` | `LOG_FILE` | Read snippet from a file |
| `--log-lines` | `LOG_LINES` | Trailing lines to keep (default 20) |
| `--fact "K: V"` | `FACTS` | Fact row (repeatable; env is newline-separated) |
| `--button "L\|url"` | — | Link button (repeatable) |
| `--dry-run` | `DRY_RUN` | Print payload, don't POST |

See [`examples/runtime-error.sh`](examples/runtime-error.sh).

## Limits & notes

- **202 Accepted ≠ delivered.** The Workflows webhook responds `202` as soon as
  it accepts the request and does **not** report downstream rendering errors. A
  successful POST means "accepted," not necessarily "displayed."
- **Payload size.** Teams caps messages around 28 KB. Log snippets are trimmed
  to the last `log-lines` lines and then capped (~3000 chars) to stay safe.
- **Log rendering.** Snippets use a monospace `TextBlock` in a gray box, which
  renders consistently across Teams clients. (Adaptive Cards 1.5 `CodeBlock`
  support is still inconsistent in Teams.)
- **Buttons** must be `http(s)` URLs; other schemes are dropped.

## Requirements

- `curl` and `jq` (both pre-installed on GitHub-hosted runners:
  `ubuntu-latest`, `macos-latest`, `windows-latest`).

## License

MIT
