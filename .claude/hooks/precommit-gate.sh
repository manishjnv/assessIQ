#!/usr/bin/env bash
# PreToolUse gate on Bash. Runs the global playbook's Phase 2 deterministic checks
# against the staged diff before letting `git commit` through.
# Exits 0 to allow, exits 2 (with stderr) to block.
#
# Checks wired here (diff-scoped, fast):
#   1. Secrets scan (AKIA*, sk-*, gh*, etc.) — Phase 2 global playbook
#   2. Hardcoded credential literals
#   3. Un-tagged TODO/FIXME/XXX markers
#   4. Phase 1 invariants: no ambient claude spawn, no Agent SDK outside
#      07-ai-grading/src/runtimes/anthropic-api.ts, no domain hardcode
#
# Checks deliberately NOT wired here (whole-tree, run in CI instead):
#   - RLS policy lint  (tools/lint-rls-policies.ts)
#   - Edge-routing lint (tools/lint-edge-routing.ts)
#   - Cross-module dep lint (tools/lint-cross-module-deps.ts) — CI step 13
#     Reason: the missing-dep invariant is a property of the WHOLE tree
#     ("does every declared import have a matching package.json entry?"),
#     not of the staged diff alone. A pre-commit diff-only check would miss
#     cases where the IMPORT already existed in an earlier commit but the
#     package.json fix is in THIS commit. CI's whole-tree scan is correct.
#   - No-ambient-AI lint (modules/07-ai-grading/ci/lint-no-ambient-claude.ts)

set -uo pipefail

INPUT=$(cat)

# Extract the bash command with a real JSON parser (jq, else node), as in
# push-adversarial-gate.sh. A sed parser stops at the first escaped quote, so
# `GIT_COMMITTER_NAME="..." git commit` skipped the gate.
CMD=""
if command -v jq >/dev/null 2>&1; then
  CMD=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)
elif command -v node >/dev/null 2>&1; then
  CMD=$(printf '%s' "$INPUT" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{process.stdout.write(String(JSON.parse(s).tool_input.command||""))}catch(e){}})' 2>/dev/null)
fi
# Fail closed: no parser or a parse failure gates on the raw payload,
# without the JSON quotes, so that the command does not look like quoted text.
[ -n "$CMD" ] || CMD="${INPUT//\"/ }"

# This hook runs BEFORE the command. Files staged by the same command are not in the
# index yet, so the checks below would see nothing. Block `git add` with `git commit`,
# and `git commit -a/-am/--all`. Heredoc bodies, quoted text and comments are removed
# first, so a commit message may hold these words. \x27 is a single quote.
# ponytail: not a shell parser; `bash -c "git add x && git commit"` is not seen.
stages_and_commits() {
  printf '%s' "$1" | LC_ALL=C perl -0777 -e '
    $_ = <STDIN>;
    s/\\\r?\n/ /g;
    s/(?<!<)<<-?[ \t]*(["\x27]?)(\w+)\1([^\n]*)\n(?:.*?\n)?[ \t]*\2[ \t\r]*(?=\n|\)|$)/ H $3\n/gs;
    s/\\.|\x27[^\x27]*\x27|"[^"\\]*(?:\\.[^"\\]*)*"|((?:^|(?<=[\s;&|()]))#[^\n]*)/defined $1 ? "" : "Q"/gsme;
    my $git = qr/(?<![\w-])git(?:\.exe)?(?:[ \t]+(?:-[Cc][ \t]+\S+|-\S+))*[ \t]+/;
    my $commit = qr/${git}commit(?![\w-])/;
    exit 1 unless /$commit/;
    exit 0 if /${git}add(?![\w-])/;
    # Short flags before "a" must take no value: -am is --all, -ma is the message "a".
    exit 0 if /$commit[^;&|\n]*?[ \t](?:-[pnseiovqz]*a|--all(?![\w-]))/;
    exit 1;'
  [ $? -ne 1 ]   # any other exit code (no perl, an error) counts as yes: fail closed
}
if [[ $CMD == *git* && $CMD == *commit* ]] && stages_and_commits "$CMD"; then
  echo "Pre-commit gate blocked the command: it stages and commits in one step, so the gate cannot check the staged files. Stage first, then commit in a second command." >&2
  exit 2
fi

# Only gate `git commit`. Everything else passes.
case "$CMD" in
  *"git commit"*) ;;
  *) exit 0 ;;
esac

# Pull the staged diff. Empty diff = nothing to gate. This also lets a metadata-only
# amend through (e.g. the noreply-email amend pattern).
DIFF=$(git diff --cached --no-color 2>/dev/null || true)
if [ -z "$DIFF" ]; then
  exit 0
fi

# Only scrutinize ADDED lines (strip context + the '+++ b/file' header lines).
ADDED=$(printf '%s\n' "$DIFF" | LC_ALL=C grep -aE '^\+' | LC_ALL=C grep -avE '^\+\+\+' || true)

# True when an added line matches. No pipe: with pipefail, `printf | grep -q` reports
# "no match" on a large diff, because grep stops early and printf gets SIGPIPE.
# grep -P needs a UTF-8 locale; -E needs C, else [^x] does not match an invalid byte.
# A grep error (exit 2) counts as a match: fail closed.
added_has() {
  local loc=C
  [ "$1" = -P ] && loc=C.UTF-8
  LC_ALL=$loc grep -qa "$@" <<<"$ADDED"
  [ $? -ne 1 ]
}

errors=()

# --- Secret signals (regex per global playbook Phase 2) ---
patterns=(
  'AKIA[0-9A-Z]{16}'
  'ASIA[0-9A-Z]{16}'
  'sk-[A-Za-z0-9]{20,}'
  'xai-[A-Za-z0-9]{20,}'
  'hf_[A-Za-z0-9]{30,}'
  'github_pat_[A-Za-z0-9_]{20,}'
  'gh[pousr]_[A-Za-z0-9]{20,}'
  'AIza[A-Za-z0-9_-]{30,}'
  'GOCSPX-[A-Za-z0-9_-]{20,}'
  'xox[bp]-[A-Za-z0-9-]{20,}'
)
for pat in "${patterns[@]}"; do
  if added_has -E -e "$pat"; then
    errors+=("secrets-scan: pattern /$pat/ matched")
  fi
done

# --- Hardcoded credential literals (NOT URLs/CSS — only quoted assignments) ---
if added_has -E '(password|secret|token|api_key)[[:space:]]*=[[:space:]]*["'"'"'][^"'"'"']{8,}["'"'"']'; then
  errors+=("secrets-scan: hardcoded credential literal in staged diff")
fi

# --- TODO / FIXME / XXX markers added in this commit ---
# Rejects un-tagged markers. Allows tagged form like TODO(audit), TODO(phase-1)
# to encode stable cross-phase references that survive merges. Tag must be
# lowercase letters/digits/hyphens. CI workflow uses the same regex.
# The words are split so that this line does not match itself.
if added_has -P '\b(TOD[O]|FIXM[E]|XX[X])\b(?!\([a-z][a-z0-9-]*\))'; then
  errors+=("todo-marker: un-tagged TODO/FIXME/XXX added — resolve, or re-tag as TODO(<lowercase-tag>) for stable cross-phase markers")
fi

# --- AssessIQ-specific: Phase 1 invariants ---
# Files in the staged diff that ADD a line matching $1. Checked per file: an allowed
# file in the same commit must not excuse a forbidden line in another file. File names
# are read only from the diff header, so an added line that looks like one is content.
files_adding() {
  printf '%s\n' "$DIFF" | PAT="$1" awk '
    /^diff --git / { h = 1 }
    /^@@/ { h = 0 }
    h && /^\+\+\+ / { f = substr($0, 5); sub(/^b\//, "", f); next }
    /^\+/ && substr($0, 2) ~ ENVIRON["PAT"] { print f }' | sort -u
}
# 1. No ambient `claude` invocations outside the admin-grade handler.
if files_adding "spawn[[:space:]]*\\([[:space:]]*[\"']claude[\"']" | grep -qvE '^modules/07-ai-grading/src/(handlers|runtimes)/'; then
  errors+=("phase1-invariant: a spawn of claude added outside modules/07-ai-grading/src/{handlers,runtimes}/ — see CLAUDE.md § AssessIQ-specific hard rules #1")
fi
# 2. Agent SDK import outside the gated runtime file.
if files_adding "@anthropic-ai/claude[-]agent-sdk" | grep -qvE '^modules/07-ai-grading/src/runtimes/anthropic-api\.ts$'; then
  errors+=("phase1-invariant: Agent SDK imported outside modules/07-ai-grading/src/runtimes/anthropic-api.ts — see CLAUDE.md § AssessIQ-specific hard rules #2")
fi
# 3. Domain hardcode.
if added_has -E "domain\\s*===?\\s*[\"']soc[\"']"; then
  errors+=("multitenancy-guard: 'domain === \"soc\"' hardcode — domain lives in question packs, not code (CLAUDE.md hard rule #4)")
fi

if [ ${#errors[@]} -gt 0 ]; then
  {
    echo "Pre-commit gate blocked the commit:"
    for e in "${errors[@]}"; do echo "  - $e"; done
    echo
    echo "Fix the issues and re-stage. The gate intentionally does not honor --no-verify."
  } >&2
  exit 2
fi

# --- Docs privacy (Z-106). WARN-ONLY until 2026-10-29: on that date switch this block to
# blocking (append to errors[] before the check above). It never blocks today.
if command -v node >/dev/null 2>&1 && [ -f tools/check-docs-privacy.mjs ]; then
  PRIV=$(node tools/check-docs-privacy.mjs --staged --warn 2>/dev/null | grep -v '^docs-privacy:' | head -20 || true)
  if [ -n "$PRIV" ]; then
    # node does the JSON escaping, so no jq is needed.
    printf '%s' "$PRIV" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>console.log(JSON.stringify({systemMessage:"docs privacy warning: "+s.split("\n").join("; ")})))' || true
  fi
fi

exit 0
