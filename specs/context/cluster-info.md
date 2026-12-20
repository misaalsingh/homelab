# Cluster Access Info

## SSH Commands
- k3s-server (control plane): `ssh -J root@192.168.1.158 misaal@192.168.1.200`
- k3s-worker1: `ssh -J root@192.168.1.158 misaal@192.168.1.201`
- k3s-worker2: `ssh -J root@192.168.1.157 misaal@192.168.1.202`

## Kubectl
All kubectl commands run on k3s-server as: `sudo k3s kubectl`

## Docker
Docker is available on k3s-server (192.168.1.200) only.

## Local Registry (after Phase 1)
- URL: `192.168.1.200:30500`
- Image tag format: `192.168.1.200:30500/<name>:latest`

## Node IPs
| Node | IP | Proxmox Host |
|------|----|-------------|
| k3s-server | 192.168.1.200 | pve (192.168.1.158) |
| k3s-worker1 | 192.168.1.201 | pve (192.168.1.158) |
| k3s-worker2 | 192.168.1.202 | pve2 (192.168.1.157) |
