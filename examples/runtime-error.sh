#!/usr/bin/env bash
#
# Example: post a runtime error to a Teams channel from a running app, cron job,
# or server — no GitHub Actions involved. Just bash + curl + jq.
#
# Set TEAMS_WEBHOOK_URL to the webhook of your "errors" channel's Workflow.

set -euo pipefail
export TEAMS_WEBHOOK_URL="${TEAMS_WEBHOOK_ERRORS:?set TEAMS_WEBHOOK_ERRORS to your Teams Workflow webhook URL}"

# Wherever notify-teams.sh lives (adjust path as needed):
NOTIFY="$(dirname "$0")/../scripts/notify-teams.sh"

# Pretend a job failed; capture its tail of logs.
LOGFILE="/var/log/myapp/worker.log"

"$NOTIFY" \
  --severity error \
  --title "Nightly ETL failed" \
  --message "The 02:00 ETL run exited non-zero on host $(hostname)." \
  --log-file "$LOGFILE" \
  --log-lines 25 \
  --fact "Job: nightly-etl" \
  --fact "Host: $(hostname)" \
  --fact "Exit code: 1" \
  --button "Logs|https://logs.example.com/myapp"

# Trapping failures in your own scripts:
#   run_the_job || "$NOTIFY" --severity error --title "Job crashed" \
#     --message "run_the_job returned $?" --log "$(tail -n 20 "$LOGFILE")"
