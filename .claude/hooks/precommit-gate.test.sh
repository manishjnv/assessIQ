#!/usr/bin/env bash
# Self-check for precommit-gate.sh, AI rules #1 and #2, the domain rule, the secret scan and the marker check. Run: bash .claude/hooks/precommit-gate.test.sh
set -u
HOOK="$(cd "$(dirname "$0")" && pwd)/precommit-gate.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
cd "$T" && git init -q . || exit 1
git config core.safecrlf false
git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init

G=modules/07-ai-grading/src
# The words are split so that the gate does not block this file itself.
SPAWN='const p = spawn("cla''ude", args);'
SDK='import { query } from "@anthropic-ai/claude-''agent-sdk";'
FAIL=0
put() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" >> "$1"; git add -A; }
PLAIN='{"tool_input":{"command":"git commit -m x"}}'
check() { # $1 expected exit, $2 name, $3 payload (optional); the staged files are cleared after each case
  printf '%s' "${3:-$PLAIN}" | bash "$HOOK" >/dev/null 2>&1; rc=$?
  if [ "$rc" = "$1" ]; then echo "ok   $2"; else echo "FAIL $2 (exit $rc, want $1)"; FAIL=1; fi
  git rm -rqf --cached . >/dev/null 2>&1; rm -rf modules apps tools a.txt
}
put "$G/runtimes/claude-code-vps.ts" "$SPAWN";  check 0 "spawn in src/runtimes is allowed"
put "$G/handlers/admin-grade.ts" "$SPAWN";      check 0 "spawn in src/handlers is allowed"
put "$G/runtimes/anthropic-api.ts" "$SDK";      check 0 "Agent SDK in src/runtimes/anthropic-api.ts is allowed"
put apps/api/src/worker.ts "$SPAWN";            check 2 "spawn in another file is blocked"
put apps/api/src/worker.ts "$SDK";              check 2 "Agent SDK in another file is blocked"
put "$G/runtimes/open-weights.ts" "$SDK";       check 2 "Agent SDK in another runtime is blocked"
put "$G/runtimes/claude-code-vps.ts" "// x"; put apps/api/src/worker.ts "$SPAWN"
check 2 "spawn elsewhere is blocked when the commit also touches a runtime"
put "$G/runtimes/anthropic-api.ts" "// x"; put apps/api/src/worker.ts "$SDK"
check 2 "Agent SDK elsewhere is blocked when the commit also touches the runtime"
put apps/api/src/a.ts 'if (domain === "s''oc") {}'; check 2 "domain hardcode is blocked"
put apps/api/src/a.ts 'export const a = 1;';      check 0 "a normal change passes"
put modules/07-ai-grading/runtimes/anthropic-api.ts "$SDK"; check 2 "Agent SDK in the old path without src/ is blocked"
put "tools/$G/runtimes/anthropic-api.ts" "$SDK"; check 2 "Agent SDK in a look-alike path is blocked"
put apps/api/src/a.ts "// $G/runtimes/anthropic-api.ts"; put apps/api/src/a.ts "$SDK"
check 2 "Agent SDK is blocked when a comment names the allowed path"
put apps/api/src/a.ts "++ b/$G/runtimes/anthropic-api.ts"; put apps/api/src/a.ts "$SDK"
check 2 "Agent SDK is blocked after an added line that looks like a diff header"

# Secret scan. The key is made up and split, so this file does not trigger the scan.
KEY="AKIA""ABCDEFGHIJKLMNOP"
QUOTED='{"tool_input":{"command":"GIT_COMMITTER_NAME=\"a b\" git commit -m x"}}'
put a.txt "k $KEY"; check 2 "fake key in a small commit is blocked"
put a.txt "k $KEY"; put a.txt "$(seq -f 'filler line number %g with some text' 1 20000)"
check 2 "fake key on line 1 of a large commit is blocked"
put a.txt "k $KEY"; check 2 "fake key is blocked when quotes come before git commit" "$QUOTED"
put a.txt "plain text"; check 0 "a normal change passes when quotes come before git commit" "$QUOTED"
put a.txt "k $KEY"; check 2 "a payload that is not JSON fails closed" "not json but git commit"
put a.txt "k $KEY"; check 0 "a command that is not a commit passes" '{"tool_input":{"command":"echo \"a\" && ls"}}'
put a.txt "$(printf 'caf\351 latin-1')"; put a.txt "k $KEY"; check 2 "fake key after a byte that is not UTF-8 is blocked"
for l in C C.UTF-8 en_US.UTF-8; do
  put a.txt "$(printf 'pass''word = "abc\351defghij"')"
  LC_ALL=$l check 2 "credential that holds a byte that is not UTF-8 is blocked, locale $l"
done

# An amend with nothing staged has an empty diff, so it needs no skip of its own.
AMEND='{"tool_input":{"command":"git commit --amend --no-edit"}}'
put a.txt "k $KEY"; check 2 "fake key is blocked when the message names the amend flags" '{"tool_input":{"command":"git commit -m \"docs: explain --amend --no-edit\""}}'
put a.txt "k $KEY"; check 2 "fake key staged for an amend is blocked" "$AMEND"
check 0 "an amend with nothing staged passes" "$AMEND"

# Stage and commit in one command: nothing is staged yet when the hook runs, so it must block.
check 2 "blocked: add and commit in one command" '{"tool_input": {"command": "git add a.txt && git commit -m x"}}'
check 2 "blocked: add and commit on two lines" '{"tool_input": {"command": "git add a.txt\ngit commit -m x"}}'
check 2 "blocked: add and commit with git options" '{"tool_input": {"command": "git -C . add a.txt; git -c user.name=\"a b\" commit -m x"}}'
check 2 "blocked: add and commit after a comment with an apostrophe" '{"tool_input": {"command": "# don'\''t stop\ngit add a.txt && git commit -m '\''x'\''"}}'
check 2 "blocked: commit -a" '{"tool_input": {"command": "git commit -a -m x"}}'
check 2 "blocked: commit -am" '{"tool_input": {"command": "git commit -am x"}}'
check 2 "blocked: commit -qam" '{"tool_input": {"command": "git commit -qam x"}}'
check 2 "blocked: commit --all after a message" '{"tool_input": {"command": "git commit -m \"x y\" --all"}}'
check 2 "blocked: comment with an apostrophe right after a semicolon" '{"tool_input": {"command": "true;# don'\''t\ngit add a.txt && git commit -m '\''x'\''"}}'
check 2 "blocked: commit -am in a payload that is not valid JSON" '{"tool_input":{"command":"git commit -am x"'
# The same words are allowed when they are only text, or belong to another command.
check 0 "passes: message in double quotes" '{"tool_input": {"command": "git commit -m \"docs: git add and git commit -am or --all\""}}'
check 0 "passes: message in single quotes" '{"tool_input": {"command": "git commit -m '\''explain git add x && git commit -a'\''"}}'
check 0 "passes: message in a heredoc" '{"tool_input": {"command": "git commit -m \"$(cat <<'\''EOF'\''\ndocs: say \"git add x && git commit -a\"\n\nit'\''s --all\nEOF\n)\""}}'
check 0 "passes: amend with an author" '{"tool_input": {"command": "git commit --amend --author=\"a b\" --no-edit"}}'
check 0 "passes: --allow-empty" '{"tool_input": {"command": "git commit --allow-empty -m all"}}'
check 0 "passes: -a of another command" '{"tool_input": {"command": "git commit -m x && ls -a"}}'
check 0 "passes: add alone" '{"tool_input": {"command": "git add a.txt"}}'
check 0 "passes: add with the word commit in quotes" '{"tool_input": {"command": "git add a.txt && echo \"now run git commit\""}}'
msg=$(printf '%s' '{"tool_input":{"command":"git commit -am x"}}' | bash "$HOOK" 2>&1)
case "$msg" in *"Stage first, then commit in a second command"*) echo "ok   the message says what to do" ;; *) echo "FAIL the message says what to do"; FAIL=1 ;; esac

# Marker check. grep -P needs a UTF-8 locale on Windows.
MARK="TO""DO"
put a.txt "// $MARK fix this"; check 2 "un-tagged marker is blocked"
put a.txt "// $MARK fix this"; LC_ALL=C check 2 "un-tagged marker is blocked in the C locale"
put a.txt "// $MARK(audit) later"; check 0 "tagged marker passes"
exit $FAIL
