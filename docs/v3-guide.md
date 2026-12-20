# v3 Guide — Semantic Search, Monitoring, Streaming Infrastructure

This documents everything added/changed in v3 and how to modify it yourself.

---

## What Changed (Overview)

| Area | What | File(s) |
|------|------|---------|
| Memory tuning | Backend limit 4Gi → 2Gi | `manifests/monkeylocker/backend.yaml` |
| Registry removal | Local Docker registry removed from kustomization | `manifests/infra/kustomization.yaml` |
| GHCR migration | Frontend now pulls from GHCR instead of local registry | `manifests/monkeylocker/frontend.yaml` |
| CI tag format | Backend + frontend tags now `{run_number}-{sha}` for Flux ordering | `.github/workflows/monkeylocker-*.yaml` |
| NFS storage | PV/PVC for video/media on pve2 | `manifests/infra/nfs-media.yaml` |
| Redis | Job queue for CLIP embedding pipeline | `manifests/infra/redis.yaml` |
| Monitoring | Prometheus + Grafana via Helm | `manifests/monitoring/` |
| CLIP worker | Embedding service (CLIP ViT-B/32 → Waldo) | [misaalsingh/clip-worker](https://github.com/misaalsingh/clip-worker), `manifests/monkeylocker/clip-worker.yaml` |
| Network policies | Redis, clip-worker, and cross-namespace rules | `manifests/infra/network-policies.yaml` |
| Flux automation | Image repo/policy for clip-worker, monitoring kustomization | `manifests/flux-system/` |
| Cloudflare tunnel | Added `grafana.missylocker.dev` route | `manifests/infra/cloudflare-tunnel.yaml` |

---

## Directory Structure After v3

```
homelab/
├── manifests/
│   ├── flux-system/
│   │   ├── image-policies.yaml           # MODIFIED — added clip-worker
│   │   ├── image-repos.yaml              # MODIFIED — added clip-worker
│   │   ├── image-update-automation.yaml
│   │   ├── infra-kustomization.yaml
│   │   ├── monitoring-kustomization.yaml  # NEW
│   │   ├── monkeylocker-kustomization.yaml
│   │   └── waldo-kustomization.yaml
│   ├── infra/
│   │   ├── cloudflare-tunnel.yaml        # MODIFIED — grafana route
│   │   ├── kustomization.yaml            # MODIFIED — removed registry, added nfs + redis
│   │   ├── network-policies.yaml         # MODIFIED — redis + clip-worker rules
│   │   ├── nfs-media.yaml                # NEW
│   │   ├── redis.yaml                    # NEW
│   │   └── ... (unchanged: ingress, kube-router, etc.)
│   ├── monitoring/                        # NEW — entire directory
│   │   ├── kustomization.yaml
│   │   ├── namespace.yaml
│   │   └── kube-prometheus-stack.yaml
│   └── monkeylocker/
│       ├── backend.yaml                   # MODIFIED — 2Gi limit
│       ├── clip-worker.yaml               # NEW
│       ├── frontend.yaml                  # MODIFIED — GHCR image
│       └── postgres.yaml
└── .github/workflows/
    ├── monkeylocker-backend.yaml          # MODIFIED — tag format + workflow_dispatch
    └── monkeylocker-frontend.yaml         # MODIFIED — tag format + workflow_dispatch

# CLIP worker source moved to: github.com/misaalsingh/clip-worker
```

---

## How to Edit Each Component

### Backend Memory Limit

File: `manifests/monkeylocker/backend.yaml` (line ~76)

```yaml
limits:
  memory: "2Gi"   # Change this value
  cpu: "2000m"
```

If you add heavier ML models to the backend later, bump this up. Current DeepFace usage peaks at ~1.5Gi.

### Redis Configuration

File: `manifests/infra/redis.yaml`

Key settings in the container args:
```yaml
args:
  - redis-server
  - --appendonly       # "yes" = persist to disk (AOF)
  - --maxmemory        # "200mb" = cap memory usage
  - --maxmemory-policy # "noeviction" = reject writes when full (safe for a job queue)
```

To change Redis memory limit, edit both:
- `--maxmemory` in the container args
- `limits.memory` in the resources section (keep it higher than maxmemory)

Redis lives in its own `redis` namespace. The service is reachable at `redis.redis.svc.cluster.local:6379`.

### NFS Media Storage

File: `manifests/infra/nfs-media.yaml`

```yaml
nfs:
  server: 192.168.1.159   # pve2 IP — change if your Proxmox host is different
  path: /mnt/media         # Export path on the NFS server
```

The PVC is in the `monkeylocker` namespace. To change the storage size, edit the `capacity` in the PV and `requests.storage` in the PVC (they should match).

**NFS server setup on pve2 (must be done manually):**
```bash
apt install nfs-kernel-server
mkdir -p /mnt/media
echo '/mnt/media 192.168.1.0/24(rw,sync,no_subtree_check,no_root_squash)' >> /etc/exports
exportfs -ra
systemctl enable --now nfs-kernel-server
```

### Monitoring (Prometheus + Grafana)

File: `manifests/monitoring/kube-prometheus-stack.yaml`

This is a Flux HelmRelease. All configuration is under `spec.values`. Key sections:

```yaml
# Grafana resources
grafana:
  resources:
    limits:
      memory: 512Mi      # Bump if Grafana is OOMKilled

# Prometheus resources + retention
prometheus:
  prometheusSpec:
    retention: 15d        # How long to keep metrics
    storageSpec:           # TSDB storage size
      volumeClaimTemplate:
        spec:
          resources:
            requests:
              storage: 5Gi  # Increase for longer retention
```

To add Grafana dashboards: enable the sidecar (already enabled) and create ConfigMaps with dashboard JSON in the `monitoring` namespace.

Grafana is exposed at `grafana.missylocker.dev` via the Cloudflare tunnel. To change that hostname, edit `manifests/infra/cloudflare-tunnel.yaml`.

### CLIP Worker

**Source code:** [misaalsingh/clip-worker](https://github.com/misaalsingh/clip-worker) (separate repo)

Key environment variables (set in `manifests/monkeylocker/clip-worker.yaml`):

| Variable | Default | Purpose |
|----------|---------|---------|
| `REDIS_URL` | `redis://redis.redis.svc.cluster.local:6379` | Redis connection |
| `WALDO_ADDR` | `waldo.waldo.svc.cluster.local:50051` | Waldo gRPC endpoint |
| `CLIP_MODEL` | `ViT-B-32` | Which CLIP model to use |
| `QUEUE_NAME` | `clip:jobs` | Redis list name to poll |
| `MEDIA_DIR` | `/app/uploaded_images` | Where images are mounted |
| `POLL_INTERVAL` | `2` | Seconds between Redis polls |

To use a larger/different CLIP model, change `CLIP_MODEL` and `CLIP_PRETRAINED` in the deployment env, and increase the memory limit accordingly.

**Job format** (what the backend should push to Redis):
```json
{
  "image_id": "uuid-of-the-image",
  "file_path": "relative/path/to/image.jpg",
  "room_id": "room-uuid"
}
```

The worker reads from the same PVC as the backend (`monkeylocker-media`), mounted read-only.

**Proto stubs:** The worker expects `waldo_pb2.py` and `waldo_pb2_grpc.py` in the clip-worker repo, generated from Waldo's `.proto` file. Without these, it logs a warning and skips the Waldo store step. Generate them with:
```bash
python -m grpc_tools.protoc -I<path-to-waldo-protos> \
  --python_out=. \
  --grpc_python_out=. \
  waldo.proto
```

### Network Policies

File: `manifests/infra/network-policies.yaml`

The file is organized in sections:
1. **monkeylocker namespace** — DNS, Vault, frontend ingress, backend ingress, postgres ingress, backend egress, clip-worker egress
2. **waldo namespace** — DNS, Waldo ingress (from backend + clip-worker)
3. **redis namespace** — DNS, Redis ingress (from backend + clip-worker), default-deny
4. **Default deny** — All three namespaces

If you add a new service that needs to talk to Redis or Waldo, add a rule in the relevant section. Pattern:
```yaml
# Allow <your-service> → Redis
- to:
    - namespaceSelector:
        matchLabels:
          name: redis
      podSelector:
        matchLabels:
          app: redis
  ports:
    - port: 6379
      protocol: TCP
```

And add your service's pod selector to `allow-redis-from-monkeylocker` ingress rules.

### Flux Image Automation

Files:
- `manifests/flux-system/image-repos.yaml` — which GHCR repos to scan
- `manifests/flux-system/image-policies.yaml` — how to pick the latest tag
- `manifests/flux-system/image-update-automation.yaml` — auto-commit updated tags

Tag format: `{run_number}-{git_sha}` (e.g., `42-a1b2c3d`). Flux picks the highest run number.

To add image automation for a new service:
1. Add an `ImageRepository` in `image-repos.yaml`
2. Add an `ImagePolicy` in `image-policies.yaml`
3. Add the setter comment in the deployment YAML: `# {"$imagepolicy": "flux-system:<name>"}`

### CI Workflows

The CLIP worker CI lives in the [clip-worker repo](https://github.com/misaalsingh/clip-worker) at `.github/workflows/build.yaml`. Triggers on any push to `main`. Builds and pushes to `ghcr.io/misaalsingh/clip-worker`. Same pattern as the backend/frontend workflows. All workflows support `workflow_dispatch` for manual triggers.

---

## Manual Steps Before Deploying

These cannot be automated via manifests — they require SSH access or CLI tools:

1. **Bump VM RAM** (on each Proxmox host):
   ```bash
   qm set <vmid> --memory 6144
   # Then start the VM
   ```

2. **Delete old registry namespace** (on k3s-server):
   ```bash
   kubectl delete ns registry
   ```

3. **Set up NFS on pve2** (see NFS section above)

4. **Set Grafana admin password**:
   ```bash
   kubectl -n monitoring create secret generic kube-prometheus-stack-grafana \
     --from-literal=admin-password='your-password'
   ```

5. **Route Grafana DNS through Cloudflare**:
   ```bash
   cloudflared tunnel route dns monkeylocker grafana.missylocker.dev
   ```

6. **Generate Waldo proto stubs** (see CLIP Worker section above)

---

## What's Left to Build (Phases 2.4–3)

These require code changes in the MonkeyLocker application repos:

- **Backend** (Monkey_Locker_Cervesa/): Redis client, push jobs on upload, `POST /api/search/semantic` endpoint, Waldo gRPC client, video upload + range-request streaming, ffmpeg thumbnails
- **Frontend** (MonkeyLockerUI/): Semantic search bar, search results grid, video player component, media library view
- **Backend Dockerfile**: Add `ffmpeg` for video thumbnail generation
- **Backend deployment**: Mount NFS volume for video storage
