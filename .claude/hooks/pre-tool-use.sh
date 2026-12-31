#!/usr/bin/env bash
# pre-tool-use.sh: the team's safety gate.
#
# Runs before Bash, GitHub MCP tool calls, and merge, delete, file-write and ref
# update tools from other connectors. It is not a sandbox. It does four things:
#   1. Hard-denies any action on the CLAUDE.md deny-list. Never overridable.
#   2. Forces a prompt for a pull request merge, or a push that may reach main.
#   3. Allows an action pre-approved in the current work folder's brief.md,
#      under the "Approved GitHub actions" heading.
#   4. Otherwise stays silent, so Claude Code's normal permission rules apply.
#
# The deny patterns below are anchored to command syntax (verbs and flags),
# not bare words. See docs/decisions/004-safety-hook-matching.md.

input=$(cat)
tool_name=$(printf '%s' "$input" | jq -r '.tool_name // ""' 2>/dev/null)

# Which connector tools merge, delete, write a file or update a ref. Without this
# library, a connector call that reaches the hook asks.
lib_missing=""
# shellcheck source=.claude/hooks/_lib/connector_tools.sh
. "$(dirname "${BASH_SOURCE[0]}")/_lib/connector_tools.sh" 2>/dev/null || lib_missing=1

# A GitHub connector is any MCP server with "github" in its name (plugin, claude.ai
# and other forms, work folder 074). The deny-list sees its tools as mcp__github__<tool>.
# Pre-approval still uses the real name, so it stays limited to mcp__github__.
# shortcut: a GitHub server registered without "github" in its name is not seen;
# add its name here if one is ever connected.
deny_name="$tool_name"
lower_name=$(printf '%s' "$tool_name" | tr '[:upper:]' '[:lower:]')
case "$lower_name" in
  mcp__*__*) case "${lower_name%__*}" in *github*) deny_name="mcp__github__${lower_name##*__}" ;; esac ;;
esac

# Only gate Bash, GitHub MCP tools and connector merge, delete, file-write and ref
# update tools. The rest falls through.
case "$deny_name" in
  Bash|mcp__github*) : ;;
  *) [ -n "$lib_missing" ] || is_mcp_merge || is_mcp_delete || is_mcp_file_write || is_mcp_ref_update || exit 0 ;;
esac

if [ "$tool_name" = "Bash" ]; then
  action=$(printf '%s' "$input" | jq -r '.tool_input.command // ""' 2>/dev/null)
else
  action="$deny_name $(printf '%s' "$input" | jq -rc '.tool_input // {}' 2>/dev/null)"
fi

decision() {  # $1 = allow, ask or deny, $2 = reason
  jq -nc --arg d "$1" --arg r "$2" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}'
  exit 0
}

# 1. The hard deny-list. These actions are never permitted.
#
# Before searching, build scan_text: a copy of the command with the content
# of quoted spans removed (so deny-list words inside commit messages and other
# arguments do not trigger false denials). Command verbs and flags are never
# quoted, so they survive the strip.
#
# For MCP tools, do not strip. Instead build scan_text from the tool name
# and the JSON keys only (not values), so a deny-list word inside a PR body
# or branch-name value does not trigger a false denial.

if [ "$tool_name" = "Bash" ]; then
  # Remove single-quoted spans ('...'), then double-quoted spans ("...").
  #
  # Python handles both cases robustly, via the _HOOK_ACTION environment
  # variable (avoids stdin contention with the pipe):
  #
  # 1. Single-quoted spans: 'content' — matched by a simple [^']* pattern.
  #    Single-quoted strings in shell cannot contain escaped single quotes,
  #    so no backslash handling is needed.
  #
  # 2. Double-quoted spans: "content" — the content may contain backslash-
  #    escaped double quotes (\") that must not be treated as span boundaries.
  #    The pattern (?:[^"\\]|\\.)* consumes either a non-quote non-backslash
  #    character, or a backslash followed by any character (including \"),
  #    so embedded \" sequences are absorbed into the span rather than
  #    closing it prematurely.
  #
  # 3. re.DOTALL makes . match newlines, so the pattern works correctly on
  #    multiline -m "..." commit messages in one pass, without needing the
  #    earlier tr newline trick.
  #
  # Command verbs and flags are never inside quoted spans, so they survive
  # the strip and remain visible to the deny-list grep.
  scan_text=$(_HOOK_ACTION="$action" python3 -c "
import sys, re, os
t = os.environ['_HOOK_ACTION']
t = re.sub(r\"'[^']*'\", ' ', t)
t = re.sub(r'\"(?:[^\"\\\\]|\\\\.)*\"', ' ', t, flags=re.DOTALL)
sys.stdout.write(t)
")
  # Work folder 075: apostrophes can pair up across the text above and hide what
  # is between them. So also scan each command as the shell would read it, and,
  # with a heredoc present, each line on its own.
  scan_text="$scan_text
$(_HOOK_MODE=lines _HOOK_ACTION="$action" \
    python3 "$(dirname "${BASH_SOURCE[0]}")/_lib/command_gate.py" 2>/dev/null)"
else
  # MCP path: tool name + JSON keys from .tool_input (not values).
  mcp_keys=$(printf '%s' "$input" \
    | jq -r '.tool_input | paths | join(".")' 2>/dev/null)
  if [ $? -ne 0 ] || [ -z "$mcp_keys" ]; then
    # Fail safe: if key extraction fails, scan the full action.
    scan_text="$action"
  else
    scan_text="$deny_name $mcp_keys"
  fi
fi

# Deny-list patterns, anchored to syntax.
# Force-push: --force, --force-with-lease, and the short -f flag (with or without
# other arguments between 'push' and '-f').
denylist='force.?push|push [^|]*--force|push [^|]*-f( |$)|push [^|]*--force-with-lease|push [^|]* \+[^ ]*'
# History rewrite
denylist="$denylist"'|filter-branch|filter-repo|reset [^|]*--hard|(^| )rebase( |$)'
# Branch removal.
# The ' :[^ /]' alternative (space before colon) catches the delete-by-empty-refspec
# syntax 'push origin :branch-name' without catching 'push origin HEAD:main', where
# the colon is not preceded by a space.
denylist="$denylist"'|branch [^|]*-[dD]( |$)|branch [^|]*--delete|push [^|]*--delete|push [^|]*-[dD]( |$)|push [^|]* :[^ /]|mcp__github__delete_branch'
# Repository removal (gh CLI and GitHub MCP server)
denylist="$denylist"'|repo delete|mcp__github__delete_repository'
# Visibility or transfer change (gh CLI and GitHub MCP server)
denylist="$denylist"'|--visibility|repo edit[^|]*visib|mcp__github__update_repository|mcp__github__transfer_repository'
# Branch-protection edits (path segment, literal key, and GitHub MCP server tool names)
denylist="$denylist"'|branches/[^|]*/protection|branch_protection|mcp__github__update_branch_protection|mcp__github__set_branch_protection'
# Collaborator changes (path segment, named subcommands, and GitHub MCP server tool names).
# 'repo collaborator' matches the gh CLI form 'gh repo collaborator add/remove'.
denylist="$denylist"'|add-collaborator|remove-collaborator|repo collaborator|/collaborators|mcp__github__add_collaborator|mcp__github__remove_collaborator'
# Release removal (gh CLI and GitHub MCP server)
denylist="$denylist"'|release delete|mcp__github__delete_release'
# Disable scanning (gh CLI and GitHub MCP server)
denylist="$denylist"'|disable[^|]*scan|scanning[^|]*disable|mcp__github__disable_secret_scanning|mcp__github__disable_code_scanning'

if is_mcp_delete || printf '%s' "$scan_text" | grep -qiE "$denylist"; then
  decision deny "Blocked by the hard deny-list in CLAUDE.md. Force-push, branch or repository deletion, history rewrite, visibility or branch-protection change, collaborator change, release deletion, and disabling scanning are never permitted."
fi

# Also scan the raw action for deny-list patterns that bypass quoting.
# These patterns are tightly anchored to flag syntax; they cannot fire on
# commit messages because commit messages follow -m and are not git push/branch/reset/rebase calls.
raw_denylist='push [^|]*['"'"'"]--force['"'"'"]|push [^|]*['"'"'"]-f['"'"'"]( |$)|bash[^|]*-c[^|]*(push[^|]*--force|push[^|]*-f )'
if printf '%s' "$action" | grep -qiE "$raw_denylist"; then
  decision deny "Blocked by the hard deny-list in CLAUDE.md. Force-push, branch or repository deletion, history rewrite, visibility or branch-protection change, collaborator change, release deletion, and disabling scanning are never permitted."
fi

if [ -n "$lib_missing" ] && [ "$tool_name" != "Bash" ]; then
  decision ask "The safety hook cannot load its connector checks, so it cannot read this tool call safely. Only Tim can approve that."
fi

# A forced connector ref update is refused. One that may move main asks.
if is_mcp_ref_update; then
  case "$(ref_update_verdict)" in
    deny) decision deny "Blocked by the hard deny-list in CLAUDE.md. Force-updating a ref is never permitted." ;;
    ask) decision ask "This connector tool updates a ref that may be main or master, or cannot be read safely. Only Tim can approve that." ;;
  esac
fi

# A connector merge always prompts. No brief can pre-approve it.
if is_mcp_merge; then
  decision ask "This connector tool merges a pull request or a branch. Only Tim can approve that."
fi

# 2. Pre-approved actions in the current work folder's brief.
#
# The hook holds a fixed dictionary that maps each known brief checklist
# phrase to a command pattern (extended regex). Only ticked lines ([x] or [X])
# in the brief are considered. A phrase not in the dictionary pre-approves
# nothing. See docs/decisions/004-safety-hook-matching.md.
#
# Dictionary: keys are lower-cased brief phrases; values are regexes tested
# against $action (the original command, not scan_text).
#
# key[0] .. key[5] are the brief phrases. Bash commands are judged by
# _lib/command_gate.py (work folder 062): it refuses any compound command
# (operators, expansions, redirects, newlines), then tests each anchored,
# whole-command pattern, and parses push arguments. A Bash command is never
# tested against an MCP tool name. MCP tool calls are tested by tool name only,
# against mcp_pat[], anchored. Refusing here means silence, so the normal
# permission prompt runs; it is not a hard deny.

key[0]="create a branch"
mcp_pat[0]='^mcp__github__create_branch$'

key[1]="commit to a branch"
mcp_pat[1]='^mcp__github__(create_or_update_file|push_files)$'

key[2]="push a branch other than the main branch"
mcp_pat[2]='^$'  # no MCP tool pushes a branch under this phrase

key[3]="open a pull request"
mcp_pat[3]='^mcp__github__create_pull_request$'

key[4]="comment on a pull request or an issue"
mcp_pat[4]='^mcp__github__add_issue_comment$'

key[5]="create an issue"
mcp_pat[5]='^mcp__github__create_issue$'

# For Bash: the keys the gate allows for this exact command, e.g. " 1 2 ".
# Fail closed: any python3 failure leaves it empty, so nothing is allowed.
gate_ok=""
if [ "$tool_name" = "Bash" ]; then
  hook_cwd=$(printf '%s' "$input" | jq -r '.cwd // ""' 2>/dev/null)
  gate_out=$(_HOOK_ACTION="$action" _HOOK_PROJECT="$CLAUDE_PROJECT_DIR" _HOOK_CWD="$hook_cwd" \
    python3 "$(dirname "${BASH_SOURCE[0]}")/_lib/command_gate.py" 2>/dev/null)
  case "$gate_out" in
    "ok "*) gate_ok=" ${gate_out#ok } " ;;
  esac
fi

# Push guard (work folder 069): a command the gate did not pre-approve is denied if
# it forces, deletes, mirrors or prunes a push, and prompts if it merges a pull
# request or pushes without proof that main and master are not the target.
if [ "$tool_name" = "Bash" ] && [ -z "$gate_ok" ]; then
  guard_out=$(_HOOK_MODE=guard _HOOK_ACTION="$action" _HOOK_CWD="$hook_cwd" \
    python3 "$(dirname "${BASH_SOURCE[0]}")/_lib/command_gate.py" 2>/dev/null)
  ask_reason="This may push to, write to or update main or master, make a forced ref update, merge, delete or change repository settings, rulesets or scanning on GitHub, or it cannot be read safely. Only Tim can approve that."
  case "$guard_out" in
    ok) : ;;
    deny) decision deny "Blocked by the hard deny-list in CLAUDE.md. A push that forces, deletes, mirrors or prunes, a forced ref update, a hard reset, deleting a branch, release or repository, and changing visibility, branch protection, rulesets or collaborators, and turning off code or secret scanning, are never permitted." ;;
    ask) decision ask "$ask_reason" ;;
    *)  # The guard failed to run: fail closed for anything that looks risky.
      if printf '%s' "$action" | tr '\n' ' ' | grep -qE 'git.*push|gh.*([Mm]erge|enqueuePullRequest|[Dd][Ee][Ll][Ee][Tt][Ee])|curl.*([Dd][Ee][Ll][Ee][Tt][Ee]|[Pp][Aa][Tt][Cc][Hh]|[Pp][Uu][Tt]|[Mm]erge|updateRef|createCommitOnBranch)'; then decision ask "$ask_reason"; fi ;;
  esac
fi

# The two GitHub file-writing tools and create_branch name a branch. Allow them only
# when .tool_input.branch is a string that is not main or master (any
# refs/heads/ or heads/ form, any case). Missing or odd means prompt.
mcp_branch_ok() {
  local b
  b=$(printf '%s' "$input" | jq -r 'if (.tool_input.branch | type) == "string" then .tool_input.branch else "" end' 2>/dev/null)
  b=$(printf '%s' "$b" | tr '[:upper:]' '[:lower:]' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
  while :; do
    case "$b" in
      refs/heads/*) b="${b#refs/heads/}" ;;
      heads/*) b="${b#heads/}" ;;
      *) break ;;
    esac
  done
  case "$b" in
    ""|main|master|head|refs/*) return 1 ;;
  esac
  return 0
}

# A connector file write to main, master or no branch always prompts.
if [ "$tool_name" != "Bash" ] && is_mcp_file_write && ! mcp_branch_ok; then
  decision ask "This connector tool writes to main or master, or names no branch. Only Tim can approve that."
fi

# The six GitHub write tools name their target in .tool_input.owner and .repo.
# Allow only when both are strings naming this project's origin (any case). For a
# pull request, a head of the form owner:branch must also stay within that owner.
# Missing or odd values mean prompt. The slug logic lives in _lib/command_gate.py.
mcp_repo_ok() {
  local owner repo head out
  # jq checks the raw value, because command substitution drops a trailing newline.
  # A string with a control character or leading or trailing whitespace becomes "".
  local jqdef='def clean: type == "string" and (test("[\u0000-\u001f\u007f]") | not) and (test("^\\s|\\s$") | not);'
  owner=$(printf '%s' "$input" | jq -r "$jqdef"'if (.tool_input.owner | clean) then .tool_input.owner else "" end' 2>/dev/null)
  repo=$(printf '%s' "$input" | jq -r "$jqdef"'if (.tool_input.repo | clean) then .tool_input.repo else "" end' 2>/dev/null)
  # A head that is present but not a clean string becomes "?:", which never matches the owner.
  head=$(printf '%s' "$input" | jq -r "$jqdef"'if (.tool_input.head | clean) then .tool_input.head elif (.tool_input.head | type) == "null" then "" else "?:" end' 2>/dev/null)
  out=$(_HOOK_MODE=mcp _HOOK_TOOL="$tool_name" _HOOK_OWNER="$owner" _HOOK_REPO="$repo" \
    _HOOK_HEAD="$head" _HOOK_PROJECT="$CLAUDE_PROJECT_DIR" \
    python3 "$(dirname "${BASH_SOURCE[0]}")/_lib/command_gate.py" 2>/dev/null)
  [ "$out" = "ok" ]
}

work_dir="$CLAUDE_PROJECT_DIR/.claude/work"

# Locate the active work folder using the path-index first (.current as fallback).
#
# The path-index (.claude/work/.path-index) maps folder names to repo paths.
# We find all folders registered for the current repo root, then pick the one
# whose log.md was most recently modified (mtime tiebreaker). This mirrors the
# routing logic in subagent-stop.sh and post-tool-use.sh.
# If the path-index yields nothing, fall back to .current as before.
current_id=""
path_index="$work_dir/.path-index"
if [ -f "$path_index" ]; then
  norm_proj=$(realpath "$CLAUDE_PROJECT_DIR" 2>/dev/null || printf '%s' "$CLAUDE_PROJECT_DIR")
  norm_proj="${norm_proj%/}"
  best_mt=0
  # Deduplicate: last entry per folder-name wins. Skip comments and blank lines.
  deduped=$(awk '
    /^[[:space:]]*#/ { next }
    NF == 2 { last[$1] = $2 }
    END { for (f in last) print f, last[f] }
  ' "$path_index" 2>/dev/null)
  while IFS=' ' read -r fname rpath; do
    [ -z "$fname" ] || [ -z "$rpath" ] && continue
    # Validate folder slug (path-traversal defence).
    case "$fname" in
      [0-9][0-9][0-9]-*) : ;;
      *) continue ;;
    esac
    [ -d "$work_dir/$fname" ] || continue
    norm_rpath=$(realpath "$rpath" 2>/dev/null || printf '%s' "$rpath")
    norm_rpath="${norm_rpath%/}"
    [ "$norm_rpath" = "$norm_proj" ] || continue
    logf="$work_dir/$fname/log.md"
    [ -f "$logf" ] || continue
    mt=$(stat -f '%m' "$logf" 2>/dev/null \
      || stat -c '%Y' "$logf" 2>/dev/null \
      || echo 0)
    if [ "$mt" -gt "$best_mt" ] 2>/dev/null; then
      best_mt="$mt"
      current_id="$fname"
    fi
  done <<< "$deduped"
fi

# Fall back to .current if the path-index lookup yielded nothing.
if [ -z "$current_id" ] && [ -f "$work_dir/.current" ]; then
  current_id=$(cat "$work_dir/.current" 2>/dev/null)
fi

brief="$work_dir/$current_id/brief.md"
if [ -n "$current_id" ] && [ -f "$brief" ]; then
    approved=$(awk 'tolower($0) ~ /^#+ *approved github actions/{f=1;next} /^#+ /{f=0} f' "$brief")
    while IFS= read -r line; do
      # Keep only ticked lines: list marker then [x] or [X].
      ticked=$(printf '%s' "$line" | grep -iE '^[[:space:]]*[-*][[:space:]]*\[[xX]\]')
      [ -z "$ticked" ] && continue
      # Extract the phrase: strip list marker and checkbox, trim whitespace,
      # lower-case.
      phrase=$(printf '%s' "$line" \
        | sed -E 's/^[[:space:]]*[-*][[:space:]]*//' \
        | sed -E 's/^\[[xX]\][[:space:]]*//' \
        | sed -E 's/[[:space:]]+$//' \
        | tr '[:upper:]' '[:lower:]')
      [ -z "$phrase" ] && continue
      # Look the phrase up in the dictionary.
      matched_pat=""
      for i in 0 1 2 3 4 5; do
        if [ "$phrase" = "${key[$i]}" ]; then
          matched_pat="${mcp_pat[$i]}"
          break
        fi
      done
      [ -z "$matched_pat" ] && continue
      matched=0
      if [ "$tool_name" = "Bash" ]; then
        case "$gate_ok" in *" $i "*) matched=1 ;; esac
      elif printf '%s' "$tool_name" | grep -qE "$matched_pat"; then
        matched=1
        case "$tool_name" in
          mcp__github__create_branch|mcp__github__create_or_update_file|mcp__github__push_files|mcp__github__create_pull_request|mcp__github__add_issue_comment|mcp__github__create_issue)
            mcp_repo_ok || matched=0 ;;
        esac
        case "$tool_name" in
          mcp__github__create_branch|mcp__github__create_or_update_file|mcp__github__push_files)
            mcp_branch_ok || matched=0 ;;
        esac
      fi
      if [ "$matched" -eq 1 ]; then
        decision allow "Pre-approved in the brief for work folder $current_id."
      fi
    done <<< "$approved"
fi

# 3. Not deny-listed, not pre-approved: fall through to the normal prompt.
exit 0
