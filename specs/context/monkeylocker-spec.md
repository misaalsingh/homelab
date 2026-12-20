# MonkeyLocker Agent Spec

## Overview
Deploy MonkeyLocker — a facial-recognition-gated personal media server — with PostgreSQL, FastAPI backend, and React frontend.

## Design Principle: Graceful Degradation
PostgreSQL is the primary database and source of truth. Waldo is an optional enhancement for vector/semantic search. If Waldo is down, MonkeyLocker continues to function — search features degrade gracefully. The backend already supports this via the `USE_S3=false` local storage path and optional Waldo connectivity.

## Source
- Repo: https://github.com/misaalsingh/MonkeyLocker
- Backend: `Monkey_Locker_Cervesa/` — has existing Dockerfile
- Frontend: `MonkeyLockerUI/` — needs new Dockerfile

## Phase 2 Work Units: Postgres + Backend

### Work Unit 1: Deploy PostgreSQL
Write manifests to `manifests/monkeylocker/postgres.yaml`:

- **Namespace:** `monkeylocker` (create if not exists)
- **Secret:** `postgres-credentials`
  - `POSTGRES_DB`: monkeylocker
  - `POSTGRES_USER`: monkeylocker
  - `POSTGRES_PASSWORD`: <stored in Vault at secret/monkeylocker/postgres>
- **PVC:** `postgres-data`, 2Gi, storageClassName: longhorn
- **StatefulSet:** `postgres`, 1 replica
  - Image: `postgres:15-alpine`
  - Port: 5432
  - Volume mount: `postgres-data` at `/var/lib/postgresql/data` with subPath `pgdata`
  - Env from secret
  - Resources: requests 256Mi/250m, limits 1Gi/500m
  - Liveness probe: exec `pg_isready -U monkeylocker`, initialDelaySeconds 15
- **Service:** `postgres`, ClusterIP, port 5432

Apply and verify: `sudo k3s kubectl -n monkeylocker exec -it statefulset/postgres -- psql -U monkeylocker -d monkeylocker -c 'SELECT 1'`

### Work Unit 2: Build & Push Backend Image
- Clone repo: `git clone https://github.com/misaalsingh/MonkeyLocker.git ~/MonkeyLocker`
- Build: `cd ~/MonkeyLocker/Monkey_Locker_Cervesa && docker build -t 192.168.1.200:30500/monkeylocker-backend:latest .`
- Push: `docker push 192.168.1.200:30500/monkeylocker-backend:latest`

### Work Unit 3: Deploy Backend
Write manifests to `manifests/monkeylocker/backend.yaml`:

- **PVC:** `monkeylocker-media`, 5Gi, storageClassName: longhorn
- **ConfigMap:** `monkeylocker-config`
  - `USE_S3`: "false"
  - `LOCAL_UPLOAD_DIR`: "/app/uploaded_images"
  - `ALLOWED_ORIGINS`: "http://monkey.homelab.local,http://192.168.1.200,http://192.168.1.201,http://192.168.1.202"
  - `DATABASE_URL`: <stored in Vault at secret/monkeylocker/backend>
- **Secret:** `monkeylocker-secret`
  - `SECRET_KEY`: <stored in Vault at secret/monkeylocker/backend>
- **Deployment:** `monkeylocker-backend`, 1 replica
  - Image: `192.168.1.200:30500/monkeylocker-backend:latest`
  - Port: 8000
  - Command: `["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]`
  - Volume mount: `monkeylocker-media` at `/app/uploaded_images`
  - Env from ConfigMap `monkeylocker-config` and Secret `monkeylocker-secret`
  - Resources: requests 512Mi/500m, limits 4Gi/2000m
  - Liveness probe: HTTP GET `/` port 8000, initialDelaySeconds 30, periodSeconds 15
  - Readiness probe: HTTP GET `/` port 8000, initialDelaySeconds 15, periodSeconds 10
- **Service:** `monkeylocker-backend`, ClusterIP, port 8000

## Phase 3 Work Units: Frontend

### Work Unit 4: Build & Push Frontend Image
On k3s-server, create `~/MonkeyLocker/MonkeyLockerUI/Dockerfile`:
```dockerfile
FROM node:20-alpine AS builder
WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY . .
ARG VITE_API_URL=http://api.monkey.homelab.local
ENV VITE_API_URL=$VITE_API_URL
RUN npm run build

FROM nginx:alpine
COPY --from=builder /app/dist /usr/share/nginx/html
COPY nginx.conf /etc/nginx/conf.d/default.conf
EXPOSE 80
```

Create `~/MonkeyLocker/MonkeyLockerUI/nginx.conf`:
```nginx
server {
    listen 80;
    root /usr/share/nginx/html;
    index index.html;

    location / {
        try_files $uri $uri/ /index.html;
    }
}
```

Build: `docker build -t 192.168.1.200:30500/monkeylocker-frontend:latest .`
Push: `docker push 192.168.1.200:30500/monkeylocker-frontend:latest`

### Work Unit 5: Deploy Frontend
Write manifests to `manifests/monkeylocker/frontend.yaml`:

- **Deployment:** `monkeylocker-frontend`, 1 replica, namespace monkeylocker
  - Image: `192.168.1.200:30500/monkeylocker-frontend:latest`
  - Port: 80
  - Resources: requests 64Mi/100m, limits 128Mi/200m
  - Liveness probe: HTTP GET `/` port 80, initialDelaySeconds 5
- **Service:** `monkeylocker-frontend`, ClusterIP, port 80

## Acceptance Criteria

### Postgres
- [ ] Pod Running in namespace monkeylocker
- [ ] `psql -U monkeylocker -d monkeylocker -c 'SELECT 1'` succeeds
- [ ] PVC `postgres-data` Bound

### Backend
- [ ] Image in registry catalog
- [ ] Pod Running
- [ ] `curl localhost:8000/` from inside pod returns API info JSON
- [ ] Logs clean (no tracebacks on startup)
- [ ] PVC `monkeylocker-media` Bound

### Frontend
- [ ] Image in registry catalog
- [ ] Pod Running
- [ ] `curl localhost/` from inside pod returns HTML
