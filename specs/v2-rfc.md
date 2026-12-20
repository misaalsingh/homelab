# MonkeyLocker v2 RFC — Infrastructure Hardening & CI/CD

## Domain
`missylocker.dev` (Cloudflare-managed)

## Current State (v1)
- 3-node K3s cluster (k3s-server, k3s-worker1, k3s-worker2)
- MonkeyLocker: React frontend + FastAPI backend + PostgreSQL
- Waldo: vector DB (deployed, not integrated — deferred to v3)
- Longhorn storage, local Docker registry on NodePort 30500
- Traefik ingress (HTTP only, localhost access via SSH tunnel)
- Secrets in plaintext in manifests
- Manual build/deploy process (SSH → docker build → push → rollout restart)

## v2 Goals
1. Access MonkeyLocker from anywhere via `https://missylocker.dev`
2. Encrypt all traffic with TLS
3. Lock down inter-service communication with Network Policies
4. Centralized secrets management with Vault
5. GitOps — push to git, cluster auto-deploys
6. CI pipeline — push code, images auto-build and deploy

---

## Phase 1: Cloudflare Tunnel (External Access)

### 1.1 — Cloudflare DNS Setup
- Register/transfer `missylocker.dev` to Cloudflare
- Set Cloudflare as the authoritative nameserver for the domain
- DNS records will be managed automatically by the tunnel

### 1.2 — Install cloudflared in the Cluster
Deploy `cloudflared` as a Kubernetes Deployment in namespace `cloudflare`:

```yaml
# manifests/infra/cloudflare-tunnel.yaml
apiVersion: v1
kind: Namespace
metadata:
  name: cloudflare
---
apiVersion: v1
kind: Secret
metadata:
  name: cloudflare-tunnel-credentials
  namespace: cloudflare
type: Opaque
data:
  credentials.json: <base64-encoded tunnel credentials>
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: cloudflared
  namespace: cloudflare
spec:
  replicas: 2
  selector:
    matchLabels:
      app: cloudflared
  template:
    metadata:
      labels:
        app: cloudflared
    spec:
      containers:
        - name: cloudflared
          image: cloudflare/cloudflared:latest
          args:
            - tunnel
            - --config
            - /etc/cloudflared/config.yaml
            - run
          volumeMounts:
            - name: config
              mountPath: /etc/cloudflared
              readOnly: true
            - name: credentials
              mountPath: /etc/cloudflared/creds
              readOnly: true
          resources:
            requests:
              memory: "64Mi"
              cpu: "50m"
            limits:
              memory: "128Mi"
              cpu: "100m"
      volumes:
        - name: config
          configMap:
            name: cloudflared-config
        - name: credentials
          secret:
            secretName: cloudflare-tunnel-credentials
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: cloudflared-config
  namespace: cloudflare
data:
  config.yaml: |
    tunnel: <TUNNEL_ID>
    credentials-file: /etc/cloudflared/creds/credentials.json
    ingress:
      - hostname: missylocker.dev
        service: http://monkeylocker-frontend.monkeylocker.svc.cluster.local:80
      - hostname: api.missylocker.dev
        service: http://monkeylocker-backend.monkeylocker.svc.cluster.local:8000
      - service: http_status:404
```

### 1.3 — Setup Steps
1. Install cloudflared CLI on your Mac: `brew install cloudflared`
2. Login: `cloudflared tunnel login` (opens browser, authorizes with Cloudflare)
3. Create tunnel: `cloudflared tunnel create monkeylocker`
4. Save the credentials JSON file (this goes into the K8s secret)
5. Route DNS: `cloudflared tunnel route dns monkeylocker missylocker.dev`
6. Route DNS: `cloudflared tunnel route dns monkeylocker api.missylocker.dev`
7. Apply the manifest to the cluster
8. Verify: open `https://missylocker.dev` from any browser

### 1.4 — Cloudflare Access (Optional but Recommended)
- Add a Cloudflare Access policy to require Google login before reaching the app
- Free tier supports up to 50 users
- Adds an identity-aware proxy in front of your services
- Configure at: Cloudflare Dashboard → Zero Trust → Access → Applications

### Acceptance Criteria
- [ ] `https://missylocker.dev` loads the MonkeyLocker frontend from any network
- [ ] `https://api.missylocker.dev` returns the API JSON
- [ ] No ports opened on home router
- [ ] cloudflared pods running (2 replicas for redundancy)

---

## Phase 2: TLS (cert-manager)

### 2.1 — Internal Cluster TLS
Cloudflare handles TLS for external traffic (browser → Cloudflare edge → tunnel). But for internal cluster traffic (service-to-service), we add cert-manager:

```bash
# Install cert-manager
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.14.4/cert-manager.yaml
```

### 2.2 — Cloudflare Origin Certificate
- Generate an origin certificate in Cloudflare Dashboard → SSL/TLS → Origin Server
- This secures the tunnel-to-cluster connection (Cloudflare edge → cloudflared)
- Configure Cloudflare SSL mode to "Full (strict)"

### 2.3 — Internal mTLS (Future)
- cert-manager can issue internal CA certificates for pod-to-pod mTLS
- Deferred unless needed — Cloudflare Tunnel already encrypts external traffic

### Acceptance Criteria
- [ ] cert-manager pods running in cert-manager namespace
- [ ] Cloudflare SSL mode set to Full (strict)
- [ ] `https://missylocker.dev` shows valid TLS certificate
- [ ] No mixed content warnings

---

## Phase 3: K8s Network Policies (Namespace Isolation)

### 3.1 — Default Deny All
Apply a default-deny ingress policy to each application namespace:

```yaml
# manifests/security/default-deny.yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-ingress
  namespace: monkeylocker
spec:
  podSelector: {}
  policyTypes:
    - Ingress
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-ingress
  namespace: waldo
spec:
  podSelector: {}
  policyTypes:
    - Ingress
```

### 3.2 — Allow Required Traffic
```yaml
# manifests/security/monkeylocker-policies.yaml

# Frontend: allow from cloudflared and Traefik
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-frontend-ingress
  namespace: monkeylocker
spec:
  podSelector:
    matchLabels:
      app: monkeylocker-frontend
  ingress:
    - from:
        - namespaceSelector:
            matchLabels:
              name: cloudflare
        - namespaceSelector:
            matchLabels:
              name: kube-system
      ports:
        - port: 80
---
# Backend: allow from frontend (via ingress), cloudflared, and Traefik
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-backend-ingress
  namespace: monkeylocker
spec:
  podSelector:
    matchLabels:
      app: monkeylocker-backend
  ingress:
    - from:
        - namespaceSelector:
            matchLabels:
              name: cloudflare
        - namespaceSelector:
            matchLabels:
              name: kube-system
        - podSelector:
            matchLabels:
              app: monkeylocker-frontend
      ports:
        - port: 8000
---
# Postgres: only allow from backend
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-postgres-from-backend
  namespace: monkeylocker
spec:
  podSelector:
    matchLabels:
      app: postgres
  ingress:
    - from:
        - podSelector:
            matchLabels:
              app: monkeylocker-backend
      ports:
        - port: 5432
---
# Waldo: only allow from monkeylocker backend (future integration)
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-waldo-from-backend
  namespace: waldo
spec:
  podSelector:
    matchLabels:
      app: waldo
  ingress:
    - from:
        - namespaceSelector:
            matchLabels:
              name: monkeylocker
          podSelector:
            matchLabels:
              app: monkeylocker-backend
      ports:
        - port: 50051
```

### 3.3 — K3s Network Policy Controller
K3s uses Flannel by default which does NOT enforce NetworkPolicies. Need to either:
- **Option A:** Install Calico as the CNI (replaces Flannel) — more robust, production-grade
- **Option B:** Install kube-router alongside Flannel — lighter, just adds policy enforcement
- **Recommended:** Option A (Calico) since it also supports more advanced policies

### Acceptance Criteria
- [ ] Default deny applied to monkeylocker and waldo namespaces
- [ ] Backend can reach Postgres on 5432
- [ ] Backend cannot reach random services
- [ ] Postgres rejects connections from frontend pods
- [ ] Waldo only accepts connections from monkeylocker namespace
- [ ] External traffic flows through cloudflared only

---

## Phase 4: HashiCorp Vault (Secrets Management)

### 4.1 — Install Vault via Helm
```bash
helm repo add hashicorp https://helm.releases.hashicorp.com
helm install vault hashicorp/vault \
  --namespace vault \
  --create-namespace \
  --set server.dev.enabled=false \
  --set server.standalone.enabled=true \
  --set server.dataStorage.storageClass=longhorn \
  --set server.dataStorage.size=1Gi \
  --set server.resources.requests.memory=256Mi \
  --set server.resources.requests.cpu=250m \
  --set server.resources.limits.memory=512Mi \
  --set server.resources.limits.cpu=500m \
  --set injector.resources.requests.memory=64Mi \
  --set injector.resources.requests.cpu=50m \
  --set injector.resources.limits.memory=128Mi \
  --set injector.resources.limits.cpu=100m
```

### 4.2 — Initialize and Unseal
```bash
# Initialize (save the unseal keys and root token securely!)
kubectl -n vault exec vault-0 -- vault operator init -key-shares=3 -key-threshold=2

# Unseal (need 2 of 3 keys)
kubectl -n vault exec vault-0 -- vault operator unseal <KEY1>
kubectl -n vault exec vault-0 -- vault operator unseal <KEY2>
```

### 4.3 — Enable Kubernetes Auth
```bash
kubectl -n vault exec vault-0 -- sh -c '
  vault auth enable kubernetes
  vault write auth/kubernetes/config \
    kubernetes_host="https://$KUBERNETES_PORT_443_TCP_ADDR:443"
'
```

### 4.4 — Store Secrets
```bash
# Enable KV secrets engine
vault secrets enable -path=secret kv-v2

# Store MonkeyLocker secrets
vault kv put secret/monkeylocker/postgres \
  POSTGRES_DB=monkeylocker \
  POSTGRES_USER=monkeylocker \
  POSTGRES_PASSWORD=<strong-generated-password>

vault kv put secret/monkeylocker/backend \
  SECRET_KEY=<strong-generated-jwt-secret> \
  DATABASE_URL="postgresql+psycopg2://monkeylocker:<password>@postgres.monkeylocker.svc.cluster.local:5432/monkeylocker" \
  GOOGLE_CLIENT_ID=<client-id> \
  GOOGLE_CLIENT_SECRET=<client-secret> \
  GOOGLE_REDIRECT_URI=https://api.missylocker.dev/api/auth/google/callback

vault kv put secret/cloudflare/tunnel \
  credentials.json=<tunnel-credentials>
```

### 4.5 — Vault Policy and Role for MonkeyLocker
```bash
# Create policy
vault policy write monkeylocker - <<EOF
path "secret/data/monkeylocker/*" {
  capabilities = ["read"]
}
EOF

# Create K8s auth role
vault write auth/kubernetes/role/monkeylocker \
  bound_service_account_names=monkeylocker-sa \
  bound_service_account_namespaces=monkeylocker \
  policies=monkeylocker \
  ttl=1h
```

### 4.6 — Inject Secrets into Pods
Use Vault Agent Injector (deployed with Helm). Add annotations to deployments:

```yaml
# Example: backend deployment annotations
metadata:
  annotations:
    vault.hashicorp.com/agent-inject: "true"
    vault.hashicorp.com/role: "monkeylocker"
    vault.hashicorp.com/agent-inject-secret-config: "secret/data/monkeylocker/backend"
    vault.hashicorp.com/agent-inject-template-config: |
      {{- with secret "secret/data/monkeylocker/backend" -}}
      export SECRET_KEY="{{ .Data.data.SECRET_KEY }}"
      export DATABASE_URL="{{ .Data.data.DATABASE_URL }}"
      export GOOGLE_CLIENT_ID="{{ .Data.data.GOOGLE_CLIENT_ID }}"
      export GOOGLE_CLIENT_SECRET="{{ .Data.data.GOOGLE_CLIENT_SECRET }}"
      export GOOGLE_REDIRECT_URI="{{ .Data.data.GOOGLE_REDIRECT_URI }}"
      {{- end }}
```

### 4.7 — Remove Plaintext Secrets
Once Vault injection is working:
- Delete the `monkeylocker-secret` K8s Secret from manifests
- Delete the `postgres-credentials` K8s Secret from manifests
- Remove `GOOGLE_CLIENT_*` from the backend Secret
- Remove `.env` file from the homelab repo
- Update deployments to source secrets from Vault-injected files

### Acceptance Criteria
- [ ] Vault pod running in vault namespace
- [ ] Vault initialized and unsealed
- [ ] Kubernetes auth enabled
- [ ] MonkeyLocker secrets stored in Vault KV
- [ ] Backend pod receives secrets via Vault Agent Injector
- [ ] Postgres pod receives credentials via Vault Agent Injector
- [ ] No plaintext secrets in git repo or K8s manifests
- [ ] `.env` file removed

---

## Phase 5: GitOps (Flux)

### 5.1 — Why Flux over ArgoCD
- Lighter footprint (important for 4GB RAM VMs)
- Native SOPS/Vault integration
- Pull-based (cluster pulls from git, no need for git to reach the cluster)
- ArgoCD has a web UI which is nice but costs ~512MB+ RAM

### 5.2 — Install Flux
```bash
# Install Flux CLI on your Mac
brew install fluxcd/tap/flux

# Bootstrap Flux into the cluster (connects to your GitHub repo)
flux bootstrap github \
  --owner=misaalsingh \
  --repository=homelab \
  --path=clusters/homelab \
  --personal
```

This creates a `clusters/homelab/` directory in your repo with Flux manifests.

### 5.3 — Repository Structure
```
homelab/
├── clusters/
│   └── homelab/
│       ├── flux-system/        # Flux controllers (auto-generated)
│       ├── infrastructure.yaml  # Kustomization pointing to infra/
│       └── apps.yaml           # Kustomization pointing to apps/
├── infrastructure/
│   ├── longhorn/
│   ├── registry/
│   ├── cloudflare/
│   ├── vault/
│   ├── cert-manager/
│   └── network-policies/
├── apps/
│   ├── monkeylocker/
│   │   ├── namespace.yaml
│   │   ├── postgres.yaml
│   │   ├── backend.yaml
│   │   ├── frontend.yaml
│   │   └── kustomization.yaml
│   └── waldo/
│       ├── namespace.yaml
│       ├── waldo.yaml
│       └── kustomization.yaml
├── specs/
└── scripts/
```

### 5.4 — Flux Kustomizations
```yaml
# clusters/homelab/infrastructure.yaml
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: infrastructure
  namespace: flux-system
spec:
  interval: 10m
  sourceRef:
    kind: GitRepository
    name: flux-system
  path: ./infrastructure
  prune: true
---
# clusters/homelab/apps.yaml
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: apps
  namespace: flux-system
spec:
  interval: 5m
  dependsOn:
    - name: infrastructure
  sourceRef:
    kind: GitRepository
    name: flux-system
  path: ./apps
  prune: true
```

### 5.5 — Image Automation (Auto-deploy on New Images)
Flux can watch the local registry for new image tags and auto-update manifests:

```yaml
apiVersion: image.toolkit.fluxcd.io/v1beta2
kind: ImageRepository
metadata:
  name: monkeylocker-backend
  namespace: flux-system
spec:
  image: 192.168.1.200:30500/monkeylocker-backend
  interval: 1m
---
apiVersion: image.toolkit.fluxcd.io/v1beta2
kind: ImagePolicy
metadata:
  name: monkeylocker-backend
  namespace: flux-system
spec:
  imageRepositoryRef:
    name: monkeylocker-backend
  policy:
    semver:
      range: ">=1.0.0"
```

### Acceptance Criteria
- [ ] Flux controllers running in flux-system namespace
- [ ] Repo restructured with infrastructure/ and apps/ directories
- [ ] Push a manifest change → Flux auto-applies within 5 minutes
- [ ] Flux reconciliation visible: `flux get kustomizations`
- [ ] Image automation detects new tags

---

## Phase 6: CI Pipeline (GitHub Actions)

### 6.1 — Backend CI Workflow
```yaml
# .github/workflows/backend.yml
name: Build MonkeyLocker Backend

on:
  push:
    paths:
      - 'Monkey_Locker_Cervesa/**'
    branches: [main]

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v3

      - name: Build image
        run: |
          docker build \
            -f Monkey_Locker_Cervesa/Dockerfile.k3s \
            -t monkeylocker-backend:${{ github.sha }} \
            -t monkeylocker-backend:latest \
            Monkey_Locker_Cervesa/

      - name: Push to cluster registry via tunnel
        env:
          TUNNEL_TOKEN: ${{ secrets.CF_TUNNEL_TOKEN }}
        run: |
          # Option A: Push via Cloudflare Tunnel
          # Option B: Push to GitHub Container Registry (ghcr.io)
          #           then pull from cluster
          echo "${{ secrets.GITHUB_TOKEN }}" | docker login ghcr.io -u ${{ github.actor }} --password-stdin
          docker tag monkeylocker-backend:${{ github.sha }} ghcr.io/misaalsingh/monkeylocker-backend:${{ github.sha }}
          docker tag monkeylocker-backend:latest ghcr.io/misaalsingh/monkeylocker-backend:latest
          docker push ghcr.io/misaalsingh/monkeylocker-backend:${{ github.sha }}
          docker push ghcr.io/misaalsingh/monkeylocker-backend:latest
```

### 6.2 — Frontend CI Workflow
```yaml
# .github/workflows/frontend.yml
name: Build MonkeyLocker Frontend

on:
  push:
    paths:
      - 'MonkeyLockerUI/**'
    branches: [main]

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Build image
        run: |
          docker build \
            -t monkeylocker-frontend:${{ github.sha }} \
            -t monkeylocker-frontend:latest \
            --build-arg VITE_API_URL=https://api.missylocker.dev \
            MonkeyLockerUI/

      - name: Push to GHCR
        run: |
          echo "${{ secrets.GITHUB_TOKEN }}" | docker login ghcr.io -u ${{ github.actor }} --password-stdin
          docker tag monkeylocker-frontend:latest ghcr.io/misaalsingh/monkeylocker-frontend:latest
          docker push ghcr.io/misaalsingh/monkeylocker-frontend:latest
```

### 6.3 — Image Source Migration
With CI building images on GitHub Actions and pushing to GHCR:
- Update K8s manifests to pull from `ghcr.io/misaalsingh/` instead of `192.168.1.200:30500/`
- Add imagePullSecret for GHCR authentication in the cluster
- Local registry can be kept for development/testing
- Flux image automation watches GHCR for new tags

### 6.4 — End-to-End Flow
```
Developer pushes code to GitHub
        ↓
GitHub Actions builds Docker image
        ↓
Image pushed to ghcr.io
        ↓
Flux detects new image tag
        ↓
Flux updates manifest in git with new tag
        ↓
Flux applies updated manifest to cluster
        ↓
New pod rolls out with new image
```

### Acceptance Criteria
- [ ] Push to MonkeyLocker backend triggers GitHub Actions build
- [ ] Push to MonkeyLocker frontend triggers GitHub Actions build
- [ ] Images published to ghcr.io
- [ ] Flux detects and deploys new images automatically
- [ ] Full cycle: code push → image build → deploy — no manual steps

---

## Execution Order

| Order | Phase | Depends On | Why This Order |
|-------|-------|------------|----------------|
| 1 | Cloudflare Tunnel | Domain registered | Enables external access, unblocks OAuth with real domain |
| 2 | TLS (cert-manager) | Cloudflare Tunnel | Cloudflare handles external TLS, cert-manager for internal |
| 3 | Vault | — | Secrets must be in Vault before we commit manifests to git |
| 4 | GitOps (Flux) | Vault | Repo must have no plaintext secrets before GitOps |
| 5 | Network Policies | Flux | Deploy policies via GitOps |
| 6 | CI Pipeline | Flux + GHCR | Full automation last, after GitOps is proven |

## Post-v2 Updates
- Update Google OAuth redirect URI to `https://api.missylocker.dev/api/auth/google/callback`
- Update frontend VITE_API_URL to `https://api.missylocker.dev`
- Update ALLOWED_ORIGINS to include `https://missylocker.dev`
- Remove SSH tunnel workflow — access directly via browser

---

## Resource Budget

Current cluster capacity (approximate):
- 3 nodes × 4GB RAM = 12GB total
- Already used: ~6GB (K3s system, Longhorn, MonkeyLocker, Waldo, registry)
- Available: ~6GB

New services resource estimates:
| Service | Memory | CPU |
|---------|--------|-----|
| cloudflared (2 replicas) | 128Mi × 2 | 100m × 2 |
| cert-manager | 256Mi | 200m |
| Vault | 512Mi | 500m |
| Flux controllers | 512Mi | 250m |
| **Total new** | **~1.8Gi** | **~1.3 cores** |

Fits within available resources.
