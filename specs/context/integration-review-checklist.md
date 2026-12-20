# Integration Review Checklist

SSH into k3s-server: `ssh -J root@192.168.1.158 misaal@192.168.1.200`

## Check 1: All Pods Running
```bash
sudo k3s kubectl get pods -A | grep -E '(waldo|monkeylocker|registry)'
```
- PASS: All pods Running, none in error state

## Check 2: All PVCs Bound
```bash
sudo k3s kubectl get pvc -A
```
- PASS: All PVCs show Bound

## Check 3: Backend → PostgreSQL
```bash
sudo k3s kubectl -n monkeylocker exec deploy/monkeylocker-backend -- python3 -c "
from services.db_connection import engine
with engine.connect() as conn:
    result = conn.execute('SELECT 1')
    print('DB connection OK')
"
```
- PASS: Prints "DB connection OK"
- ALT: If python exec fails, test from postgres side:
```bash
sudo k3s kubectl -n monkeylocker exec -it statefulset/postgres -- psql -U monkeylocker -d monkeylocker -c '\dt'
```

## Check 4: Backend → Waldo (gRPC reachability)
```bash
sudo k3s kubectl -n monkeylocker exec deploy/monkeylocker-backend -- sh -c "echo > /dev/tcp/waldo.waldo.svc.cluster.local/50051 && echo 'Waldo gRPC reachable'" 2>/dev/null || echo "Waldo gRPC NOT reachable"
```
- PASS: Prints "Waldo gRPC reachable"

## Check 5: Frontend Serves HTML
```bash
sudo k3s kubectl -n monkeylocker exec deploy/monkeylocker-frontend -- curl -s http://localhost/ | head -5
```
- PASS: Returns HTML content

## Check 6: Ingress — Frontend
```bash
curl -s -H 'Host: monkey.homelab.local' http://localhost/ | head -5
```
- PASS: Returns HTML content (same as frontend)

## Check 7: Ingress — Backend API
```bash
curl -s -H 'Host: api.monkey.homelab.local' http://localhost/
```
- PASS: Returns JSON with API info

## Check 8: Persistence Test
```bash
# Get a backend pod name
POD=$(sudo k3s kubectl -n monkeylocker get pod -l app=monkeylocker-backend -o jsonpath='{.items[0].metadata.name}')
# Delete it
sudo k3s kubectl -n monkeylocker delete pod $POD
# Wait for replacement
sleep 15
sudo k3s kubectl -n monkeylocker get pods -l app=monkeylocker-backend
# Check PVC still bound
sudo k3s kubectl -n monkeylocker get pvc monkeylocker-media
```
- PASS: New pod Running, PVC still Bound

## Check 9: No Bad Pods
```bash
sudo k3s kubectl get pods -A | grep -v Running | grep -v Completed | grep -v STATUS
```
- PASS: No output (all pods Running or Completed)

## Response Format

Return EXACTLY one of:

```
RESULT: APPROVED
All integration checks passed:
- [list each check and result]
```

or

```
RESULT: REJECTED
Failed checks:
- [Check N]: [exact error]
Passing checks:
- [list passing checks]
Root cause: [which service/connection is broken]
Remediation: [specific fix needed]
```
