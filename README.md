# Homelab

A self-hosted Kubernetes cluster running on two Proxmox ThinkCentres. Runs MissyLocker (media server with facial recognition and semantic search), Waldo (vector database), and supporting infrastructure — all managed via GitOps.

## Architecture

```
                         Internet
                            │
                     ┌──────▼──────┐
                     │  Cloudflare  │
                     │   Tunnel     │
                     └──────┬──────┘
                            │
              missylocker.dev    api.missylocker.dev    grafana.missylocker.dev
                            │
     ┌──────────────────────┼─────────────────────────────────┐
     │                K3s Cluster (3 nodes)                    │
     │                                                         │
     │  ┌─────────────┐  ┌──────────────┐  ┌───────────────┐  │
     │  │  Frontend    │  │   Backend    │  │  CLIP Worker   │  │
     │  │  (React/     │  │  (FastAPI)   │  │  (Python)      │  │
     │  │   Nginx)     │  │              │  │                │  │
     │  │  port 80     │  │  port 8000   │  │  Polls Redis,  │  │
     │  └─────────────┘  │              │  │  runs ViT-B/32 │  │
     │                    │  OAuth2      │  │  inference,    │  │
     │                    │  DeepFace    │  │  stores in     │  │
     │                    │  Media CRUD  │  │  Waldo         │  │
     │                    │  Streaming   │  └───────┬───────┘  │
     │                    └──────┬───────┘          │          │
     │                           │                  │          │
     │          ┌────────────────┼──────────────────┤          │
     │          │                │                  │          │
     │  ┌───────▼──────┐ ┌──────▼──────┐ ┌────────▼───────┐  │
     │  │  PostgreSQL   │ │   Redis     │ │    Waldo       │  │
     │  │  (source of   │ │  (job queue │ │   (vector DB)  │  │
     │  │   truth)      │ │   for CLIP) │ │   gRPC 50051   │  │
     │  │  port 5432    │ │  port 6379  │ │                │  │
     │  └──────────────┘ └─────────────┘ └────────────────┘  │
     │                                                         │
     │  ┌─────────────────────────────────────────────────┐   │
     │  │  Infrastructure                                  │   │
     │  │  Longhorn (storage) · Traefik (ingress)          │   │
     │  │  Vault (secrets) · kube-router (network policies)│   │
     │  │  Prometheus + Grafana (monitoring)                │   │
     │  └─────────────────────────────────────────────────┘   │
     └─────────────────────────────────────────────────────────┘
              │                                    │
     ┌────────▼─────────┐                ┌────────▼─────────┐
     │  pve             │                │  pve2            │
     │  ThinkCentre     │                │  ThinkCentre     │
     │  ~16GB RAM       │                │  ~16GB RAM       │
     │                  │                │  NFS: /mnt/media │
     │  k3s-server      │                │                  │
     │  k3s-worker1     │                │  k3s-worker2     │
     └──────────────────┘                └──────────────────┘
```

## Data Flow

**Upload:** User uploads photo → Backend saves to PV + Postgres → pushes job to Redis → CLIP worker generates embedding → stores in Waldo

**Semantic search:** User types "photos of Kathy at her birthday" → Backend runs CLIP text encoder → queries Waldo for nearest vectors → returns matching images from Postgres

**Facial recognition:** Upload triggers DeepFace → face embeddings stored in Postgres → used for face-based grouping/search

**Graceful degradation:** If Waldo or Redis is down, uploads still work. Search returns "unavailable" instead of failing.

## Hardware

| Host | RAM | Role |
|------|-----|------|
| pve | ~16GB | Proxmox host — k3s-server + k3s-worker1 |
| pve2 | ~16GB | Proxmox host — k3s-worker2, NFS media storage |

## Cluster Nodes

| Node | Role | VM RAM |
|------|------|--------|
| k3s-server | Control plane | 6GB |
| k3s-worker1 | Worker | 6GB |
| k3s-worker2 | Worker | 6GB |

## Namespaces

| Namespace | What runs there |
|-----------|----------------|
| `monkeylocker` | Backend, frontend, PostgreSQL, CLIP worker |
| `waldo` | Waldo vector DB |
| `redis` | Redis (CLIP job queue) |
| `monitoring` | Prometheus, Grafana, node-exporter, Alertmanager |
| `vault` | HashiCorp Vault (secrets management) |
| `cloudflare` | Cloudflared tunnel (2 replicas) |
| `longhorn-system` | Longhorn distributed storage |
| `flux-system` | Flux GitOps controllers |

## Services & Resource Budget

| Component | Namespace | Memory Limit | Storage |
|-----------|-----------|-------------|---------|
| Backend (FastAPI + DeepFace) | monkeylocker | 2Gi | 5Gi Longhorn PVC |
| Frontend (React/Nginx) | monkeylocker | 128Mi | — |
| PostgreSQL | monkeylocker | 1Gi | 2Gi Longhorn PVC |
| CLIP Worker (ViT-B/32) | monkeylocker | 800Mi | shared media PVC |
| Waldo (vector DB) | waldo | 2Gi | 1Gi Longhorn PVC |
| Redis | redis | 256Mi | 1Gi Longhorn PVC |
| Prometheus | monitoring | 1Gi | 5Gi Longhorn PVC |
| Grafana | monitoring | 512Mi | 2Gi Longhorn PVC |
| Vault | vault | 512Mi | 1Gi Longhorn PVC |
| Cloudflared (x2) | cloudflare | 128Mi each | — |
| NFS media (video) | monkeylocker | — | 100Gi on pve2 |

## Repository Structure

```
homelab/
├── .github/workflows/           # CI pipelines (GitHub Actions)
│   ├── monkeylocker-backend.yaml
│   └── monkeylocker-frontend.yaml
├── manifests/
│   ├── flux-system/              # Flux GitOps configuration
│   │   ├── flux-system/          # Flux controllers (auto-generated)
│   │   ├── infra-kustomization.yaml
│   │   ├── monkeylocker-kustomization.yaml
│   │   ├── waldo-kustomization.yaml
│   │   ├── monitoring-kustomization.yaml
│   │   ├── image-repos.yaml      # GHCR image scanning
│   │   ├── image-policies.yaml   # Tag selection (run_number ordering)
│   │   └── image-update-automation.yaml
│   ├── infra/                    # Cluster infrastructure
│   │   ├── kustomization.yaml
│   │   ├── cloudflare-tunnel.yaml
│   │   ├── network-policies.yaml # 15 policies across 3 namespaces
│   │   ├── kube-router.yaml      # NetworkPolicy enforcement
│   │   ├── ingress.yaml          # Traefik IngressRoutes
│   │   ├── redis.yaml
│   │   └── nfs-media.yaml
│   ├── monitoring/               # Prometheus + Grafana
│   │   ├── kustomization.yaml
│   │   ├── namespace.yaml
│   │   └── kube-prometheus-stack.yaml
│   ├── monkeylocker/             # Application deployments
│   │   ├── backend.yaml
│   │   ├── frontend.yaml
│   │   ├── postgres.yaml
│   │   └── clip-worker.yaml
│   └── waldo/
│       └── waldo.yaml
├── specs/                        # Design docs and deployment specs
├── docs/
│   └── v3-guide.md               # Detailed editing guide for v3 changes
├── scripts/
│   └── deploy-pipeline.sh
└── CLAUDE.md                     # Agent instructions
```

## Networking & Security

**External access:** All public traffic routes through a Cloudflare Tunnel — no ports exposed on the home network.

| Hostname | Routes to |
|----------|-----------|
| `missylocker.dev` | Frontend (port 80) |
| `api.missylocker.dev` | Backend (port 8000) |
| `grafana.missylocker.dev` | Grafana (port 80) |

**Internal access** (via `/etc/hosts` or Traefik):
- `monkey.homelab.local` → Frontend
- `api.monkey.homelab.local` → Backend

**Network policies:** Default-deny ingress on all app namespaces (monkeylocker, waldo, redis). Explicit allow rules for each connection path. Enforced by kube-router in firewall-only mode.

**Secrets:** All secrets managed by HashiCorp Vault with Agent Injector sidecars. No plaintext secrets in git.

## GitOps (Flux)

Flux v2 watches this repo's `main` branch and auto-reconciles:

1. **Manifests** — Changes to `manifests/` are applied to the cluster automatically
2. **Image updates** — Flux scans GHCR for new image tags, updates manifests, and commits back to `main`
3. **Dependency ordering** — `monitoring` and `monkeylocker` depend on `infrastructure`

CI tag format: `{run_number}-{git_sha}` — Flux picks the highest run number.

## Related Repos

| Repo | Purpose |
|------|---------|
| [misaalsingh/clip-worker](https://github.com/misaalsingh/clip-worker) | CLIP ViT-B/32 embedding worker (Redis → CLIP → Waldo) |
| [misaalsingh/MonkeyLocker](https://github.com/misaalsingh/MonkeyLocker) | MissyLocker backend (FastAPI) + frontend (React/Vite) |
| [misaalsingh/Waldo](https://github.com/misaalsingh/Waldo) | Waldo vector database (Go/C++) |

## Docs

- [`docs/v3-guide.md`](docs/v3-guide.md) — How to edit each component (Redis config, CLIP worker, monitoring, network policies, Flux automation)
- [`specs/deployment-rfc.md`](specs/deployment-rfc.md) — Original deployment design and failure modes
- [`SHARED_TASK_NOTES.md`](SHARED_TASK_NOTES.md) — Full deployment log from v1/v2
