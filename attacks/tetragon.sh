#!/bin/bash

set -u

NS=${NAMESPACE:-retail-store}

CURRENT_PHASE=$(kubectl get pod attacker -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null || true)
if [ -n "$CURRENT_PHASE" ] && [ "$CURRENT_PHASE" != "Running" ]; then
    kubectl delete pod attacker -n "$NS" --wait=true >/dev/null 2>&1
fi

kubectl get pod attacker -n "$NS" >/dev/null 2>&1 || kubectl run attacker -n "$NS" \
    --image=nicolaka/netshoot --restart=Never \
    --labels="app.kubernetes.io/name=ui,app.kubernetes.io/component=service" -- sleep 3600
kubectl wait -n "$NS" --for=condition=Ready pod/attacker --timeout=120s

fail=0
kubectl exec -n "$NS" attacker -- cat /etc/hostname >/dev/null 2>&1 && echo "PASS   normal read works :>" || { echo "FAIL   normal read broke :<"; fail=1; }
kubectl exec -n "$NS" attacker -- cat /etc/shadow >/dev/null 2>&1 && { echo "FAIL /etc/shadow readable :<"; fail=1; } || echo "PASS /etc/shadow not readable :>"
exit $fail
