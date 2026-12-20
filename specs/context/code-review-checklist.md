# Code Review Checklist

Run these checks for each service. SSH into k3s-server first:
`ssh -J root@192.168.1.158 misaal@192.168.1.200`

## Standard Checks (run for every service)

### 1. Pod Status
```bash
sudo k3s kubectl -n <namespace> get pods
```
- PASS: All pods show `Running` with READY containers matching expected
- FAIL: Any pod in `CrashLoopBackOff`, `Pending`, `Error`, `ImagePullBackOff`

### 2. Container Logs
```bash
sudo k3s kubectl -n <namespace> logs deploy/<deployment-name> --tail=50
```
- PASS: Logs show successful startup, no `ERROR`, `panic`, `Traceback`
- FAIL: Logs contain errors, panics, or tracebacks

### 3. Service Endpoints
```bash
sudo k3s kubectl -n <namespace> get endpoints <service-name>
```
- PASS: Endpoints list shows pod IP:port
- FAIL: Endpoints are empty `<none>`

### 4. PVC Status
```bash
sudo k3s kubectl -n <namespace> get pvc
```
- PASS: All PVCs show `Bound`
- FAIL: Any PVC shows `Pending` or `Lost`

### 5. Connectivity Test
Depends on the service:
- HTTP service: `sudo k3s kubectl -n <namespace> exec deploy/<name> -- curl -s http://localhost:<port>/`
- gRPC service: `sudo k3s kubectl -n <namespace> exec deploy/<name> -- sh -c "echo > /dev/tcp/localhost/<port>"` (TCP check)
- Database: `sudo k3s kubectl -n <namespace> exec -it statefulset/<name> -- psql -U <user> -d <db> -c 'SELECT 1'`

## Response Format

Return EXACTLY one of:

```
RESULT: APPROVED
Checks passed:
- [list what you verified]
```

or

```
RESULT: REJECTED
Issues found:
- [specific issue 1 with the exact error message]
- [specific issue 2]
Remediation:
- [exact command or manifest fix for issue 1]
- [exact command or manifest fix for issue 2]
```
