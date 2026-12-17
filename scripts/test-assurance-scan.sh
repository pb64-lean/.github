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

# Keep snippets independent for the scanner and compile them together in Lean.
echo 'import Lean' > Fixtures.lean
fixture=0
check_lean() {
  ((++fixture))
  printf '\nnamespace Fixture%d\n-- %s\n%s\nend Fixture%d\n' \
    "$fixture" "$2" "$3" "$fixture" >> Fixtures.lean
  check_scan "$@"
}

# Audit 1 and Review 58. A proof may begin inside a term branch.
arm='example (b : Bool) : Nat := match b with | _ => by'
bound='example (b : Bool) (admit : Nat) : Nat :='
check_lean 1 'tactic if' 'theorem t (b : Bool) : False := match b with | _ => by if b then admit else admit'
check_lean 0 'term if' "$bound match b with | _ => by exact if b then admit else admit"
check_lean 0 'term match' "$bound match b with | _ => by exact match b with | _ => admit"
check_lean 1 'open parenthesis' 'example (b : Bool) : False := match b with | _ => (by if b then admit else admit)'
check_lean 1 'multiline arms' "$arm if b then
  admit
else
  admit" 2
grep -q '^Main.lean:4:' assurance-report.md
check_lean 1 'else tactic' "$arm if b then exact 0 else admit"
check_lean 0 'closed proof' "$bound if b then (by exact 0) else admit"
check_lean 0 'closed singleton' "local instance : Singleton Nat Nat := ⟨id⟩
$bound if b then { by exact 0 } else admit"
check_lean 1 'literal braces before a hole' \
  "$arm"' if b then dbg_trace "{; exact (}"; dbg_trace "{x"; exact (sorry : String → Nat) "}" else exact 0'
check_lean 0 'literal braces inside an interpolation' \
  'example (b : Bool) : String := s!"{(by exact match b with | _ => by if b then dbg_trace "{; exact (}"; dbg_trace "{sorry}"; exact 0 else exact 0 : Nat)}"'

# Audit 2. Only direct proof starts end the enclosing term.
trace='dbg_trace "{(sorry : Nat)}"'
for cmd in exact apply refine "refine'" 'exact do return'; do
  type=Nat
  if [[ $cmd == 'exact do return' ]]; then type='IO Nat'; fi
  check_lean 1 "$cmd term" "def f : $type := by $cmd (let x := 1; $trace; x)"
  check_lean 0 "$cmd bound name" "def f (admit : Nat) : $type := by $cmd (let x := 1; admit)"
done
check_lean 1 'assignment' "def f : Nat := by let x := (let y := 1; $trace; y); exact x"
check_lean 1 'after assignment' 'def f : False := by let x := (1 + 2); admit'
check_lean 0 'after assignment literal' 'example : Nat := by let x := (1 + 2); dbg_trace "{sorry}"; exact x'
check_lean 1 'nested closed proof' "def f : Nat := by exact ((by exact 0) + ($trace; 0))"
check_lean 1 'masked by' 'def f : Nat := by exact (let s := "by"; dbg_trace "{(sorry : Nat)}"; 0)'
check_lean 1 'local option' "def f : Nat := by exact (set_option pp.all true in $trace; 0)"
check_lean 1 'multiline exact' "def f : Nat := by exact (
  let x := 1
  $trace
  x)" 3
check_lean 0 'inner tactic trace' 'def f : Nat := by exact (by dbg_trace "{sorry}"; exact 0)'
check_lean 1 'direct proof' 'def f : False := by exact (let x := 1; by admit)'
check_lean 1 'qualified exact' 'structure Foo where
  n : Nat
def Foo.exact (_ : Foo) (p : False) := p
example (x : Foo) : False := by exact x.exact (by admit)' 4
check_lean 1 'quoted tactic' $'def f : Lean.MacroM (Lean.TSyntax `tactic) := by exact `(tactic| admit)'
simp='example (p : Prop) (a b : Nat) (h : p → a = b) : a = b := by simp'
for name in disch discharger; do
  check_lean 1 "$name proof" "$simp ($name := (admit)) [h]"
  check_lean 0 "$name literal" "${simp/(p : Prop)/(p : Prop) (hp : p)} ($name := (dbg_trace \"{sorry}\"; assumption)) [h]"
done

# Keep spans in source order while an interpolation suspends an outer term.
inner='s!"{(by exact 0 : Nat)}"'
check_lean 1 'inner by in exact' "example : Nat := by exact (let _ := $inner; $trace; 0)"
check_lean 0 'bound names around an inner exact' 'example (admit : Nat) : Nat := by
  exact (let x := admit; let _ := s!"{(by exact (let y := x; admit) : Nat)}"; admit)'
check_lean 1 'proof between terms' 'example (admit : Nat) : Nat := by
  exact (let x := admit; let _ := s!"{(by exact (let y := x; admit) : Nat)}{(by admit : Nat)}"; admit)' 2
check_lean 1 'trace in interpolation' 'example : String := by exact s!"{dbg_trace "{(sorry : Nat)}"; 0}"'
check_lean 1 'proof in interpolation' 'example : String := by exact s!"{(by admit : Nat)}"'
check_lean 0 'tactic in interpolation' 'example : String := by exact s!"{(by dbg_trace "{sorry}"; exact 0 : Nat)}"'
check_lean 1 'nested multiline interpolations' 'example : String := s!"{
  s!"{
    (by admit : Nat)
  }"
}"' 3
check_lean 1 'after nested interpolation' 'example : Nat := by exact (let _ := s!"{
  s!"{(0 : Nat)}"
}"; dbg_trace "{(sorry : Nat)}"; 0)' 3
check_lean 1 'nested reference' 'example : Lean.CoreM Unit :=
  throwErrorAt (Lean.mkIdent (Lean.Name.mkSimple s!"{0}")) "{(sorry : Nat)}"' 2
check_lean 0 'reference literal' 'example : Lean.CoreM Unit :=
  throwNamedErrorAt (Lean.mkIdent (Lean.Name.mkSimple "{sorry}")) lean.invalidField "ok"'
check_lean 1 'trace class' 'example : Lean.CoreM Unit := do trace[Meta.debug] "{(sorry : Nat)}"'
check_lean 1 'proof of False in interpolation' 'example : String := by exact s!"{(by admit : False).elim (C := Nat)}"'
check_lean 1 'unmatched opener in interpolation' $'local syntax "left(" : term
local macro_rules | `(left() => `((0 : Nat))
example : False := by
  let x := (s!"{left(}")
  admit' 5
check_lean 1 'named diagnostic after interpolation' 'example : Lean.CoreM Unit :=
  throwNamedErrorAt (Lean.mkIdent (Lean.Name.mkSimple s!"{0}")) lean.invalidField "{(sorry : Nat)}"' 2
check_lean 0 'closed list' "$bound if b then [by exact 0][0]! else admit"
check_lean 0 'literal in match arm' "$arm"' if b then dbg_trace "{sorry}"; exact 0 else exact 0'

# Review 86. Keep the original behavior on continuations and tactic prefixes.
check_lean 1 '86.1 cases argument' 'example (cases : Nat) : False := by
  let x := id
    cases
  admit' 4
check_lean 0 '86.1 literal' 'example (cases : Nat) : True := by
  let x := id
    cases
  dbg_trace "{sorry}"
  trivial'
check_lean 1 '86.2 continued &&' "example : Bool := by
  exact true &&
    open Nat in ($trace; true)" 3
check_lean 0 '86.2 term' 'example (admit : Bool) : Bool := by
  exact true &&
    open Nat in admit'
args='def f (a disch : Nat) := a + disch'
call='  exact f
    (a := 0)
    (disch
      :='
check_lean 1 '86.3 consecutive arguments' "$args
example : Nat := by
$call ($trace; 0))" 6
check_lean 0 '86.3 term' "$args
example (admit : Nat) : Nat := by
$call admit)"
check_lean 1 '86.4 dedented discharger' "$simp
  (disch := admit) [h]" 2
check_lean 0 '86.4 literal' "${simp/(p : Prop)/(p : Prop) (hp : p)}
  (disch := dbg_trace \"{sorry}\"; assumption) [h]"
binding="  letI +nondep
    lemma := $inner"
check_lean 1 '86.5 local lemma' "example : False := by
$binding
  admit" 4
check_lean 0 '86.5 literal' "example : True := by
$binding
  dbg_trace \"{sorry}\"
  trivial"
check_lean 1 '86.6 negation' "def f : Bool := let b := !by { exact true }; $trace; b"
check_lean 0 '86.6 term' 'def f (admit : Bool) : Bool := let _ := !by { exact true }; admit'
opened='example : True := by
{ trivial }
open
  Nat in def f'
check_lean 1 '86.7 split open' "$opened : Nat := let x := 0; $trace; x" 4
check_lean 0 '86.7 term' "$opened (admit : Nat) : Nat := let x := 0; admit"
aux='where aux : IO Unit := (do try pure () catch _ => pure ())
finally set_option pp.universes true in'
check_lean 1 '86.8 finally' "theorem t : False := ?_
$aux admit" 3
check_lean 0 '86.8 literal' "theorem t : True := ?_
$aux dbg_trace \"{sorry}\"; trivial"

# Review 87. A closed proof must restore the surrounding term or tactic.
check_lean 1 '87.1 braced proof' "example (b : Bool) : Nat := if b then by { exact 0 } else ($trace; 0)"
check_lean 0 '87.1 bound name' "$bound if b then by { exact 0 } else admit"
check_lean 1 '87.1 trace first' \
  "example (b : Bool) : Nat := if b then by { dbg_trace \"{sorry}\"; exact 0 } else ($trace; 0)"
check_lean 1 '87.1 braced tactic if' 'example (b : Bool) : False := match b with | _ => by { if b then admit else admit }'
check_lean 1 '87.1 braced then only' 'variable (trivial : False)
example (b : Bool) : False := match b with | _ => by if b then { exact trivial } else admit' 2

check_lean 0 '87.2 constructor' 'example (b : Bool) (admit : Fin 1) : Fin 1 := if b then ⟨0, by decide⟩ else admit'
check_lean 1 '87.2 constructor trace' \
  "example (b : Bool) : Fin 1 := if b then ⟨0, by decide⟩ else ($trace; ⟨0, by decide⟩)"
check_lean 0 '87.2 assumption' "$bound if b then ‹by exact Nat› else admit"
check_lean 0 '87.2 strict implicit' "$bound if b then let _ := ∀ ⦃x : by exact Nat⦄, x = x; 0 else admit"

for name in disch discharger; do
  check_lean 1 "87.3 split $name" "${simp% simp}
  simp ($name
    := (skip; admit)) [h]" 3
  check_lean 0 "87.3 split $name literal" "${simp/(p : Prop)/(p : Prop) (hp : p)} ($name
    := (skip; dbg_trace \"{sorry}\"; assumption)) [h]"
done
check_lean 1 '87.4 negated proof' 'example : Bool := by exact (!by { skip; admit })'
check_lean 0 '87.4 negated proof literal' 'example : Bool := by exact (!by { skip; dbg_trace "{sorry}"; exact true })'

check_lean 1 '87.5 typed lemma' "example : False := by
  let lemma : String := $inner
  admit" 3
check_lean 1 '87.5 typed letI' "example : False := by
  letI +nondep
    lemma : String := $inner
  admit" 4
check_lean 0 '87.5 typed lemma literal' "example : True := by
  let lemma : String := $inner
  dbg_trace \"{sorry}\"
  trivial"
# Stock Lean requires quoting reserved command names in local bindings.
for name in def theorem abbrev class structure inductive opaque; do
  check_lean 1 "87.5 local «$name»" "example : False := by
  let «$name» : Nat := $inner.length
  admit" 3
done
check_lean 0 '87.5 anonymous example' 'example : True := by trivial
example : True := let admit := trivial; admit'
check_lean 0 '87.5 anonymous instance' 'example : True := by trivial
instance : Inhabited Unit := let admit : Inhabited Unit := ⟨()⟩; admit'
check_lean 0 '87.5 named lemma' $'local macro "lemma " n:ident " : " t:term " := " val:term : command => `(theorem $n : $t := $val)
example : True := by trivial
lemma foo : True := let admit := trivial; admit'

# Review 88. A masked declaration name still leaves the command keyword.
prior='example : True := by trivial'
for decl in 'def «f»' 'def f (n : Nat)' 'example'; do
  check_lean 1 "88.1 $decl" "$prior
$decl : Nat := let x := 0; $trace; x" 2
  check_lean 0 "88.1 $decl term" "$prior
$decl : Nat := let admit := 0; admit"
done
check_lean 1 '88.1 multiline name' "$prior
def «by» : Nat :=
  let x := 0
  $trace
  x" 4
check_lean 1 '88.1 anonymous instance' "$prior
instance : Inhabited Unit := let x := (); $trace; ⟨x⟩" 2
check_lean 0 '88.1 continued argument' 'example (f : Nat → Nat) (admit : Nat) : Nat := by
  exact «f»
    admit'
# Quoted names mask to spaces, so delimit the term containing the call.
check_lean 0 '88.1 quoted argument' 'example (admit : Lean.Name → Nat) : Nat := by
  exact (let _ := 0; admit `admit)'
check_lean 1 '88.1 escaped axiom' 'example : True := «sorryAx» True false'
check_lean 0 '88.1 escaped keywords' 'def «admit» := "sorry"
def «by» := «admit»'

# Local names can take parameters even when their header ends on the previous line.
local_lemma='lemma (n : Nat) := s!"{(by exact n : Nat)}"'
check_lean 1 '88.2 inline' "example : False := by let $local_lemma; admit"
check_lean 0 '88.2 inline literal' "example : True := by let $local_lemma; dbg_trace \"{sorry}\"; trivial"
for binder in let "let'" letI have "have'" haveI replace 'let +nondep' 'let rec' 'let (eq := admit)'; do
  check_lean 1 "88.2 $binder" "example : False := by
  $binder $local_lemma
  admit" 3
  check_lean 0 "88.2 $binder literal" "example : True := by
  $binder $local_lemma
  dbg_trace \"{sorry}\"
  trivial"
done
for binder in let "let'" 'letI +nondep' 'have -nondep' "have'" 'haveI +nondep' 'let rec' \
    'let (eq := h)' 'let (eq := admit)'; do
  check_lean 1 "88.2 split $binder" "example : False := by
  $binder
    $local_lemma
  admit" 4
  check_lean 0 "88.2 split $binder literal" "example : True := by
  $binder
    $local_lemma
  dbg_trace \"{sorry}\"
  trivial"
done
check_lean 1 '88.2 implicit parameter' "example : False := by
  let lemma {α} (_ : α) := (fun (_ : Type) => $inner) α
  admit" 3
check_lean 1 '88.2 instance parameter' "example (α : Type) : False := by
  let lemma [Inhabited α] := $inner
  admit" 3
check_lean 1 '88.2 lambda binder' "example : False := by
  let f :=
    fun lemma (n : Nat) => (lemma : String) ++ $inner
  admit" 4
check_lean 1 '88.2 obtain' "example : False := by
  obtain lemma := $inner
  admit" 3
check_lean 1 '88.2 local theorem' "example : False := by
  have «theorem» (n : Nat) : String := $inner
  admit" 3
check_lean 1 '88.2 replace as a term' "example (replace : Nat) : Nat := by exact replace
  def f : Nat := let x := 0; $trace; x" 2

# Negation introduces a proof only for the duration of the operand.
literal='dbg_trace "{sorry}"; exact true'
for body in 'skip; admit' '{ skip; admit }'; do
  check_lean 1 "88.3 $body" "example : String := by exact s!\"{(!by $body : Bool)}\""
  check_lean 0 "88.3 $body literal" "example : String := by exact s!\"{(! by ${body/admit/$literal} : Bool)}\""
done
check_lean 1 '88.3 direct tactic' 'example : String := by exact s!"{(!by admit : Bool)}"'
check_lean 1 '88.3 multiline interpolation' 'example : String := by exact s!"{
  (!by { skip; admit } : Bool)
}"' 2
check_lean 1 '88.3 multiline proof' 'example : String := by exact s!"{(!by {
  skip
  admit
} : Bool)}"' 3
check_lean 1 '88.3 multiline negation' "def f : Bool :=
  let b := !by exact true
  $trace
  b" 3
check_lean 0 '88.3 multiline term' 'def f (admit : Bool) : Bool :=
  let _ := !by exact true
  admit'

# End an unbraced proof at an outer else or sibling arm, keeping inner branches.
check_sibling() {
  check_lean 1 "88.$1 trace" "example (b : Bool) : Nat :=$2 ($trace; 0)" "$3"
  check_lean 0 "88.$1 bound name" "$bound$2 admit"
}
check_sibling '4 inline' ' if b then by exact 0 else' 1
check_sibling '4 multiline' '
  if b then by exact 0 else' 2
# On a separate line, else needs the enclosing term to supply its context.
check_lean 1 '88.4 separate else trace' "example (b : Bool) : Nat := (if b then (by exact 0)
  else ($trace; 0))" 2
check_lean 0 '88.4 separate else bound name' "$bound (if b then (by exact 0)
  else admit)"
check_lean 1 '88.4 separate tactic else' "$arm if b then exact 0
                                                   else admit" 2
check_lean 0 '88.4 separate tactic literal' "$arm if b then exact 0
                                                   else dbg_trace \"{sorry}\"; exact 0"
check_sibling '4 inner if' ' if b then by exact if b then 0 else 1 else' 1
check_sibling '4 inner bif' ' if b then by exact bif b then 0 else 1 else' 1
check_sibling '5 inline' ' match b with | true => by exact 0 | false =>' 1
check_sibling '5 multiline' '
  match b with
  | true => by exact 0
  | false =>' 4
for cmd in first solve; do
  check_lean 1 "88.5 tactic $cmd" "$arm $cmd | fail | admit"
done
# Inner tactic arrows on the outer match line would use its first bar.
check_lean 1 '88.5 intro alternatives' 'example (b : Bool) : Nat → Nat := match b with
  | _ => by
    intro | 0 => admit | _ => exact 0' 3
for expr in 'b || !b' 'id <| b' 'b |> id'; do
  check_lean 1 "88.5 operator $expr" "example (b : Bool) : Nat := by let x := $expr; if x then admit else exact 0"
done

# Review 89. Keep proof starts in interpolations visible to the surrounding line.
check_lean 1 '89.1 placeholder' 'example : False := by
  apply _
  admit' 3
check_lean 0 '89.1 placeholder literal' 'example : True := by
  apply _
  dbg_trace "{sorry}"
  trivial'
binding="  letI
    +nondep
    $local_lemma"
check_lean 1 '89.2 split config' "example : False := by
$binding
  admit" 5
check_lean 0 '89.2 split config literal' "example : True := by
$binding
  dbg_trace \"{sorry}\"
  trivial"
check_lean 1 '89.3 unbraced negation' 'example : String := by exact s!"{!by
  admit}"' 2
check_lean 0 '89.3 unbraced negation literal' 'example : String := by exact s!"{!by
  dbg_trace "{sorry}"
  exact true}"'

# These two tactic names can also be ordinary term arguments.
for name in first solve; do
  for cmd in exact apply refine "refine'" 'exact id' 'exact id <|' 'let x :='; do
    expr="$cmd $name"
    if [[ $cmd == 'let x :=' ]]; then expr+='; exact x'; fi
    arms="match b with | true => by $expr | false =>"
    check_lean 1 "89.4 $expr" "example (b : Bool) ($name : Nat) : Nat := $arms ($trace; 0)"
    check_lean 0 "89.4 $expr bound name" "example (b : Bool) ($name admit : Nat) : Nat := $arms admit"
  done
  check_lean 1 "89.4 return $name" \
    "example (b : Bool) ($name : Nat) : IO Nat := match b with | true => by exact do return $name | false => ($trace; pure 0)"
  check_lean 1 "89.4 tactic $name" "$arm skip; $name | fail | admit"
  check_lean 0 "89.4 tactic $name literal" "$arm $name | fail | dbg_trace \"{sorry}\"; exact 0"
done
for name in intro exact apply refine "refine'"; do
  check_lean 1 "89.4 argument $name" \
    "example (b : Bool) ($name : Nat) : Nat := match b with | true => by exact $name | false => ($trace; 0)"
done

opened="$prior
open List (replace) in def f"
check_lean 1 '89.5 selective open' "$opened : Nat := let x := 0; $trace; x" 2
check_lean 0 '89.5 selective open term' "$opened (admit : Nat) : Nat := let x := 0; admit"
check_lean 1 '89.6 applied lemma' "example (lemma : String → False → False) : False := by
  apply lemma $inner
  admit" 3
check_lean 0 '89.6 applied lemma literal' "example (lemma : String → True → True) : True := by
  apply lemma $inner
  dbg_trace \"{sorry}\"
  trivial"

# Review 90. A completed !by in an interpolation leaves the next term outside the proof.
negated='s!"{!by exact true}"'
check_lean 1 '90.1 trace after interpolation' "def f : Nat := let _ := $negated; $trace; 0"
check_lean 0 '90.1 bound name' "example (admit : Nat) : Nat := let _ := $negated; admit"

for name in first solve; do
  arms="match b with | true => by exact let _ := 0; $name | false =>"
  check_lean 1 "90.2 let body $name" "example (b : Bool) ($name : Nat) : Nat := $arms ($trace; 0)"
  check_lean 0 "90.2 let body $name bound name" "example (b : Bool) ($name admit : Nat) : Nat := $arms admit"
done

injection='example (b c : Bool) (h : some b = some c) : Nat :='
arms='match b with | true => by injection h with e; exact 0 | false =>'
# A local Nat hypothesis would let injection close the goal before exact.
check_lean 1 '90.3 injection' "$injection $arms ($trace; 0)"
check_lean 0 '90.3 injection term' "def admit : Nat := 0
$injection $arms admit"
check_lean 1 '90.3 multiline injection' "$injection
  $arms ($trace; 0)" 2
check_lean 0 '90.3 multiline injection term' "def admit : Nat := 0
$injection
  $arms admit"

proof='example (b : Bool) : True := match b with | _ => by'
for cmd in match cases induction; do
  branch="example (b : Bool) : True := match b with
  | _ => by
    $cmd b with | true => exact trivial | false =>"
  check_lean 1 "90.3 tactic $cmd" "$branch admit" 3
  check_lean 0 "90.3 tactic $cmd literal" "$branch dbg_trace \"{sorry}\"; exact trivial"
done
check_lean 1 '90.3 first alternative' "$proof first | admit | exact trivial"
check_lean 0 '90.3 first alternative literal' "$proof first | dbg_trace \"{sorry}\"; exact trivial | exact trivial"

focus='by let x := bif true then 0 else 1; next =>'
check_lean 1 '90.4 next after bif' "example : False := $focus admit"
check_lean 0 '90.4 next after bif literal' "example : True := $focus dbg_trace \"{sorry}\"; trivial"
branch='if b then by exact bif c then 0 else 1 else'
check_lean 1 '90.4 inner bif' "example (b c : Bool) : Nat := $branch ($trace; 0)"
check_lean 0 '90.4 inner bif bound name' "example (b c : Bool) (admit : Nat) : Nat := $branch admit"

# Review 91. A proof of the condition or discriminant ends before the term branches.
for proof in 'exact b' 'if c then exact b else exact b' 'exact bif c then b else b'; do
  args='(b : Bool)'
  if [[ $proof != 'exact b' ]]; then args='(b c : Bool)'; fi
  branch="if show Bool by $proof then"
  check_lean 1 "91.1 condition $proof" "example $args : Nat := $branch ($trace; 0) else 0"
  check_lean 0 "91.1 condition $proof bound name" "example $args (admit : Nat) : Nat := $branch admit else 0"
done
branch='match show Bool by exact b with | _ =>'
check_lean 1 '91.2 discriminant' "example (b : Bool) : Nat := $branch ($trace; 0)"
check_lean 0 '91.2 discriminant bound name' "$bound $branch admit"
for name in cases induction; do
  for cmd in "exact $name" "apply $name" "refine $name" "exact Id.run do return $name" "let x := $name; exact x" \
      "exact id <| $name" "exact b || $name" "exact if b then $name else $name"; do
    branch="match show Bool by $cmd with | _ =>"
    check_lean 1 "91.2 $cmd" "example (b : Bool) ($name : Bool) : Nat := $branch ($trace; 0)"
    check_lean 0 "91.2 $cmd bound name" "example (b : Bool) ($name : Bool) (admit : Nat) : Nat := $branch admit"
  done
  # Include a local proof of False for the true arm of the supplied theorem.
  check_lean 1 "91.2 tactic $name" "variable (trivial : False)
include trivial
theorem t (b : Bool) : False := match b with
  | _ => by
    $name b with | true => exact trivial | false => admit" 5
  branch="match b with
  | _ => by
    set_option pp.all true in $name b with | true => exact trivial | false =>"
  check_lean 1 "91.2 local option $name" "example (b : Bool) : True := $branch admit" 3
  check_lean 0 "91.2 local option $name literal" "example (b : Bool) : True := $branch dbg_trace \"{sorry}\"; trivial"
done

focus='by let b := true || false; let x := if b then 0 else 1; next =>'
check_lean 1 '91.3 next after disjunction and if' "example : False := $focus admit"
check_lean 0 '91.3 next literal' "example : True := $focus dbg_trace \"{sorry}\"; trivial"
# Without ||, the preceding := if would be part of a same-line arrow head.
focus='by
  let x := if true then 0 else 1
  next =>'
check_lean 1 '91.3 next after term if' "example : False := $focus admit" 3
check_lean 0 '91.3 separate next literal' "example : True := $focus dbg_trace \"{sorry}\"; trivial"

binding='by
  exact
    let _ := `foo'
check_lean 0 '91.4 quoted name before bound name' "example (admit : Nat) : Nat := $binding
    admit"
check_lean 1 '91.4 quoted name before proof' "example : False := $binding
    by admit" 4
check_lean 0 '91.4 quoted argument after comment' \
  'example (admit : Lean.Name → Nat) : Nat := by exact (let _ := 0; admit /- name -/ `foo)'

# Review 92. Arrows use the head before the first bar, including the one in ||.
for name in cases induction; do
  branch="match show Bool by exact let _ := 0; $name with | _ =>"
  check_lean 1 "92.1 let body $name" "example ($name : Bool) : Nat := $branch ($trace; 0)"
  check_lean 0 "92.1 let body $name bound name" "example ($name : Bool) (admit : Nat) : Nat := $branch admit"
done
focus='by let b := true || false; let x := match b with | _ => 0; next =>'
check_lean 1 '92.2 next after disjunction and match' "example : False := $focus admit"
check_lean 0 '92.2 next literal' "example : True := $focus dbg_trace \"{sorry}\"; trivial"

check_lean 1 '92.3 quoted name on the next line' 'example : List Lean.Name :=
let xs : List Lean.Name := by admit
`foo :: xs' 2
check_lean 0 '92.3 quoted tactic name' 'example : List Lean.Name :=
let xs : List Lean.Name := by exact []
`admit :: xs'

branch='by let x := if true then 0 else 1; exact fun _ =>'
check_lean 0 '92.4 lambda bound name' "example (admit : Nat) : Nat → Nat := $branch admit"
check_lean 1 '92.4 lambda trace' "example : Nat → Nat := $branch ($trace; 0)"

# Review 93. Preserve the line's term context across different term expressions.
prefix='by let x := if true then 0 else 1;'
for expr in 'exact id (if true then @ else 0)' 'exact id <| if true then @ else 0' \
    'exact 1 + if true then @ else x' 'exact show Nat from if true then @ else x' \
    'exact bif true then @ else x' "refine' if true then @ else x" \
    'exact match true with | _ => if true then @ else x' 'exact let _ := 0; if true then @ else x'; do
  check_lean 1 "93 term $expr" "example : Nat := $prefix ${expr/@/($trace; x)}"
  expr=${expr/else 0/else x}
  check_lean 0 "93 bound $expr" "example (admit : Nat) : Nat := $prefix ${expr/@/admit}"
done
check_lean 0 '93 list' "example (admit : Nat) : Nat := $prefix exact [if true then admit else x][0]!"
check_lean 0 '93 constructor' "example (admit : Nat) : Nat × Nat := $prefix exact ⟨if true then admit else x, 0⟩"
check_lean 0 '93 assumption' "example (admit : Type) (a : admit) : admit := $prefix exact ‹if true then admit else admit›"
check_lean 0 '93 implicit' "example (admit : Type) : Prop := $prefix exact ∀ ⦃a : if true then admit else Nat⦄, a = a"
check_lean 0 '93 lambda conditional' "example (admit : Nat) : Nat → Nat := $prefix exact fun _ => if true then admit else x"
check_lean 1 '93 lambda trace' "example : Nat → Nat := $prefix exact fun _ => (if true then ($trace; x) else x)"
check_lean 1 '93 arrow after refine prime' \
  "example : True := by let x := (by refine' if true then 0 else 1 : Nat); next => admit"
check_lean 1 '93 bound refine prime' "example (refine' : Nat) : True := by
  let _ := refine'
  admit" 3

for name in disch discharger; do
  check_lean 1 "93 $name conditional" "$simp ($name :=if true then admit else admit) [h]"
  check_lean 0 "93 $name literal" \
    "${simp/(p : Prop)/(p : Prop) (hp : p)} ($name :=if true then dbg_trace \"{sorry}\"; assumption else assumption) [h]"
  check_lean 0 "93 $name term" "def f ($name : Nat) := $name
example (admit : Nat) : Nat := by exact f ($name := if true then admit else 0)"
done

# The number lexer consumes base prefixes and exponents before trying an identifier.
for n in 1 10 00 1_000 0b1 0B1_0 0o7 0O7 1.0 1e2 1.e2 1.0E-2; do
  ty="Fin $n"
  if [[ $n == 00 ]]; then ty="(fun _ : Nat => Nat) $n"; fi
  if [[ $n == *[.eE]* ]]; then ty="(fun _ : Float => Nat) $n"; fi
  branch="example : $ty := by exact (show ${ty}by skip;"
  check_lean 1 "93 ${n}by" "$branch admit)"
  check_lean 0 "93 ${n}by literal" "$branch"' dbg_trace "{sorry}"; exact 0)'
done
check_lean 1 '93 direct numeral proof' 'example : Fin 1 := by exact (show Fin 1by admit)'
check_lean 0 '93 direct numeral literal' 'example : Fin 1 := by exact (show Fin 1by dbg_trace "{sorry}"; exact 0)'
check_lean 0 '93 closed numeral proof' 'example (admit : Nat) : Nat → Nat := let x := (show Fin 1by exact 0); fun _ => admit'
check_lean 1 '93 projection' 'example (a : Nat × Nat) : Fin a.1 := by exact (show Fin a.1by skip; admit)'
for op in '!' '?' '!?'; do
  branch="local postfix:max \"$op\" => id
example : Nat := by exact (show (fun _ : Nat => Nat) 1${op}by skip;"
  check_lean 1 "93 postfix $op" "$branch admit)" 2
  check_lean 0 "93 postfix $op literal" "$branch"' dbg_trace "{sorry}"; exact 0)'
done
for ty in '«Nat»' '(Nat)' '(fun _ : String => Nat) "x"' "(fun _ : Char => Nat) 'x'" \
    '(fun _ : Lean.Name => Nat) `«sorryAx»' '(fun _ : String => Nat) r#"x"#' \
    '(fun _ : List Nat => Nat) []' '(fun _ : List Nat => Nat) {}' '(fun _ : Nat × Nat => Nat) ⟨1, 2⟩'; do
  check_lean 1 "93 after $ty" "example : Nat := by exact (show ${ty}by skip; admit)"
done
check_lean 1 '93 assumption before by' 'example (h : True) : Nat := by exact (show (fun _ : True => Nat) ‹True›by skip; admit)'
check_lean 1 '93 operator before by' 'example : Nat := by exact (1+by skip; admit)'
check_lean 1 '93 operator before by?' 'example : Nat := by exact (id <|by? skip; admit)'
for range in 'Rco 1...' 'Rio *...' 'Roo 1<...'; do
  branch="example : Std.${range% *} Nat := by exact (${range#* }by skip;"
  check_lean 1 "93 range $range" "$branch admit)"
  check_lean 0 "93 range $range literal" "$branch"' dbg_trace "{sorry}"; exact 3)'
done
branch='example : Nat := by exact (let rec f (n : Nat) : Nat := if n = 0 then 0 else f (n-1) termination_by n+1decreasing_by'
check_lean 1 '93 decreasing_by' "$branch { if true then admit else omega }; f 1)"
check_lean 0 '93 decreasing_by literal' "$branch"' { if true then dbg_trace "{sorry}"; omega else omega }; f 1)'

for name in x1by 'x!by' 'x?by' by_cases a.by foo.by by.foo xdecreasing_by; do
  check_lean 0 "93 identifier $name" "example (admit : Nat) : Nat := by exact (let $name := 0; let _ := $name; admit)"
done
check_lean 0 '93 dotted constructor' 'inductive T where | «by»
example (admit : Nat) : Nat := by exact (let _ : T := .by; admit)'
# 0by starts an invalid binary literal. In 0x1by and 0xby the b is a hex digit.
for token in 0by 0x1by 0xby; do
  check_scan 0 "93 no proof in $token" "example (admit : Nat) : Nat := by exact (let _ := $token; admit)"
done

# Review 94. Tactic conditionals can follow arbitrary combinators and simp options.
for cmd in 'open Nat in' 'iterate 0x1'; do
  check_lean 1 "94.1 $cmd" "example : False := by $cmd if true then admit else admit"
  check_lean 0 "94.1 $cmd literal" "example : True := by $cmd if true then dbg_trace \"{sorry}\"; trivial else trivial"
done
for line in 1 2; do
  branch=$simp
  if ((line == 2)); then
    branch="${simp% simp}
  simp"
  fi
  branch+=' (maxSteps := 100000) (disch :=if true then'
  check_lean 1 "94.2 simp on line $line" "$branch admit else admit) [h]" "$line"
  check_lean 0 "94.2 simp on line $line literal" \
    "${branch/(p : Prop)/(p : Prop) (hp : p)} dbg_trace \"{sorry}\"; assumption else assumption) [h]"
done

# Both expressions retain the earlier := if in the same proof.
for expr in 'let _ := (0);' 'set_option pp.all true in'; do
  check_lean 1 "94 term $expr" "example : Nat := $prefix exact $expr if true then ($trace; x) else x"
  check_lean 0 "94 bound $expr" "example (admit : Nat) : Nat := $prefix exact $expr if true then admit else x"
done

# A proof inside a term branch can itself supply a conditional term.
for expr in "match c with | _ => by refine' if b then @ else 1" \
    'match c with | _ => by exact id (if b then @ else 1)' \
    'match c with | _ => by skip; exact id (if b then @ else 1)' \
    'if c then 0 else by exact bif b then @ else 1' \
    'match c with | _ => by let x := bif b then @ else 1; exact x'; do
  check_lean 0 "bound name in $expr" "example (b c : Bool) (admit : Nat) : Nat := ${expr/@/admit}"
  check_lean 1 "trace in $expr" "example (b c : Bool) : Nat := ${expr/@/($trace; 0)}"
done

# An exact in a nested proof or a braced tactic branch belongs to that scope.
check_lean 1 'tactic if after inner proof' 'example (b : Bool) : Nat := by let _ := (by exact 0); if b then admit else admit'
check_lean 0 'literal after inner proof' \
  'example (b : Bool) : Nat := by let _ := (by exact 0); if b then dbg_trace "{sorry}"; exact 0 else exact 1'
check_lean 1 'tactic else after braced exact' "$arm if b then { exact 0 } else admit"
check_lean 0 'literal after braced exact' "$arm"' if b then { exact 0 } else dbg_trace "{sorry}"; exact 1'

# Review 95. An unbraced proof can end at an enclosing tactic's then or else.
for cond in 'show Bool by exact b' 'show Bool by if c then exact b else exact b' \
    'show Bool by exact show Bool by exact b' 'show Bool by { exact b }' '(show Bool by exact b)'; do
  args='(b : Bool)'
  if [[ $cond == *'if c'* ]]; then args='(b c : Bool)'; fi
  check_lean 1 "95.1 tactic condition $cond" "example $args : False := by if $cond then admit else admit"
  check_lean 0 "95.1 tactic literal $cond" "example $args : Nat := by if $cond then dbg_trace \"{sorry}\"; exact 0 else exact 1"
done
check_lean 1 '95.1 inner proof before else' 'example (b : Bool) : Nat := by if b then exact by exact 0 else admit'
check_lean 0 '95.1 literal after inner proof' \
  'example (b : Bool) : Nat := by if b then exact by exact 0 else dbg_trace "{sorry}"; exact 1'
# Stock Lean requires a tactic after then. Give bare "by" the meaning of "exact by" here.
check_lean 1 '95.1 bare by before else' $'local macro "by " t:tacticSeq : tactic => `(tactic| exact by $t)
example (b : Bool) : Nat := by if b then by exact 0 else admit' 2

# A dot followed by whitespace focuses a goal. A name component continues the identifier.
check_lean 1 '95.2 adjacent bullet' 'example : False := by. if true then admit else admit'
check_lean 0 '95.2 adjacent bullet literal' 'example : Unit := by. if true then dbg_trace "{sorry}"; exact () else exact ()'
check_lean 1 '95.2 direct bullet' 'example : False := by. admit'
check_lean 0 '95.2 direct bullet literal' 'example : True := by. dbg_trace "{sorry}"; trivial'
check_lean 1 '95.2 numeral bullet' 'example : Fin 1 := by exact (show Fin 1by. skip; admit)'
check_lean 0 '95.2 numeral bullet literal' 'example : Fin 1 := by exact (show Fin 1by. skip; dbg_trace "{sorry}"; exact 0)'
for name in by.foo by.«foo»; do
  check_lean 0 "95.2 qualified $name" "example (admit : Nat) : Nat := by exact (let $name := 0; let _ := $name; admit)"
done

# A fresh proof can assign a conditional term even when the line already contains := if.
binding='let x := if true then 0 else 1; by let y :='
for expr in 'id (if true then @ else x)' 'id <| if true then @ else x' 'let z := (0); if true then @ else x'; do
  check_lean 1 "95.3 trace in $expr" "example : Nat := $binding ${expr/@/($trace; x)}; exact y"
  check_lean 0 "95.3 bound name in $expr" "example (admit : Nat) : Nat := $binding ${expr/@/admit}; exact y"
done
literal='dbg_trace "{sorry}"; exact 0'
for cmd in 'let x := 0; if true then admit else admit' 'let x := b || !b; if x then admit else exact 0' \
    'let x := let z := (0); z; if b then admit else exact x'; do
  check_lean 1 "95.3 tactic $cmd" "example (b : Bool) : Nat := by $cmd"
  check_lean 0 "95.3 literal $cmd" "example (b : Bool) : Nat := by ${cmd//admit/$literal}"
done
check_lean 1 '95.3 assignment inside then' "$arm if b then let x := 0; exact x else admit"
check_lean 0 '95.3 assignment inside then literal' "$arm if b then let x := 0; exact x else $literal"
for name in disch discharger; do
  branch="example (b : Bool) (p : Prop) (a d : Nat) (h : p → a = d) : a = d := match b with
  | _ => by simp (maxSteps := 100000) ($name :=if true then"
  check_lean 1 "95.3 match arm $name" "$branch admit else admit) [h]" 2
  check_lean 0 "95.3 match arm $name literal" \
    "${branch/(p : Prop)/(p : Prop) (hp : p)} dbg_trace \"{sorry}\"; assumption else assumption) [h]"
done

# Review 96. The same .if spelling can focus a tactic or name a constructor.
check_lean 1 '96.1 adjacent if' 'example : False := by .if true then admit else admit'
check_lean 0 '96.1 adjacent if literal' 'example : True := by .if true then dbg_trace "{sorry}"; trivial else trivial'
for cmd in 'by?' 'by skip;' 'by skip <;>' 'by next =>' 'by first |' 'by try' 'by ·' 'by .'; do
  check_lean 1 "96.1 focus after $cmd" "example : False := $cmd .if true then admit else admit"
  check_lean 0 "96.1 literal after $cmd" "example : True := $cmd .if true then dbg_trace \"{sorry}\"; trivial else trivial"
done
constructor='inductive T where | «if»'
for value in .if '(.if)' 'id .if'; do
  branch="$constructor
example (b : Bool) : Nat := by if b then let _ : T := $value; exact 0 else"
  check_lean 1 "96.1 constructor $value" "$branch admit" 2
  check_lean 0 "96.1 constructor $value literal" "$branch $literal"
done
check_lean 1 '96.1 exact constructor' "$constructor
example (b : Bool) : T := by if b then exact .if else admit" 2

# A local named disch or discharger can have a conditional initializer.
for name in disch discharger; do
  check_lean 1 "96.2 local $name trace" \
    "example : Nat := by let $name := if true then ($trace; 0) else 1; exact $name"
  check_lean 0 "96.2 local $name bound name" \
    "example (admit : Nat) : Nat := by let $name := if true then admit else 0; exact $name"
  check_lean 1 "96.2 local $name match" \
    "example : Nat := by let $name := match true with | _ => ($trace; 0); exact $name"
  check_lean 0 "96.2 local $name match bound name" \
    "example (admit : Nat) : Nat := by let $name := match true with | _ => admit; exact $name"
done

# Each term macro consumes one semicolon inside the initializer of y.
for seq in 'debug_assert! true' 'assert! true' 'dbg_trace "step"' 'debug_assert! true; assert! true'; do
  for expr in 'id (if true then @ else x)' 'if true then @ else x' 'id <| if true then @ else x'; do
    check_lean 1 "96.3 $seq trace in $expr" "example : Nat := $binding $seq; ${expr/@/($trace; x)}; exact y"
    check_lean 0 "96.3 $seq bound name in $expr" "example (admit : Nat) : Nat := $binding $seq; ${expr/@/admit}; exact y"
  done
done
# A type annotation may contain a conditional before the assignment.
for ty in 'if true then @ else Nat' 'id (let _ := 0; if true then @ else Nat)'; do
  check_lean 1 "96.3 trace in type $ty" "$arm let x : ${ty/@/($trace; Nat)} := Nat.zero; exact x"
  check_lean 0 "96.3 bound name in type $ty" \
    "example (b : Bool) (admit : Type) (a : admit) : admit := match b with | _ => by let x : ${ty/@/admit} := a; exact x"
done
for expr in 'try (@)' '(skip; @)' \
    'let y := debug_assert! true; id (show Nat by @); exact y'; do
  check_lean 1 "96.3 tactic in match arm $expr" "$arm ${expr/@/if b then admit else exact 0}"
  check_lean 0 "96.3 literal in match arm $expr" "$arm ${expr/@/if b then $literal else exact 0}"
done

for name in by.foo by.«foo»; do
  locals="  let $name := 0
  let lemma := $name"
  check_lean 1 "96.4 local lemma and $name" "example : False := by
$locals
  admit" 4
  check_lean 0 "96.4 local lemma and $name literal" "example : True := by
$locals
  dbg_trace \"{sorry}\"
  trivial"
done
check_lean 0 '96.5 plain by literal' 'example : True := by dbg_trace "{sorry}"; trivial'

# Review 97. Parentheses can group a focused tactic or enclose a constructor.
for group in '(@)' '((@))' 'try (@)' 'open Nat in (@)'; do
  check_lean 1 "97.1 focus $group" "example : False := by ${group/@/.if true then admit else admit}"
  body='.if true then dbg_trace "{sorry}"; trivial else trivial'
  check_lean 0 "97.1 focus $group literal" "example : True := by ${group/@/$body}"
done
branch="$simp (maxSteps := 100000) (disch :="
for group in '@' 'try (@)' '(skip; @)'; do
  check_lean 1 "97.1 discharger $group" "$branch ${group/@/.if true then admit else admit}) [h]"
  body='.if true then dbg_trace "{sorry}"; assumption else assumption'
  check_lean 0 "97.1 discharger $group literal" "${branch/(p : Prop)/(p : Prop) (hp : p)} ${group/@/$body}) [h]"
done
for value in '(.if)' 'let _ : T := .if; .if'; do
  branch="$constructor
example (b : Bool) : T := by if b then exact $value else"
  check_lean 1 "97.1 exact $value" "$branch admit" 2
  check_lean 0 "97.1 exact $value literal" "$branch dbg_trace \"{sorry}\"; exact .if"
done
for arg in 'f (.if)' 'g (0) (.if)'; do
  branch="$constructor
example (b : Bool) (f : T → Nat) (g : Nat → T → Nat) : Nat := by if b then let _ := $arg; exact 0 else"
  check_lean 1 "97.1 constructor argument $arg" "$branch admit" 2
  check_lean 0 "97.1 constructor argument $arg literal" "$branch $literal"
done

# A named argument to specialize is a term, even when it is called disch.
for name in disch discharger; do
  branch="(h : ∀ ($name : Nat), True) : True := by specialize h ($name := if true then"
  check_lean 1 "97.2 specialize $name trace" "example $branch ($trace; 0) else 1); exact h"
  check_lean 0 "97.2 specialize $name bound name" "example (admit : Nat) $branch admit else 1); exact h"
done

branch="$binding suffices h : Nat from h; if true then"
check_lean 1 '97.3 suffices trace' "example : Nat := $branch ($trace; x) else x; exact y"
check_lean 0 '97.3 suffices bound name' "example (admit : Nat) : Nat := $branch admit else x; exact y"

for name in by.foo by.«foo»; do
  locals="  let lemma := 0
  let $name := 1"
  check_lean 1 "97.4 $name after lemma" "example : False := by
$locals
  admit" 4
  check_lean 0 "97.4 $name after lemma literal" "example : True := by
$locals
  dbg_trace \"{sorry}\"
  trivial"
done

for cmd in 'open Nat in' 'set_option pp.all true in'; do
  check_lean 1 "97.5 $cmd type trace" \
    "example : Nat := let x := if true then 0 else 1; by let y : $cmd if true then ($trace; Nat) else Nat := x; exact y"
  check_lean 0 "97.5 $cmd type bound name" \
    "example (admit : Type) (a : admit) : admit := let x := if true then a else a; by let y : $cmd if true then admit else Nat := x; exact y"
done

# Review 98. A focused tactic and a constructor application can both spell .if.
check_lean 1 '98.1 decimal iterate' 'example : False := by iterate 00_1 (.if true then admit else admit)'
check_lean 0 '98.1 decimal iterate literal' \
  'example : True := by iterate 00_1 (.if true then dbg_trace "{sorry}"; trivial else trivial)'

for head in '(b : Bool) : Nat → T :=' '(b c : Bool) : Nat → T := match c with | _ =>'; do
  branch="$constructor : Nat → T
example $head by if b then exact fun n => .if n else"
  check_lean 1 "98.2 constructor in $head" "$branch admit" 2
  check_lean 0 "98.2 constructor literal in $head" "$branch dbg_trace \"{sorry}\"; exact fun n => .if n"
done

branch='by let y : debug_assert! true; if true then'
check_lean 1 '98.3 trace in type' \
  "example : Nat := let x := if true then 0 else 1; $branch ($trace; Nat) else Nat := x; exact y"
check_lean 0 '98.3 bound name in type' \
  "example (admit : Type) (a : admit) : admit := let x := if true then a else a; $branch admit else Nat := x; exact y"

branch='by
  let lemma := 0
  let by.foo := 1; if true then'
check_lean 1 '98.4 conditional after by.foo' "example : False := $branch admit else admit" 3
check_lean 0 '98.4 conditional after by.foo literal' "example : True := $branch dbg_trace \"{sorry}\"; trivial else trivial"
branch='by
  let u := let by.foo := 0; by.foo; if true then'
check_lean 1 '98.4 nested let in proof' "example : False := $branch admit else admit" 2
check_lean 0 '98.4 nested let in proof literal' "example : True := $branch dbg_trace \"{sorry}\"; trivial else trivial"

branch='(h : (Nat → Nat) → True) : True := let x := if true then 0 else 1; by specialize h fun _ => if true then'
check_lean 0 '98.5 specialize lambda bound name' "example (admit : Nat) $branch admit else x; exact h"
check_lean 1 '98.5 specialize lambda trace' "example $branch ($trace; x) else x; exact h"

# Review 99. A local named lemma can start the line after let.
branch='by
  let
    lemma := 0; let by.foo := 1; if true then'
check_lean 1 '99.1 split lemma' "example : False := $branch admit else admit" 3
check_lean 0 '99.1 split lemma literal' "example : True := $branch dbg_trace \"{sorry}\"; trivial else trivial"

# A final identifier ending in else or then cannot open a tactic branch.
for name in xelse xthen; do
  branch="  let x := if true then 0 else 1; let y : Nat := by if true then exact x else exact $name"
  check_lean 1 "99.2 trace after $name" "example ($name : Nat) : Nat :=
$branch
  ($trace; y)" 3
  check_lean 0 "99.2 bound name after $name" "example ($name : Nat) (admit : Nat) : Nat :=
$branch
  (admit)"
done

# A dot inside a declaration name is distinct from a focus bullet after by.
check_lean 0 '99.3 qualified admit' 'def by.admit : Nat := 0'
check_lean 0 '99.3 nested qualified admit' 'def x.by.admit : Nat := 0'
check_lean 1 '99.3 parenthesized bullet' 'example : False := by. (admit)'
check_lean 1 '99.3 by? bullet' 'example : False := by?. admit'

# Review 100. An application ellipsis can touch the next proof keyword.
check_lean 1 '100 ..by admit' 'example : False := by exact (show False ..by skip; admit)'
check_lean 1 '100 ..by sorry after trace' \
  'example : Nat := by exact (show Nat ..by skip; dbg_trace "{x"; exact (sorry : String → Nat) "}")'
check_lean 0 '100 ..by literal' 'example : True := by exact (show True ..by skip; dbg_trace "{sorry}"; trivial)'
branch='example : Nat := by exact (let rec f (n : Nat) : Nat := if n = 0 then 0 else f (n-1) termination_by n ..decreasing_by'
check_lean 1 '100 ..decreasing_by admit' "$branch { skip; admit }; f 1)"
check_lean 0 '100 ..decreasing_by literal' "$branch"' { skip; dbg_trace "{sorry}"; omega }; f 1)'

# Stock show requires by, and application .. requires preceding whitespace.
# A local infix lets Lean compile both proof openers immediately after 1..
for proof in by 'by?'; do
  branch="local infix:65 \" .. \" => Nat.add
example : Nat := by exact (1..$proof skip;"
  check_lean 1 "100 1..$proof admit" "$branch admit)" 2
  check_lean 0 "100 1..$proof literal" "$branch"' dbg_trace "{sorry}"; exact 0)'
done

# Review 101. In *....by the range consumes three dots, leaving the constructor .by.
check_lean 1 '101 *....by trace in constructor argument' 'inductive T where | «by» : Nat → T
example : Std.Rio T := *....by (dbg_trace "{(sorry : Nat)}"; 0)' 2
check_lean 0 '101 *....by bound constructor argument' 'inductive T where | «by» : Nat → T
example (admit : Nat) : Std.Rio T := *....by admit'
check_lean 1 '101 *...by admit under refine' 'example : Std.Rio Nat := by refine (*...by skip; admit)'
check_lean 1 '101 ..by admit under refine' 'example : False := by refine (show False ..by skip; admit)'

# Review 102. In x.1.e2by, .1 and .e2by are separate field projections.
branch='structure S where
  e2by : Nat → Nat
example (x : S × Nat)'
check_lean 1 '102 x.1.e2by trace' "$branch : Nat := x.1.e2by ($trace; 0)" 3
check_lean 0 '102 x.1.e2by bound name' "$branch (admit : Nat) : Nat := x.1.e2by admit"
check_lean 1 '102 x.1.e2by trace under exact' "$branch : Nat := by exact (x.1.e2by ($trace; 0))" 3
check_lean 0 '102 x.1.e2by bound name under exact' "$branch (admit : Nat) : Nat := by exact (x.1.e2by admit)"
branch='structure S where
  «by» : Nat → Nat
example (x : S × Nat)'
check_lean 1 '102 x.1.by trace' "$branch : Nat := x.1.by ($trace; 0)" 3
check_lean 0 '102 x.1.by bound name' "$branch (admit : Nat) : Nat := x.1.by admit"
branch='example (x : (Nat × Nat) × Nat) (h : Fin x.1.2) : Fin x.1.2 := by exact (show Fin x.1.2by skip;'
check_lean 1 '102 x.1.2by admit' "$branch admit)"
check_lean 0 '102 x.1.2by literal' "$branch"' dbg_trace "{sorry}"; exact h)'

# Review 103. Punctuation can be an operator or part of a Lean identifier.
negated="  let b := (!'('.isDigit)"
check_lean 1 '103.1 negated character' "example : False := by
$negated
  admit" 3
check_lean 1 '103.1 tactic trace after character' "example : Nat := by
$negated"'
  dbg_trace "{x"
  exact (sorry : String → Nat) "}"' 4
check_lean 0 '103.1 identifier with punctuation' "example (x!'a' : Nat) := x!'a'"
check_lean 1 '103.1 character after identifier' "example (x'a' : Nat) : False := by
  let _ := (x'a' + '('.toNat)
  admit" 3
check_lean 1 '103.1 operator after numeral' $'local macro:max n:term:max "!" c:char : term => `($n + Char.toNat $c)
example : False := by
  let _ := (1!\'(\')
  admit' 4
check_lean 0 '103.1 character after hex' $'local macro:max n:term:max c:char : term => `($n + Char.toNat $c)
example := 0x1f\'a\''

check_lean 1 '103.2 negated raw string' 'example : False := by
  let b := !r#"a"; exact (--"#.isEmpty
  admit' 3
# Local syntax makes adjacent ordinary strings and # delimiters legal.
adjacent=$'local macro:max f:term:max s:str : term => `($f $s)'
fields='structure S where
  r : String → String
  «s!» : String → String'
check_lean 0 '103.2 ordinary strings after identifiers' "$adjacent
$fields
example (xr : String → String) := xr\"a\"
example (s : S) := s.r\"a\""
hashes=$'local macro:max f:term:max "#" s:str "#" : term => `($f $s)'
check_lean 0 '103.2 adjacent hashes' "$hashes
$fields
inductive T where | r : String → T
example (x!r : String → String) := x!r#\"a\"#
example (s : S) := s.r#\"a\"#
example : Std.Rio T := *....r#\"a\"#"
hashes=$'local macro:max f:term:max "#" s:str t:term:max u:str "#" : term => `($f ($s ++ $t ++ $u))'
for expr in 'x!r' 's.r' '*....r'; do
  type=String
  if [[ $expr == '*....r' ]]; then type='Std.Rio T'; fi
  check_lean 1 "103.2 ordinary argument to $expr" "$hashes
$fields
inductive T where | r : String → T
example (x!r : String → String) (s : S) : $type := $expr"'#"a" (sorry : String) "b"#' 6
done
check_lean 1 '103.2 negated identifier before hashes' "$hashes"'
example (x!r : String → Bool) : Bool := !x!r#"a" (sorry : String) "b"#' 2

# Interpolations are independent terms. Only the outer file contributes declarations.
check_lean 1 '103.3 local lemma in a trace' 'example : False := by
  let x := (let n := 1; dbg_trace "{let lemma := n; lemma}"; n)
  admit' 3
grep -Fq $'| `theorem` / `lemma` | 0 | counted |' assurance-report.md
check_lean 1 '103.3 tactic trace with keywords' 'example : False := by
  dbg_trace "{def x := 1; by exact 0}"
  admit' 3
check_lean 1 '103.3 term trace with keywords' $'local macro "def " x:ident " := " a:term "; " body:term : term => `(let $x := $a; ($body : Nat))
example : False := by
  let _ := (dbg_trace "{def x := 1; by exact 0}"; 0)
  admit' 4
check_lean 1 '103.3 proof inside a local binding' '@[default_instance] local instance : ToString Nat := ⟨Nat.repr⟩
example : String := s!"{let lemma := 1; by admit}"' 2
check_lean 0 '103.3 bound name in sibling term' 'example (admit : Nat) : String := by
  exact s!"{(by exact 0 : Nat)}{let x := 1; admit}"'
check_lean 1 '103.3 trace in sibling term' 'example : String := by
  exact s!"{(by exact 0 : Nat)}{let _ := 1; dbg_trace "{(sorry : Nat)}"; 0}"' 2
check_lean 0 '103.3 bound name after inner proof' 'example (admit : Nat) : Nat :=
  let _ := s!"{(by exact 0 : Nat)}"; admit'
check_lean 1 '103.3 term trace after inner proof' 'example : Nat :=
  let _ := s!"{(by exact 0 : Nat)}"; dbg_trace "{(sorry : Nat)}"; 0' 2
check_lean 1 '103.3 tactic after inner branches' 'example : False := by
  let _ := s!"{set_option pp.all true in match true with | _ => if true then 0 else 1}"
  if true then admit else admit' 3
check_lean 1 '103.3 nested lines in source order' 'example : Nat := by
  let _ := (sorry : Nat)
  let _ := s!"{
    s!"{let lemma := 1; lemma}{
      (by admit : Nat)
    }"
  }{(sorry : Nat)}{(by admit : Nat)}"
  dbg_trace "{sorry}"
  admit' 2
expected=$(awk 'NR == 2 || NR == 5 || NR == 7 || NR == 9 {print "Main.lean:" NR ":" $0}' repo/Main.lean)
[[ $(grep '^Main.lean:' log) == "$expected" ]]
[[ $(grep '^Main.lean:' assurance-report.md) == "$expected" ]]

# A single dot left after consuming ... and .. selects a field or constructor.
check_lean 1 '103.4 range before interpolation' 'example : False := by
  let _ := *...s!"{"; exact ("}"
  admit' 3
for op in '""..' '*...'; do
  branch="local infix:65 \" .. \" => String.append
example : False := by
  let _ := $op"
  check_lean 1 "103.4 $op raw string" "$branch"'r#"a"; exact (--"#
  admit' 4
  check_lean 1 "103.4 $op interpolation" "${branch/False/True}"'s!"{(sorry : Nat)}"
  trivial' 3
done
check_lean 0 '103.4 ordinary strings after names and fields' "$adjacent
$fields
inductive T where | «s!» : String → T
example (x!s! : String → String) := x!s!\"{sorry}\"
example (a's! : String → String) := a's!\"{sorry}\"
example (s : S) := s.s!\"{sorry}\"
example (p : S × Nat) := p.1.s!\"{sorry}\"
example : Std.Rio T := *....s!\"{sorry}\""
check_lean 1 '103.4 negated interpolation' 'example : Bool := !s!"{(sorry : Nat)}".isEmpty'
check_lean 1 '103.4 negated term trace' 'example : Bool := !dbg_trace "{(sorry : Nat)}"; false'
check_lean 1 '103.4 question mark before term trace' 'local infix:55 "?" => Bool.and
example : Bool := (true)?dbg_trace "{(sorry : Nat)}"; false' 2
check_lean 0 '103.4 operators before identifiers' "local infix:55 \"?\" => Bool.and
example (x!s! : String → Bool) : Bool := (true)?x!s! \"{sorry}\"
example (x!s! : String → Bool) : Bool := !x!s! \"{sorry}\"
example (x!'a's! : String → Bool) : Bool := !x!'a's! \"{sorry}\"
example (x!dbg_trace : String → Bool) : Bool := !x!dbg_trace \"{sorry}\""
check_lean 1 '103.4 interpolator after identifier suffix' \
  'example (xthrowErrorAt : String → Nat) : Nat := xthrowErrorAt s!"{(sorry : Nat)}"'

# Review 104. Each interpolation must recognize its own proof opener.
check_lean 1 '104.1 negated argument' 'example : String := by exact s!"{id (!by skip; admit : Bool)}"'
check_lean 1 '104.1 ellipsis' 'example : String := by exact s!"{(show Nat ..by skip; admit)}"'
check_lean 0 '104.1 immediate trace in negated argument' \
  'example : String := by exact s!"{id (!by dbg_trace "{sorry}"; exact true : Bool)}"'
check_lean 0 '104.1 immediate trace after ellipsis' \
  'example : String := by exact s!"{(show Nat ..by dbg_trace "{sorry}"; exact 0)}"'
for op in '' '!'; do
  check_lean 1 "104.1 multiline ${op}by" "example : Bool := (${op}by
  admit)" 2
  check_lean 0 "104.1 multiline ${op}by literal" "example : Bool := (${op}by
  dbg_trace \"{sorry}\"
  exact true)"
done

# Closing a nested proof leaves an enclosing tactic block active.
for proof in '(by exact 0)' '(!by exact true)'; do
  check_lean 1 "104.2 trace after $proof" "example : Nat :=
  let _ :=
    $proof
  $trace
  0" 4
  check_lean 1 "104.2 inline trace after $proof" "example : Nat := let _ := $proof; $trace; 0"
  check_lean 1 "104.2 next line after $proof" "example : Nat :=
  let _ := $proof
  $trace
  0" 3
  check_lean 0 "104.2 bound name after $proof" "example (admit : Nat) : Nat :=
  let _ := $proof
  admit"
  check_lean 1 "104.2 enclosing proof around $proof" "example : Nat := by let _ := $proof; admit"
  check_lean 0 "104.2 enclosing literal around $proof" \
    "example : Nat := by let _ := $proof; dbg_trace \"{sorry}\"; exact 0"
done
check_lean 1 '104.2 term else after proof' "example (b : Bool) : Nat := if b then (by exact 0) else $trace; 0"
check_lean 1 '104.2 indented else proof' 'example (b : Bool) : Nat :=
  if b then 1 else by
  admit' 3
check_lean 1 '104.2 grouped tactic' 'example : Nat := by (skip); admit'
check_lean 1 '104.2 inner proof after let' 'example : Nat := by exact (let x := 1; by admit)'
check_lean 1 '104.3 trace after local lemma' "example : Nat :=
  let x : Nat := by exact 0
  let lemma := x
  $trace
  lemma" 4
check_lean 0 '104.3 bound name after local lemma' 'example (admit : Nat) : Nat :=
  let x : Nat := by exact 0
  let lemma := x
  admit'
check_lean 0 '104.3 local lemma in enclosing proof' 'example : Nat := by
  let x : Nat := by exact 0
  let lemma := x
  dbg_trace "{sorry}"
  exact lemma'

check_lean 1 '104.4 iterate 0b1dbg_trace' 'example : Nat := by
  iterate 0b1dbg_trace "{x"
  exact (sorry : String → Nat) "}"' 3
check_lean 0 '104.4 iterate 0b1dbg_trace literal' 'example : Nat := by
  iterate 0b1dbg_trace "{sorry}"
  exact 0'
pack=$'local macro "pack% " n:num f:ident "#" a:str t:term:max b:str "#" : term =>
  `($f $n ($a ++ $t ++ $b))

example (x!r : Nat → String → String) :='
check_lean 1 '104.5 ordinary argument after numeral' "$pack"'
  pack% 1x!r#"a" (sorry : String) "b"#' 5
check_lean 0 '104.5 ordinary literals after numeral' "$pack"'
  pack% 1x!r#"sorry" "admit" "sorryAx"#'
chars=$'local macro:max c:char "!" d:char : term => `(Char.toNat $c + Char.toNat $d)'
check_lean 1 '104.5 operator between characters' "$chars
example : False := by
  let _ := ('a'!'(')
  admit" 4
check_lean 0 '104.5 literal after characters' "$chars
example : True := by
  let _ := ('a'!'(')
  dbg_trace \"{sorry}\"
  trivial"
for name in 'a/-c-/' '«a»'; do
  check_lean 1 "104.5 raw string after $name" $'local macro:max n:term:max "!" s:str : term => `(($n : Nat) + String.length $s)
example (a : Nat) : False := by
  let _ := ('"$name"'!r#"a"; exact (--"#)
  admit' 4
done

# Review 105. Exercise each proof boundary in the file and in an interpolation.
check_lean 1 '105.1 split negated initializer' 'example : Nat :=
  let _ :=
    !by exact true
  dbg_trace "{(sorry : Nat)}"
  0' 4
check_lean 1 '105.1 interpolated split negated initializer' 'example : String := s!"{
  let _ :=
    !by exact true
  dbg_trace "{(sorry : Nat)}"
  0
}"' 4
check_lean 1 '105.2 proof after let' 'example : False :=
  let x := 0; by
  admit' 3
check_lean 1 '105.2 interpolated proof after let' '@[default_instance] local instance : ToString Nat := ⟨Nat.repr⟩
example : String := s!"{
  let x := 0; by
  admit
}"' 4
check_lean 1 '105.3 closed list' 'example : Nat := let _ := [ !by exact true ]; dbg_trace "{(sorry : Nat)}"; 0'
check_lean 1 '105.3 interpolated closed list' \
  'example : String := s!"{let _ := [ !by exact true ]; dbg_trace "{(sorry : Nat)}"; 0}"'
check_lean 1 '105.4 tactic after local names' 'example : False := by let admit := 0; let lemma := 1; admit'
check_lean 1 '105.4 interpolated tactic after local names' \
  'example : String := s!"{(by let admit := 0; let lemma := 1; admit : False).elim (C := Nat)}"'

# Review 106. An ordinary function can also be named iterate.
for count in 0x1 0b1; do
  check_lean 1 "106.1 iterate $count term trace" "example (iterate : Nat → Nat → Nat) : Nat :=
  iterate $count (dbg_trace \"{(sorry : Nat)}\"; 0)" 2
  check_lean 0 "106.1 iterate $count bound name" "example (iterate : Nat → Nat → Nat) (admit : Nat) : Nat :=
  iterate $count admit"
done
check_lean 1 '106.2 trace after negated initializer' 'example : String := s!"{
  let b := !by exact true
  dbg_trace "{(sorry : Nat)}"
  b
}"' 3
check_lean 1 '106.2 parenthesized initializer and trace' 'example : String := s!"{(
  let b :=
    !by exact true
  dbg_trace "{(sorry : Nat)}"
  b
)}"' 4
check_lean 0 '106.2 bound name after negated initializer' 'example (admit : Nat) : Nat := let b := !by exact true
 admit'
check_lean 1 '106.2 negated proof without outer by' 'example : String := s!"{id (!by skip; admit : Bool)}"'
check_lean 1 '106.2 ellipsis without outer by' 'example : String := s!"{(show Nat ..by skip; admit)}"'
for outer in '' 'by exact '; do
  check_lean 0 "106.2 ${outer}negated tactic trace" \
    "example : String := $outer"'s!"{(!by dbg_trace "{sorry}"; exact true)}"'
  check_lean 0 "106.2 ${outer}ordinary tactic trace" \
    "example : String := $outer"'s!"{(by dbg_trace "{sorry}"; exact true : Bool)}"'
done
check_lean 1 '106.3 dedented proof in interpolation' 'example : String := s!"{
    show Nat by
  admit
}"' 3

# Review 107. A completed initializer leaves the following term outside the proof.
check_lean 1 '107.1 iterate trace after initializer' 'example (iterate : Nat → Nat → Nat) : Nat :=
  let n : Nat := by exact 0
  iterate 0x1 (dbg_trace "{(sorry : Nat)}"; n)' 3
check_lean 0 '107.1 iterate bound name after initializer' 'example (iterate : Nat → Nat → Nat) (admit : Nat) : Nat :=
  let n : Nat := by exact 0
  iterate 0x1 admit'
check_lean 1 '107.2 trace after negated conditional' \
  'example : String := s!"{let b := if true then !by exact true else false; dbg_trace "{(sorry : Nat)}"; b}"'

# Review 108. A tuple element starts a new term and <|lemma is an application.
check_lean 1 '108.1 term trace in next tuple element' \
  'example : String := s!"{(!by exact true, dbg_trace "{(sorry : Nat)}"; 0)}"'
check_lean 1 '108.2 lemma argument after <|' 'example (lemma : Nat → Nat) : False :=
  (by
  let x := id <|lemma 0
  admit)' 4

# Review 109. A term trace after a completed initializer still interpolates.
check_lean 1 '109.1 trace after braced negated proof' \
  'example : String := s!"{let b := !by { exact true }; dbg_trace "{(sorry : Nat)}"; b}"'
check_lean 1 '109.2 trace after match with negated proof' \
  'example : String := s!"{let b := match true with | true => !by exact true | false => false; dbg_trace "{(sorry : Nat)}"; b}"'

# Review 110. A pattern binder named lemma must preserve the enclosing tactic arm.
check_lean 1 '110 admit after lemma binder' 'example (p : Nat × Nat) : False :=
  (by
  cases p with | mk lemma y => admit)' 3
check_lean 0 '110 literal trace after lemma binder' 'example (p : Nat × Nat) : True :=
  (by
  cases p with | mk lemma y => dbg_trace "{sorry}"; trivial)'
check_lean 1 '110 multiline admit after lemma binder' 'example (p : Nat × Nat) : False :=
  (by
  cases p with | mk lemma y =>
  admit)' 4
check_lean 0 '110 term match in a definition' 'def f (admit : Nat) := match 0 with | _ => admit'
check_lean 1 '110 tactic match in a definition' 'def f : False := by match 0 with | _ => admit'

# Review 111. A trailing comment after lemma must preserve the enclosing proof.
check_lean 1 '111 admit after commented lemma value' 'example (lemma : Nat) : False :=
  (by
  let x := lemma -- local value
  admit)' 4
check_lean 1 '111 admit after commented lemma binder' 'example (p : Nat × Nat) : False :=
  (by
  cases p with | mk x lemma -- second component
                 => admit)' 4
check_lean 0 '111 literal trace after commented lemma value' 'example (lemma : Nat) : True :=
  (by
  let x := lemma -- local value
  dbg_trace "{sorry}"
  trivial)'

# Python 3.8 is the scanner's minimum. The grammar check alone misses newer str methods.
python3 -I - "$scanner" <<'PY'
import ast
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text(encoding='utf-8').split("<<'PY'\n", 1)[1].rsplit("\nPY\n", 1)[0]
tree = ast.parse(source, filename=sys.argv[1], feature_version=(3, 8))
for node in ast.walk(tree):
    if isinstance(node, ast.Attribute) and node.attr in ('removeprefix', 'removesuffix'):
        raise SystemExit(f'FAIL Python 3.8 does not support str.{node.attr}')
print('PASS Python 3.8 grammar and string methods')
PY

# Stress both nesting and repeated lookups. Use CPU time to avoid scheduling
# noise and a generous bound to distinguish tenfold from quadratic growth.
timeout 30 python3 -I - "$scanner" <<'PY'
import os
from pathlib import Path
import subprocess
import sys

for name in ('Nested', 'Identifier', 'Proof'):
    times = []
    for scale in (1, 10):
        n = 1000 * scale
        if name == 'Nested':
            source = 'example : String := ' + 's!"{\n' * n + '(by admit : Nat)' + '\n}"' * n
            expected = 1
        elif name == 'Identifier':
            source = 'def ' + "a'" * (5 * n) + 'sorry : Nat := 0'
            expected = 0
        else:
            source = 'example : True := by\n' + '  skip\n' * n + '  dbg_trace "{sorry}"\n' * scale * 100 + '  trivial'
            expected = 0
        path = Path('repo/Main.lean')
        path.write_text(source + '\n')
        Path(f'{name}{scale}.lean').write_bytes(path.read_bytes())
        start = os.times()
        result = subprocess.run([sys.argv[1], 'repo', '--excludes', 'testdata'], capture_output=True)
        stop = os.times()
        times.append(stop.children_user + stop.children_system - start.children_user - start.children_system)
        assert result.returncode == expected, result.stderr[:500]
        if expected:
            assert f'Main.lean:{n + 1}:'.encode() in result.stderr
    assert times[1] < 25 * times[0] + 0.2, (name, times)
    print(f'PASS {name} 10x input ({times[0]:.2f}s to {times[1]:.2f}s)')
PY

# Hosted lint runs without Lean. An explicit LEAN always requires compilation.
if [[ $("${LEAN:-lean}" -V 2>/dev/null) == 4.35.0 ]]; then
  for source in Fixtures.lean Nested*.lean Identifier*.lean Proof*.lean; do
    if ! "${LEAN:-lean}" -j2 -s1048576 -DmaxRecDepth=1000000 -DmaxHeartbeats=0 "$source" > lean.log 2>&1; then
      cat lean.log >&2
      exit 1
    fi
    echo "PASS Lean 4.35.0 $source"
  done
elif [[ -n ${LEAN:-} ]]; then
  echo 'LEAN must point to a Lean 4.35.0 executable' >&2
  exit 1
else
  echo 'SKIP Lean compilation (set LEAN to a Lean 4.35.0 executable)'
fi
