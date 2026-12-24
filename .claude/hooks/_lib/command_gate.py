"""command_gate.py: decide which pre-approved Bash actions a command may use.

Called by pre-tool-use.sh with the command in the environment variable
_HOOK_ACTION, the project directory in _HOOK_PROJECT and the directory the
command runs in (the hook input's cwd) in _HOOK_CWD. Prints one line:

  refuse            no allow decision (the normal permission prompt runs)
  ok 0 3 5          the command is one simple command and matches the
                    anchored pattern for each listed key (0 to 5)

Anything unexpected prints "refuse". Spec: work folder 062, Fix 1 and Fix 2.
"""
import os
import posixpath
import re
import shlex
import string
import subprocess
import sys
from itertools import takewhile
from urllib.parse import unquote

BAD_NORMAL = set(";&|<>(){}\\$`!#*?[]~\n\r\0")
HEREDOC = re.compile(
    r"\"\$\(cat <<'([A-Za-z_][A-Za-z0-9_]*)'\n(.*?)\n\1\n\)\"", re.S)
MSG_CONTEXT = re.compile(
    r"(?:git commit|gh (?:pr|issue) (?:create|comment|edit))(?: .*)? (?:-m|--message|-b|--body) $")

# Per command: options that take no value, and options whose value is skipped.
# The heredoc is collapsed only when everything between the subcommand and the
# message flag is one of these (round 4: -a is valueless for git, not for gh).
GIT_COMMIT = ({"-a", "-s", "-S", "-n", "-v", "-q", "-e", "--amend", "--no-verify",
               "--signoff", "--all", "--quiet", "--verbose", "--no-edit"}, set())
GH_CREATE = ({"--draft", "-d"}, {"--title", "-t"})
MSG_FLAGS = {"-m", "--message", "-b", "--body"}
BODY_OK = frozenset(string.ascii_letters + string.digits + " \n.,:;-_/!?=")


def msg_position(prev):
    """True if the heredoc word would be the value of a message option."""
    if not MSG_CONTEXT.match(prev) or " -- " in prev:
        return False
    try:
        toks = shlex.split(prev)
    except ValueError:
        return False
    if toks[:2] == ["git", "commit"]:
        valueless, valued = GIT_COMMIT
        k = 2
    elif toks[:1] == ["gh"] and len(toks) > 3:
        valueless, valued = GH_CREATE
        k = 3
    else:
        return False
    end = len(toks) - 1  # the final token is the message flag
    while k < end:
        if toks[k] in valueless:
            k += 1
        elif toks[k] in valued and k + 1 < end:
            k += 2
        else:
            return False
    return toks[end] in MSG_FLAGS


def walk(cmd):
    """Return the normalised single-line command, or None to refuse."""
    out = []
    i, n = 0, len(cmd)
    state = "n"
    collapsed = False
    while i < n:
        c = cmd[i]
        if state == "n":
            if c == '"' and not collapsed:
                m = HEREDOC.match(cmd, i)
                # Collapse only a body made of allow-listed characters (letters, digits,
                # space, newline and . , : ; - _ / ! ? =: bash 3.2 ends the $( ) at the
                # first ")", findings F4, B2, round 4) and only as the value
                # right after -m, --message, -b or --body of git commit or gh create,
                # comment or edit (finding B1: anywhere else the body becomes an option).
                prev = "".join(out)
                if (m and m.group(1) not in m.group(2).split("\n")
                        and set(m.group(2)) <= BODY_OK
                        and msg_position(prev)):
                    out.append('"MSG"')
                    i = m.end()
                    collapsed = True
                    continue
            if c in BAD_NORMAL:
                return None
            if c == "'":
                state = "s"
            elif c == '"':
                state = "d"
            out.append(c)
        elif state == "s":
            if c == "'":
                state = "n"
            # A quoted newline or carriage return becomes \x01, not a space, so git_parts
            # can still see it in a -C path (round 2, Jed finding 1).
            out.append("\x01" if c in "\n\r" else c)
        else:
            if c in "$`\0":
                return None
            if c == "\\":
                if i + 1 < n and cmd[i + 1] in '"\\':
                    out.append(cmd[i:i + 2])
                    i += 2
                    continue
                return None
            if c == '"':
                state = "n"
            out.append("\x01" if c in "\n\r" else c)
        i += 1
    if state != "n":
        return None
    return "".join(out)


SENSITIVE = re.compile(
    r"secret|credential|passw|token|id_rsa|id_ed25519|\.pem$|\.key$|\.p12$")
BRANCH_NAME = re.compile(r"[A-Za-z0-9._/][A-Za-z0-9._/-]*")
PROTECTED = ("main", "master")


def file_ok(val):
    """True only for stdin. Every other file option prompts: nothing is resolved.

    shortcut: no project-file allowance, relax with a strict resolver if prompts annoy.
    """
    return val == "-"


def scan(tokens, short, other, longs):
    """Yield (kind, value) for the options of interest in a token list.

    short maps a short option letter to a kind, other is the set of short
    letters that take a value we do not care about, longs(name) gives a kind
    or None. An attached or following value is returned ("" if missing).
    """
    k = 0
    while k < len(tokens):
        t = tokens[k]
        k += 1
        if t == "--":
            # Safe to stop: everything after a bare double dash is positional (a
            # path or ref), never an option, and the gate only looks for options.
            break
        if t.startswith("--"):
            name, eq, val = t[2:].partition("=")
            kind = longs(name)
            if kind:
                if not eq:
                    val = tokens[k] if k < len(tokens) else ""
                    k += 1
                yield kind, val
        elif t.startswith("-") and len(t) > 1:
            for i, ch in enumerate(t[1:], 1):
                if ch in short:
                    val = t[i + 1:]
                    if not val:
                        val = tokens[k] if k < len(tokens) else ""
                        k += 1
                    yield short[ch], val
                    break
                if ch in other:
                    break


def commit_ok(args):
    """git commit: file options (-F, -t, --file, --template ...) read stdin or a project file."""
    def longs(name):
        if name and ("file".startswith(name) or "template".startswith(name)):
            return "file"
        if len(name) > 1 and "pathspec-from-file".startswith(name):
            return "file"
        return None
    return all(file_ok(v)
               for _, v in scan(args, {"F": "file", "t": "file"}, set("mCcSu"), longs))


URLISH = re.compile(r"(?i)[a-z][a-z0-9+.-]*://|git@|[\w-]+(\.[\w-]+)+(:\d+)?/|[^/\s]*@")
_LONGS = {"body-file": "file", "template": "file", "repo": "repo", "head": "head"}


def origin_slug(project):
    """owner/repo of this project's origin remote on github.com, lower case, or None."""
    try:
        r = subprocess.run(["git", "remote", "get-url", "origin"], cwd=project or None,
                           capture_output=True, text=True, timeout=5)
    except Exception:
        return None
    return slug_of(r.stdout.strip()) if r.returncode == 0 else None


def slug_of(text):
    m = re.search(r"github\.com[:/]+([^/\s:]+)/([^/\s#?]+)", text)
    if not m:
        m = re.fullmatch(r"([^/\s:]+)/([^/\s#?]+)", text)
    if not m:
        return None
    repo = m.group(2)
    repo = repo[:-4] if repo.endswith(".git") else repo
    return (m.group(1) + "/" + repo).lower()


def gh_ok(args, project):
    """gh pr/issue create/comment: body and template files from stdin only; a
    repository only as the exact lower-case OWNER/REPO of this project's origin;
    any URL, host or git@ argument prompts."""
    origin = origin_slug(project)
    for kind, v in scan(args, {"F": "file", "T": "file", "R": "repo", "H": "head"},
                        set("aBblmprt"), _LONGS.get):
        if kind == "file" and not file_ok(v):
            return False
        if kind == "repo" and (origin is None or v != origin):
            return False
        if kind == "head" and ":" in v and (
                origin is None or v.split(":")[0].lower() != origin.split("/")[0]):
            return False
    for t in args:
        if URLISH.match(t):
            return False
    return True


def branch_ok(rest):
    """git branch NAME [START], checkout -b, switch -c: plain names, never main or master."""
    if rest[:1] == ["branch"]:
        args = rest[1:]
    elif rest[:2] in (["checkout", "-b"], ["switch", "-c"]):
        args = rest[2:]
    else:
        return False
    if not 1 <= len(args) <= 2 or not all(BRANCH_NAME.fullmatch(a) for a in args):
        return False
    return strip_heads(args[0].lower()) not in PROTECTED


def strip_heads(name):
    for pre in ("refs/heads/", "heads/"):
        if name.startswith(pre):
            return name[len(pre):]
    return name


def current_branch(directory):
    if not directory:
        return None
    try:
        r = subprocess.run(["git", "symbolic-ref", "-q", "--short", "HEAD"],
                           cwd=directory, capture_output=True, text=True, timeout=5)
    except Exception:
        return None
    b = r.stdout.strip()
    return b if r.returncode == 0 and b else None


def push_allowed(toks, directory):
    opts_ok = {"-u", "--set-upstream", "-n", "--dry-run", "-q", "--quiet",
               "-v", "--verbose", "--no-verify"}
    k = 0
    while k < len(toks) and toks[k].startswith("-"):
        if toks[k] not in opts_ok:
            return False
        k += 1
    if k >= len(toks) or not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9._-]*", toks[k]):
        return False
    refspecs = toks[k + 1:]
    if not refspecs:
        return False
    for r in refspecs:
        if r.startswith("-") or r.startswith("+"):
            return False
        if not re.fullmatch(r"[A-Za-z0-9._/@:-]+", r) or r.count(":") > 1:
            return False
        if ":" in r:
            src, dst = r.split(":")
            if not src or not dst:
                return False
            if src.startswith("refs/") or src.startswith("heads/"):
                return False
        else:
            src = dst = r
        if dst in ("HEAD", "@"):
            # Resolved where the command runs (the hook input's cwd, or -C).
            dst = current_branch(directory)
            if dst is None:
                return False
        dst = strip_heads(dst.lower())
        if dst in PROTECTED or dst.startswith("refs/") or dst == "head":
            return False
    return True


def inside_project(path, project):
    """True if path, with links resolved, is the project directory or inside it.

    Fails closed: an empty or unresolvable project, or the filesystem root, is False.
    """
    if not path or not project:
        return False
    try:
        root = os.path.realpath(project)
        real = os.path.realpath(path)
    except (OSError, ValueError):
        return False
    if not root or root == os.sep:
        return False
    return real == root or real.startswith(root + os.sep)


def git_parts(tokens, cwd, project, anywhere=False):
    """For 'git [-C path] ...' return (args after git, directory it runs in), else None.

    The directory (hook cwd, or -C resolved with links) must be the project or inside it,
    unless anywhere is set (the push guard, which never allows, only declines to ask).
    """
    if tokens[:1] != ["git"]:
        return None
    if not anywhere and (not project or (cwd and not inside_project(cwd, project))):
        return None
    rest, directory = tokens[1:], (os.path.realpath(cwd) if cwd else None)
    if rest[:1] == ["-C"]:
        p = rest[1] if len(rest) > 2 else ""
        if not p or p.startswith("-") or ".." in p.split("/"):
            return None
        if any(ord(ch) < 32 or ord(ch) == 127 for ch in p):
            return None  # a control character: the shell and the gate could read it differently
        if p.startswith("/"):
            directory = p
        elif cwd:
            directory = os.path.join(cwd, p)
        else:
            return None  # relative path and no cwd: cannot resolve
        if not anywhere and not inside_project(directory, project):
            return None
        directory = os.path.realpath(directory)
        rest = rest[2:]
    return rest, directory


def mcp_ok(tool, owner, repo, head, project):
    """GitHub MCP write tools: owner and repo must be this project's origin (any case);
    a pull request head 'owner:branch' must stay within the origin owner."""
    origin = origin_slug(project)
    if not project or origin is None or not owner or not repo:
        return False
    o, r = origin.split("/")
    if owner.lower() != o or repo.lower() != r:
        return False
    if tool == "mcp__github__create_pull_request" and ":" in head:
        return head.split(":")[0].lower() == o
    return True


GH = {("pr", "create"): 3, ("pr", "comment"): 4, ("issue", "comment"): 4, ("issue", "create"): 5}


def mcp_main():
    print("ok" if mcp_ok(os.environ.get("_HOOK_TOOL", ""), os.environ.get("_HOOK_OWNER", ""),
                         os.environ.get("_HOOK_REPO", ""), os.environ.get("_HOOK_HEAD", ""),
                         os.environ.get("_HOOK_PROJECT", "")) else "refuse")


# Push guard (work folder 069). It runs for commands the gate did not pre-approve.
# shortcut: a push inside a script file, alias or variable is not seen. This guard
# cannot stop one, and this repository has no GitHub ruleset on main that would.
SEPARATORS = "();<>|&\n"
SHELLS = ("bash", "sh", "zsh", "dash", "eval")
GIT_VALUED = ("-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env")
# A quoted heredoc given as a commit message or body is data, not commands.
MSG_HEREDOC = re.compile(
    r"((?:-m|--message|-b|--body)[ =])\"\$\(cat <<'([A-Za-z_]\w*)'\n(.*?)\n\2\n\)\"", re.S)
# Group 1 is a quoted or escaped span to keep; otherwise the match is a comment.
COMMENT = re.compile(
    r"""(\$'(?:\\.|[^'\\])*'|'[^']*'|"(?:\\.|[^"\\])*"|\\.)|(?<![^\s;&|()<>])#[^\n]*""", re.S)


def collapse_message(m):
    """Bash ends a heredoc at the first delimiter line, so a body holding one runs commands."""
    return m.group(0) if m.group(2) in m.group(3).split("\n") else m.group(1) + "MSG"


def segments(text):
    """Split a shell command into the token lists of its simple commands."""
    lex = shlex.shlex(text, posix=True, punctuation_chars=SEPARATORS)
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    lex.commenters = ""
    seg = []
    for t in lex:
        if t and set(t) <= set(SEPARATORS):
            yield seg
            seg = []
        else:
            seg.append(t)
    yield seg


def calls(text, depth=0):
    """Yield (program, args) for every git or gh, including inside nested shell strings."""
    # Read with comments stripped (an apostrophe in one must not hide later lines)
    # and as written (so a wrongly stripped '#' cannot hide anything).
    found, error = [], None
    for reading in dict.fromkeys((COMMENT.sub(lambda m: m.group(1) or "", text), text)):
        try:
            found += list(segments(reading))
        except ValueError as e:
            error = e
    if error and not found:
        raise error
    for seg in found:
        shell = any(os.path.basename(t) in SHELLS for t in seg)
        for i, t in enumerate(seg):
            name = os.path.basename(t.lstrip("`$")).lower()
            if name in ("git", "gh"):
                yield name, seg[i + 1:]
            elif name == "git-push":
                yield "git", ["push"] + seg[i + 1:]
            if depth < 3 and (" " in t or "\n" in t) and (shell or "$(" in t or "`" in t):
                yield from calls(t, depth + 1)


def push_args(args):
    """The arguments after 'push' if this git call is a push, else None."""
    k = 0
    while k < len(args) and args[k].startswith("-"):
        k += 2 if args[k] in GIT_VALUED else 1
    return args[k + 1:] if args[k:k + 1] == ["push"] else None


def destructive(args):
    """True for a forced, deleting, mirroring or pruning push argument."""
    options = True
    for a in args:
        if a == "--":
            options = False
        elif a.startswith("+") or (a.startswith(":") and len(a) > 1):
            return True
        elif options and a.startswith("--"):
            # git accepts any unambiguous shortening of a long option.
            name = a[2:].partition("=")[0]
            if any(len(name) >= least and full.startswith(name)
                   for full, least in (("delete", 2), ("mirror", 1), ("prune", 3))):
                return True
        elif options and a.startswith("-") and set("fd") & set(a[1:].split("o")[0]):
            return True  # -o takes a value, so letters after it are not options
    return False


def is_merge(args):
    """True if these gh arguments are 'pr merge', wherever -R sits."""
    words, skip = [], False
    for a in args:
        if skip:
            skip = False
        elif a in ("-R", "--repo"):
            skip = True
        elif not a.startswith("-"):
            words.append(a)
    return words[:2] == ["pr", "merge"]


# Merges through 'gh api' (work folder 072). Short options of gh api that take a value.
API_SHORT = {"X": "method", "f": "raw", "F": "typed", "H": "header", "q": "", "t": "", "p": ""}
API_LONG = {"method": "method", "raw-field": "raw", "field": "typed", "header": "header",
            "input": "input", "jq": "", "template": "", "preview": "", "hostname": "",
            "cache": ""}
MERGE_PATH = re.compile(r"(^|/)pulls/[^/]+/merge$|/(merges|merge-upstream)$")
MERGE_MUTATION = re.compile(
    r"\b(mergePullRequest|mergeBranch|enablePullRequestAutoMerge|enqueuePullRequest)\b")
# Command substitutions and redirections, which would otherwise split a gh api call.
SUBSTITUTION = re.compile(r"\$\([^()]*\)|`[^`]*`")
REDIRECT = re.compile(r"(?:(?<!\d)\d+)?&?(?:>>?|<)&?[ \t]*[^\s;&|<>()]+")


def api_parts(args):
    """(positional arguments, [(kind, value)] options) for the words after 'gh api'."""
    words, opts = [], []
    k = 0
    while k < len(args):
        t = args[k]
        k += 1
        if t.startswith("--"):
            name, eq, val = t[2:].partition("=")
            if name in API_LONG:
                if not eq:
                    val = args[k] if k < len(args) else ""
                    k += 1
                opts.append((API_LONG[name], val))
        elif t.startswith("-") and len(t) > 1:
            for i, ch in enumerate(t[1:], 1):
                if ch in API_SHORT:
                    val = t[i + 1:]
                    val = val[1:] if val.startswith("=") else val
                    if not val:
                        val = args[k] if k < len(args) else ""
                        k += 1
                    opts.append((API_SHORT[ch], val))
                    break
        else:
            words.append(t)
    return words, opts


def api_path(endpoint):
    """The endpoint as a lower-case path: no host, query, encoding or extra slashes."""
    path = re.sub(r"(?i)^[a-z][a-z0-9+.-]*://[^/]*", "", endpoint)
    path = unquote(re.split(r"[?#]", path)[0]).lower()
    return posixpath.normpath("/" + path).lstrip("/")


def is_api_merge(args):
    """True if these gh arguments are a 'gh api' call that merges, or may merge."""
    words, opts = api_parts(args)
    if words[:1] != ["api"] or len(words) < 2:
        return False
    # Extra words end at a '#': the as-written reading in calls() still holds comments.
    endpoint = words[1]
    extra = [w for w in takewhile(lambda w: not w.startswith("#"), words[2:])
             if not w.isdigit()]
    path = api_path(endpoint)
    fields = [(k, v) for k, v in opts if k in ("raw", "typed")]
    has_input = any(k == "input" for k, _ in opts)
    if path.split("/")[-1] == "graphql":
        if has_input or any(w.startswith("$") for w in extra):
            return True  # the query is not on the command line
        for kind, value in fields:
            name, _, query = value.partition("=")
            if value.startswith("$"):
                return True
            if name == "query" and (
                    MERGE_MUTATION.search(query) or query.startswith("$") or "`" in query
                    or "$(" in query or (kind == "typed" and query.startswith("@"))):
                return True
        return False
    methods = [v.upper() for k, v in opts if k == "method"]
    method = methods[-1] if methods else ("POST" if fields or has_input else "GET")
    write = (method not in ("GET", "HEAD") or bool(extra)
             or any(k == "header" and "method-override" in v.lower() for k, v in opts))
    if not write:
        return False
    # An endpoint that is wholly, or after pulls/N/ partly, a variable is unknown.
    return bool(MERGE_PATH.search(path) or endpoint.startswith(("$", "`"))
                or re.search(r"(^|/)pulls/[^/]+/[$`]", path))


def api_merge_in(text, found):
    """True if any gh call merges, reading the command as split and with
    substitutions and redirections taken out."""
    plain = REDIRECT.sub(" ", SUBSTITUTION.sub("$SUB", text))
    try:
        found = found + list(calls(plain))
    except ValueError:
        pass
    return any(n == "gh" and is_api_merge(a) for n, a in found)


def proven_push(cmd, cwd):
    """True only for one simple push that cannot reach main or master."""
    norm = walk(cmd)
    if norm is None:
        return False
    g = git_parts(shlex.split(norm), cwd, None, anywhere=True)
    return bool(g and g[0][:1] == ["push"] and push_allowed(g[0][1:], g[1]))


def guard(cmd, cwd):
    """'deny', 'ask' or 'ok' (no opinion) for a command."""
    text = MSG_HEREDOC.sub(collapse_message, cmd.replace("\\\n", ""))
    try:
        found = list(calls(text))
    except ValueError:  # unreadable quoting: ask if it looks like a push or merge
        risky = re.search(r"\bgit\b[\s\S]*\bpush\b|\bgh\b[\s\S]*([Mm]erge|enqueuePullRequest)", text)
        return "ask" if risky else "ok"
    pushes = [p for n, a in found if n == "git" for p in [push_args(a)] if p is not None]
    if any(destructive(p) for p in pushes):
        return "deny"
    if any(n == "gh" and is_merge(a) for n, a in found) or api_merge_in(text, found):
        return "ask"
    if pushes and not proven_push(cmd, cwd):
        return "ask"
    return "ok"


def main():
    if os.environ.get("_HOOK_MODE") == "mcp":
        return mcp_main()
    if os.environ.get("_HOOK_MODE") == "guard":
        print(guard(os.environ.get("_HOOK_ACTION", ""), os.environ.get("_HOOK_CWD", "")))
        return
    cmd = os.environ.get("_HOOK_ACTION", "")
    project = os.environ.get("_HOOK_PROJECT", "")
    cwd = os.environ.get("_HOOK_CWD", "")
    norm = walk(cmd)
    if norm is None:
        print("refuse")
        return
    tokens = shlex.split(norm)
    ok = []
    if tokens[:1] in (["git"], ["gh"]) and any(re.match(r"-[A-Za-z]+=", t) for t in tokens):
        print("refuse")  # a short option with an attached '=' value: not parsed, prompt
        return
    g = git_parts(tokens, cwd, project)
    if g:
        rest, directory = g
        if branch_ok(rest):
            ok.append(0)
        if rest[:1] == ["commit"] and tokens[1:2] != ["-C"] and commit_ok(rest[1:]):
            # A commit on main or master, or on a detached HEAD, is not pre-approved.
            b = current_branch(directory)
            if b is not None and strip_heads(b.lower()) not in PROTECTED:
                ok.append(1)
        if rest[:1] == ["push"] and push_allowed(rest[1:], directory):
            ok.append(2)
    elif tokens[:1] == ["gh"] and tuple(tokens[1:3]) in GH:
        if gh_ok(tokens[3:], project):
            ok.append(GH[tuple(tokens[1:3])])
    print("ok " + " ".join(map(str, ok)) if ok else "refuse")


try:
    main()
except Exception:
    print("refuse")
    sys.exit(0)
