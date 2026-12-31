"""command_gate.py: decide which pre-approved Bash actions a command may use.

Called by pre-tool-use.sh with the command in the environment variable
_HOOK_ACTION, the project directory in _HOOK_PROJECT and the directory the
command runs in (the hook input's cwd) in _HOOK_CWD. Prints one line:

  refuse            no allow decision (the normal permission prompt runs)
  ok 0 3 5          the command is one simple command and matches the
                    anchored pattern for each listed key (0 to 5)

Anything unexpected prints "refuse". Spec: work folder 062, Fix 1 and Fix 2.
"""
import json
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
GIT_COMMIT = ({"-a", "-s", "-S", "-n", "-v", "-q", "--amend", "--no-verify",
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
# cannot stop one, and the ruleset on main does not stop ordinary pushes either.
SEPARATORS = "();<>|&\n"
SHELLS = ("bash", "sh", "zsh", "dash", "eval")
GIT_VALUED = ("-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env")
# A quoted heredoc given as a commit message or body is data, not commands.
MSG_HEREDOC = re.compile(
    r"((?:-m|--message|-b|--body)[ =])\"\$\(cat <<'([A-Za-z_]\w*)'\n(.*?)\n\2\n\)\"", re.S)
# A line whose heredoc has a quoted delimiter and feeds cat, tee or a message option.
PLAIN_HEREDOC = re.compile(
    r"""(?:[ \t]*(?:cat|tee)(?:[ \t]+(?:>>?[ \t]*)?[\w./-]+)*[ \t]*"""
    r"""|.*(?:-m|--message|-b|--body)[ =]"\$\(cat )"""
    r"""<<-?[ \t]*(['"])[A-Za-z_]\w*\1(?:[ \t]*>>?[ \t]*[\w./-]+)?""")
# Group 1 is a quoted or escaped span to keep; otherwise the match is a comment.
COMMENT = re.compile(
    r"""(\$'(?:\\.|[^'\\])*'|'[^']*'|"(?:\\.|[^"\\])*"|\\.)|(?<![^\s;&|()<>])#[^\n]*""", re.S)


def message_command(m):
    """True if the heredoc is a message for a real commit, pull request or issue command.

    A marker word goes where the heredoc is, and the shell reader says which command,
    if any, it belongs to. Heredoc bodies are not read as commands here (depth 3).
    An earlier heredoc is only accepted in a plain form, because the reader could
    take arithmetic or ${ } text for one and skip lines the shell runs (work folder 075).
    """
    before = m.string[:m.start()] + m.group(1)
    if "$$'" in before:  # zsh ends this quote elsewhere than the reader does
        return False
    if "<<" in before and (re.search(r"\(\(|\$\[|\$\{", before) or any(
            "<<" in line and not PLAIN_HEREDOC.fullmatch(line)
            for line in before[:-len(m.group(1))].split("\n"))):
        return False
    marker = "MSG" + os.urandom(8).hex()
    commands, parsed = shell_read(before + marker, depth=3)
    if not parsed or not commands:
        return False
    seg = commands[-1][0]
    if not seg[-1].endswith(marker):
        return False
    if seg[:1] == ["git"]:
        return "commit" in seg
    return (seg[:1] == ["gh"] and seg[1:2] in (["pr"], ["issue"])
            and seg[2:3] in (["create"], ["comment"], ["edit"]))


def collapse_message(m):
    """Bash ends a heredoc at the first delimiter line, so a body holding one runs commands."""
    if m.group(2) in m.group(3).split("\n") or not message_command(m):
        return m.group(0)
    return m.group(1) + "MSG"


def readable(cmd):
    """The command with line continuations joined and message heredocs collapsed."""
    return MSG_HEREDOC.sub(collapse_message, cmd.replace("\\\n", ""))


# A shell-aware reading of the command (work folder 075). Quoting is followed the
# way the shell does it, so an apostrophe in a comment, a double-quoted string or
# a heredoc body cannot pair with a later one. Used in addition to the older
# readings, so it can only make the hook stricter.
class Unparsed(Exception):
    pass


# Brace expansion (work folder 077). Quoted and escaped braces and commas are
# masked so that only unquoted ones expand.
MASK = str.maketrans("{},", "\ue000\ue001\ue002")
UNMASK = str.maketrans("\ue000\ue001\ue002", "{},")
RANGE = re.compile(r"(?:(-?\d+)\.\.(-?\d+)|([A-Za-z])\.\.([A-Za-z]))(?:\.\.-?\d+)?")
TOO_MANY = "$braces"  # stands for an expansion too large to read


def expand(word, limit=256, depth=0):
    """The words bash or zsh would make of this one. Raises Unparsed past the limit."""
    for i, ch in enumerate(word):
        if ch != "{":
            continue
        level, commas, end = 0, [], None
        for j in range(i, len(word)):
            level += (word[j] == "{") - (word[j] == "}")
            if level == 0:
                end = j
                break
            if word[j] == "," and level == 1:
                commas.append(j)
        if end is None:
            continue
        if commas:
            cuts = [i] + commas + [end]
            parts = [word[a + 1:b] for a, b in zip(cuts, cuts[1:])]
        else:
            m = RANGE.fullmatch(word, i + 1, end)
            if not m:
                continue
            a, b = (int(m[1]), int(m[2])) if m[1] else (ord(m[3]), ord(m[4]))
            if abs(b - a) >= limit:
                raise Unparsed
            step = 1 if b >= a else -1
            parts = [str(v) if m[1] else chr(v) for v in range(a, b + step, step)]
        found = []
        for part in parts:
            if depth > 20:
                raise Unparsed
            found += expand(word[:i] + part + word[end + 1:], limit, depth + 1)
            if len(found) > limit:
                raise Unparsed
        return found
    return [word]


STDIN_SHELLS = ("bash", "sh", "zsh", "dash", "ksh")
RUNS_NEXT = ("sudo", "env", "nohup", "exec", "nice")


def reads_stdin(words):
    """True if this command is a shell that runs what arrives on standard input."""
    for i, w in enumerate(words):
        if os.path.basename(w) not in STDIN_SHELLS:
            continue
        if not all(BEFORE_EVAL.fullmatch(p) or os.path.basename(p) in RUNS_NEXT
                   for p in words[:i]):
            return False
        k = i + 1
        while k < len(words) and words[k][:1] in ("-", "+") and words[k] not in ("-", "--"):
            short = words[k][1:] if not words[k].startswith("--") else ""
            if "c" in short:
                return False
            if "s" in short:
                return True
            k += 2 if SHELL_VALUED.fullmatch(words[k]) else 1
        return words[k:] in ([], ["-"], ["--"])
    return False


def printed(words):
    """The text echo or printf sends down a pipe, or None."""
    if words[0] not in ("echo", "printf"):
        return None
    args = list(words[1:])
    while args and args[0] in ("-n", "-e", "-E", "--"):
        del args[0]
    return " ".join(args).replace("\\n", "\n")


def lex(s, i, closer, out, depth):
    """Read shell text from i, appending (words, unquoted words) for each simple
    command to out. Stops after the ')' that closes a $( ) when closer is ")".
    Returns the next index; raises Unparsed on anything left open."""
    if depth > 20:
        raise Unparsed
    words, bare, pending = [], [], []
    here, fed = None, None  # here-string and piped text for the current command
    word, plain = None, ""  # the word as the shell sees it, and its unquoted part
    pattern, oversized = "", False  # the word with only live braces left unmasked
    redirect = False
    parens = braces = 0
    n = len(s)

    def add(real, unquoted="", live=False):
        nonlocal word, plain, pattern
        word = (word or "") + real
        plain += unquoted
        pattern += real if live else real.translate(MASK)

    def end_word():
        nonlocal word, plain, pattern, redirect, oversized, here
        if word is not None:
            if redirect == "here":
                here = word
            if not redirect:
                try:
                    many = expand(pattern)
                except Unparsed:
                    many, oversized = [pattern], True
                if many == [pattern]:
                    words.append(word)
                    bare.append(plain)
                else:
                    for w in filter(None, many):
                        words.append(w.translate(UNMASK))
                        bare.append(w.translate(UNMASK))
            redirect = False
        word, plain, pattern = None, "", ""

    def end_command(pipe=False):
        nonlocal redirect, oversized, here, fed
        end_word()
        redirect = False
        if oversized and any(os.path.basename(w) in ("git", "gh", "curl") for w in words):
            out.append(([TOO_MANY], [""]))
        oversized = False
        if words:
            text = here if here is not None else fed
            if text and depth < 3 and reads_stdin(words):
                try:
                    lex(text, 0, "", out, depth + 1)
                except Unparsed:
                    pass
            fed = printed(words) if pipe else None
            here = None
            out.append((words[:], bare[:]))
            words.clear()
            bare.clear()

    def substitution(k):
        """A backtick substitution opening at k; returns the index after it."""
        j = k + 1
        while j < n and s[j] != "`":
            j += 2 if s[j] == "\\" else 1
        if j >= n:
            raise Unparsed
        lex(re.sub(r"\\([`\\$])", r"\1", s[k + 1:j]), 0, "", out, depth + 1)
        return j + 1

    try:
        while i < n:
            c = s[i]
            if c == "\\":
                if s[i + 1:i + 2] != "\n":
                    add(s[i + 1:i + 2], s[i + 1:i + 2])
                i += 2
            elif c == "'":
                j = s.find("'", i + 1)
                if j < 0:
                    raise Unparsed
                add(s[i + 1:j])
                i = j + 1
            elif s.startswith("$$", i):
                add("$$", "$$")
                i += 2
            elif s.startswith("$'", i):
                m = re.compile(r"\$'((?:\\.|[^'\\])*)'", re.S).match(s, i)
                if not m:
                    raise Unparsed
                add(re.sub(r"\\x([0-9a-fA-F]{1,2})|\\([0-7]{1,3})|\\(.)",
                           lambda e: chr(int(e[1], 16)) if e[1] else
                           chr(int(e[2], 8)) if e[2] else e[3], m[1], flags=re.S))
                i = m.end()
            elif c == '"':
                i += 1
                add("")
                while i < n and s[i] != '"':
                    if s[i] == "\\" and s[i + 1:i + 2] and s[i + 1] in '$`"\\\n':
                        add(s[i + 1].strip("\n"))
                        i += 2
                    elif s.startswith("$(", i):
                        i = lex(s, i + 2, ")", out, depth + 1)
                        add("$_")
                    elif s[i] == "`":
                        i = substitution(i)
                        add("$_")
                    else:
                        add(s[i])
                        i += 1
                if i >= n:
                    raise Unparsed
                i += 1
            elif s.startswith("$(", i) or s.startswith("<(", i) or s.startswith(">(", i):
                i = lex(s, i + 2, ")", out, depth + 1)
                add("$_", "$_")
            elif c == "`":
                i = substitution(i)
                add("$_", "$_")
            elif s.startswith("${", i):
                braces += 1
                add("${", "${")
                i += 2
            elif c == "}" and braces:
                braces -= 1
                add(c, c)
                i += 1
            elif c == "#" and word is None and not braces:
                j = s.find("\n", i)
                i = n if j < 0 else j
            elif s.startswith("<<", i) and not s.startswith("<<<", i):
                end_word()
                m = re.compile(r"<<(-?)[ \t]*((?:'[^'\n]*'|\"[^\"\n]*\"|\\.|[^\s;&|<>()'\"\\])+)").match(s, i)
                if not m:
                    raise Unparsed
                pending.append((re.sub(r"[\\'\"]", "", m[2]), bool(m[1])))
                i = m.end()
            elif c in "<>" or s.startswith("&>", i):
                if word is not None and word.isdigit():
                    word, plain, pattern = None, "", ""
                end_word()
                redirect = "here" if s.startswith("<<<", i) else True
                i = re.compile(r"(?:<<<|&>>?|[<>]{1,2}[&|]?)[ \t]*").match(s, i).end()
            elif c == "\n":
                end_command()
                i += 1
                for delim, tabs in pending:
                    body = []
                    while i < n:
                        j = s.find("\n", i)
                        j = n if j < 0 else j
                        line, i = s[i:j], j + 1
                        if (line.lstrip("\t") if tabs else line) == delim:
                            break
                        body.append(line)
                    # A body may be run by a shell. It is data too, so failures are ignored.
                    # Nesting is capped: each level reads the text twice.
                    for part in (["\n".join(body)] + body) if depth < 3 else []:
                        try:
                            lex(part, 0, "", out, depth + 1)
                        except Unparsed:
                            pass
                pending = []
            elif c in " \t":
                end_word()
                i += 1
            elif s.startswith("||", i) or s.startswith("&&", i):
                end_command()
                i += 2
            elif c == "|":
                end_command(pipe=True)
                i += 2 if s.startswith("|&", i) else 1
            elif c in ";&(":
                end_command()
                parens += c == "("
                i += 1
            elif c == ")":
                end_command()
                if parens:
                    parens -= 1
                elif closer == ")":
                    return i + 1
                i += 1
            else:
                add(c, c, live=True)
                i += 1
        if closer:
            raise Unparsed
        return i
    finally:
        end_command()


def shell_read(text, depth=0):
    """(commands, parsed). On a parse failure the commands read so far are kept."""
    out = []
    try:
        lex(text, 0, "", out, depth)
    except (Unparsed, RecursionError):
        return out, False
    return out, True


def uncontinued(cmd):
    """The command with message heredocs collapsed and line continuations kept."""
    return MSG_HEREDOC.sub(collapse_message, cmd)


# A heredoc body is not shell quoting: an apostrophe in one must not pair with a
# later one and hide the lines between. So a command with a heredoc is also read
# one line at a time (work folder 075). Bodies are kept, since 'bash <<EOF' runs them.
# shortcut: a body line that only mentions a forbidden command is flagged too;
# tell data heredocs from shell heredocs if that matters.
def heredoc_lines(text):
    return text.split("\n") if "<<" in text else []


QUOTED = re.compile(r"""'[^']*'|"(?:\\.|[^"\\])*\"""")


def line_calls(line):
    """calls() for one line; an unbalanced quote is ignored, not trusted."""
    for reading in (line, line.replace("'", " ").replace('"', " ")):
        try:
            return list(calls(reading))
        except ValueError:
            pass
    return []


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
    """Yield (program, args) for every git, gh or curl, including in nested shell strings."""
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
    yield from calls_in(found, depth)


# Words that may stand before eval where it is still the command being run.
BEFORE_EVAL = re.compile(
    r"[A-Za-z_]\w*\+?=.*|-.*|then|do|else|elif|if|while|until|!|\{|command|builtin|time")
SHELL_VALUED = re.compile(r"[-+][A-Za-z]*[oO]|--rcfile|--init-file")


def run_text(seg):
    """The words of one command that eval or 'shell -c' runs as commands."""
    for i, t in enumerate(seg):
        name = os.path.basename(t.lstrip("`$"))
        if name == "eval" and all(BEFORE_EVAL.fullmatch(w) for w in seg[:i]):
            return [" ".join(seg[i + 1:])]  # eval joins its arguments
        if name in SHELLS and name != "eval":
            k, command = i + 1, False
            while k < len(seg) and seg[k][:1] in ("-", "+") and seg[k] != "--":
                command = command or bool(re.fullmatch(r"-[A-Za-z]*c[A-Za-z]*", seg[k]))
                k += 2 if SHELL_VALUED.fullmatch(seg[k]) else 1
            if command:
                return seg[k:]
    return []


def calls_in(found, depth=0, run_only=False):
    """Yield (program, args) from the token lists of simple commands.

    run_only reads nested text only where eval or 'shell -c' runs it, so that a
    mention in a quoted message or argument is not read as a command (work folder 077).
    It is meant for commands from shell_read, which has already read substitutions.
    """
    for seg in found:
        if seg == [TOO_MANY]:
            yield "unreadable", []
        shell = any(os.path.basename(t) in SHELLS for t in seg)
        for i, t in enumerate(seg):
            name = os.path.basename(t.lstrip("`$")).lower()
            if name in ("git", "gh", "curl"):
                yield name, seg[i + 1:]
            elif name == "git-push":
                yield "git", ["push"] + seg[i + 1:]
            nested = not run_only and (shell or "$(" in t or "`" in t)
            if depth < 3 and (" " in t or "\n" in t) and nested:
                commands, parsed = shell_read(t)
                if shell and not parsed and re.search(r"\bg(it|h)\b", t):
                    yield "unreadable", []  # the guard asks
                yield from calls_in([w for w, _ in commands], depth + 1)
                try:
                    yield from calls(t, depth + 1)
                except ValueError:
                    pass
        for text in run_text(seg) if run_only and depth < 3 else []:
            commands, _ = shell_read(text)
            yield from calls_in([w for w, _ in commands], depth + 1, run_only)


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


# Branch, release and repository deletion through 'gh api' (work folder 075).
API_DELETE_PATH = re.compile(
    r"(^|/)git/refs(/|$)|(^|/)releases(/|$)|(^|/)repos/[^/]+/[^/]+$|(^|/)repositories/[^/]+$")
DELETE_MUTATION = re.compile(r"\bdelete(Ref|Repository)\b")


def api_methods(opts):
    """Every method named by an option or override header, upper case."""
    methods = [v.upper() for k, v in opts if k == "method"]
    return methods + [v.partition(":")[2].strip().upper() for k, v in opts
                      if k == "header" and "method-override" in v.lower()]


# Forced ref updates through 'gh api' (work folder 077).
REF_PATH = re.compile(r"(^|/)git/refs(/|$)")
MAIN_REF = re.compile(r"(^|/)git/refs/heads/(main|master)$")


def api_force(args):
    """'deny' or 'ask' for a 'gh api' call that moves a ref by force, or may."""
    words, opts = api_parts(args)
    if words[:1] != ["api"] or len(words) < 2:
        return None
    endpoint = words[1]
    path = api_path(endpoint)
    fields = [v.partition("=")[::2] for k, v in opts if k in ("raw", "typed")]
    forced = [v for name, v in fields if name == "force"]
    true = any(v.lower() == "true" for v in forced)
    if path.split("/")[-1] == "graphql":
        queries = " ".join(v for name, v in fields if name == "query")
        if re.search(r"\bupdateRefs\b", queries):
            return "deny"
        if re.search(r"\bupdateRef\b", queries):
            return "deny" if true or re.search(r"\bforce\s*:\s*true\b", queries) else "ask"
        return None
    methods = api_methods(opts)
    if "PATCH" not in methods and not any("$" in m or "`" in m for m in methods):
        return None
    unknown = "$" in path or "`" in path
    true = true or bool(re.search(r"(?i)[?&]force=true\b", unquote(endpoint)))
    if not REF_PATH.search(path):
        return "ask" if unknown and (true or forced) else None
    if true:
        return "deny" if "PATCH" in methods else "ask"
    hidden = (any(k == "input" for k, _ in opts) or any("$" in n for n, _ in fields)
              or any("$" in v or "`" in v or v.startswith("@") for v in forced))
    return "ask" if hidden or unknown or MAIN_REF.search(path) else None


def api_delete(args):
    """'deny' or 'ask' for a 'gh api' call that deletes or may delete, else None."""
    words, opts = api_parts(args)
    if words[:1] != ["api"] or len(words) < 2:
        return None
    endpoint = words[1]
    path = api_path(endpoint)
    if path.split("/")[-1] == "graphql":
        return "deny" if any(k in ("raw", "typed") and DELETE_MUTATION.search(v)
                             for k, v in opts) else None
    # Any DELETE counts, whatever its order among repeated options.
    methods = api_methods(opts)
    unknown = any("$" in m or "`" in m for m in methods)
    if "DELETE" not in methods and not unknown:
        return None
    if API_DELETE_PATH.search(path):
        return "deny" if "DELETE" in methods else "ask"
    return "ask" if "$" in path or "`" in path else None


# Deletes through curl against GitHub (work folder 077). Short options that take a value.
CURL_SHORT = set("dFHXouAebcDEKmrTUwxyYzCPQth")
CURL_DATA = ("data", "data-raw", "data-binary", "data-ascii", "data-urlencode", "json")
# Other long options that take a value, so that a value is not read as a URL.
CURL_VALUED = frozenset((
    "output", "user", "user-agent", "referer", "cookie", "cookie-jar", "dump-header",
    "cert", "key", "cacert", "capath", "config", "max-time", "connect-timeout", "retry",
    "retry-delay", "retry-max-time", "upload-file", "write-out", "proxy", "proxy-user",
    "range", "form", "form-string", "oauth2-bearer", "unix-socket", "resolve",
    "connect-to", "stderr", "trace", "trace-ascii", "output-dir", "limit-rate"))
GITHUB_HOSTS = ("api.github.com", "uploads.github.com", "github.com")
CURL_MUTATION = re.compile(r"\b(deleteRef|deleteRepository|updateRefs)\b")
CURL_FORCE = re.compile(r"""(?i)\bforce\\?["']?\s*[:=]\s*\\?["']?true\b""")
CURL_FILE_BODY = ("upload-file", "form", "form-string")


def curl_parts(args):
    """(URL arguments, [(kind, value)] options) for the words after 'curl'."""
    urls, opts = [], []
    short = {"X": "method", "H": "header", "d": "data", "T": "file", "F": "file", "K": "config"}
    k = 0
    while k < len(args):
        t = args[k]
        k += 1
        if t.startswith("--"):
            name, eq, val = t[2:].partition("=")
            kind = {"request": "method", "header": "header", "url": "url",
                    "config": "config"}.get(name)
            kind = "data" if name in CURL_DATA else kind
            kind = "file" if name in CURL_FILE_BODY else kind
            if kind or name in CURL_VALUED:
                if not eq:
                    val = args[k] if k < len(args) else ""
                    k += 1
                if kind == "url":
                    urls.append(val)
                elif kind:
                    opts.append((kind, val))
        elif t.startswith("-") and len(t) > 1:
            for i, ch in enumerate(t[1:], 1):
                if ch in CURL_SHORT:
                    val = t[i + 1:]
                    if not val:
                        val = args[k] if k < len(args) else ""
                        k += 1
                    if ch in short:
                        opts.append((short[ch], val))
                    break
        else:
            urls.append(t)
    return urls, opts


def curl_delete(args):
    """'deny' or 'ask' for a curl call that deletes on GitHub or may, else None."""
    urls, opts = curl_parts(args)
    methods = api_methods(opts)
    unknown = any("$" in m or "`" in m for m in methods)
    mutation = any(k == "data" and CURL_MUTATION.search(v) for k, v in opts)
    result = None
    for url in urls:
        m = re.match(r"(?:[a-zA-Z][a-zA-Z0-9+.-]*://)?([^/?#]*)(.*)", url, re.S)
        host = m[1].rpartition("@")[2].partition(":")[0].rstrip(".").lower()
        hidden = "$" in m[1] or "`" in m[1]
        if host not in GITHUB_HOSTS and not hidden:
            continue
        path = api_path(m[2])
        if path.split("/")[-1] == "graphql" and mutation:
            return "deny"
        if "DELETE" not in methods and not unknown:
            continue
        if API_DELETE_PATH.search(path):
            if "DELETE" in methods and not hidden:
                return "deny"
            result = "ask"
        elif "$" in path or "`" in path or (hidden and not path):
            result = "ask"
    return result


def curl_force(args):
    """'deny' or 'ask' for a curl call that moves a GitHub ref by force, or may.

    The same rules as api_force, for a PATCH or an updateRef mutation sent by curl.
    """
    urls, opts = curl_parts(args)
    methods = api_methods(opts)
    data = [v for k, v in opts if k == "data"]
    forced = any(CURL_FORCE.search(v) for v in data)
    # A body from a file or a variable cannot be read.
    hidden_body = any(k == "file" for k, _ in opts) or any(
        v.startswith(("@", "$", "`")) for v in data)
    unknown_method = any("$" in m or "`" in m for m in methods)
    result = None
    for url in urls:
        m = re.match(r"(?:[a-zA-Z][a-zA-Z0-9+.-]*://)?([^/?#]*)(.*)", url, re.S)
        host = m[1].rpartition("@")[2].partition(":")[0].rstrip(".").lower()
        hidden = "$" in m[1] or "`" in m[1]
        if host not in GITHUB_HOSTS and not hidden:
            continue
        path = api_path(m[2])
        if path.split("/")[-1] == "graphql":
            if any(re.search(r"\bupdateRef\b", v) for v in data):
                if forced:
                    return "deny"
                result = "ask"
            elif hidden_body:
                result = "ask"
            continue
        if "PATCH" not in methods and not unknown_method:
            continue
        true = forced or bool(re.search(r"(?i)[?&]force=true\b", unquote(url)))
        unknown = "$" in path or "`" in path or (hidden and not path)
        if not REF_PATH.search(path):
            if unknown and (true or hidden_body):
                result = "ask"
            continue
        if true and "PATCH" in methods and not hidden:
            return "deny"
        if true or hidden_body or unknown or hidden or MAIN_REF.search(path):
            result = "ask"
    return result


# Merges, content writes and repository administration (work folder 077), judged
# the same way for 'gh api' and curl. Reads are never stopped here.
ADMIN_PATH = re.compile(
    r"(^|/)(repos/[^/]+/[^/]+|repositories/[^/]+)/"
    r"(transfer$|collaborators(/|$)|branches/.+/protection(/|$))")
REPO_PATH = re.compile(r"(^|/)(repos/[^/]+/[^/]+|repositories/[^/]+)$")
CONTENTS_PATH = re.compile(r"(^|/)repos/[^/]+/[^/]+/contents(/|$)")
REPO_SETTINGS = {"visibility", "private", "security_and_analysis"}
ADMIN_MUTATION = re.compile(
    r"\b((create|update|delete)BranchProtectionRule|(update|delete)RepositoryRuleset)\b")
# Rulesets protect main. Group 3 names one existing ruleset.
RULESET_PATH = re.compile(
    r"(^|/)(repos/[^/]+/[^/]+|repositories/[^/]+|orgs/[^/]+|enterprises/[^/]+)"
    r"/rulesets(/[^/]+)?$")
SCAN_SETUP_PATH = re.compile(
    r"(^|/)(repos/[^/]+/[^/]+|repositories/[^/]+)/code-scanning/default-setup$")
SCAN_FLAG = re.compile(r"--enable-(secret-scanning(-push-protection)?|advanced-security)=(.*)")
COMMIT_MUTATION = re.compile(r"\bcreateCommitOnBranch\b")


def unsure_branch(value):
    """True if a content write to this branch may reach main or master."""
    b = strip_heads(value.strip().lower())
    return b in ("", "head") + PROTECTED or b.startswith("@") or "$" in b or "`" in b


def api_change(path, methods, fields, hidden):
    """'deny', 'ask' or None for a REST call. fields are the readable body pairs;
    hidden is true when some of the body cannot be read."""
    if not methods - {"GET", "HEAD"}:
        return None
    sure = not any("$" in m or "`" in m for m in methods)
    names = {n.partition("[")[0] for n, _ in fields}
    if ADMIN_PATH.search(path) or (REPO_PATH.search(path) and names & REPO_SETTINGS):
        return "deny" if sure else "ask"
    ruleset = RULESET_PATH.search(path)
    if ruleset:  # changing or removing one is denied, adding one asks
        return "deny" if sure and ruleset[3] else "ask"
    if SCAN_SETUP_PATH.search(path):
        states = [v for n, v in fields if n == "state"]
        if "not-configured" in states:
            return "deny" if sure else "ask"
        return "ask" if hidden or any(s.startswith(("$", "`", "@")) for s in states) else None
    if MERGE_PATH.search(path) or re.search(r"(^|/)pulls/[^/]+/[$`]", path):
        return "ask"
    if REPO_PATH.search(path):
        return "ask" if hidden and ("PATCH" in methods or not sure) else None
    if CONTENTS_PATH.search(path):
        branches = [v for n, v in fields if n == "branch"]
        if hidden or not branches or any(map(unsure_branch, branches)):
            return "ask"
    return None


def api_admin(args):
    """api_change for the words of a 'gh api' call."""
    words, opts = api_parts(args)
    if words[:1] != ["api"] or len(words) < 2:
        return None
    path = api_path(words[1])
    fields = [v.partition("=")[::2] for k, v in opts if k in ("raw", "typed")]
    has_input = any(k == "input" for k, _ in opts)
    if path.split("/")[-1] == "graphql":
        queries = " ".join(v for name, v in fields if name == "query")
        if ADMIN_MUTATION.search(queries):
            return "deny"
        return "ask" if COMMIT_MUTATION.search(queries) else None
    methods = set(api_methods(opts)) or {"POST" if fields or has_input else "GET"}
    return api_change(path, methods, fields, has_input or any("$" in n for n, _ in fields))


def curl_body(data):
    """(pairs, hidden) for curl's data arguments, read as JSON or as a form."""
    fields, hidden = [], False
    for v in data:
        if v.startswith(("@", "$", "`")):
            hidden = True
            continue
        try:
            body = json.loads(v)
        except (ValueError, RecursionError):
            if v.lstrip().startswith(("{", "[")):
                hidden = True
            else:
                fields += [pair.partition("=")[::2] for pair in v.split("&")]
            continue
        if isinstance(body, dict):
            fields += [(k, x if isinstance(x, str) else json.dumps(x)) for k, x in body.items()]
    return fields, hidden


def curl_admin(args):
    """api_change for a curl call to GitHub, and 'ask' for unread curl options."""
    urls, opts = curl_parts(args)
    targets = []
    for url in urls:
        m = re.match(r"(?:[a-zA-Z][a-zA-Z0-9+.-]*://)?([^/?#]*)(.*)", url, re.S)
        host = m[1].rpartition("@")[2].partition(":")[0].rstrip(".").lower()
        hidden = "$" in m[1] or "`" in m[1]
        if host in GITHUB_HOSTS or hidden:
            targets.append((api_path(m[2]), hidden))
    # Options read from a file may name any method, body or address.
    if any(k == "config" for k, _ in opts) and (targets or not urls):
        return "ask"
    data = [v for k, v in opts if k == "data"]
    upload = any(k == "file" for k, _ in opts)
    methods = set(api_methods(opts))
    if not methods:
        get = any(a == "--get" or re.match(r"-[sSfLkvi]*G", a) for a in args)
        methods = {"GET" if get else "PUT" if upload else "POST" if data else "GET"}
    fields, hidden_body = curl_body(data)
    result = None
    for path, hidden in targets:
        if path.split("/")[-1] == "graphql":
            text = " ".join(data)
            verdict = ("deny" if ADMIN_MUTATION.search(text) else "ask"
                       if COMMIT_MUTATION.search(text) or MERGE_MUTATION.search(text) else None)
        else:
            verdict = api_change(path, methods, fields, hidden_body or upload)
        if verdict == "deny" and not hidden:
            return "deny"
        result = "ask" if verdict else result
    return result


def repo_edit(args):
    """'deny' or 'ask' for a 'gh repo edit' that turns scanning off, or may."""
    if [a for a in args if not a.startswith("-")][:2] != ["repo", "edit"]:
        return None
    values = [m[3].lower() for m in map(SCAN_FLAG.fullmatch, args) if m]
    if any(v in ("false", "f", "0") for v in values):
        return "deny"
    return "ask" if any("$" in v or "`" in v for v in values) else None


def removes(name, args):
    """True for a branch, release or repository deletion, or a hard reset.

    The deny-list sees these when typed directly; this covers 'bash -c' and 'eval'.
    """
    if name == "gh":
        words = [w for i, w in enumerate(args) if not w.startswith("-")
                 and (i == 0 or args[i - 1] not in ("-R", "--repo"))]
        return words[:1] in (["release"], ["repo"]) and words[1:2] != [] \
            and words[1].startswith("delete")
    if name != "git":
        return False
    k = 0
    while k < len(args) and args[k].startswith("-"):
        k += 2 if args[k] in GIT_VALUED else 1
    sub = args[k:k + 1]
    opts = list(takewhile(lambda a: a != "--", args[k + 1:]))
    if sub == ["reset"]:
        return any(len(a) > 2 and "--hard".startswith(a) for a in opts)
    return sub == ["branch"] and any(
        len(a) > 2 and "--delete".startswith(a) if a.startswith("--")
        else a.startswith("-") and set("dD") & set(a[1:].split("u")[0]) for a in opts)


def proven_push(cmd, cwd):
    """True only for one simple push that cannot reach main or master."""
    norm = walk(cmd)
    if norm is None:
        return False
    g = git_parts(shlex.split(norm), cwd, None, anywhere=True)
    return bool(g and g[0][:1] == ["push"] and push_allowed(g[0][1:], g[1]))


def guard(cmd, cwd):
    """'deny', 'ask' or 'ok' (no opinion) for a command."""
    text = readable(cmd)
    unreadable = False
    try:
        whole = list(calls(text))
    except ValueError:
        whole, unreadable = [], True
    readings = [(text, whole)] + [(line, line_calls(line)) for line in heredoc_lines(text)]
    commands, parsed = shell_read(uncontinued(cmd))
    lexed = list(calls_in([words for words, _ in commands]))
    readings.append((text, lexed))
    found = [call for _, group in readings for call in group]
    pushes = [p for n, a in found if n == "git" for p in [push_args(a)] if p is not None]
    api = {api_delete(a) for n, a in found if n == "gh"}
    # Work folder 077 checks read only what runs, not text a message quotes.
    run = list(calls_in([words for words, _ in commands], run_only=True))
    api |= {check(a) for n, a in run if n == "gh"
            for check in (api_delete, api_force, api_admin, repo_edit)}
    api |= {check(a) for n, a in run if n == "curl"
            for check in (curl_delete, curl_force, curl_admin)}
    if (any(destructive(p) for p in pushes) or "deny" in api
            or any(removes(n, a) for n, a in run)):
        return "deny"
    if ("ask" in api or any(n == "unreadable" for n, _ in found)
            or any(n == "gh" and is_merge(a) for n, a in found)
            or any(api_merge_in(t, group) for t, group in readings)):
        return "ask"
    if pushes and not proven_push(cmd, cwd):
        return "ask"
    # Unreadable quoting: ask if it looks like a push or merge.
    if unreadable and re.search(
            r"\bgit\b[\s\S]*\bpush\b|\bgh\b[\s\S]*([Mm]erge|enqueuePullRequest)", text):
        return "ask"
    # What cannot be parsed is not let through.
    if not parsed and re.search(r"\bg(it|h)\b", text):
        return "ask"
    return "ok"


def main():
    if os.environ.get("_HOOK_MODE") == "mcp":
        return mcp_main()
    if os.environ.get("_HOOK_MODE") == "guard":
        print(guard(os.environ.get("_HOOK_ACTION", ""), os.environ.get("_HOOK_CWD", "")))
        return
    if os.environ.get("_HOOK_MODE") == "lines":  # extra text for the hook's deny-list
        action = os.environ.get("_HOOK_ACTION", "")
        for line in heredoc_lines(readable(action)):
            print(QUOTED.sub(" ", line))
        for _, bare in shell_read(uncontinued(action))[0]:
            print(" ".join(bare))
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
