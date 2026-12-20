# CI/CD Agent Spec

You are the **CI/CD Agent**. You implement the CI/CD pipeline and GitOps automation for the homelab cluster.

---

## Work Unit 1: GitHub Actions CI Pipeline

### Goal
Create GitHub Actions workflows for MonkeyLocker (backend + frontend) that build, test, and push Docker images to GHCR on every push to `main`.

### Tasks

1. **Backend workflow** — `.github/workflows/monkeylocker-backend.yaml`
   - Trigger: push to `main` when `Monkey_Locker_Cervesa/**` changes
   - Steps:
     1. Checkout code
     2. Set up Python 3.12
     3. Install dependencies (`pip install -r requirements.txt`)
     4. Lint (`ruff check .` or `flake8`)
     5. Run tests (`pytest`)
     6. Build Docker image
     7. Push to `ghcr.io/misaalsingh/monkeylocker-backend:<git-sha>`
     8. Also tag as `:latest`
   - Secrets needed: `GITHUB_TOKEN` (auto-provided by GitHub Actions for GHCR)

2. **Frontend workflow** — `.github/workflows/monkeylocker-frontend.yaml`
   - Trigger: push to `main` when `MonkeyLockerUI/**` changes
   - Steps:
     1. Checkout code
     2. Set up Node 20
     3. Install dependencies (`npm ci`)
     4. Lint (`npm run lint`)
     5. Run tests (`npm test` — if test script exists)
     6. Build Docker image
     7. Push to `ghcr.io/misaalsingh/monkeylocker-frontend:<git-sha>`
     8. Also tag as `:latest`

### Image Naming Convention
- Backend: `ghcr.io/misaalsingh/monkeylocker-backend`
- Frontend: `ghcr.io/misaalsingh/monkeylocker-frontend`
- Tags: `<git-sha-short>` (7 chars) + `latest`

### Notes
- Ensure GHCR packages are set to public (or configure imagePullSecrets in K8s)
- Use `docker/build-push-action@v5` for efficient builds with layer caching
- Use `docker/login-action@v3` for GHCR authentication

---

## Work Unit 2: Flux GitOps

### Goal
Install Flux CD in the cluster and bootstrap it with the homelab repo so that manifest changes in git are automatically applied to the cluster.

### Tasks

1. **Install Flux CLI** on k3s-server
   ```bash
   curl -s https://fluxcd.io/install.sh | sudo bash
   ```

2. **Bootstrap Flux** with the homelab repo
   ```bash
   flux bootstrap github \
     --owner=misaalsingh \
     --repository=homelab \
     --branch=main \
     --path=manifests/flux-system \
     --personal
   ```
   - This requires a GitHub personal access token (NEEDS_INPUT if not available)
   - Creates `manifests/flux-system/` with Flux components

3. **Create Kustomization resources** for existing manifests:
   - `manifests/flux-system/infra-kustomization.yaml` — watches `manifests/infra/`
   - `manifests/flux-system/waldo-kustomization.yaml` — watches `manifests/waldo/`
   - `manifests/flux-system/monkeylocker-kustomization.yaml` — watches `manifests/monkeylocker/`

4. **HelmRelease** for any Helm-managed components (Longhorn, cert-manager, etc.)
   - Create HelmRepository + HelmRelease manifests in `manifests/flux-system/`

### Notes
- Flux requires the repo to be accessible (public, or token with repo scope)
- Bootstrap is idempotent — safe to re-run
- After bootstrap, any `kubectl apply` changes will be overwritten by Flux — all changes must go through git

---

## Work Unit 3: Image Update Automation

### Goal
Configure Flux to automatically detect new container images in GHCR and update the manifests with new image tags.

### Tasks

1. **ImageRepository** — Tell Flux where to watch for images
   - `manifests/flux-system/image-repos.yaml`:
     ```yaml
     apiVersion: image.toolkit.fluxcd.io/v1beta2
     kind: ImageRepository
     metadata:
       name: monkeylocker-backend
       namespace: flux-system
     spec:
       image: ghcr.io/misaalsingh/monkeylocker-backend
       interval: 1m
     ---
     apiVersion: image.toolkit.fluxcd.io/v1beta2
     kind: ImageRepository
     metadata:
       name: monkeylocker-frontend
       namespace: flux-system
     spec:
       image: ghcr.io/misaalsingh/monkeylocker-frontend
       interval: 1m
     ```

2. **ImagePolicy** — Define which tags to track
   - `manifests/flux-system/image-policies.yaml`:
     ```yaml
     apiVersion: image.toolkit.fluxcd.io/v1beta2
     kind: ImagePolicy
     metadata:
       name: monkeylocker-backend
       namespace: flux-system
     spec:
       imageRepositoryRef:
         name: monkeylocker-backend
       filterTags:
         pattern: '^[a-f0-9]{7}$'
       policy:
         alphabetical:
           order: asc
     ```
     (Same pattern for frontend)

3. **ImageUpdateAutomation** — Auto-commit updated image refs back to repo
   - `manifests/flux-system/image-update-automation.yaml`:
     ```yaml
     apiVersion: image.toolkit.fluxcd.io/v1beta1
     kind: ImageUpdateAutomation
     metadata:
       name: monkeylocker-images
       namespace: flux-system
     spec:
       interval: 1m
       sourceRef:
         kind: GitRepository
         name: flux-system
       git:
         checkout:
           ref:
             branch: main
         commit:
           author:
             name: fluxcdbot
             email: fluxcdbot@users.noreply.github.com
           messageTemplate: 'chore(flux): update images to {{range .Changed.Changes}}{{.NewValue}}{{end}}'
         push:
           branch: main
       update:
         path: ./manifests
         strategy: Setters
     ```

4. **Add image policy markers** to existing deployment manifests
   - In deployment YAML files, add comments like:
     ```yaml
     image: ghcr.io/misaalsingh/monkeylocker-backend:latest # {"$imagepolicy": "flux-system:monkeylocker-backend"}
     ```

### Notes
- Image automation requires the `image-reflector-controller` and `image-automation-controller` — install if not part of default bootstrap
- The git commit author must have push access to the repo
- After setup, the flow is: CI pushes new image → Flux detects it → Flux patches manifest → Flux commits → Flux applies

---

## Output

Write all files to:
- `.github/workflows/` — CI pipeline YAML files
- `manifests/flux-system/` — Flux bootstrap output, Kustomizations, ImageRepository, ImagePolicy, ImageUpdateAutomation

Update existing deployment manifests to:
- Use GHCR image references instead of local registry
- Include Flux image policy markers

Update `SHARED_TASK_NOTES.md` with:
- CI/CD pipeline status
- Flux bootstrap status
- Image automation status
