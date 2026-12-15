#!/bin/bash

set -euo pipefail

SETUP=${1:?usage: run.sh <setup-label> [runs]}
RUNS=${2:-5}
NS=${NAMESPACE:-retail-store}
QPS=${QPS:-50}
CONNS=${CONNS:-5}
DURATION=${DURATION:-30s}
CWD="$(cd "$(dirname "$0")" && pwd)"
CSV="$CWD/results/results.csv"
[ -f "$CSV" ] || echo "setup,run,route,qps,ok_pct,p50_ms,p99_ms" > "$CSV"

# name:path
ROUTES=(
    "home:/home"
    "catalog:/catalog"
    "product:/catalog/a1258cd2-176c-4507-ade6-746dab5ad625"
    "cart:/cart"
    "checkout:/checkout"
    "topology:/topology"
)

if kubectl get ciliumnetworkpolicy default-deny -n "$NS" >/dev/null 2>&1; then
    kubectl apply -f "$CWD/loadgen-policies.yaml" >/dev/null
else
    kubectl delete -f "$CWD/loadgen-policies.yaml" --ignore-not-found >/dev/null 2>&1 || true
fi

# Client pod on a different worker node from the UI so the first hop crosses nodes
if ! kubectl get pod loadgen -n "$NS" >/dev/null 2>&1; then
    UI_NODE=$(kubectl get pod -n "$NS" -l app.kubernetes.io/name=ui,app.kubernetes.io/component=service \
        -o jsonpath='{.items[0].spec.nodeName}')
    OTHER=$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o name | sed 's|node/||' \
        | grep -vx "$UI_NODE" | head -1)
    kubectl run loadgen -n "$NS" --image=fortio/fortio --restart=Never --labels="app=loadgen" \
        --overrides="{\"spec\":{\"nodeName\":\"$OTHER\"}}" -- server
fi
kubectl wait -n "$NS" --for=condition=Ready pod/loadgen --timeout=120s

fort() { kubectl exec -n "$NS" loadgen -- fortio "$@"; }

for r in "${ROUTES[@]}"; do
    fort load -quiet -c "$CONNS" -qps "$QPS" -t 5s "http://ui${r#*:}" >/dev/null
done

for i in $(seq "$RUNS"); do
  for r in "${ROUTES[@]}"; do
    name=${r%%:*}; path=${r#*:}
    # ok_pct = share of responses with HTTP status 200-399 (connection errors count as failures)
    read -r qps ok p50 p99 < <(fort load -quiet -c "$CONNS" -qps "$QPS" -t "$DURATION" -json - "http://ui$path" | jq -r '
      [ .ActualQPS,
        (([.RetCodes | to_entries[] | select((.key|tonumber) >= 200 and (.key|tonumber) < 400) | .value] | add // 0)
          / .DurationHistogram.Count * 100),
        (.DurationHistogram.Percentiles[] | select(.Percentile==50) | .Value * 1000),
        (.DurationHistogram.Percentiles[] | select(.Percentile==99) | .Value * 1000)
      ] | @tsv')
    echo "$SETUP,$i,$name,$qps,$ok,$p50,$p99" | tee -a "$CSV"
  done
done
