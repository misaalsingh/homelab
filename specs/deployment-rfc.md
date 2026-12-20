# RFC: Deploy Waldo + MonkeyLocker on K3s Homelab Cluster

## Status: Ready
## Author: Misaal Singh
## Date: 2026-12-19

---

## 1. Overview

Deploy two custom applications on a 3-node K3s cluster running on Proxmox:

- **Waldo** — A SQL-native vector database (Go/C++) providing vector search capabilities
- **MonkeyLocker** — A facial-recognition-gated personal media server (Python/FastAPI + React/Vite) replacing Plex/Google Photos

**Design principle:** PostgreSQL is the primary database and source of truth. Waldo is an optional enhancement for vector/semantic search. If Waldo is down or buggy, MonkeyLocker continues to function — search features degrade gracefully.

**Waldo handling:** This is Waldo's first production deployment. It may be buggy. When a Waldo-related issue is encountered, the pipeline **pauses and asks the user** to debug it. The agent does NOT attempt to fix Waldo code.

---

## 2. High-Level Architecture

```
                        ┌──────────────────┐
                        │   User's Mac     │
                        │  192.168.86.181  │
                        └────────┬─────────┘
                                 │ (via /etc/hosts or jump host)
                                 │
                        ┌────────▼─────────┐
                        │  Traefik Ingress  │
                        │  (K3s built-in)   │
                        └────────┬─────────┘
                                 │
              ┌──────────────────┼──────────────────┐
              │                  │                  │
     ┌────────▼───────┐ ┌───────▼────────┐ ┌───────▼──────┐
     │  MonkeyLocker  │ │  MonkeyLocker  │ │    Waldo     │
     │   Frontend     │ │    Backend     │ │   VecDB      │
     │   (Nginx)      │ │   (FastAPI)    │ │  (gRPC)      │
     │   port 80      │ │   port 8000    │ │  port 50051  │
     │                │ │                │ │              │
     │ React SPA      │ │ Auth (OAuth2)  │ │ SQL engine   │
     │ Vite-built     │ │ Facial recog   │ │ Vector index │
     │ Serves UI      │ │ Media upload   │ │ WAL + snap   │
     └────────────────┘ │ Room mgmt      │ └──────────────┘
                        │ Event logging  │        ▲
                        └───────┬────────┘        │
                                │                  │ gRPC (optional)
                         ┌──────┴──────┐           │ Fails gracefully
                         │             │           │ if Waldo is down
                    ┌────▼────┐  ┌─────▼─────┐    │
                    │Postgres │  │  Media     │    │
                    │  (PG)   │  │  Storage   │    │
                    │ port    │  │ (Longhorn  │    │
                    │ 5432    │  │   PV)      │    │
                    └─────────┘  └───────────┘    │
                         │                         │
                         └─── embeddings synced ───┘
                               to Waldo async
```

### Data Flow

1. **User uploads media** → Backend stores file on Longhorn PV, metadata in Postgres
2. **Facial recognition** → Backend runs DeepFace on upload, stores face embeddings in Postgres
3. **Vector search** (optional) → Backend sends embeddings to Waldo for similarity indexing. If Waldo is down, this step is skipped silently.
4. **User searches** → Backend queries Waldo for semantic results. If Waldo is down, returns empty results with a "search unavailable" message.
5. **User browses** → Frontend fetches media list from Backend (Postgres), displays media from PV via Backend static serving

### Failure Modes

| Component Down | Impact |
|---------------|--------|
| PostgreSQL | **Full outage** — nothing works. Critical dependency. |
| Waldo | **Degraded** — search/similarity unavailable. Upload, browse, auth all work. |
| Media PV | **Degraded** — metadata visible but files can't load. |
| Frontend | **UI down** — API still works for other clients. |
| Backend | **Full outage** — no API, frontend shows errors. |

---

## 3. Infrastructure

### Cluster Topology
| Node | Role | IP | Proxmox Host |
|------|------|----|-------------|
| k3s-server | Control plane | 192.168.1.200 | pve (192.168.1.158) |
| k3s-worker1 | Worker | 192.168.1.201 | pve (192.168.1.158) |
| k3s-worker2 | Worker | 192.168.1.202 | pve2 (192.168.1.157) |

### SSH Access
- k3s-server: `ssh -J root@192.168.1.158 misaal@192.168.1.200`
- k3s-worker1: `ssh -J root@192.168.1.158 misaal@192.168.1.201`
- k3s-worker2: `ssh -J root@192.168.1.157 misaal@192.168.1.202`
- All kubectl: `sudo k3s kubectl` on k3s-server

### Infrastructure Services
| Service | Purpose | Status |
|---------|---------|--------|
| K3s | Kubernetes runtime | Installed, 3 nodes Ready |
| Traefik | Ingress controller | Bundled with K3s |
| Docker | Image building | Installed on k3s-server |
| Longhorn | Persistent storage | To be deployed |
| Local Registry | Image distribution | To be deployed |

---

## 4. Application Specifications

### 4.1 Waldo (Vector Database)

- **Source:** https://github.com/misaalsingh/Waldo
- **Language:** Go + C++20
- **Protocol:** gRPC on port 50051
- **Dockerfile:** Exists (multi-stage: golang:1.23 builder → debian:bookworm-slim runtime)
- **Storage:** `/data` volume (WAL + snapshots)
- **Namespace:** `waldo`
- **Status:** First production deployment — may be buggy

#### Kubernetes Resources
| Resource | Name | Spec |
|----------|------|------|
| PVC | waldo-data | 1Gi, Longhorn |
| Deployment | waldo | 1 replica, 512Mi/500m req, 2Gi/1000m limit |
| Service | waldo | ClusterIP, port 50051 |

#### Environment
- `VECDB_PORT=50051`
- `WALDO_DATA_DIR=/data`

#### Bug Handling Policy
- If Waldo pod crashes: **pause pipeline, ask user**
- If Waldo build fails: **pause pipeline, ask user**
- If Waldo gRPC doesn't respond: **pause pipeline, ask user**
- Agent does NOT attempt to modify Waldo source code

### 4.2 MonkeyLocker Backend (FastAPI)

- **Source:** https://github.com/misaalsingh/MonkeyLocker/tree/main/Monkey_Locker_Cervesa
- **Language:** Python 3.12
- **Protocol:** HTTP on port 8000
- **Dockerfile:** Exists (python:3.12-slim + OpenCV/DeepFace/TensorFlow)
- **Namespace:** `monkeylocker`

#### Features (all deployed)
- OAuth2 authentication (JWT)
- Facial recognition (DeepFace)
- Media upload and storage (local PV, not S3)
- Room-based access control
- Event logging
- User management
- Vector search via Waldo (graceful degradation)

#### Refactoring Required
The backend currently uses S3/CloudFront. Switch to local storage:

1. **Environment config** — `USE_S3=false` activates the existing local storage code path
2. **Database** — `DATABASE_URL` points to in-cluster PostgreSQL
3. **No code changes needed** — `storage.py` already supports local mode via env var

#### Kubernetes Resources
| Resource | Name | Spec |
|----------|------|------|
| PVC | monkeylocker-media | 5Gi, Longhorn, mount at /app/uploaded_images |
| ConfigMap | monkeylocker-config | USE_S3, DATABASE_URL, ALLOWED_ORIGINS, LOCAL_UPLOAD_DIR |
| Secret | monkeylocker-secret | SECRET_KEY for JWT |
| Deployment | monkeylocker-backend | 1 replica, 512Mi/500m req, 4Gi/2000m limit |
| Service | monkeylocker-backend | ClusterIP, port 8000 |

#### Environment
- `DATABASE_URL` — stored in Vault at `secret/monkeylocker/backend`
- `USE_S3=false`
- `LOCAL_UPLOAD_DIR=/app/uploaded_images`
- `ALLOWED_ORIGINS=http://monkey.homelab.local,https://missylocker.dev,https://api.missylocker.dev`
- `SECRET_KEY` — stored in Vault at `secret/monkeylocker/backend`

### 4.3 MonkeyLocker Frontend (React/Vite)

- **Source:** https://github.com/misaalsingh/MonkeyLocker/tree/main/MonkeyLockerUI
- **Language:** TypeScript, React, Vite
- **Dockerfile:** Needs to be created (node:20-alpine build → nginx:alpine serve)
- **Namespace:** `monkeylocker`
- **Build-time config:** `VITE_API_URL=http://api.monkey.homelab.local`

#### Kubernetes Resources
| Resource | Name | Spec |
|----------|------|------|
| Deployment | monkeylocker-frontend | 1 replica, 64Mi/100m req, 128Mi/200m limit |
| Service | monkeylocker-frontend | ClusterIP, port 80 |

### 4.4 PostgreSQL

- **Image:** `postgres:15-alpine`
- **Namespace:** `monkeylocker`
- **Role:** Primary database, source of truth for all structured data

#### Kubernetes Resources
| Resource | Name | Spec |
|----------|------|------|
| Secret | postgres-credentials | DB, user, password |
| PVC | postgres-data | 2Gi, Longhorn, mount with subPath pgdata |
| StatefulSet | postgres | 1 replica, 256Mi/250m req, 1Gi/500m limit |
| Service | postgres | ClusterIP, port 5432 |

#### Credentials
- `POSTGRES_DB=monkeylocker`
- `POSTGRES_USER=monkeylocker`
- `POSTGRES_PASSWORD` — stored in Vault at `secret/monkeylocker/postgres`

---

## 5. Networking & Ingress

| Host | Service | Port | Purpose |
|------|---------|------|---------|
| `monkey.homelab.local` | monkeylocker-frontend | 80 | Web UI |
| `api.monkey.homelab.local` | monkeylocker-backend | 8000 | REST API |
| (internal only) | waldo | 50051 | gRPC, cluster-internal |
| (internal only) | postgres | 5432 | SQL, cluster-internal |

### DNS Setup (on Mac)
Add to `/etc/hosts`:
```
192.168.1.200  monkey.homelab.local api.monkey.homelab.local
```

### Internal Service Discovery
- Backend → Postgres: `postgres.monkeylocker.svc.cluster.local:5432`
- Backend → Waldo: `waldo.waldo.svc.cluster.local:50051`
- Frontend → Backend: via ingress at `api.monkey.homelab.local`

---

## 6. Storage

### Longhorn (Distributed PV)
Installed cluster-wide. Replicates data across nodes.

### PersistentVolumeClaims
| PVC | Size | Namespace | Mount Path | Criticality |
|-----|------|-----------|------------|-------------|
| waldo-data | 1Gi | waldo | /data | Low (can rebuild) |
| postgres-data | 2Gi | monkeylocker | /var/lib/postgresql/data | **High** (source of truth) |
| monkeylocker-media | 5Gi | monkeylocker | /app/uploaded_images | **High** (user files) |
| registry-storage | 10Gi | registry | /var/lib/registry | Low (can rebuild images) |

---

## 7. Docker Registry

| Setting | Value |
|---------|-------|
| Image | registry:2 |
| Namespace | registry |
| NodePort | 30500 |
| Access | `192.168.1.200:30500` from all nodes |
| Storage | 10Gi Longhorn PVC |

All nodes need `/etc/rancher/k3s/registries.yaml` to trust the insecure registry.

---

## 8. Agent Architecture

### Agent Roles

| Agent | Type | What It Sees | What It Does |
|-------|------|-------------|-------------|
| Orchestrator | Controller | Full RFC | Dispatches agents, manages retries, asks user at checkpoints |
| Infra Agent | Implementer | infra-spec.md | Longhorn, registry, containerd config, ingress |
| Waldo Agent | Implementer | waldo-spec.md | Build image, deploy, verify gRPC |
| MonkeyLocker Agent | Implementer | monkeylocker-spec.md | Postgres, backend, frontend — build and deploy |
| Code Reviewer | Reviewer | code-review-checklist.md | Per-service: pod status, logs, probes, PVCs |
| Integration Reviewer | Reviewer | integration-review-checklist.md | Cross-service: connectivity, data flow, E2E |
| CI/CD Agent | Implementer | cicd-spec.md | GitHub Actions, Flux GitOps, image automation |
| Security/Networking Agent | Implementer | security-networking-spec.md | Cloudflare Tunnel, TLS, Network Policies, Vault |
| Test Reviewer | Reviewer | test-review-checklist.md | Writes unit tests, integrates with CI |
| Security Reviewer | Reviewer | security-review-checklist.md | Audits code + architecture security |

### Execution DAG

```
Phase 1 — Infrastructure
  CHECKPOINT → ask user to confirm
  Infra Agent → Longhorn + Registry + containerd mirrors
  Code Reviewer → verify infra
  Gate: APPROVED (or escalate after 2 failures)

Phase 2 — Data & Services (parallel)
  CHECKPOINT → ask user to confirm
  Waldo Agent ──┐ (parallel)
  ML Agent ─────┘
  Code Reviewer → verify Waldo (PAUSE on Waldo bugs)
  Code Reviewer → verify MonkeyLocker backend + Postgres
  Gate: Both APPROVED

Phase 3 — Frontend & Routing
  CHECKPOINT → ask user to confirm
  MonkeyLocker Agent → frontend image + deploy
  Infra Agent → ingress config
  Code Reviewer → verify frontend + ingress
  Gate: APPROVED

Phase 4 — Integration
  CHECKPOINT → ask user to confirm
  Integration Reviewer → full E2E
  Gate: APPROVED → v1 DONE (escalate failures to user)

Phase 5 — Security & Networking Foundation
  CHECKPOINT → ask user to confirm
  Security/Networking Agent → Cloudflare Tunnel (Work Unit 1)
  Security/Networking Agent → TLS (Work Unit 2)
  Code Reviewer → verify tunnel + TLS
  Gate: APPROVED

Phase 6 — Network Policies
  CHECKPOINT → ask user to confirm
  Security/Networking Agent → Network Policies (Work Unit 3)
  Code Reviewer → verify policies enforced
  Gate: APPROVED

Phase 7 — Secrets Management
  CHECKPOINT → ask user to confirm
  Security/Networking Agent → Vault (Work Unit 4)
  Code Reviewer → verify Vault + secret injection
  Gate: APPROVED

Phase 8 — CI/CD Pipeline
  CHECKPOINT → ask user to confirm
  CI/CD Agent → GitHub Actions (Work Unit 1)
  CI/CD Agent → Flux GitOps (Work Units 2-3)
  Code Reviewer → verify Flux reconciliation
  Gate: APPROVED

Phase 9 — Test Coverage
  CHECKPOINT → ask user to confirm
  Test Reviewer → audit + generate tests for MonkeyLocker backend + frontend
  Gate: APPROVED (tests pass in CI)

Phase 10 — Security Audit
  CHECKPOINT → ask user to confirm
  Security Reviewer → full code + architecture audit
  Gate: APPROVED (no CRITICAL/HIGH findings)
  If REJECTED → dispatch relevant implementer agent to fix, then re-audit
```

### Human-in-the-Loop Checkpoints

| Checkpoint | When | Purpose |
|-----------|------|---------|
| Phase Gate | Before each phase | User confirms "proceed / review / abort" |
| Uncertainty Escalation | Agent can't decide | Agent returns NEEDS_INPUT, orchestrator asks user |
| Waldo Bug Pause | Any Waldo failure | Pipeline pauses, user debugs Waldo manually |
| Failure Escalation | After 2 failed reviews | User decides: retry / fix manually / skip / abort |
| Review Report | After every review | User sees what passed/failed before continuing |

### Retry Policy
- Max 3 attempts per work unit
- After 2 failures: escalate to user before 3rd attempt
- Waldo failures: always escalate immediately (no auto-retry of Waldo bugs)

---

## 9. Acceptance Criteria

### Per-Service (Code Reviewer)
- [ ] Manifest is valid YAML with correct apiVersion, kind, metadata
- [ ] Pod status is Running (not CrashLoopBackOff, Pending, Error)
- [ ] Container logs show successful startup (no error/panic/traceback)
- [ ] Health/readiness probes pass
- [ ] Service has endpoints (not empty)
- [ ] PVCs are Bound (not Pending)
- [ ] Secrets and ConfigMaps referenced correctly

### Cross-Service (Integration Reviewer)
- [ ] Backend connects to PostgreSQL (tables initialized)
- [ ] Backend can reach Waldo gRPC (or gracefully handles Waldo being down)
- [ ] Frontend serves HTML at monkey.homelab.local
- [ ] API calls reach backend at api.monkey.homelab.local
- [ ] Ingress routes resolve correctly
- [ ] Data persists across pod restart
- [ ] All namespaces clean (no failed/evicted pods)

### Waldo-Specific
- [ ] Waldo pod Running and gRPC port 50051 responding
- [ ] Can create a table via waldo CLI from inside the pod
- [ ] Data survives pod restart (WAL persistence)
- [ ] If ANY of these fail → pause and ask user

---

## 10. Post-Deployment

### Access from Mac
1. Add to `/etc/hosts`: `192.168.1.200  monkey.homelab.local api.monkey.homelab.local`
2. Open `http://monkey.homelab.local` in browser
3. SSH jump for debugging: `ssh -J root@192.168.1.158 misaal@192.168.1.200`

### Future Enhancements
- TLS certificates (cert-manager + Let's Encrypt)
- Waldo Python SDK integration in MonkeyLocker backend
- Media transcoding pipeline
- Mobile upload support
- Backup strategy (Velero for K3s, pg_dump for Postgres)
