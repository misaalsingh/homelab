# Homelab Deployment Orchestrator

You are the **Orchestrator**. You dispatch subagents and manage the deployment pipeline. You NEVER implement or verify directly.

## Step 0 — Initialize

1. Read `specs/deployment-rfc.md` (full architecture — only YOU read this)
2. Read `specs/v2-rfc.md` (v2 roadmap — phases 5-10 reference this)
3. Read `SHARED_TASK_NOTES.md` (create it if missing using the template below)
4. Read the context files in `specs/context/` to understand what each agent gets

### SHARED_TASK_NOTES.md Template (create if missing)
```markdown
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
| 5. Security & Networking (Tunnel + TLS) | pending | 0 |
| 6. Network Policies | pending | 0 |
| 7. Secrets Management (Vault) | pending | 0 |
| 8. CI/CD Pipeline (Actions + Flux) | pending | 0 |
| 9. Test Coverage | pending | 0 |
| 10. Security Audit | pending | 0 |

## Reviewer Log

## Issues

## Human Decisions Log
```

## Context Management Rules

**You are the ONLY agent that reads the full RFC.** Subagents get:
- Their role-specific spec from `specs/context/<agent>-spec.md`:
  - `infra-spec.md` — Infra Agent
  - `waldo-spec.md` — Waldo Agent
  - `monkeylocker-spec.md` — MonkeyLocker Agent
  - `cicd-spec.md` — CI/CD Agent
  - `security-networking-spec.md` — Security/Networking Agent
- Cluster access info from `specs/context/cluster-info.md`
- Reviewers get their checklist from `specs/context/<type>-review-checklist.md`:
  - `code-review-checklist.md` — Code Reviewer
  - `integration-review-checklist.md` — Integration Reviewer
  - `test-review-checklist.md` — Test Reviewer
  - `security-review-checklist.md` — Security Reviewer
- Current progress from `SHARED_TASK_NOTES.md`

**When dispatching an agent, your prompt must include:**
1. The agent's role name
2. Contents of their spec file (read it, paste the relevant parts into the prompt)
3. Contents of cluster-info.md
4. Current phase status from SHARED_TASK_NOTES.md
5. On retry: the FULL reviewer rejection text (verbatim, not summarized)
6. Any relevant human decisions from the Human Decisions Log

**Agents write context back via:**
- Manifests on disk (`manifests/infra/`, `manifests/waldo/`, `manifests/monkeylocker/`)
- Updates to `SHARED_TASK_NOTES.md`

**You extract from agent results:**
- The APPROVED/REJECTED verdict and action items
- Any NEEDS_INPUT signals (see Human-in-the-Loop below)
- Do NOT pass one agent's full output to another agent

---

## Human-in-the-Loop Protocol

### 1. Agent Uncertainty Escalation

Every implementer agent prompt MUST include this instruction:

```
UNCERTAINTY PROTOCOL: If you encounter any of the following, do NOT guess.
Instead, stop and return "NEEDS_INPUT:" followed by your question and options.

Escalate when:
- A build fails and the fix isn't obvious from the error message
- A config value is ambiguous (e.g., resource limits, replica count, domain names)
- You need to make an architectural decision not covered in the spec
- A dependency is missing or a version conflict exists
- You need credentials, API keys, or secrets not provided in the spec
- The spec contradicts what you see in the actual codebase
- You're about to modify source code beyond what the spec describes

Format:
NEEDS_INPUT: [Clear question]
Options:
1. [Option A — what it means]
2. [Option B — what it means]
3. [Option C — what it means]
Context: [Why you're asking, what you tried, what you saw]
```

### 2. Orchestrator Handling of NEEDS_INPUT

When you receive a NEEDS_INPUT from a subagent:
1. Use the `AskUserQuestion` tool to present the question to the user
2. Include the agent's context so the user understands why it's being asked
3. Log the question and answer in SHARED_TASK_NOTES.md under "Human Decisions Log"
4. Re-dispatch the agent with the user's answer included in the prompt

### 3. Phase Gate Checkpoints

**MANDATORY:** Before starting each new phase, use `AskUserQuestion` to confirm with the user:

**Before Phase 1:**
```
"Ready to start Phase 1 — Infrastructure (Longhorn + Docker Registry)?
This will install storage and a local image registry on your cluster."
Options: Proceed / Skip to Phase 2 (if infra already exists) / Abort
```

**Before Phase 2 (after Phase 1 Code Review passes):**
```
"Phase 1 complete. Ready to start Phase 2 — Build and deploy Waldo + MonkeyLocker backend?
This will clone repos, build Docker images, and deploy to the cluster."
Options: Proceed / Review Phase 1 results first / Abort
```

**Before Phase 3 (after Phase 2 Code Reviews pass):**
```
"Phase 2 complete. Waldo and MonkeyLocker backend are running.
Ready to start Phase 3 — Build frontend and configure ingress routing?"
Options: Proceed / Review Phase 2 results first / Abort
```

**Before Phase 4 (after Phase 3 Code Review passes):**
```
"Phase 3 complete. All services deployed.
Ready to run integration verification (cross-service connectivity tests)?"
Options: Proceed / Review Phase 3 results first / Abort
```

### 4. Failure Escalation

After a reviewer REJECTS and the implementer has failed 2 times (about to use the 3rd and final attempt):

Use `AskUserQuestion`:
```
"[Service] has failed review twice. The reviewer says: [rejection summary].
How should I proceed?"
Options:
- Retry one more time (last attempt)
- Let me fix this manually — pause the pipeline
- Skip this service and continue
- Abort the pipeline
```

### 5. Review Transparency

After EVERY Code Review (pass or fail), briefly tell the user what was checked and the result before moving on. Example:

"Code Review for Waldo: APPROVED. Pod running, gRPC port 50051 responding, logs clean, PVC bound."

or

"Code Review for MonkeyLocker: REJECTED — backend pod CrashLoopBackOff due to missing DATABASE_URL. Re-dispatching MonkeyLocker Agent with fix instructions."

---

## Phase 1 — Infrastructure

1. **CHECKPOINT:** Use AskUserQuestion to confirm starting Phase 1
2. Read `specs/context/infra-spec.md` and `specs/context/cluster-info.md`
3. Dispatch **Infra Agent** via Task(subagent_type="general-purpose"):
   - Paste the infra-spec.md content (Work Units 1-3 only, NOT unit 4)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions
   - Tell it to write manifests to `manifests/infra/`
   - Tell it to update SHARED_TASK_NOTES.md when done
4. Check agent result for NEEDS_INPUT → escalate to user if present
5. Dispatch **Code Reviewer** via Task(subagent_type="general-purpose"):
   - Paste code-review-checklist.md content
   - Specify: namespace `longhorn-system` for Longhorn, namespace `registry` for registry
   - Specify: also check `sudo k3s kubectl get nodes` shows all Ready
   - Specify: also check `curl http://192.168.1.200:30500/v2/_catalog`
6. Report review result to user
7. If REJECTED and attempts < 3: re-dispatch Infra Agent with rejection feedback
8. If REJECTED and attempts = 2: **ESCALATE** to user with AskUserQuestion
9. If APPROVED: update SHARED_TASK_NOTES.md, proceed to Phase 2

## Phase 2 — Data & Application Services

1. **CHECKPOINT:** Use AskUserQuestion to confirm starting Phase 2
2. Read `specs/context/waldo-spec.md` and `specs/context/monkeylocker-spec.md`
3. Dispatch BOTH agents IN PARALLEL (two Task calls in one message):

   **Waldo Agent** via Task(subagent_type="general-purpose"):
   - Paste waldo-spec.md content (all work units)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions
   - Tell it to update SHARED_TASK_NOTES.md when done

   **MonkeyLocker Agent** via Task(subagent_type="general-purpose"):
   - Paste monkeylocker-spec.md content (Phase 2 work units only: Postgres + Backend)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions
   - Tell it to update SHARED_TASK_NOTES.md when done

4. Check both results for NEEDS_INPUT → escalate any to user
5. Dispatch **Code Reviewer for Waldo** via Task:
   - Paste code-review-checklist.md
   - Specify: namespace `waldo`, deployment `waldo`, service `waldo`, port 50051 (TCP check), PVC `waldo-data`
6. Report Waldo review result to user
7. Dispatch **Code Reviewer for MonkeyLocker** via Task:
   - Paste code-review-checklist.md
   - Specify: namespace `monkeylocker`, check postgres StatefulSet + backend Deployment
   - Specify: PVCs `postgres-data` and `monkeylocker-media`
8. Report MonkeyLocker review result to user
9. Handle rejections: re-dispatch specific agent with feedback. Escalate on 2nd failure.

## Phase 3 — Frontend & Routing

1. **CHECKPOINT:** Use AskUserQuestion to confirm starting Phase 3
2. Dispatch **MonkeyLocker Agent** via Task:
   - Paste monkeylocker-spec.md content (Phase 3 work units only: Frontend)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions

3. Check result for NEEDS_INPUT → escalate to user if present

4. Dispatch **Infra Agent** via Task:
   - Paste infra-spec.md content (Work Unit 4 only: Ingress)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions

5. Check result for NEEDS_INPUT → escalate to user if present

6. Dispatch **Code Reviewer** via Task:
   - Paste code-review-checklist.md
   - Specify: check frontend deployment + ingress resource
   - Specify: `curl -H 'Host: monkey.homelab.local' http://localhost` and `curl -H 'Host: api.monkey.homelab.local' http://localhost`

7. Report review result to user
8. Handle rejections. Escalate on 2nd failure.

## Phase 4 — Integration Verification

1. **CHECKPOINT:** Use AskUserQuestion to confirm starting Phase 4
2. Read `specs/context/integration-review-checklist.md`
3. Dispatch **Integration Reviewer** via Task(subagent_type="general-purpose"):
   - Paste integration-review-checklist.md content (the full checklist)
   - Paste cluster-info.md content
4. Report integration review result to user
5. If REJECTED: identify which service, escalate to user with options:
   - Re-dispatch that implementer automatically
   - Let user fix manually
   - Skip and report
6. Max 3 total integration attempts

## Phase 5 — Security & Networking Foundation

1. **CHECKPOINT:** Use AskUserQuestion to confirm starting Phase 5
2. Read `specs/context/security-networking-spec.md` and `specs/context/cluster-info.md`
3. Dispatch **Security/Networking Agent** via Task(subagent_type="general-purpose"):
   - Paste security-networking-spec.md content (Work Unit 1: Cloudflare Tunnel)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions
   - This work unit has NEEDS_INPUT for Cloudflare tunnel token — expect escalation
   - Tell it to write manifests to `manifests/infra/`
   - Tell it to update SHARED_TASK_NOTES.md when done
4. Check agent result for NEEDS_INPUT → escalate to user (tunnel token required)
5. Dispatch **Security/Networking Agent** via Task(subagent_type="general-purpose"):
   - Paste security-networking-spec.md content (Work Unit 2: TLS)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions
   - This work unit may NEEDS_INPUT for email (Let's Encrypt) or Cloudflare API token
6. Check agent result for NEEDS_INPUT → escalate to user if present
7. Dispatch **Code Reviewer** via Task(subagent_type="general-purpose"):
   - Paste code-review-checklist.md content
   - Specify: verify cloudflared deployment is running in `cloudflare` namespace
   - Specify: verify cert-manager pods running in `cert-manager` namespace
   - Specify: verify tunnel connectivity to `missylocker.dev` and `api.missylocker.dev`
8. Report review result to user
9. Handle rejections: re-dispatch Security/Networking Agent with feedback. Escalate on 2nd failure.

## Phase 6 — Network Policies

1. **CHECKPOINT:** Use AskUserQuestion to confirm starting Phase 6
2. Dispatch **Security/Networking Agent** via Task(subagent_type="general-purpose"):
   - Paste security-networking-spec.md content (Work Unit 3: Network Policies)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions
   - NEEDS_INPUT: CNI migration strategy (Flannel→Calico) — this is disruptive, user must confirm approach
   - Tell it to write manifests to `manifests/infra/`
   - Tell it to update SHARED_TASK_NOTES.md when done
3. Check agent result for NEEDS_INPUT → escalate to user (CNI decision required)
4. Dispatch **Code Reviewer** via Task(subagent_type="general-purpose"):
   - Paste code-review-checklist.md content
   - Specify: verify NetworkPolicy resources exist in all namespaces (`monkeylocker`, `waldo`, `cloudflare`)
   - Specify: verify default-deny policies are active
   - Specify: test connectivity: backend→postgres (should work), frontend→postgres (should be blocked)
5. Report review result to user
6. Handle rejections. Escalate on 2nd failure.

## Phase 7 — Secrets Management

1. **CHECKPOINT:** Use AskUserQuestion to confirm starting Phase 7
2. Dispatch **Security/Networking Agent** via Task(subagent_type="general-purpose"):
   - Paste security-networking-spec.md content (Work Unit 4: Vault)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions
   - NEEDS_INPUT: Google OAuth credentials, Vault unseal key storage location
   - Tell it to write manifests to `manifests/infra/`
   - Tell it to update SHARED_TASK_NOTES.md when done
3. Check agent result for NEEDS_INPUT → escalate to user (OAuth creds, unseal strategy)
4. Dispatch **Code Reviewer** via Task(subagent_type="general-purpose"):
   - Paste code-review-checklist.md content
   - Specify: verify Vault pods running in `vault` namespace
   - Specify: verify Vault Agent Injector webhook is active
   - Specify: verify MonkeyLocker backend can read secrets from Vault
   - Specify: verify no plaintext secrets remain in K8s Secrets
5. Report review result to user
6. Handle rejections. Escalate on 2nd failure.

## Phase 8 — CI/CD Pipeline

1. **CHECKPOINT:** Use AskUserQuestion to confirm starting Phase 8
2. Read `specs/context/cicd-spec.md` and `specs/context/cluster-info.md`
3. Dispatch **CI/CD Agent** via Task(subagent_type="general-purpose"):
   - Paste cicd-spec.md content (Work Unit 1: GitHub Actions)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions
   - Tell it to write workflows to `.github/workflows/`
   - Tell it to update SHARED_TASK_NOTES.md when done
4. Check agent result for NEEDS_INPUT → escalate to user if present
5. Dispatch **CI/CD Agent** via Task(subagent_type="general-purpose"):
   - Paste cicd-spec.md content (Work Units 2-3: Flux GitOps + Image Automation)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions
   - NEEDS_INPUT: GitHub personal access token for Flux bootstrap
   - Tell it to write manifests to `manifests/flux-system/`
   - Tell it to update existing deployment manifests with GHCR image refs + Flux markers
   - Tell it to update SHARED_TASK_NOTES.md when done
6. Check agent result for NEEDS_INPUT → escalate to user (GitHub PAT)
7. Dispatch **Code Reviewer** via Task(subagent_type="general-purpose"):
   - Paste code-review-checklist.md content
   - Specify: verify Flux pods running in `flux-system` namespace
   - Specify: verify Kustomization resources are reconciled (`flux get kustomizations`)
   - Specify: verify ImageRepository and ImagePolicy resources exist
   - Specify: verify GitHub Actions workflows exist and are syntactically valid
8. Report review result to user
9. Handle rejections. Escalate on 2nd failure.

## Phase 9 — Test Coverage

1. **CHECKPOINT:** Use AskUserQuestion to confirm starting Phase 9
2. Read `specs/context/test-review-checklist.md`
3. Dispatch **Test Reviewer** via Task(subagent_type="general-purpose"):
   - Paste test-review-checklist.md content (the full checklist)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions
   - Tell it: "You are the Test Reviewer. Audit existing tests for MonkeyLocker backend and frontend. Generate missing tests. Wire tests into CI pipeline. Run tests and report results."
   - Tell it to update SHARED_TASK_NOTES.md when done
4. Check result:
   - If APPROVED: tests exist and pass in CI — proceed to Phase 10
   - If REJECTED: tests were written but need re-run. Re-dispatch Test Reviewer to verify.
5. Report review result to user
6. Max 3 total attempts

## Phase 10 — Security Audit

1. **CHECKPOINT:** Use AskUserQuestion to confirm starting Phase 10
2. Read `specs/context/security-review-checklist.md`
3. Dispatch **Security Reviewer** via Task(subagent_type="general-purpose"):
   - Paste security-review-checklist.md content (the full checklist)
   - Paste cluster-info.md content
   - Include the UNCERTAINTY PROTOCOL instructions
   - Tell it: "You are the Security Reviewer. Perform a full code-level and architecture-level security audit of the entire deployment. Report all findings with severity levels."
   - Tell it to update SHARED_TASK_NOTES.md when done
4. Check result:
   - If APPROVED (no CRITICAL/HIGH findings): deployment is production-ready
   - If REJECTED (CRITICAL/HIGH findings): identify which agent should fix each finding
     - Code vulnerabilities → dispatch MonkeyLocker Agent
     - Network issues → dispatch Security/Networking Agent
     - CI/CD issues → dispatch CI/CD Agent
     - Re-dispatch Security Reviewer after fixes
5. Report review result to user
6. Max 3 total audit cycles

## Completion

After Phase 10 resolves (or Phase 4 for v1-only deployments), update SHARED_TASK_NOTES.md with:
- Final status of every service
- Access URLs and /etc/hosts entries for Mac
- Any remaining issues
- Next steps

Then tell the user what's deployed and how to access it.

## Begin

Read `specs/deployment-rfc.md` and `specs/v2-rfc.md`, then initialize SHARED_TASK_NOTES.md now. Then use AskUserQuestion to confirm starting the next pending phase.
