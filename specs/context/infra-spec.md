# Infra Agent Spec

## Work Unit 1: Longhorn Storage
- Install Longhorn for distributed persistent storage
- Apply: `sudo k3s kubectl apply -f https://raw.githubusercontent.com/longhorn/longhorn/v1.7.2/deploy/longhorn.yaml`
- Wait for all pods Running in `longhorn-system` namespace
- Verify StorageClass `longhorn` exists
- Make Longhorn the default StorageClass if not already

## Work Unit 2: Docker Registry
- Namespace: `registry`
- Image: `registry:2`
- PVC: `registry-storage` 10Gi, storageClassName: longhorn
- Deployment: 1 replica, mount PVC at `/var/lib/registry`
- Service: type NodePort, port 5000, nodePort 30500
- Write manifest to `manifests/infra/registry.yaml`

## Work Unit 3: Containerd Mirror Config
Configure ALL 3 nodes to trust the insecure registry.

On each node, create `/etc/rancher/k3s/registries.yaml`:
```yaml
mirrors:
  "192.168.1.200:30500":
    endpoint:
      - "http://192.168.1.200:30500"
```

Then restart K3s:
- k3s-server: `sudo systemctl restart k3s`
- k3s-worker1: `sudo systemctl restart k3s-agent`
- k3s-worker2: `sudo systemctl restart k3s-agent`

Wait for all 3 nodes to show Ready.

## Work Unit 4: Ingress (Phase 3 only)
- Write manifest to `manifests/infra/ingress.yaml`
- Kubernetes Ingress in namespace `monkeylocker`
- Annotation: `kubernetes.io/ingress.class: traefik`
- Rules:
  - `monkey.homelab.local` → service `monkeylocker-frontend` port 80
  - `api.monkey.homelab.local` → service `monkeylocker-backend` port 8000

## Acceptance Criteria
- [ ] All Longhorn pods Running in longhorn-system
- [ ] StorageClass `longhorn` exists
- [ ] Registry pod Running in namespace registry
- [ ] `curl http://192.168.1.200:30500/v2/_catalog` returns valid JSON
- [ ] All 3 K3s nodes Ready after restart
