CLUSTER?=cilium-lab
NAMESPACE?=retail-store
.PHONY: up down

up:
	kind create cluster --name $(CLUSTER) --config cluster/kind-config.yaml
	helm install cilium oci://quay.io/cilium/charts/cilium --version 1.20.5 -n kube-system -f cilium/values.yaml
	cilium status --wait --wait-duration=600s
	kubectl create namespace $(NAMESPACE)
	kubectl apply -n $(NAMESPACE) -f app/deployment.yaml
	kubectl wait -n $(NAMESPACE) --for=condition=available deployments --all --timeout=600s

down:
	kind delete cluster --name $(CLUSTER)
