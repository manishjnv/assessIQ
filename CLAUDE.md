# AssessIQ: project rules (Claude Code)

This file overrides the global `~/.claude/CLAUDE.md` where they conflict. Reasons, templates and full tables: `docs/ai-playbook/13-claude-md-details.md` (called "details" below; read one section). Playbook for any account or model: `docs/ai-playbook/README.md`.

`docs/` is local only: it is not in git. Never `git add` it. The repo is public: no secret, server address, client data or amount of money in a tracked file.

## Start of a session (Phase 0)

1. Read `docs/PROJECT_BRAIN.md` and `docs/NEXT.md` in one parallel message. If the HEAD in `NEXT.md` differs from `git rev-parse --short HEAD`, or the file is absent, run `node tools/next-brief.mjs` first.
2. Read only what the task needs:

| Task | Read first |
| --- | --- |
| System context | `docs/01-architecture-overview.md` |
| One backlog row | That row in `docs/ROADMAP.md`; plans index: `docs/plans/README.md` |
| Module work | `modules/<n>-<name>/SKILL.md` and its declared dependencies |
| AI grading | `docs/05-ai-pipeline.md`: the compliance frame and Phase 1 against Phase 2 |
| UI | `docs/10-branding-guideline.md`. Base: `modules/17-ui-system/AssessIQ_UI_Template/` |
| Deploy or any command on the VPS | Details, hard rule 8, and `docs/06-deployment.md`, "Deploy procedure" |
| Security review | `docs/ai-playbook/gate-checklist.md` |
| Delegation, models, tools | `docs/ai-playbook/04-model-routing.md`, `05-tools.md`, `docs/agent-brief.md` |
| Extra worktree | `docs/ai-playbook/07-new-account-checklist.md` |

3. Never read `docs/RCA_LOG.md`, `docs/ROADMAP.md` or `docs/SESSION_STATE.md` in full. Before a change or a review: `grep -n -i "<module or keyword>" docs/RCA_LOG.md`, then read the matching entries.
4. State the goal, the earlier decisions and RCA entries that apply, the plan, and what you will delegate. **Wait for the owner's approval before you touch code.**

## Load-bearing paths

A subagent may write here only with a line-by-line diff review by Opus, no exceptions:

`modules/00-core/**`, `modules/01-auth/**`, `modules/02-tenancy/**`, `modules/07-ai-grading/**`, `modules/14-audit-log/**`, `infra/**`, each `Dockerfile`, `docker-compose.yml`, nginx config and `.env*` template.

**Adversarial review before push** (`codex:rescue`, or the Sonnet takeover while Codex is down): `01-auth`, `02-tenancy`, `07-ai-grading`, `14-audit-log`, `infra/**`, and anything that decides who may sit a test or gets marks or time. One review for each batch, with at most 3 security rows. The `Adversarial-Review:` trailer commit is its own command before the push. UI, docs and display-only rows skip it.

## AssessIQ-specific hard rules

CI and the hooks refer to these numbers. Do not renumber.

1. **No ambient AI calls.** Phase 1 grading runs only on an admin click: synchronous, single-flight. Never call `claude` from cron, a BullMQ processor, a webhook, a candidate path or a background worker. Do not "fix" this with a worker. A change of `modules/07-ai-grading/ci/lint-no-ambient-claude.ts` needs `codex:rescue`.
2. **Agent SDK in one file only:** `modules/07-ai-grading/src/runtimes/anthropic-api.ts`, behind `AI_PIPELINE_MODE=anthropic-api`.
3. **Parallel-agent skills** (`superpowers:dispatching-parallel-agents`, `superpowers:subagent-driven-development`) are for development only. They never shape the grading runtime.
4. **Reject a diff that:** adds a domain table without `tenant_id` and an RLS policy; adds an endpoint without tenant-context middleware; hard-codes a domain such as SOC in code (domains live in question packs); replaces the 0/25/50/75/100 bands with raw percentages.
5. **Same change, same docs:** schema in `docs/02-data-model.md`, API in `docs/03-api-contract.md`, new UI element with a `help_id` and content in `modules/16-help-system`.
6. **Grading prompts are skills on the VPS,** not code: `~/.claude/skills/grade-{anchors,band,escalate}/SKILL.md`. Each grading row records their sha256. An edit is a deploy event and needs a new eval baseline.
7. **Branding base:** `modules/17-ui-system/AssessIQ_UI_Template/`. Do not mass-rename "AccessIQ" in the kit files.
8. **The VPS (`assessiq-vps`) is shared. Deploys only add.**
   - Use `tools/deploy.sh`. Reject a deploy step that does more than add; a step that touches shared infra needs `codex:rescue`. Touch only `assessiq-*` containers and units, `/srv/assessiq/` and `/var/log/assessiq/`.
   - List containers, units, the Caddy config and crontab before any `apt`, `docker`, `systemctl`, Caddy or shared-config change.
   - Never: `docker system prune -a`, `apt autoremove`, a mass `daemon-reload`, `certbot renew --force-renewal`.
   - Bypass-permissions mode does not allow a destructive step. Stop and ask before `rm`, before you stop or remove anything that is not `assessiq-*`, and before you rewrite a shared config.
   - Rule A: never delete a dormant feature without a review and the owner's approval. Rule B: find the older similar task first and name it in the handoff.
9. **Done = commit, deploy, document, handoff, in this order, in each session.** The commit message names the module or doc. Skip the deploy only for docs or IDE changes. A doc entry says what changed, why, what was rejected, what is not included, and the effect on other modules. Which doc for which change: details, hard rule 9. A bug fix also gets an entry in `docs/RCA_LOG.md` (symptom, cause, fix, prevention).

## Speed rules (owner, 2026-10-18)

- **Functionality first.** Test the happy path and the main failure case. No broad audit unless the row is about security. Never cut code quality.
- **`pnpm verify` before every push.** Module tests: touched modules only, one at a time. A changed screen: one local smoke spec. CI runs the rest.
- **Batches of 3 to 4 rows,** then push, watch CI, deploy, `bash tools/post-deploy-sweep.sh`. No new work on a red CI. Give an ETA for the next push only.
- **Before any AI use** (API, grading, eval): find the cheapest way that keeps quality and write it down first. Smoke of about 9 cases, `--budget-tokens` cap. Checklist: `docs/ai-playbook/01-speed-rules.md`.
- **Latest models only,** now `claude-haiku-5-5`, `claude-sonnet-5-5`, `claude-opus-5-5`. Never leave an old model id pinned. The `model:` line of each VPS skill sets the model for grading and generation.
- **Delegation:** `docs/agent-brief.md`, every field filled. Haiku first for specified, non-load-bearing rows (use Sonnet after a failed `pnpm verify` or a second revision; log `reworked: Y/N`); Sonnet for load-bearing work (scoring, auth, tenancy, credentials, migrations with RLS); several rows for each agent. Agents run `pnpm verify` and do not commit. The main session owns generated files.
- **Bulk reading** (5 or more files for one fact): `bash tools/gemini.sh "<prompt>"` in the background, before a digest agent. No secret in the prompt. Opus checks the answer. Use Haiku only if it fails.
- **Worktrees** are only for load-bearing writes and for a second code session (skills must not add more): `bash tools/wt-setup.sh <name>`, then `bash tools/wt-clean.sh <name>`. Remove your worktrees at the end, but check each for unmerged work first; on Windows see details, "Caveats".

## Skills and tools

- Plan: `claude-mem:make-plan`, not `/superpowers:write-plan`. Do not use `claude-mem:do`: it bypasses the model routing.
- "Solved before?": `claude-mem:mem-search`. Find a definition: graphify, then `claude-mem:smart-explore`. Audit before a cross-module refactor: `claude-mem:pathfinder`. Fuzzy idea: `/superpowers:brainstorm`.
- Two skills fire on one trigger: the table in details, "Tool routing", decides; otherwise the global playbook. Opus does the final diff review; a review skill only advises.
- **graphify:** when `graphify-out/graph.json` exists, run `graphify query "<question>"` before the first search or source read, also in subagent prompts. After a code change: `graphify update .` A large diff of `graph.json` is normal.

## End of a session (Phase 6)

1. Write the handoff in `docs/SESSION_STATE.md` (template: details, "Session-state doc"). The top section has at most 30 lines. The agent-utilization footer is mandatory; the routing-line format is in details, "Speed rules".
2. Update `docs/ai-playbook/09-optimization-register.md` for the rows that you touched.
3. Run `node tools/close-session.mjs`. It never commits. Never edit `NEXT.md` by hand.
4. Docs writes: build the text first, then write the file (`python -X utf8`). Update an existing doc; do not make a new file for similar work.

## Autopilot sessions only

These lines apply only when Autopilot starts the session. Then they win over rule 9.

- Read `.agent/BRAIN.md`, `.agent/DECISIONS.md` and `.agent/HANDOFF.md`.
- Do not commit, push or switch branches: the orchestrator owns git.
- Do not edit `.agent/plan.yaml`, `.agent/project.yaml` or `.agent/state*`. Do not make plan files; the plan changes with `ap change`. Commands: `ap status`, `ap next`, `ap start`.

## Keep this file short

Under 10 KB. A new rule: one line here, the reason in `docs/ai-playbook/`. Remove a line that a hook or CI already enforces and nobody needs to read.
