CLUSTER=cilium-lab
.PHONY: up down

up:
	kind create cluster --config cluster/kind-config.yaml
	helm install cilium oci://quay.io/cilium/charts/cilium --version 1.20.5 -n kube-system -f cilium/values.yaml
	cilium status --wait --wait-duration=600s
	kubectl create namespace retail-store
	kubectl apply -n retail-store -f app/deployment.yaml
	kubectl wait -n retail-store --for=condition=available deployments --all --timeout=600s

down:
	kind delete cluster --name $(CLUSTER)
