#!/usr/bin/env bash
# Self-check for precommit-gate.sh, AI rules #1 and #2 and the domain rule. Run: bash .claude/hooks/precommit-gate.test.sh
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
check() { # $1 expected exit, $2 name; the staged files are cleared after each case
  printf '%s' '{"tool_input":{"command":"git commit -m x"}}' | bash "$HOOK" >/dev/null 2>&1; rc=$?
  if [ "$rc" = "$1" ]; then echo "ok   $2"; else echo "FAIL $2 (exit $rc, want $1)"; FAIL=1; fi
  git rm -rqf --cached . >/dev/null 2>&1; rm -rf modules apps tools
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
exit $FAIL
