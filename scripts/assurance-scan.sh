#!/usr/bin/env bash
# assurance-scan.sh <tree> [--excludes "dir1 dir2 ..."]
# Exit 1 for proof holes, 2 for scan errors. Inventory is advisory.
# Isolated mode keeps the checkout off Python's import path.
set -euo pipefail
exec python3 -I - "$@" <<'PY'
import argparse
from fnmatch import fnmatchcase
import json
import os
from pathlib import Path
import re
import subprocess
import sys


# Lean 4.35 Init/Meta/Defs.lean: isIdFirst and isIdRest, including the
# exclusions in isLetterLike. Superscripts such as ² can be postfix notation.
ID_FIRST = (
    r"A-Za-z_\u00c0-\u00d6\u00d8-\u00f6\u00f8-\u017f"
    r"\u0391-\u039f\u03a1-\u03a2\u03a4-\u03a9\u03b1-\u03ba\u03bc-\u03fb"
    r"\u1f00-\u1ffe\u2100-\u214f\U0001d49c-\U0001d59f"
)
ID_REST = ID_FIRST + r"0-9'!?\u2080-\u2089\u2090-\u209c\u1d62-\u1d6a\u2c7c"
IDENT = rf"[{ID_FIRST}][{ID_REST}]*"
IDENTIFIER = re.compile(IDENT)
NAME_PART = rf"(?:{IDENT}|«[^»]*»)"
NAME = rf"{NAME_PART}(?:\.{NAME_PART})*"

# Search for delimiters only in code. Backticks quote Lean names (e.g. a
# metaprogram checking `sorryAx), and a '"' character isn't a string opener.
SPECIAL = re.compile(
    r"--[^\n]*|/-"
    rf"|`{NAME}|«[^»]*»"
    rf"|(?<![{ID_REST}])'(?:\\.|[^'\\\n])'"
    rf'|(?<![{ID_REST}])r#*"'
    r'|"|[{}()]'
)
BLOCK = re.compile(r'/-|-/')
STRING = re.compile(r'(?:[^"\\]|\\.)*"', re.S)
PROOF_START = re.compile(rf"(?<![{ID_REST}.])(?:by\??|decreasing_by)(?![{ID_REST}])")

# Lean's interpolatedStr(term) syntax includes diagnostic macros with a
# trace class, an error name, or a syntax reference before the string.
REF = r"(?:\S+|\(.*\))"
INTERPOLATOR = re.compile(
    rf"(?<![{ID_REST}.])[!?]*(?:"
    r"(?:s|m|f|v|println|reportIssue|reportDbgIssue|reportEMatchIssue)!|dbg_trace|throwError"
    rf"|(?:Macro\.trace|trace|trace_goal)\[\s*{NAME}\s*\]"
    rf"|throwErrorAt\s+{REF}"
    rf"|(?:throwNamedError|logNamedError|logNamedWarning)(?:At\s+{REF})?\s+{NAME}\.?"
    r")$", re.S
)
INTERPOLATED = re.compile(r'(?:[^"{\\]|\\.)*["{]', re.S)


def is_interpolated(code, start, end):
    # Match the prefix after masking any intervening comments.
    macro = INTERPOLATOR.search(''.join(code[start:end]).rstrip())
    if not macro:
        return False
    # Init/Tactics.lean takes a plain str for the tactic form.
    return macro.group() != 'dbg_trace' or not tactic_position(code, start + macro.start())


def lean_code(path, text):
    """Mask non-code spans, retaining newlines and code on either side."""
    code = list(text)
    braces = []  # brace depth of each nested interpolated expression
    parens = []
    pos = 0
    prefix_start = 0
    while match := SPECIAL.search(text, pos):
        token, start, pos = match.group(), match.start(), match.end()
        if token == '(':
            # Only ...At macros take a reference before their message. Strings
            # inside that argument belong to the inner expression.
            prefix = ''.join(code[prefix_start:start]).rstrip()
            parens.append(prefix_start if prefix.endswith('At') else None)
            prefix_start = pos
            continue
        if token == ')':
            outer = parens.pop() if parens else None
            prefix_start = pos if outer is None else outer
            continue
        if token in ('{', '}'):
            if not braces:
                continue
            braces[-1] += 1 if token == '{' else -1
            if braces[-1]:
                continue
            braces.pop()  # resume interpolated text after the closing brace
        if token == '/-':
            depth = 1
            while depth:
                delimiter = BLOCK.search(text, pos)
                if not delimiter:
                    raise ValueError(f"{path}: unterminated block comment")
                depth += 1 if delimiter.group() == '/-' else -1
                pos = delimiter.end()
        elif token.startswith('r'):
            closing = '"' + token[1:-1]
            end = text.find(closing, pos)
            if end < 0:
                raise ValueError(f"{path}: unterminated raw string")
            pos = end + len(closing)
        elif token in ('"', '}'):
            interpolated = token == '}' or is_interpolated(code, prefix_start, start)
            pattern = INTERPOLATED if interpolated else STRING
            end = pattern.match(text, pos)
            if not end:
                raise ValueError(f"{path}: unterminated string")
            pos = end.end()
            if text[pos - 1] == '{':
                braces.append(1)
        elif token == '«sorryAx»':
            continue  # escaping the identifier still references the axiom
        if not token.startswith(('--', '/-')):
            prefix_start = pos
        code[start:pos] = re.sub(r'[^\n]', ' ', text[start:pos])
        if token.startswith(('"', "'", 'r')):
            code[start] = '"'  # retain a literal argument, e.g. admit "ok"
    if braces:
        raise ValueError(f"{path}: unterminated string interpolation")
    return ''.join(code)


# Both admit and dbg_trace have term and tactic uses.
TACTIC_PREFIX = re.compile(
    rf"(?<![{ID_REST}.])(?:by\??|decreasing_by|try|all_goals|any_goals|focus|"
    r"repeat|repeat1?'|iterate(?:\s+[0-9]+)?|classical|fail_if_success|show_term|"
    r"with_reducible(?:_and_instances)?|with_implicit|with_unfolding_(?:all|none)|"
    r"decreasing_with|unhygienic|disch(?:arger)?\s*:=|set_option\s+.+\s+in)$"
    r"|(?:^|[\s(>;|{])\.$|(?:<;>|·)$"
)
DECLARATION = re.compile(
    r"(?:^|\s)(?:def|theorem|lemma|example|abbrev|instance|class|structure|inductive|opaque)\s"
)
TERM_START = rf"(?:(?<![{ID_REST}])(?:exact|apply|refine|return)|:=)"
TERM_PREFIX = re.compile(rf"{TERM_START}$")
BRANCH_HEAD = rf"(?:match|if)(?![{ID_REST}])"
TERM_BRANCH = re.compile(rf"{TERM_START}\s+{BRANCH_HEAD}")
TERM_ARGUMENT = re.compile(rf'(?!(?:else|then|where)(?![{ID_REST}]))[{ID_FIRST}0-9(⟨\["]|<\|')
TACTIC_BRANCH = re.compile(rf"(?<![{ID_REST}.])(?:then|else)$|(?:=>|;|\|)$")


def preceding_lines(code, end):
    """Walk masked code back from a candidate tactic, one line at a time."""
    while end >= 0:
        start = end
        while start and code[start - 1] != "\n":
            start -= 1
        yield ''.join(code[start:end]).rstrip()
        end = start - 1


def tactic_position(code, pos, after=""):
    lines = preceding_lines(code, pos)
    before = next(lines).rstrip(" \t\r({")
    if TACTIC_PREFIX.search(before):
        return True
    # A branch or a new line can introduce either a term or a tactic.
    if before and not TACTIC_BRANCH.search(before):
        return False
    if after.startswith("=>") or TERM_ARGUMENT.match(after):
        return False

    lines = filter(None, lines)
    if not before:
        before = next(lines, "")
        if TERM_PREFIX.search(before):
            return False

    # Skip sibling arms and their indented bodies to reach the branch head.
    if before.endswith(("=>", "then", "else")):
        if before.endswith("=>"):
            arm_indent = indent = len(before) - len(before.lstrip())
            while indent > arm_indent or (indent == arm_indent and before.lstrip().startswith("|")):
                before = next(lines, "")
                indent = len(before) - len(before.lstrip())
            before = before.partition("|")[0]
        if TERM_BRANCH.search(before):
            return False
        if re.match(BRANCH_HEAD, before.lstrip()):
            before = next(lines, "")
            if TERM_PREFIX.search(before):
                return False

    while before is not None:
        if PROOF_START.search(before):
            return True
        if DECLARATION.search(before):
            return False
        before = next(lines, None)
    return False


def has_hole(line, code, offset):
    if 'sorry' not in line and 'admit' not in line:
        return False
    for match in IDENTIFIER.finditer(line):
        if match.group() in ('sorry', 'sorryAx'):
            return True
        if match.group() == 'admit' and tactic_position(
            code, offset + match.start(), line[match.end():].lstrip()
        ):
            return True
    return False


def read(path, *, newline=None):
    try:
        with path.open(encoding="utf-8", newline=newline) as stream:
            return stream.read()
    except UnicodeDecodeError as error:
        raise ValueError(f"{path}: {error}") from error


def files(directory, excludes, vendored):
    # scandir propagates traversal errors. Never follow checkout symlinks.
    with os.scandir(directory) as entries:
        for entry in sorted(entries, key=lambda e: e.name):
            path = Path(entry.path)
            if entry.is_dir(follow_symlinks=False):
                if entry.name == "third_party" and len(path.parts) <= 3 and excludes:
                    count = sum(1 for _ in files(path, [], vendored))
                    kb = subprocess.check_output(["du", "-sk", "--", path]).split()[0].decode()
                    vendored.append(f"{path} ({count} files, {kb} KB)")
                if not any(fnmatchcase(entry.name, pattern) for pattern in excludes):
                    yield from files(path, excludes, vendored)
            elif entry.is_file(follow_symlinks=False):
                yield path
            elif excludes and entry.name.endswith(".lean"):
                raise ValueError(f"{path}: expected a regular Lean source file")


def capture(pattern, text):
    match = re.search(pattern, text)
    return match.group(1) if match else "unparsed"


def json_pin(data, *keys):
    for key in keys:
        data = data.get(key) if isinstance(data, dict) else None
    return data if isinstance(data, str) and data else "unparsed"


def pins(paths):
    bazel = Path(".bazelversion")
    yield f"bazel:            {read(bazel).strip() if bazel in paths else 'n/a'}"
    for path in paths:
        if path.parts[-2:] == ("nix", "sources.json") or path.name == "nixpkgs.json":
            try:
                data = json.loads(read(path))
            except json.JSONDecodeError as error:
                raise ValueError(f"{path}: {error}") from error
            rev = json_pin(data, "rev") if path.name == "nixpkgs.json" else json_pin(data, "nixpkgs", "rev")
            yield f"nixpkgs:          {rev}  ({path})"
            if path.name == "sources.json":
                version = json_pin(data, "lean", "version")
                rev = json_pin(data, "lean", "rev")
                yield f"lean:             {version} @ {rev}  ({path})"
        elif path.name == "nixpkgs.nix":
            text = read(path)
            rev = capture(r'leanUpstreamStdRev = "([0-9a-f]{7,})"', text)
            version = capture(r'version = "([^"]+)"', text)
            yield f"lean:             {version} @ {rev}  ({path})"
    module = Path("MODULE.bazel")
    if module in paths:
        text = read(module)
        if hacl := re.search(r'hacl-star-([0-9a-f]+)', text):
            sha = capture(r'hacl-star/archive[^)]*?sha256 = "([^"]+)"', text)
            yield f"hacl-star:        {hacl.group(1)} (sha256 {sha})"
        yield "bazel_dep pins:"
        for line in text.splitlines():
            if line.startswith("bazel_dep("):
                yield f"  {line}"
        if sdk := re.search(r'go_sdk\.download\(version = "([^"]+)"', text):
            yield f"go sdk:           {sdk.group(1)}"
    for path in paths:
        if path.name == "lean-toolchain":
            yield f"lean-toolchain:   {read(path).strip()}  ({path})"


def scan(args):
    report = Path.cwd() / "assurance-report.md"
    report.unlink(missing_ok=True)  # Don't publish a stale report if a read fails.
    os.chdir(args.tree)
    excludes = " ".join(args.excludes).split()
    holes, c_files, vendored = [], [], []
    theorems, axioms, unsafes, externs, partials = [], [], [], [], []
    declarations = [
        (theorems, re.compile(r"(?:^|\s)(?:theorem|lemma)\s")),
        (axioms, re.compile(r"(?:^|\s)axiom\s")),
        (unsafes, re.compile(r"(?:^|\s)unsafe\s")),
        (externs, re.compile(r"@\[extern")),
        (partials, re.compile(rf"(?<![{ID_REST}])partial\s+(?:def|instance)(?![{ID_REST}])")),
    ]
    paths = list(files(Path("."), excludes, vendored))
    for path in paths:
        if path.name.endswith(".lean"):
            # Only LF ends a Lean line comment. Preserve isolated CRs.
            text = read(path, newline="")
            lines = text.split("\n")
            code = lean_code(path, text)
            offset = 0
            for number, line in enumerate(code.split("\n"), 1):
                location = f"{path}:{number}:{lines[number - 1]}"
                if has_hole(line, code, offset):
                    holes.append(location)
                offset += len(line) + 1
                for matches, pattern in declarations:
                    if pattern.search(line):
                        matches.append(location)
        elif path.suffix in {".c", ".h", ".cc", ".cpp", ".hpp"}:
            count = path.read_bytes().count(b"\n")
            c_files.append(f"{path} ({count} lines)")

    classes = [
        ("`sorry` / `admit` / `sorryAx`", "Proof holes (sorry, admit, sorryAx)", "**fails the scan**", holes),
        ("`theorem` / `lemma`", "Theorems and lemmas", "counted", theorems),
        ("`axiom`", "Axioms", "listed", axioms),
        ("`unsafe`", "Unsafe declarations", "listed", unsafes),
        ("`@[extern]` (FFI)", "FFI surface (@[extern])", "listed", externs),
        ("`partial def/instance`", "Partial definitions (unproven termination)", "listed", partials),
        ("handwritten C/C++ files", "Handwritten C/C++", "inventoried", c_files),
        ("vendored trees", "Vendored trees", "inventoried", vendored),
    ]
    repo = os.environ.get("GITHUB_REPOSITORY") or Path.cwd().name
    output = [
        f"# Assurance report — {repo}", "",
        f"Excluded from source classes: `{' '.join(excludes)}` (vendored code is inventoried separately).",
        "", "| Class | Count | Policy |", "| --- | --- | --- |",
    ]
    for label, _, policy, matches in classes:
        output.append(f"| {label} | {len(matches)} | {policy} |")
    for _, title, _, matches in classes:
        output.extend(["", f"<details><summary><b>{title}</b> — {len(matches)} occurrence(s)</summary>", ""])
        output.extend(["```", *matches, "```"] if matches else ["_none_"])
        output.extend(["", "</details>"])
    output.extend(["", "## Toolchain and dependency pins", "", "```", *pins(paths), "```", ""])
    markdown = "\n".join(output)
    report.write_text(markdown, encoding="utf-8")
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a", encoding="utf-8") as stream:
            stream.write(markdown)

    if holes:
        print("ASSURANCE FAIL: proof holes present:", *holes, sep="\n", file=sys.stderr)
        return 1
    print("assurance scan clean: no proof holes outside excluded directories")
    return 0


parser = argparse.ArgumentParser(prog="assurance-scan.sh")
parser.add_argument("tree")
parser.add_argument("--excludes", action="append", default=["third_party bazel-* .lake .git"])
try:
    sys.exit(scan(parser.parse_args()))
except (OSError, ValueError, subprocess.CalledProcessError) as error:
    print(f"ASSURANCE ERROR: {error}", file=sys.stderr)
    sys.exit(2)
PY
