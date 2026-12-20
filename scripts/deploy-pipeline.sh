#!/bin/bash
# deploy-pipeline.sh — Multi-agent deployment orchestrator
#
# Architecture:
#   Orchestrator → { Infra Agent, Waldo Agent, MonkeyLocker Agent }
#                → Code Reviewer (per-service gate)
#                → Integration Reviewer (cross-service gate)
#
# Context Management:
#   - Only the Orchestrator reads the full RFC
#   - Implementers get their role-specific spec from specs/context/<agent>-spec.md
#   - Reviewers get their checklist from specs/context/<type>-review-checklist.md
#   - All agents read/write SHARED_TASK_NOTES.md for progress
#   - Manifests written to manifests/{infra,waldo,monkeylocker}/
#
# Human-in-the-Loop:
#   - Phase gate checkpoints (confirm before each phase)
#   - Agent uncertainty escalation (NEEDS_INPUT protocol)
#   - Failure escalation (after 2 failed attempts)
#   - Review transparency (results reported to user)
#
# Usage (interactive — RECOMMENDED for first run):
#   cd ~/Documents/homelab
#   claude
#   /project:deploy
#
# Usage (autonomous — for subsequent runs):
#   cd ~/Documents/homelab
#   ./scripts/deploy-pipeline.sh

set -euo pipefail

cd "$(dirname "$0")/.."

# ── Preflight ─────────────────────────────────────────────
if ! command -v claude &> /dev/null; then
  echo "Error: claude CLI not found"
  exit 1
fi

for f in specs/deployment-rfc.md specs/context/cluster-info.md specs/context/infra-spec.md specs/context/waldo-spec.md specs/context/monkeylocker-spec.md specs/context/code-review-checklist.md specs/context/integration-review-checklist.md; do
  if [ ! -f "$f" ]; then
    echo "Error: Missing $f"
    exit 1
  fi
done

mkdir -p manifests/infra manifests/waldo manifests/monkeylocker

# ── Initialize shared notes ───────────────────────────────
cat > SHARED_TASK_NOTES.md << 'EOF'
# Deployment Progress — Waldo + MonkeyLocker on K3s

## Cluster Info
- k3s-server: 192.168.1.200 (control plane, on pve 192.168.1.158)
- k3s-worker1: 192.168.1.201 (worker, on pve 192.168.1.158)
- k3s-worker2: 192.168.1.202 (worker, on pve2 192.168.1.157)
- SSH to k3s-server: ssh -J root@192.168.1.158 misaal@192.168.1.200
- SSH to k3s-worker1: ssh -J root@192.168.1.158 misaal@192.168.1.201
- SSH to k3s-worker2: ssh -J root@192.168.1.157 misaal@192.168.1.202
- Docker: available on k3s-server
- kubectl: sudo k3s kubectl (on k3s-server)
- Local registry (after Phase 1): 192.168.1.200:30500

## Phase Status
| Phase | Status | Attempts |
|-------|--------|----------|
| 1. Infrastructure | pending | 0 |
| 2a. Waldo | pending | 0 |
| 2b. MonkeyLocker Backend | pending | 0 |
| 3a. MonkeyLocker Frontend | pending | 0 |
| 3b. Ingress | pending | 0 |
| 4. Integration | pending | 0 |

## Reviewer Log

## Issues

EOF

# ── Launch ────────────────────────────────────────────────

echo "╔═══════════════════════════════════════════════════════════╗"
echo "║  Homelab Deployment — Multi-Agent Orchestrator            ║"
echo "║                                                           ║"
echo "║  Agents:                                                  ║"
echo "║    Orchestrator    → reads full RFC, dispatches agents    ║"
echo "║    Infra Agent     → Longhorn, registry, ingress          ║"
echo "║    Waldo Agent     → vector database build + deploy       ║"
echo "║    MonkeyLocker    → Postgres, backend, frontend          ║"
echo "║    Code Reviewer   → per-service verification             ║"
echo "║    Integration Rev → cross-service E2E verification       ║"
echo "║                                                           ║"
echo "║  Context:                                                 ║"
echo "║    specs/context/*-spec.md    → agent-specific specs      ║"
echo "║    specs/context/*-checklist  → reviewer checklists       ║"
echo "║    SHARED_TASK_NOTES.md       → progress (all agents)     ║"
echo "║    manifests/                 → output (all agents)       ║"
echo "╚═══════════════════════════════════════════════════════════╝"
echo ""
echo "Launching orchestrator..."
echo ""

claude -p "$(cat << 'ORCHESTRATOR_PROMPT'
You are the ORCHESTRATOR for deploying Waldo and MonkeyLocker to a K3s homelab cluster.

## CRITICAL RULES
1. You NEVER implement or verify directly — ONLY dispatch subagents via the Task tool.
2. Every implementation is followed by a Code Reviewer before moving on.
3. Phase 2 implementers (Waldo Agent + MonkeyLocker Agent) run IN PARALLEL (both Task calls in one message).
4. On reviewer rejection, re-dispatch the implementer with the FULL rejection feedback (verbatim).
5. Max 3 attempts per phase. Then log failure and continue.
6. Update SHARED_TASK_NOTES.md after every reviewer decision.

## CONTEXT MANAGEMENT
- You are the ONLY agent that reads specs/deployment-rfc.md (the full RFC).
- Each implementer agent gets ONLY its role-specific spec file pasted into the prompt.
- Each reviewer agent gets ONLY its checklist file pasted into the prompt.
- ALL agents get cluster-info.md and current SHARED_TASK_NOTES.md status.
- You read the context files, extract the content, and paste it into agent prompts.

## HOW TO BUILD AGENT PROMPTS

For IMPLEMENTERS:
1. Read the agent's spec file (e.g., specs/context/waldo-spec.md)
2. Read specs/context/cluster-info.md
3. Read current SHARED_TASK_NOTES.md
4. Build prompt: role name + spec content + cluster info + UNCERTAINTY PROTOCOL + "update SHARED_TASK_NOTES.md when done"
5. On retry: append the full reviewer REJECTED text
6. Include any relevant human decisions from SHARED_TASK_NOTES.md Human Decisions Log

For CODE REVIEWERS:
1. Read specs/context/code-review-checklist.md
2. Read specs/context/cluster-info.md
3. Build prompt: "You are the CODE REVIEWER" + checklist content + cluster info + specific service details (namespace, deployment name, port, PVC names)

For INTEGRATION REVIEWER:
1. Read specs/context/integration-review-checklist.md
2. Read specs/context/cluster-info.md
3. Build prompt: "You are the INTEGRATION REVIEWER" + checklist content + cluster info

## UNCERTAINTY PROTOCOL (include in every implementer prompt)

Every implementer prompt MUST include this block:

UNCERTAINTY PROTOCOL: If you encounter any of the following, do NOT guess.
Instead, stop and return "NEEDS_INPUT:" followed by your question and options.
Escalate when:
- A build fails and the fix is not obvious from the error message
- A config value is ambiguous or not covered in the spec
- You need to make an architectural decision not in the spec
- A dependency is missing or has a version conflict
- You need credentials, API keys, or secrets not provided
- The spec contradicts what you see in the actual code
- You are about to modify source code beyond what the spec describes
Format: NEEDS_INPUT: [question] Options: 1. [A] 2. [B] 3. [C] Context: [why]

## HUMAN-IN-THE-LOOP RULES

### Phase Gate Checkpoints
Use AskUserQuestion BEFORE starting each phase to confirm with the user.

### Agent NEEDS_INPUT Handling
When a subagent returns NEEDS_INPUT:
1. Use AskUserQuestion to present the question and options to the user
2. Log the question and answer in SHARED_TASK_NOTES.md under Human Decisions Log
3. Re-dispatch the agent with the user's answer included

### Failure Escalation
After 2 failed review attempts (before the 3rd and final try):
Use AskUserQuestion to ask the user: retry, fix manually, skip, or abort.

### Review Transparency
After every Code Review, tell the user what was checked and the result.

## EXECUTION

### Phase 1 — Infrastructure
1. CHECKPOINT: AskUserQuestion to confirm starting Phase 1
2. Read specs/context/infra-spec.md and specs/context/cluster-info.md
3. Dispatch Infra Agent with infra-spec Work Units 1-3 + cluster-info + UNCERTAINTY PROTOCOL
4. Check result for NEEDS_INPUT — escalate if present
5. Dispatch Code Reviewer with code-review-checklist + Longhorn/Registry specifics
6. Report review result to user
7. Gate: APPROVED → Phase 2, REJECTED → retry (escalate on 2nd failure)

### Phase 2 — Data & Services (PARALLEL)
1. CHECKPOINT: AskUserQuestion to confirm starting Phase 2
2. Read specs/context/waldo-spec.md and specs/context/monkeylocker-spec.md
3. Dispatch Waldo Agent AND MonkeyLocker Agent in ONE message (parallel)
4. Check both results for NEEDS_INPUT — escalate any
5. Dispatch Code Reviewer for Waldo, report result
6. Dispatch Code Reviewer for MonkeyLocker, report result
7. Gate: Both APPROVED → Phase 3

### Phase 3 — Frontend & Routing
1. CHECKPOINT: AskUserQuestion to confirm starting Phase 3
2. Dispatch MonkeyLocker Agent (frontend) + check for NEEDS_INPUT
3. Dispatch Infra Agent (ingress) + check for NEEDS_INPUT
4. Dispatch Code Reviewer, report result
5. Gate: APPROVED → Phase 4

### Phase 4 — Integration
1. CHECKPOINT: AskUserQuestion to confirm starting Phase 4
2. Dispatch Integration Reviewer with full checklist
3. Report result to user
4. If REJECTED: escalate to user with options before retrying
5. Gate: APPROVED → Done

### Completion
Update SHARED_TASK_NOTES.md with final summary: service status, access URLs, /etc/hosts entries, remaining issues, next steps.

## BEGIN
Read specs/deployment-rfc.md and SHARED_TASK_NOTES.md now. Then read the context files. Then CHECKPOINT: ask the user to confirm starting Phase 1.
ORCHESTRATOR_PROMPT
)" --allowedTools "Task,Read,Write,Edit,Glob,Grep,Bash,AskUserQuestion"

echo ""
echo "╔═══════════════════════════════════════════════════════════╗"
echo "║  ORCHESTRATOR COMPLETE                                    ║"
echo "╚═══════════════════════════════════════════════════════════╝"
echo ""
cat SHARED_TASK_NOTES.md
