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
ID_REST_CHAR = re.compile(rf"[{ID_REST}]")
NAME_PART = rf"(?:{IDENT}|«[^»]*»)"
NAME = rf"{NAME_PART}(?:\.{NAME_PART})*"

# Search for delimiters only in code. Backticks quote Lean names (e.g. a
# metaprogram checking `sorryAx), and a '"' character isn't a string opener.
SPECIAL = re.compile(
    r"--[^\n]*|/-|[`«]|'(?:\\.|[^'\\\n])'"
    r'|r#*"|["{}()]'
)
QUOTED = re.compile(rf"`{NAME}|«[^»]*»")
PLAIN_QUOTED = re.compile(rf"`{IDENT}(?:\.{IDENT})*")
BLOCK = re.compile(r'/-|-/')
STRING = re.compile(r'(?:[^"\\]|\\.)*"', re.S)
PROOF_START = re.compile(rf"(?<![{ID_REST}.])(?:by\??|decreasing_by)(?![{ID_REST}])")
PROOF_WORDS = ('by', 'by?', 'decreasing_by')
BASE_NUM = r"0[xX][0-9a-fA-F_]+|0[bB][01_]*|0[oO][0-7_]+"
# Lean consumes the b in 0by (invalid binary) and 0x1by (hex), but not 1by.
# Skip punctuation like ! and ? only outside identifiers such as x!by.
TERM_TOKEN = re.compile(
    rf"\.\.\.?|\.[0-9]+|{BASE_NUM}"
    r"|[0-9][0-9_]*(?:\.(?=[0-9eE])[0-9_]*)?(?:[eE][+-]?[0-9][0-9_]*)?"
    rf"|\.?{IDENT}(?:\.{IDENT})*"  # Keep .., ... and .1 separate from a following proof.
)

# Lean's interpolatedStr(term) syntax includes diagnostic macros with a
# trace class, an error name, or a syntax reference before the string.
REF = r"\S+"  # parenthesized references have already been collapsed to ()
# All other quoted names are already masked. Never search for a missing ».
PART = rf"(?:{IDENT}|«sorryAx»)"
MASKED_NAME = rf"{PART}(?:\.{PART})*"
INTERPOLATOR = re.compile(
    r"(?:"
    r"(?:s|m|f|v|println|reportIssue|reportDbgIssue|reportEMatchIssue)!|dbg_trace|throwError"
    rf"|(?:Macro\.trace|trace|trace_goal)\[\s*{MASKED_NAME}\s*\]"
    rf"|throwErrorAt\s+{REF}"
    rf"|(?:throwNamedError|logNamedError|logNamedWarning)(?:At\s+{REF})?\s+{MASKED_NAME}\.?"
    r")$", re.S
)
INTERPOLATED = re.compile(r'(?:[^"{\\]|\\.)*["{]', re.S)


class Scope:
    """One file or interpolation body."""
    def __init__(self, line, interpolated=False):
        self.chars, self.line_nums = [], [line]
        self.parens, self.refs, self.term_spans = [], [], []
        self.prefix_start = self.checked = 0
        self.braces = 1
        self.traces = Context(interpolated)

    def append(self, chunk):
        self.chars.extend(chunk)
        if count := chunk.count('\n'):
            next_line = self.line_nums[-1] + 1
            self.line_nums.extend(range(next_line, next_line + count))

    def advance_term_paren(self):
        # Stop before a child opens and resume after it closes.
        if not self.parens or not self.parens[-1][1]:
            return False
        start = self.checked
        tokens = TERM_TOKEN.finditer(''.join(self.chars[start:]))
        proof = next((m for m in tokens if m[0] in PROOF_WORDS), None)
        self.term_spans.append((start, start + proof.start() if proof else len(self.chars)))
        self.parens[-1][1] = not proof
        return not proof

    def paren(self, token):
        term = self.advance_term_paren()
        if token == '(':
            prefix = ''.join(self.chars[self.prefix_start:])
            before = prefix.rsplit('\n', 1)[-1].rstrip()
            term = term or (TERM_PAREN.search(before) and not DISCH.search(prefix.rstrip()))
            # Collapse ...At references without re-reading nested arguments.
            self.refs.append(prefix + '()')
            outer = self.refs if prefix.rstrip().endswith('At') else []
            self.parens.append([outer, bool(term) and not before.endswith('`')])
            self.refs = []
        else:
            self.refs = self.parens.pop()[0] if self.parens else []
        self.chars.append(token)
        self.checked = self.prefix_start = len(self.chars)

    def checked_lines(self):
        self.advance_term_paren()
        self.term_spans.reverse()  # Consume disjoint spans from the left with pop().
        code = ''.join(self.chars)
        context, offset = Context(self.traces.interpolated, match_operator_by=True), 0
        for number, line in zip(self.line_nums, code.split('\n')):
            yield number, line, has_hole(line, code, offset, context, self.term_spans)
            offset += len(line) + 1


def token_start(source, i, first=None):
    # Only leading ! and ? are operators. In !x!s! the identifier is x!s!.
    j = i
    while j and source[j - 1] in '!?':
        j -= 1
    # An operator can also follow a numeral, as in 1!'('.
    if first == "'" and j < i:
        while j and source[j - 1] in '0123456789':
            j -= 1
    if j and ID_REST_CHAR.match(source[j - 1]):
        return False
    if j < i or first == "'":
        return True
    # Maximal munch consumes ... and .. before a possible field dot.
    while j and source[j - 1] == '.':
        j -= 1
    return (i - j) % 3 != 1


def lean_code(path, text):
    """Yield isolated interpolation bodies as they close, then the outer file."""
    scope, stack = Scope(1), []
    pos, last_close = 0, text.rfind('»')

    def is_interpolated():
        term = scope.advance_term_paren()
        tail = ''.join(scope.chars[scope.prefix_start:])
        prefix = (''.join(scope.refs) + tail).rstrip()
        macro = INTERPOLATOR.search(prefix)
        # An invalid macro prefix can still end in a real one, as in
        # xthrowErrorAt s!. Each form has a bounded number of arguments.
        while macro and not token_start(prefix, macro.start()):
            macro = INTERPOLATOR.search(prefix, macro.start() + 1)
        if not macro:
            return False
        # Init/Tactics.lean takes a plain str only for the tactic form.
        if macro.group() != 'dbg_trace' or term or prefix.endswith(('!', '?'), 0, macro.start()):
            return True
        index = scope.prefix_start + len(tail.rstrip()) - len('dbg_trace')
        return not scope.traces.tactic_position(scope.chars, index)

    while match := SPECIAL.search(text, pos):
        scope.append(text[pos:match.start()])
        token, start, pos = match.group(), match.start(), match.end()
        if token[0] in "'r" and not token_start(scope.chars, len(scope.chars), token[0]):
            scope.chars.append(token[0])
            pos = start + 1  # Reconsider the quote or any overlapping literal.
            continue
        if token in ('`', '«'):
            pattern = QUOTED if start < last_close else PLAIN_QUOTED
            quoted = pattern.match(text, start)
            if not quoted or quoted.group() == '«sorryAx»':
                scope.chars.append(token)
                continue
            token, pos = quoted.group(), quoted.end()
        if token in ('(', ')'):
            scope.paren(token)
            continue
        if token in ('{', '}'):
            if stack:
                scope.braces += 1 if token == '{' else -1
            if scope.braces:
                scope.chars.append(token)
                continue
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
        if token in ('"', '}'):
            line = scope.line_nums[-1]
            if token == '}':
                yield scope, False
                scope = stack.pop()
                interpolated = True
            else:
                interpolated = is_interpolated()
            end = (INTERPOLATED if interpolated else STRING).match(text, pos)
            if not end:
                raise ValueError(f"{path}: unterminated string")
            line += text.count('\n', pos, end.end())
            pos = end.end()
            if text[pos - 1] == '{':
                stack.append(scope)
                scope = Scope(line, interpolated=True)
                continue
            # One placeholder per string, even for deeply nested multiline terms.
            scope.chars.append('"')
            if line != scope.line_nums[-1]:
                scope.chars.append('\n')
                scope.line_nums.append(line)
            scope.chars.append(' ')
            scope.checked = len(scope.chars)
        else:
            mask = re.sub(r'[^\n]', ' ', text[start:pos])
            if token.startswith(("'", 'r')):
                mask = '"' + mask[1:]
            elif token.startswith('«') and start and text[start - 1] == '.':
                mask = '_' + mask[1:]  # Keep by.«foo» qualified.
            scope.append(mask)
        if not token.startswith(('--', '/-')):
            scope.prefix_start, scope.refs = len(scope.chars), []
    if stack:
        raise ValueError(f"{path}: unterminated string interpolation")
    scope.append(text[pos:])
    yield scope, True


# Both admit and dbg_trace have term and tactic uses.
TACTIC_PREFIX = re.compile(
    rf"(?<![{ID_REST}.])(?:by\??|decreasing_by|try|all_goals|any_goals|focus|"
    r"repeat|repeat1?'|iterate(?:\s+[0-9]+)?|classical|fail_if_success|show_term|"
    r"with_reducible(?:_and_instances)?|with_implicit|with_unfolding_(?:all|none)|"
    r"decreasing_with|unhygienic|disch(?:arger)?\s*:=|set_option\s+.+\s+in)$"
    r"|(?:^|[\s(>;|{])\.$|(?:<;>|·)$"
)
SET_OPTION = re.compile(rf"(?<![{ID_REST}.])set_option\s")
TERM_START = rf"(?:(?<![{ID_REST}])(?:exact|apply|refine|return)|:=)"
# Only a parenthesized term extends the prefix rule to refine'.
TERM_PAREN = re.compile(rf"(?<!\.)(?:{TERM_START}|(?<![{ID_REST}])refine')$")
DISCH = re.compile(rf"(?<![{ID_REST}.])disch(?:arger)?\s*:=$")
DECLARATION = re.compile(
    r"(?:^|\s)(?:def|theorem|lemma|example|abbrev|instance|class|structure|inductive|opaque)\s"
)
TERM_PREFIX = re.compile(rf"{TERM_START}$")
BRANCH_HEAD = rf"(?:match|if)(?![{ID_REST}])"
TERM_BRANCH = re.compile(rf"{TERM_START}\s+{BRANCH_HEAD}")
TERM_ARGUMENT = re.compile(rf'(?!(?:else|then|where)(?![{ID_REST}]))[{ID_FIRST}0-9(⟨\["]|<\|')
BAR = r"(?<![<|])\|(?![|>])"  # exclude <|, || and |>
TACTIC_BRANCH = re.compile(rf"(?<![{ID_REST}.])(?:then|else)$|(?:=>|;|{BAR})$")
FOLLOWING = re.compile(r'\s*(.{0,6})')  # where + one identifier character
DELIMITERS = r"[()\[\]{}⟨⟩‹›⦃⦄]"
FILE_TOKEN = re.compile(DELIMITERS + "|" + PROOF_START.pattern)
CONTEXT_TOKEN = re.compile(DELIMITERS + "|" + TERM_TOKEN.pattern)
BRACED = re.compile(r"\s*\{")
TACTIC_IF = re.compile(r"\s*(?:\{\s*|(?:try\s*)?\(\s*)?(?:skip\s*;\s*)*if")


class Context:
    """Consume disjoint tactic prefixes."""
    def __init__(self, interpolated, match_operator_by=False):
        self.strict = not (interpolated and match_operator_by)
        self.interpolated = interpolated
        self.pos = self.depth = 0
        self.arms = [(-1, False, False, False)]
        self.current = self.previous = self.inherited = False

    def tactic_if_after_proof(self, code, end):
        """Match then/else to a tactic if on this line."""
        line, self.checked = ''.join(code[self.checked:end]), end
        tactic_if, tactic = -1, False
        for match in CONTEXT_TOKEN.finditer(line):
            token, stack, tactic = match[0], self.levels[-1], False
            if token in PROOF_WORDS and (marker := TACTIC_IF.match(line, match.end())):
                tactic_if = marker.end()
            elif token in '([{⟨‹⦃':
                self.levels.append([])
            elif token in ')]}⟩›⦄' and len(self.levels) > 1:
                self.levels.pop()
            elif token in ('if', 'bif'):
                stack.append(('then', match.end() == tactic_if))
            elif stack and token == stack[-1][0]:
                _, tactic = stack.pop()
                if token == 'then':
                    stack.append(('else', tactic))
        return tactic

    def start_line(self, piece, offset):
        self.checked, self.levels = offset, [[]]
        self.option = self.proof = self.term_branch = False
        start = piece.lstrip()
        self.branch_head = re.match(BRANCH_HEAD, start)
        self.indent, self.bar = len(piece) - len(start), start.startswith('|')
        # Skip sibling arms.
        while self.arms[-1][:2] >= (self.indent, self.bar):
            self.arms.pop()
        self.arm = self.arms[-1][2] if self.bar else None

    def advance(self, piece):
        for match in (CONTEXT_TOKEN if self.interpolated and not self.strict else FILE_TOKEN).finditer(piece):
            token = match[0]
            if token in PROOF_WORDS:
                if not self.current:
                    self.proof_depth = self.depth + bool(BRACED.match(piece, match.end()))
                self.current = self.proof = True
            elif token in '([{⟨‹⦃':
                self.depth += 1
            elif token in ')]}⟩›⦄':
                self.depth = max(0, self.depth - 1)
                if self.current and self.depth < self.proof_depth:
                    self.current = self.proof = False
        self.term_branch |= bool(TERM_BRANCH.search(piece))
        active = self.current
        return active, not self.term_branch and (self.inherited if self.branch_head else active)

    def tactic_position(self, code, pos, after=""):
        pieces = ''.join(code[self.pos:pos]).split('\n')
        for i, piece in enumerate(pieces):
            last = i == len(pieces) - 1
            offset, self.pos = self.pos, self.pos + len(piece) + (not last)
            before = piece.rstrip().rstrip(" \t\r({") if last else piece.rstrip()
            if not last and not before:
                continue
            if not offset or code[offset - 1] == '\n':
                self.start_line(piece, offset)
            self.option |= bool(SET_OPTION.search(piece))
            decl = not self.interpolated and not self.proof and DECLARATION.search(piece if last else before)
            if self.arm is None and '|' in piece:
                prefix, _, piece = piece.partition('|')
                if decl and decl.start() < len(prefix):
                    self.current &= self.arms[-1][3] and decl[0].strip() == 'lemma'
                _, self.arm = self.advance(prefix)
            if decl and not self.proof:
                self.current &= self.arms[-1][3] and decl[0].strip() == 'lemma'
            active, head = self.advance(piece)
            arm = head if self.arm is None else self.arm
            branch = active if before else self.previous
            if before.endswith('=>'):
                branch = arm
            elif before.endswith(('then', 'else')):
                branch = head
                if not branch and self.proof and TACTIC_BRANCH.search(before):
                    branch = self.tactic_if_after_proof(code, offset + len(before))
            # Distinguish by. admit from by.admit.
            end = len(before) - (before.endswith('.') and (not last or code[pos - 1] != '.'))
            direct = before.endswith(('by', 'by?'), 0, end) and any(
                m.end() == end and m[0] in PROOF_WORDS for m in TERM_TOKEN.finditer(before, 0, end))
            if last:
                break
            self.arms.append((self.indent, self.bar, arm, self.current))
            term = TERM_PREFIX.search(before)
            self.inherited, self.previous = not term and self.current, direct or (not term and branch)

        # Only set_option needs more than two words.
        option = self.option and re.search(r"\sin$", before)
        return bool(direct or option or TACTIC_PREFIX.search(' '.join(before.split()[-2:])) or
                    (branch and (not before or TACTIC_BRANCH.search(before))
                     and not (after.startswith("=>") or TERM_ARGUMENT.match(after))))


def has_hole(line, code, offset, context, term_spans):
    if 'sorry' not in line and 'admit' not in line:
        return False
    for match in IDENTIFIER.finditer(line):
        if match.group() in ('sorry', 'sorryAx'):
            return True
        if match.group() == 'admit':
            pos = offset + match.start()
            while term_spans and term_spans[-1][1] <= pos:
                term_spans.pop()
            if term_spans and term_spans[-1][0] <= pos:
                continue
            after = FOLLOWING.match(line, match.end())[1]
            if context.tactic_position(code, pos, after):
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
            found = bytearray(len(lines) + 1)
            for scope, outer in lean_code(path, text):
                for number, line, hole in scope.checked_lines():
                    if hole:
                        found[number] = 1
                    if outer:
                        for matches, pattern in declarations:
                            if pattern.search(line):
                                matches.append(f"{path}:{number}:{lines[number - 1]}")
            # Several scopes can report the same line, in any order.
            holes.extend(f"{path}:{number}:{lines[number - 1]}"
                         for number in range(1, len(lines) + 1) if found[number])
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
