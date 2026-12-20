# Security/Networking Agent Spec

You are the **Security/Networking Agent**. You implement external access, TLS, network segmentation, and secrets management for the homelab cluster.

---

## Work Unit 1: Cloudflare Tunnel

### Goal
Deploy `cloudflared` in-cluster to expose MonkeyLocker to the internet via Cloudflare Tunnel, without opening any ports on the home network.

### Tasks

1. **Create tunnel** (requires Cloudflare account + domain `missylocker.dev`)
   - User must provide: Cloudflare Tunnel token (NEEDS_INPUT)
   - If token not available, ask user to create a tunnel in Cloudflare Zero Trust dashboard

2. **Deploy cloudflared** — `manifests/infra/cloudflare-tunnel.yaml`
   ```yaml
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
           - --no-autoupdate
           - run
           - --token
           - $(TUNNEL_TOKEN)
           env:
           - name: TUNNEL_TOKEN
             valueFrom:
               secretKeyRef:
                 name: cloudflare-tunnel-secret
                 key: token
   ```

3. **Configure tunnel routes** (in Cloudflare dashboard or via cloudflared config):
   - `missylocker.dev` → `http://monkeylocker-frontend.monkeylocker.svc.cluster.local:80`
   - `api.missylocker.dev` → `http://monkeylocker-backend.monkeylocker.svc.cluster.local:8000`

4. **Create namespace and secret**:
   ```bash
   kubectl create namespace cloudflare
   kubectl create secret generic cloudflare-tunnel-secret \
     --namespace=cloudflare \
     --from-literal=token=<TUNNEL_TOKEN>
   ```

### Notes
- Cloudflare Tunnel means NO open inbound ports — all traffic is outbound from cluster to Cloudflare edge
- The tunnel token encapsulates all config (routes, origins) — managed in Cloudflare dashboard
- After tunnel is running, `missylocker.dev` resolves to Cloudflare, which proxies to the cluster
- Pin the cloudflared image to a specific SHA in production

---

## Work Unit 2: TLS with cert-manager

### Goal
Install cert-manager and configure TLS for all ingress routes.

### Tasks

1. **Install cert-manager** via Helm
   ```bash
   helm repo add jetstack https://charts.jetstack.io
   helm repo update
   helm install cert-manager jetstack/cert-manager \
     --namespace cert-manager \
     --create-namespace \
     --set installCRDs=true
   ```

2. **Create ClusterIssuer** — `manifests/infra/cert-manager.yaml`
   - Option A: Let's Encrypt (if using public DNS)
     ```yaml
     apiVersion: cert-manager.io/v1
     kind: ClusterIssuer
     metadata:
       name: letsencrypt-prod
     spec:
       acme:
         server: https://acme-v02.api.letsencrypt.org/directory
         email: <user-email>  # NEEDS_INPUT
         privateKeySecretRef:
           name: letsencrypt-prod-key
         solvers:
         - dns01:
             cloudflare:
               apiTokenSecretRef:
                 name: cloudflare-api-token
                 key: api-token
     ```
   - Option B: Cloudflare Origin CA (simpler if using Cloudflare Tunnel)
     - Generate origin cert in Cloudflare dashboard
     - Store as K8s TLS secret

3. **Update Ingress resources** for HTTPS:
   - Add TLS section to existing IngressRoute or Ingress resources
   - Add annotation: `cert-manager.io/cluster-issuer: letsencrypt-prod`
   - Redirect HTTP to HTTPS

4. **Write Flux HelmRelease** for cert-manager — `manifests/flux-system/cert-manager-helmrelease.yaml`

### Notes
- If using Cloudflare Tunnel exclusively, TLS terminates at Cloudflare edge — internal traffic can remain HTTP
- For end-to-end encryption, use cert-manager + Cloudflare Origin CA
- cert-manager needs RBAC permissions to create/manage certificates
- Let's Encrypt DNS-01 challenge requires Cloudflare API token (NEEDS_INPUT)

---

## Work Unit 3: Network Policies

### Goal
Implement network segmentation so pods can only communicate with their intended dependencies.

### Tasks

1. **Enable NetworkPolicy support**
   - K3s default CNI (Flannel) does NOT support NetworkPolicies
   - Option A: Replace Flannel with Calico
     ```bash
     # Install K3s with --flannel-backend=none, then install Calico
     # WARNING: This requires cluster reinstall or careful migration
     ```
   - Option B: Install Calico alongside K3s (overlay mode)
   - Option C: Use K3s with `--flannel-backend=none` on fresh install
   - NEEDS_INPUT: Confirm approach with user (Calico migration is disruptive)

2. **Default deny-all policy** — `manifests/infra/network-policies.yaml`
   ```yaml
   apiVersion: networking.k8s.io/v1
   kind: NetworkPolicy
   metadata:
     name: default-deny-all
     namespace: monkeylocker
   spec:
     podSelector: {}
     policyTypes:
     - Ingress
     - Egress
   ```
   (Apply to each namespace: monkeylocker, waldo, cloudflare)

3. **Allow specific traffic**:

   **Frontend** — receives traffic from ingress, connects to nothing in-cluster:
   ```yaml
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
             kubernetes.io/metadata.name: kube-system
     policyTypes:
     - Ingress
   ```

   **Backend** — receives from ingress/frontend, connects to postgres + waldo:
   ```yaml
   # Allow ingress from Traefik
   # Allow egress to postgres (port 5432) in monkeylocker namespace
   # Allow egress to waldo (port 50051) in waldo namespace
   # Allow egress to DNS (port 53) in kube-system
   ```

   **Postgres** — receives from backend only:
   ```yaml
   # Allow ingress from monkeylocker-backend on port 5432 only
   ```

   **Waldo** — receives from backend only:
   ```yaml
   # Allow ingress from monkeylocker-backend on port 50051 only
   ```

   **Cloudflared** — egress to Cloudflare edge + ingress services:
   ```yaml
   # Allow egress to internet (Cloudflare edge)
   # Allow egress to monkeylocker-frontend and monkeylocker-backend
   ```

4. **DNS egress** — All pods need DNS resolution:
   ```yaml
   # Allow egress to kube-dns on port 53 (UDP + TCP)
   ```

### Notes
- Test thoroughly after applying — NetworkPolicies can break connectivity if misconfigured
- Apply policies incrementally: default deny last, allow rules first
- Label namespaces for cross-namespace policies: `kubectl label namespace monkeylocker name=monkeylocker`
- Verify with: `kubectl exec -it <pod> -- curl <target>` before and after

---

## Work Unit 4: HashiCorp Vault

### Goal
Deploy Vault for secrets management, replacing plaintext K8s Secrets with Vault-managed secrets.

### Tasks

1. **Install Vault via Helm** — `manifests/infra/vault.yaml`
   ```bash
   helm repo add hashicorp https://helm.releases.hashicorp.com
   helm repo update
   helm install vault hashicorp/vault \
     --namespace vault \
     --create-namespace \
     --set server.dev.enabled=true  # Dev mode initially
   ```
   - Dev mode for initial setup (auto-unseals, in-memory storage)
   - Production: switch to HA mode with Longhorn PVC backend

2. **Configure Vault**:
   - Enable KV secrets engine: `vault secrets enable -path=secret kv-v2`
   - Store secrets:
     ```bash
     vault kv put secret/monkeylocker \
       secret-key="<STORED_IN_VAULT>" \
       google-oauth-client-id="<NEEDS_INPUT>" \
       google-oauth-client-secret="<NEEDS_INPUT>"

     vault kv put secret/postgres \
       password="<STORED_IN_VAULT>"
     ```
   - Only Google OAuth credentials need Vault (no S3 creds — local storage)

3. **Configure Kubernetes auth**:
   ```bash
   vault auth enable kubernetes
   vault write auth/kubernetes/config \
     kubernetes_host="https://$KUBERNETES_SERVICE_HOST:$KUBERNETES_SERVICE_PORT"
   ```

4. **Create Vault policies**:
   ```hcl
   # monkeylocker-policy.hcl
   path "secret/data/monkeylocker" {
     capabilities = ["read"]
   }
   path "secret/data/postgres" {
     capabilities = ["read"]
   }
   ```

5. **Configure Vault Agent Injector**:
   - Add annotations to MonkeyLocker backend deployment:
     ```yaml
     annotations:
       vault.hashicorp.com/agent-inject: "true"
       vault.hashicorp.com/role: "monkeylocker"
       vault.hashicorp.com/agent-inject-secret-config: "secret/data/monkeylocker"
     ```
   - Vault Agent sidecar injects secrets as files into the pod

6. **Migrate from K8s Secrets to Vault**:
   - Remove plaintext Secrets from manifests (after Vault injection is verified)
   - Update application to read secrets from Vault-injected files or env vars

7. **Write Flux HelmRelease** for Vault — `manifests/flux-system/vault-helmrelease.yaml`

### Notes
- Start with dev mode, migrate to production (HA + Longhorn) once working
- Vault unseal keys must be stored securely (NEEDS_INPUT: where to store?)
- The Vault Agent Injector runs as a mutating webhook — requires cert-manager or manual TLS
- Test secret injection in a non-critical pod first before migrating MonkeyLocker

---

## Output

Write all files to:
- `manifests/infra/cloudflare-tunnel.yaml` — Cloudflare Tunnel deployment
- `manifests/infra/cert-manager.yaml` — ClusterIssuer and cert configuration
- `manifests/infra/network-policies.yaml` — All NetworkPolicy resources
- `manifests/infra/vault.yaml` — Vault Helm values and configuration
- `manifests/flux-system/` — HelmReleases for cert-manager and Vault

Update `SHARED_TASK_NOTES.md` with:
- Cloudflare Tunnel status
- TLS configuration status
- Network Policy enforcement status
- Vault deployment and secret migration status
