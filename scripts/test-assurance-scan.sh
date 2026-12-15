#!/usr/bin/env bash
# Exercise the public scanner, including its exit codes and report locations.
set -euo pipefail

scanner="$(cd "$(dirname "$0")" && pwd)/assurance-scan.sh"
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp"' EXIT
cd "$tmp"
export GITHUB_STEP_SUMMARY="$tmp/summary"
mkdir -p repo/third_party repo/testdata
printf 'sorry\n' > repo/third_party/Excluded.lean
printf 'sorry\n' > repo/testdata/Excluded.lean

check_scan() {
  local expected=$1 name=$2 source=$3 status=0
  printf '%s\n' "$source" > repo/Main.lean
  : > "$GITHUB_STEP_SUMMARY"
  "$scanner" repo --excludes testdata > log 2>&1 || status=$?
  if ((status != expected)); then
    printf 'FAIL %s (expected exit %s, got %s)\n' "$name" "$expected" "$status" >&2
    cat log >&2
    exit 1
  fi
  if ((status == 2)); then
    grep -q '^ASSURANCE ERROR: Main.lean:' log
    [[ ! -e assurance-report.md && ! -s "$GITHUB_STEP_SUMMARY" ]]
  else
    cmp assurance-report.md "$GITHUB_STEP_SUMMARY"
    if ((status == 1)); then
      grep -q "^Main.lean:${4:-1}:" log
      grep -q "^Main.lean:${4:-1}:" assurance-report.md
    fi
  fi
  printf 'PASS %s\n' "$name"
}

check_scan 1 'by admit' 'example : True := by admit'
check_scan 1 'sorry after strings' 'example : "sorry" = "sorry" := by sorry'
check_scan 0 'trailing line comment' 'example : True := by trivial -- sorry'
check_scan 1 'bare CR inside line comment' $'-- ignored\r/-\ntheorem f : False := by admit\n-- -/' 2
check_scan 1 'direct sorryAx' 'example : True := sorryAx True false'
check_scan 0 'nested block comments' 'example : True := by /- sorry
  /- -- admit " -/ sorryAx -/ trivial'
check_scan 1 'hole after nested block comments' 'example : True := /- /- sorry -/
  admit -/ by sorry -- "sorry"' 2
check_scan 0 'escaped quotes and quoted names' 'def msg := "\"sorry\" -- admit /- sorryAx"
def ax := `sorryAx'
check_scan 1 'escaped quotes before code' 'example : "\"--" = "\"--" := by sorry'
check_scan 1 'hole before a string' 'def msg : String := sorry ++ "sorry"'
check_scan 0 'raw string and character literal' "def msg := r#\"sorry \" admit\"#
def q := '\"'"
check_scan 1 'interpolated expression' 'def msg := s!"sorry {(by admit : Nat)}"'
check_scan 1 'dbg_trace interpolation' 'def f : Nat := dbg_trace "{(by admit : Nat)}"; 0'
check_scan 1 'negated dbg_trace term' 'def f : Bool := !dbg_trace "{(by admit : Nat)}"; false'
check_scan 0 'plain dbg_trace tactic string' 'example : True := by
  dbg_trace "{(by admit : Nat)}"
  trivial'
check_scan 0 'dbg_trace after a tactic' 'example : True := by skip; dbg_trace "{sorry}"; trivial'
check_scan 0 'successive dbg_trace tactics' 'example : True := by
  dbg_trace "first"
  dbg_trace "{sorry}"
  trivial'
check_scan 1 'dbg_trace term in a proof' 'example : Nat := by exact dbg_trace "{(sorry : Nat)}"; 0'
check_scan 1 'unindented tactic in interpolation' 'def f : Nat := dbg_trace "{(by
admit : Nat)}"; 0' 2
for prefix in 'm!' 'f!' 'v!' 'println!' 'throwError' 'throwErrorAt ref' \
    'throwErrorAt (id (id ref))' 'throwErrorAt (mkIdent (Name.mkSimple "foo"))' \
    'throwNamedError Lean.foo' 'logNamedWarningAt (← getRef) Lean.foo' \
    'trace[Meta.debug]' 'Macro.trace[debug]' 'trace_goal[debug]' \
    'reportIssue!' 'reportDbgIssue!' 'reportEMatchIssue!'; do
  check_scan 1 "$prefix interpolation" "def msg := $prefix \"{(by admit : Nat)}\""
done
check_scan 0 'plain string inside syntax reference' 'def msg := throwErrorAt (mkIdent (Name.mkSimple "{sorry}")) "ok"'
check_scan 0 'literal braces and escaped interpolation' 'def msg := "{(by admit : Nat)}"
def f := dbg_trace "\{sorry}"; 0'
check_scan 1 'comments before interpolation' 'def msg := s! /- info -/ -- ignored
  "{(sorry : Nat)}"' 2
check_scan 1 'postfix superscript' 'theorem f : False := sorry²'
check_scan 1 'prefix operator' 'prefix:max "²" => id
theorem f : False := ²sorry' 2
check_scan 0 'Lean identifier letters and subscripts' 'def αsorry := 1
def ℕsorryAx := 2
def sorry₁ := 3
def sorryAxᵢ := 4'
check_scan 0 'identifier punctuation' "def test'sorry := true
def test!admit := true
def test?sorryAx := true"
check_scan 0 'identifiers and fields' 'def admit (n : Nat) := n
def sorryAxExtra := 1
class Runtime where
  admit : Nat → Nat
def useField (x : T) := x.admit
def callField (x : T) := (id x).admit 3'
check_scan 0 'admit binder and reference' 'def f (admit : Nat) := admit'
check_scan 0 'admit in term positions' 'def f (n : Nat) := (fun admit => admit) n
def g (admit : Nat) : Nat := by
  exact
    admit
def admit (s : String) := s
def h (b : Bool) := match b with | true => admit "ok" | _ => "no"'
check_scan 0 'unqualified admit calls' 'def admit (n : Nat) := n
def f := admit 42
def g : Nat := by exact admit 7
def nested : Nat := by
  exact id <|
    admit <| 1
def h (n : Nat) : Nat :=
  admit (n + 1)
def k (n : Nat) := match n with | x => admit x'
check_scan 0 'admit in term match branches' 'example : True := by trivial
def f (admit : Nat) (b : Bool) := match b with | true => admit | false => 0
def g (admit : Nat → Nat) (b : Bool) := match b with | true => admit <| 1 | false => 0
def h (admit : Nat) (b : Bool) := by
  exact match b with
  | true => by exact 1
  | false => admit'
check_scan 0 'admit in a multiline exact match' 'example (admit : Nat) (x : Bool) : Nat := by
  exact
    match x with
    | _ => admit'
check_scan 0 'admit application in a multiline exact match' 'example (admit : Nat → Nat) (x : Bool) : Nat := by
  exact
    match x with
    | _ => admit <| 1'
check_scan 1 'dbg_trace interpolation in a multiline exact match' 'example (x : Bool) : Nat := by
  exact
    match x with
    | _ => dbg_trace "{sorry}"; 0' 4
check_scan 0 'admit in term if' 'def f (admit : Nat) := by exact if True then admit else admit'
check_scan 1 'admit after an identifier' 'def admit : True := by admit'
check_scan 1 'admit after <;>' 'example : True ∧ True := by constructor <;> admit'
check_scan 1 'admit after semicolon' 'example : True := by skip; admit'
check_scan 1 'admit in tactic if' 'example : False := by if True then admit else admit'
check_scan 1 'admit after then' 'example : True := by if True then admit else trivial'
check_scan 1 'admit after else' 'example : True := by if True then trivial else admit'
check_scan 1 'admit in a case' 'example (n : Nat) : True := by
  cases n with
  | zero => admit
  | succ => trivial' 3
check_scan 1 'admit in a case after a term if' 'example (n : Nat) : True := by
  let x := if True then 1 else 2
  cases n with
  | zero => admit
  | succ => trivial' 4
check_scan 1 'admit after a multiline case' 'example (b c : Bool) : Nat := by
  cases b with
  | false =>
    exact if c then 1 else 0
  | true => admit' 5
check_scan 1 'admit after bullet' 'example : True := by · admit'
check_scan 1 'admit under a tactic combinator' 'example : True := by try (admit)'
check_scan 1 'alternative tactic' 'example : True := by first | admit | trivial'
check_scan 1 'multiline tactic' 'example : True := by
  admit' 2
check_scan 1 'unindented parenthesized proof' 'example : True := (by
have x := 1
admit)' 3
check_scan 1 'multiline tactic before else' 'example : True := if True then by
  admit else True.intro' 2
check_scan 1 'multiline tactic before where' 'example : True := by
  admit where F := True' 2
check_scan 1 'admit with type ascription' 'example : True := (by
  admit : True)' 2
check_scan 1 'admit in a focused goal' 'example : True := by
  .admit' 2
check_scan 2 'unterminated block comment' '/- open comment'
check_scan 2 'source decoding error' $'\xff'
