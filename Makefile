CLUSTER?=cilium-lab
NAMESPACE?=retail-store
.PHONY: up down l34 policies-clear attack fqdn fqdn-clear demo

up:
	kind create cluster --name $(CLUSTER) --config cluster/kind-config.yaml
	helm install cilium oci://quay.io/cilium/charts/cilium --version 1.20.5 -n kube-system -f cilium/values.yaml
	cilium status --wait --wait-duration=1800s
	kubectl create namespace $(NAMESPACE)
	kubectl apply -n $(NAMESPACE) -f app/deployment.yaml
	kubectl wait -n $(NAMESPACE) --for=condition=available deployments --all --timeout=1800s

down:
	kind delete cluster --name $(CLUSTER)

l34:
	kubectl apply -f policies/L3-4/

l7:
	kubectl apply -f policies/L7/

policies-clear:
	kubectl delete -f policies/L3-4 -f policies/L7/ --ignore-not-found

attack:
	NAMESPACE=$(NAMESPACE) attacks/run.sh

fqdn:
	NAMESPACE=$(NAMESPACE) attacks/fqdn.sh

fqdn-clear:
	kubectl delete -f policies/FQDN/ --ignore-not-found
	kubectl delete pod egress-test -n $(NAMESPACE) --ignore-not-found --now

demo:
	$(MAKE) policies-clear && $(MAKE) fqdn-clear
	echo "Attack Demo:"""
	echo "No policies:"
	$(MAKE) attack
	echo "L3/4"
	$(MAKE) l34 && $(MAKE) attack
	echo "L3/4 + L7"
	$(MAKE) l7 && $(MAKE) attack
	echo "FQDN Demo:"
	$(MAKE) fqdn
	$(MAKE) policies-clear && $(MAKE) fqdn-clear

