# Waldo Agent Spec

## Overview
Deploy Waldo — a SQL-native vector database (Go/C++) — as a gRPC service on the K3s cluster.

## IMPORTANT: Bug Handling Policy
This is Waldo's first production deployment. It may be buggy.
- If the Waldo build fails: **STOP and return NEEDS_INPUT** with the error output
- If the Waldo pod crashes or CrashLoopBackOff: **STOP and return NEEDS_INPUT** with logs
- If Waldo gRPC doesn't respond after deploy: **STOP and return NEEDS_INPUT** with pod status and logs
- Do NOT attempt to modify Waldo source code or Dockerfile
- Do NOT attempt to fix Waldo bugs — the user will debug manually

## Source
- Repo: https://github.com/misaalsingh/Waldo
- Has existing Dockerfile (multi-stage: golang:1.23 builder → debian:bookworm-slim runtime)

## Work Unit 1: Build & Push Image
- Clone repo on k3s-server: `git clone https://github.com/misaalsingh/Waldo.git ~/Waldo`
- Build: `cd ~/Waldo && docker build -t 192.168.1.200:30500/waldo:latest .`
- Push: `docker push 192.168.1.200:30500/waldo:latest`
- Verify: `curl http://192.168.1.200:30500/v2/_catalog` shows waldo

## Work Unit 2: Deploy to Cluster
Write manifests to `manifests/waldo/waldo.yaml`:

- **Namespace:** `waldo`
- **PVC:** `waldo-data`, 1Gi, storageClassName: longhorn
- **Deployment:** `waldo`, 1 replica
  - Image: `192.168.1.200:30500/waldo:latest`
  - Port: 50051 (containerPort)
  - Volume mount: `waldo-data` at `/data`
  - Environment:
    - `VECDB_PORT=50051`
    - `WALDO_DATA_DIR=/data`
  - Resources:
    - Requests: 512Mi memory, 500m CPU
    - Limits: 2Gi memory, 1000m CPU
  - Liveness probe: TCP socket on port 50051, initialDelaySeconds 10
- **Service:** `waldo`, ClusterIP, port 50051 → targetPort 50051

Apply: `sudo k3s kubectl apply -f manifests/waldo/waldo.yaml`
Wait: `sudo k3s kubectl -n waldo get pods -w` until Running

## Acceptance Criteria
- [ ] Image exists in registry catalog
- [ ] Pod status Running in namespace waldo
- [ ] Service `waldo` has endpoints
- [ ] Logs show successful startup (no panics/errors)
- [ ] PVC `waldo-data` is Bound
