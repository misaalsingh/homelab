# Homelab Roadmap

## Hardware
- 2x Lenovo ThinkCentres (~16GB RAM each, Proxmox installed)
- Both machines accessible via SSH

## Goal
Build a secured, clustered homelab running K3s across both nodes, with proper networking, VMs, and services. Learning-focused — understand each step before moving on.

---

## Phase 1: Secure the Foundation
> Before building anything, lock down what you already have.

- [ ] **1.1 — SSH hardening**
  - Disable root SSH login
  - Disable password auth (use key-based only)
  - Change default SSH port (optional but reduces noise)
  - Set up `fail2ban` on both Proxmox hosts
  - _Learn: how SSH key pairs work, `sshd_config` options_

- [ ] **1.2 — Proxmox security basics**
  - Update Proxmox to latest patches (`apt update && apt dist-upgrade`)
  - Configure the Proxmox firewall (Datacenter > Firewall)
  - Restrict Proxmox web UI access to your local subnet
  - Create a non-root admin user in Proxmox
  - _Learn: Proxmox firewall rules, PVE user/role system_

- [ ] **1.3 — Network planning**
  - Document your current network layout (IPs, subnets, gateway)
  - Decide on a static IP scheme for VMs (e.g., 10.0.0.x or 192.168.x.x range)
  - Consider a VLAN for homelab traffic (optional, depends on your switch)
  - _Learn: subnetting basics, CIDR notation, bridge networking in Proxmox_

---

## Phase 2: Create Your VMs
> Set up the virtual machines that will become your K3s cluster nodes.

- [ ] **2.1 — Choose a base OS**
  - Recommended: Ubuntu Server 22.04 LTS or Debian 12 (lightweight, well-supported)
  - Download the ISO and upload to Proxmox storage

- [ ] **2.2 — Create VM templates**
  - Create one VM with your base OS, do initial setup (updates, SSH keys, basic packages)
  - Convert it to a Proxmox template using `qm template <vmid>`
  - Clone from template for consistency across nodes
  - _Learn: cloud-init basics, Proxmox templates, linked vs full clones_

- [ ] **2.3 — Provision K3s VMs**
  - Minimum 3 VMs recommended:
    - 1x K3s server (control plane) — 2 vCPU, 4GB RAM
    - 2x K3s agents (workers) — 2 vCPU, 4GB RAM each
  - Spread VMs across both Proxmox hosts for redundancy
  - Assign static IPs from your planned range
  - Verify all VMs can ping each other and reach the internet
  - _Learn: Proxmox VM resource allocation, networking between hosts_

- [ ] **2.4 — VM security hardening**
  - Apply same SSH hardening as Phase 1 to all VMs
  - Set up `ufw` or `iptables` basics on each VM
  - Configure unattended security updates
  - _Learn: `ufw` rule syntax, automatic updates on Debian/Ubuntu_

---

## Phase 3: Install and Configure K3s
> Deploy a lightweight Kubernetes cluster across your VMs.

- [ ] **3.1 — K3s prerequisites**
  - Ensure all VMs have unique hostnames
  - Disable swap on all VMs (`swapoff -a`, remove from `/etc/fstab`)
  - Verify required ports are open between nodes (6443, 10250, etc.)
  - _Learn: why K8s/K3s needs swap disabled, required ports list_

- [ ] **3.2 — Install K3s server (control plane)**
  - Install on your designated server VM:
    ```
    curl -sfL https://get.k3s.io | sh -
    ```
  - Grab the node token: `cat /var/lib/rancher/k3s/server/node-token`
  - Copy the kubeconfig: `/etc/rancher/k3s/k3s.yaml`
  - Verify: `kubectl get nodes`
  - _Learn: what the control plane does, kubeconfig structure, kubectl basics_

- [ ] **3.3 — Join worker nodes**
  - On each worker VM:
    ```
    curl -sfL https://get.k3s.io | K3S_URL=https://<server-ip>:6443 K3S_TOKEN=<token> sh -
    ```
  - Verify all nodes show `Ready`: `kubectl get nodes`
  - _Learn: how node registration works, node roles and labels_

- [ ] **3.4 — Basic cluster validation**
  - Deploy a test nginx pod: `kubectl run nginx --image=nginx`
  - Expose it: `kubectl expose pod nginx --port=80 --type=NodePort`
  - Access it from your browser via `<node-ip>:<nodeport>`
  - Clean up: `kubectl delete pod nginx && kubectl delete svc nginx`
  - _Learn: pods, services, NodePort vs ClusterIP vs LoadBalancer_

---

## Phase 4: Core Cluster Services
> Set up the essential infrastructure services.

- [ ] **4.1 — Storage (Longhorn)**
  - Install Longhorn for distributed persistent storage across nodes
  - `kubectl apply -f https://raw.githubusercontent.com/longhorn/longhorn/master/deploy/longhorn.yaml`
  - Access Longhorn UI to verify volumes
  - _Learn: PersistentVolumes, PersistentVolumeClaims, StorageClasses_

- [ ] **4.2 — Ingress controller (Traefik)**
  - K3s ships with Traefik by default — verify it's running
  - Set up a basic IngressRoute to expose a service
  - _Learn: ingress concepts, reverse proxy basics, Traefik dashboard_

- [ ] **4.3 — DNS (optional: Pi-hole or CoreDNS customization)**
  - Set up local DNS resolution for your services (e.g., `grafana.homelab.local`)
  - Options: Pi-hole VM, or edit CoreDNS configmap in K3s
  - _Learn: DNS resolution, split-horizon DNS, `/etc/hosts` vs proper DNS_

- [ ] **4.4 — Monitoring (Prometheus + Grafana)**
  - Deploy using Helm:
    ```
    helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
    helm install monitoring prometheus-community/kube-prometheus-stack
    ```
  - Access Grafana dashboard, explore default K8s dashboards
  - _Learn: Helm charts, Prometheus metrics, Grafana dashboards_

---

## Phase 5: Deploy Real Workloads
> Start running actual services on your cluster.

- [ ] **5.1 — Pick starter services** (suggestions)
  - Homepage dashboard (homepage or homarr)
  - Uptime Kuma (monitoring)
  - Vaultwarden (self-hosted password manager)
  - Gitea (self-hosted git)
  - Any personal projects

- [ ] **5.2 — Write Kubernetes manifests**
  - Create deployments, services, and ingress for each app
  - Use namespaces to organize workloads
  - Store manifests in this repo under a `manifests/` directory
  - _Learn: YAML manifests, namespaces, labels/selectors, resource limits_

- [ ] **5.3 — GitOps (optional, advanced)**
  - Set up Flux or ArgoCD to auto-deploy from this repo
  - Push manifests to git, watch them deploy automatically
  - _Learn: GitOps principles, declarative infrastructure_

---

## Phase 6: Advanced Topics (Future)
> Once comfortable, explore these.

- [ ] Proxmox clustering (the two physical hosts)
- [ ] Backup strategy (Proxmox Backup Server or Velero for K3s)
- [ ] TLS certificates with cert-manager + Let's Encrypt
- [ ] VPN access (WireGuard) for remote management
- [ ] High availability K3s (embedded etcd, multiple server nodes)
- [ ] Infrastructure as Code (Terraform for Proxmox VMs, Ansible for config)

---

## Current Status
**Phase 1 — Starting** — Proxmox installed, SSH working, ready to harden.

## Notes
- Ask Claude to walk you through each step — don't just copy-paste commands blindly
- After each sub-task, verify it worked before moving on
- Keep notes on what you learn in this repo (a `notes/` directory is a good idea)
- If something breaks, that's normal — debugging is where the real learning happens
