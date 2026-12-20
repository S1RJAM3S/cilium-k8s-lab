#!/bin/bash

set -u
cd "$(dirname "$0")/.."
NS=${NAMESPACE:-retail-store}
POD=egress-test
pass=0; fail=0

kubectl apply -f policies/FQDN/ >/dev/null
kubectl get pod "$POD" -n "$NS" >/dev/null 2>&1 || kubectl run "$POD" -n "$NS" --image=curlimages/curl --restart=Never --overrides='{"spec":{"dnsConfig":{"options":[{"name":"ndots","value":"1"}]}}}' \
    --labels="demo=egress-test" -- sleep 3600 >/dev/null
kubectl wait -n "$NS" --for=condition=Ready "pod/$POD" --timeout=120s >/dev/null

try() { # Expect(allow|deny) url
  out=$(kubectl exec -n "$NS" "$POD" -- curl -m 8 -sI "$2" 2>/dev/null | head -1)
  if [ "$1" = allow ]; then [ -n "$out" ] && ok=1 || ok=0; else [ -z "$out" ] && ok=1 || ok=0; fi
  if [ $ok = 1 ]; then pass=$((pass+1)); echo "PASS  $1 $2 ${out:+-> $out}"
  else fail=$((fail+1)); echo "FAIL  $1 $2 -> ${out:-no answer}"; fi
}

try allow https://example.com
try deny https://kubernetes.io

echo; echo "$pass passed, $fail failed"
echo "Blocked flows seen by Hubble: "; hubble observe -n "$NS" --pod "$POD" --verdict DROPPED --last 5 2>/dev/null || true
[ $fail = 0 ]
