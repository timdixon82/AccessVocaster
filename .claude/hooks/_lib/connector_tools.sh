#!/usr/bin/env bash
# connector_tools.sh: which connector (MCP) tools merge, delete, write a file or
# update a ref. Sourced by pre-tool-use.sh and post-tool-use.sh, so the safety
# gate and the audit log cannot differ (work folder 077). Both set $tool_name
# and $input first. The stored hook hash covers this file.
# shellcheck disable=SC2154

# True for a connector (MCP) tool that merges, under any server name (work folder
# 073). Read-only verbs are excluded. A tool that only has "merge" somewhere in its
# name counts on GitHub servers only.
is_mcp_merge() {
  local name server tool
  name=$(printf '%s' "$tool_name" | tr '[:upper:]' '[:lower:]')
  case "$name" in mcp__*__*) : ;; *) return 1 ;; esac
  tool="${name##*__}"
  server="${name%__*}"
  case "$tool" in get*|list*|search*|read*|check*|is_*|disable*) return 1 ;; esac
  case "$tool" in
    *merge_pull_request*|*mergepullrequest*|*merge_pr|*merge_branch*|*mergebranch*|*auto_merge*|*automerge*|update_pull_request_branch) return 0 ;;
    *merge*) case "$server" in *github*) return 0 ;; esac ;;
  esac
  return 1
}

# Work folder 075. True for a tool that deletes a branch, repository, release or ref,
# under any server name. The deny-list refuses these.
is_mcp_delete() {
  local name tool
  name=$(printf '%s' "$tool_name" | tr '[:upper:]' '[:lower:]')
  case "$name" in mcp__*__*) : ;; *) return 1 ;; esac
  tool="${name##*__}"
  tool="${tool//[_-]/}"
  case "$tool" in
    *deletebranch|*deleterepository|*deleterepo|*deleterelease|*deleteref) return 0 ;;
    *deletegitref|*removebranch|*removeref|*removegitref) return 0 ;;
    *deletebranches|*deleterepositories|*deleterepos|*deletereleases|*deleterefs) return 0 ;;
    *deletegitrefs|*removebranches|*removerefs|*removegitrefs) return 0 ;;
    # Other tools have tags too (work folder 077), so a tag needs a sign of a repository.
    *deletetag|*removetag|*deletetags|*removetags) on_repository "${name%__*}" ;;
    *) return 1 ;;
  esac
}

# True on a GitHub server, or when the input names a repository or branch.
on_repository() {
  case "$1" in *github*) return 0 ;; esac
  printf '%s' "$input" | jq -e '.tool_input | has("owner") or has("repo") or has("branch")' >/dev/null 2>&1
}

# Work folders 075 and 077. True for a connector tool that writes a file or commit to
# a branch: on a GitHub server by name, elsewhere when its input also names one.
is_mcp_file_write() {
  local name tool
  name=$(printf '%s' "$tool_name" | tr '[:upper:]' '[:lower:]')
  case "$name" in mcp__*__*) : ;; *) return 1 ;; esac
  tool="${name##*__}"
  tool="${tool//[_-]/}"
  printf '%s' "$tool" | grep -qE '^((create|update|createorupdate|delete|remove|push|write|upload|edit|commit|put|patch|append|rename|move)(multiple)?files?(contents?)?|(create)?commit(onbranch)?)$' || return 1
  on_repository "${name%__*}"
}

# Work folder 077. True for a connector tool that updates a ref directly.
is_mcp_ref_update() {
  local name tool
  name=$(printf '%s' "$tool_name" | tr '[:upper:]' '[:lower:]')
  case "$name" in mcp__*__*) : ;; *) return 1 ;; esac
  tool="${name##*__}"
  tool="${tool//[_-]/}"
  case "$tool" in get*|list*|search*|read*|check*) return 1 ;; esac
  case "$tool" in
    *updateref|*updaterefs|*updategitref|*updategitrefs) return 0 ;;
    *forceupdatebranch) return 0 ;;
    # "Reference" and "branch" have other meanings, so both need a sign of a repository.
    *updatereference|*updatebranch) on_repository "${name%__*}" ;;
    *) return 1 ;;
  esac
}

# Prints deny, ask or nothing for a ref update, as 'gh api' ref updates are judged
# in command_gate.py: force is refused, and main, master or no named ref asks.
ref_update_verdict() {
  local tool
  tool=$(printf '%s' "${tool_name##*__}" | tr '[:upper:]' '[:lower:]')
  tool="${tool//[_-]/}"
  case "$tool" in *updaterefs|*updategitrefs|*forceupdate*) echo deny; return ;; esac
  printf '%s' "$input" | jq -r '
    [.tool_input | .. | objects | to_entries[]
      | select(.key | test("^force"; "i")) | .value | tostring | ascii_downcase] as $f
    | [.tool_input.ref, .tool_input.branch, .tool_input.ref_name, .tool_input.refName
      | strings | ascii_downcase | sub("^\\s+|\\s+$"; "") | sub("^(refs/)?(heads/)?"; "")] as $r
    | if any($f[]; . == "true") then "deny"
      elif any($f[]; . != "false" and . != "null") or ($r | length) == 0
        or any($r[]; . == "" or . == "main" or . == "master" or . == "head") then "ask"
      else empty end' 2>/dev/null || echo ask
}
