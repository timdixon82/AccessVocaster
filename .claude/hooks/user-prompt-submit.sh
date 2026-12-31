#!/usr/bin/env bash
# user-prompt-submit.sh: appends each of Tim's prompts to the day's
# transcript, one file per day under .claude/transcripts/.

input=$(cat)
prompt=$(printf '%s' "$input" | jq -r '.user_prompt // .prompt // ""' 2>/dev/null)
[ -n "$prompt" ] || exit 0

# Secrets are removed before anything is written. Without the redactor, only a
# marker is written.
# shellcheck source=.claude/hooks/_lib/redact.sh
if . "$(dirname "${BASH_SOURCE[0]}")/_lib/redact.sh" 2>/dev/null; then
  prompt=$(printf '%s' "$prompt" | redact_text)
else
  prompt='[REDACTED: redactor unavailable]'
fi

# Only the owner may read the folder and its files.
umask 077
dir="$CLAUDE_PROJECT_DIR/.claude/transcripts"
mkdir -p "$dir"
chmod 700 "$dir"
file="$dir/$(date '+%Y-%m-%d').md"
[ ! -f "$file" ] || chmod 600 "$file"
[ -f "$file" ] || printf '# Transcript: %s\n\n' "$(date '+%Y-%m-%d')" > "$file"
printf -- '## %s\n\n%s\n\n' "$(date '+%H:%M:%S')" "$prompt" >> "$file"
exit 0
