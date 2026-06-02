#!/usr/bin/env bash
#
# notify-teams.sh — post a rich Adaptive Card to a Microsoft Teams channel via a
# Power Automate "Workflows" webhook ("Post to a channel when a webhook request
# is received").
#
# Works standalone (CLI) and as the engine behind the composite GitHub Action.
# Pure bash + curl + jq. All user data is passed to jq with --arg (never
# interpolated into shell), so titles/messages/logs can contain arbitrary text.
#
# Usage:
#   notify-teams.sh --webhook URL --severity error --title "API down" \
#                   --message "5xx spiking" --log-file app.log \
#                   --fact "Service: checkout" --button "Dashboard|https://..."
#
# Every flag has an env-var equivalent (handy in containers/CI). Flags win over
# env. Run with --dry-run to print the payload instead of POSTing it.

set -euo pipefail

# ---------------------------------------------------------------------------
# Defaults (env vars act as defaults; flags override below)
# ---------------------------------------------------------------------------
WEBHOOK="${TEAMS_WEBHOOK_URL:-}"
SEVERITY="${SEVERITY:-}"
STATUS="${STATUS:-}"
TITLE="${TITLE:-}"
MESSAGE="${MESSAGE:-}"
LOG="${LOG:-}"
LOG_FILE="${LOG_FILE:-}"
LOG_LINES="${LOG_LINES:-20}"      # keep the last N lines of a log
LOG_MAX_CHARS="${LOG_MAX_CHARS:-3000}"  # then hard-cap characters (Teams ~28KB limit)
DRY_RUN="${DRY_RUN:-}"

# Repeatable inputs. FACTS env is newline-separated "Key: Value" lines.
FACTS_ENV="${FACTS:-}"
declare -a EXTRA_FACTS=()
declare -a BUTTONS=()

# GitHub Actions context (set by action.yml; absent for plain CLI use).
GH_REPO="${GH_REPO:-}"
GH_REF_NAME="${GH_REF_NAME:-}"
GH_ACTOR="${GH_ACTOR:-}"
GH_SHA="${GH_SHA:-}"
GH_WORKFLOW="${GH_WORKFLOW:-}"
GH_RUN_ID="${GH_RUN_ID:-}"
GH_SERVER_URL="${GH_SERVER_URL:-https://github.com}"

die() { echo "notify-teams: $*" >&2; exit 1; }

usage() {
  sed -n '3,30p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

# ---------------------------------------------------------------------------
# Parse flags
# ---------------------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    --webhook)    WEBHOOK="$2"; shift 2 ;;
    --severity)   SEVERITY="$2"; shift 2 ;;
    --status)     STATUS="$2"; shift 2 ;;
    --title)      TITLE="$2"; shift 2 ;;
    --message)    MESSAGE="$2"; shift 2 ;;
    --log)        LOG="$2"; shift 2 ;;
    --log-file)   LOG_FILE="$2"; shift 2 ;;
    --log-lines)  LOG_LINES="$2"; shift 2 ;;
    --fact)       EXTRA_FACTS+=("$2"); shift 2 ;;
    --button)     BUTTONS+=("$2"); shift 2 ;;
    --dry-run)    DRY_RUN=1; shift ;;
    -h|--help)    usage 0 ;;
    *)            die "unknown argument: $1 (try --help)" ;;
  esac
done

command -v jq   >/dev/null 2>&1 || die "jq is required but not found"
command -v curl >/dev/null 2>&1 || die "curl is required but not found"

# ---------------------------------------------------------------------------
# Resolve severity. Explicit --severity wins; otherwise map GitHub job.status;
# otherwise default to "info".
# ---------------------------------------------------------------------------
if [ -z "$SEVERITY" ] && [ -n "$STATUS" ]; then
  case "$STATUS" in
    success)   SEVERITY="success" ;;
    failure)   SEVERITY="error" ;;
    cancelled) SEVERITY="warning" ;;
    *)         SEVERITY="info" ;;
  esac
fi
SEVERITY="${SEVERITY:-info}"

case "$SEVERITY" in
  info)    STYLE="accent";    COLOR="default";   EMOJI="🔵"; DEFAULT_TITLE="Notification" ;;
  success) STYLE="good";      COLOR="good";      EMOJI="✅"; DEFAULT_TITLE="Success" ;;
  warning) STYLE="warning";   COLOR="warning";   EMOJI="⚠️"; DEFAULT_TITLE="Warning" ;;
  error)   STYLE="attention"; COLOR="attention"; EMOJI="❌"; DEFAULT_TITLE="Error" ;;
  *)       die "invalid --severity: '$SEVERITY' (use info|success|warning|error)" ;;
esac

[ -n "$WEBHOOK" ] || [ -n "$DRY_RUN" ] || die "missing --webhook (or TEAMS_WEBHOOK_URL); use --dry-run to test"

TITLE="${TITLE:-$DEFAULT_TITLE}"

# ---------------------------------------------------------------------------
# Resolve log snippet: --log text, else --log-file contents. Keep last N lines,
# then cap total characters so we stay well under Teams' payload limit.
# ---------------------------------------------------------------------------
if [ -z "$LOG" ] && [ -n "$LOG_FILE" ]; then
  [ -r "$LOG_FILE" ] || die "cannot read --log-file: $LOG_FILE"
  LOG="$(cat "$LOG_FILE")"
fi
if [ -n "$LOG" ]; then
  LOG="$(printf '%s\n' "$LOG" | tail -n "$LOG_LINES")"
  if [ "${#LOG}" -gt "$LOG_MAX_CHARS" ]; then
    LOG="…(truncated)…
${LOG: -$LOG_MAX_CHARS}"
  fi
fi

# ---------------------------------------------------------------------------
# Build the FactSet. Auto-add GitHub context facts when present, then any
# user-supplied --fact / FACTS lines. Facts are accumulated as a JSON array.
# ---------------------------------------------------------------------------
FACTS_JSON="[]"
add_fact() { # title value
  [ -n "$2" ] || return 0
  FACTS_JSON="$(jq -c --arg t "$1" --arg v "$2" '. + [{title:$t, value:$v}]' <<<"$FACTS_JSON")"
}

if [ -n "$GH_REPO" ]; then
  add_fact "Repository" "$GH_REPO"
  add_fact "Branch"     "$GH_REF_NAME"
  add_fact "Triggered by" "$GH_ACTOR"
  [ -n "$GH_SHA" ] && add_fact "Commit" "${GH_SHA:0:7}"
  add_fact "Workflow"   "$GH_WORKFLOW"
fi

# FACTS env (newline-separated "Key: Value")
if [ -n "$FACTS_ENV" ]; then
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    key="${line%%:*}"; val="${line#*:}"
    # trim one leading space from value
    val="${val# }"
    add_fact "$key" "$val"
  done <<<"$FACTS_ENV"
fi

# --fact flags (repeatable)
for f in "${EXTRA_FACTS[@]:-}"; do
  [ -n "$f" ] || continue
  key="${f%%:*}"; val="${f#*:}"; val="${val# }"
  add_fact "$key" "$val"
done

# ---------------------------------------------------------------------------
# Build the actions (buttons). Auto-add GitHub run/commit links, then --button.
# ---------------------------------------------------------------------------
ACTIONS_JSON="[]"
add_button() { # label url
  [ -n "$1" ] && [ -n "$2" ] || return 0
  case "$2" in https://*|http://*) ;; *) return 0 ;; esac  # only allow web URLs
  ACTIONS_JSON="$(jq -c --arg t "$1" --arg u "$2" \
    '. + [{type:"Action.OpenUrl", title:$t, url:$u}]' <<<"$ACTIONS_JSON")"
}

if [ -n "$GH_REPO" ] && [ -n "$GH_RUN_ID" ]; then
  add_button "View Run" "${GH_SERVER_URL}/${GH_REPO}/actions/runs/${GH_RUN_ID}"
fi
if [ -n "$GH_REPO" ] && [ -n "$GH_SHA" ]; then
  add_button "View Commit" "${GH_SERVER_URL}/${GH_REPO}/commit/${GH_SHA}"
fi
for b in "${BUTTONS[@]:-}"; do
  [ -n "$b" ] || continue
  add_button "${b%%|*}" "${b#*|}"
done

# ---------------------------------------------------------------------------
# Assemble the Adaptive Card body conditionally (message / facts / log), then
# wrap in the Teams message attachment envelope.
# ---------------------------------------------------------------------------
PAYLOAD="$(jq -n \
  --arg header "${EMOJI} ${TITLE}" \
  --arg color "$COLOR" \
  --arg style "$STYLE" \
  --arg message "$MESSAGE" \
  --arg log "$LOG" \
  --argjson facts "$FACTS_JSON" \
  --argjson actions "$ACTIONS_JSON" \
  '
  # Header container (colored by severity)
  ([{
      type: "Container",
      style: $style,
      bleed: true,
      items: [{
        type: "TextBlock",
        text: $header,
        weight: "Bolder",
        size: "Large",
        color: $color,
        wrap: true
      }]
   }]
   # Optional message
   + (if $message != "" then
        [{type:"TextBlock", text:$message, wrap:true}]
      else [] end)
   # Optional facts
   + (if ($facts | length) > 0 then
        [{type:"FactSet", facts:$facts}]
      else [] end)
   # Optional log snippet in a monospace, emphasized (gray) box
   + (if $log != "" then
        [{type:"Container", style:"emphasis", items:[
            {type:"TextBlock", text:$log, fontType:"Monospace",
             wrap:true, isSubtle:true, spacing:"None"}
        ]}]
      else [] end)
  ) as $body
  |
  {
    type: "message",
    attachments: [{
      contentType: "application/vnd.microsoft.card.adaptive",
      contentUrl: null,
      content: (
        {
          "$schema": "http://adaptivecards.io/schemas/adaptive-card.json",
          type: "AdaptiveCard",
          version: "1.5",
          body: $body,
          msteams: {width: "Full"}
        }
        + (if ($actions | length) > 0 then {actions: $actions} else {} end)
      )
    }]
  }
  ')"

# ---------------------------------------------------------------------------
# Output or send
# ---------------------------------------------------------------------------
if [ -n "$DRY_RUN" ]; then
  printf '%s\n' "$PAYLOAD"
  exit 0
fi

# Webhook URL passed via "$WEBHOOK" (a variable, not interpolated into a shell
# string). --fail makes non-2xx a non-zero exit. The Workflows webhook returns
# 202 Accepted and does NOT report downstream flow/render errors.
curl -sS --fail -X POST "$WEBHOOK" \
  -H "Content-Type: application/json" \
  -d "$PAYLOAD"
echo "notify-teams: sent ($SEVERITY)" >&2
