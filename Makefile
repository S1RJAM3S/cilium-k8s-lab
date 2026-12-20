CLUSTER?=cilium-lab
NAMESPACE?=retail-store
POD?=attacker
SETUP?=
RUNS?=5
.PHONY: up down l34 policies-clear attack fqdn fqdn-clear dns dns-clear \
	tetragon tetragon-observe tetragon-block tetragon-events tetragon-test tetragon-clear demo \
	benchmark-base-up benchmark-base-down benchmark-run benchmark-clear benchmark-all

up:
	kind create cluster --name $(CLUSTER) --config cluster/kind-config.yaml
	helm install cilium oci://quay.io/cilium/charts/cilium --version 1.20.5 -n kube-system -f cilium/values.yaml
	cilium status --wait --wait-duration=1800s
	kubectl create namespace $(NAMESPACE) --dry-run=client -o yaml | kubectl apply -f -
	kubectl apply -n $(NAMESPACE) -f app/deployment.yaml
	kubectl wait -n $(NAMESPACE) --for=condition=available deployments --all --timeout=1800s
	kubectl wait -n $(NAMESPACE) --for=condition=Ready pods --all --timeout=1800s

down:
	kind delete cluster --name $(CLUSTER)

l34:
	kubectl apply -f policies/L3-4/

l7:
	kubectl apply -f policies/L7/

policies-clear:
	kubectl delete -f policies/L3-4/ -f policies/L7/ --ignore-not-found

attack:
	NAMESPACE=$(NAMESPACE) attacks/run.sh

fqdn:
	NAMESPACE=$(NAMESPACE) attacks/fqdn.sh

fqdn-clear:
	kubectl delete -f policies/FQDN/ --ignore-not-found
	kubectl delete pod egress-test -n $(NAMESPACE) --ignore-not-found --now

dns:
	kubectl apply -f policies/DNS/

dns-clear:
	kubectl delete -f policies/DNS/ --ignore-not-found

tetragon:
	helm repo update
	helm upgrade --install tetragon cilium/tetragon -n kube-system \
		--set tetragon.hostProcPath=/procHost
	kubectl rollout status -n kube-system ds/tetragon -w

tetragon-observe:
	kubectl apply -f policies/Tetragon/file-monitoring-observe.yaml

tetragon-block:
	kubectl apply -f policies/Tetragon/file-monitoring-block.yaml

tetragon-test:
	NAMESPACE=$(NAMESPACE) attacks/tetragon.sh

tetragon-clear:
	kubectl delete -f policies/Tetragon/ --ignore-not-found

demo:
	@$(MAKE) --no-print-directory tetragon
	@$(MAKE) --no-print-directory policies-clear && \
		$(MAKE) --no-print-directory fqdn-clear && \
		$(MAKE) --no-print-directory dns-clear
	@echo ""
	@echo "=== Attack Demo ==="
	@echo ""
	@echo "--- No policies ---"
	@$(MAKE) --no-print-directory attack
	@echo ""
	@echo "--- L3/4 ---"
	@$(MAKE) --no-print-directory l34
	@sleep 5
	@$(MAKE) --no-print-directory attack
	@echo ""
	@echo "--- L3/4 + L7 + Strict DNS ---"
	@$(MAKE) --no-print-directory l7
	@$(MAKE) --no-print-directory dns
	@sleep 5
	@$(MAKE) --no-print-directory attack
	@echo ""
	@echo "--- FQDN Demo ---"
	@$(MAKE) --no-print-directory fqdn
	@echo ""
	@echo "--- Tetragon Demo ---"
	@$(MAKE) --no-print-directory tetragon-block
	@$(MAKE) --no-print-directory attack
	@$(MAKE) --no-print-directory policies-clear && \
		$(MAKE) --no-print-directory fqdn-clear && \
		$(MAKE) --no-print-directory dns-clear && \
		$(MAKE) --no-print-directory tetragon-clear

benchmark-base-up:
	kind create cluster --config benchmarks/kind-base-config.yaml
	kubectl create namespace $(NAMESPACE) --dry-run=client -o yaml | kubectl apply -f -
	kubectl apply -n $(NAMESPACE) -f app/deployment.yaml
	kubectl wait -n $(NAMESPACE) --for=condition=available deployments --all --timeout=1800s
	kubectl wait -n $(NAMESPACE) --for=condition=Ready pods --all --timeout=1800s

benchmark-base-down:
	kind delete cluster --name base-lab

benchmark-run:
	NAMESPACE=$(NAMESPACE) benchmarks/run.sh "$(SETUP)" "$(RUNS)"

benchmark-clear:
	kubectl delete pod loadgen -n $(NAMESPACE) --ignore-not-found --now
	kubectl delete -f benchmarks/loadgen-policies.yaml --ignore-not-found

benchmark-all:
	$(MAKE) benchmark-base-up
	$(MAKE) benchmark-run SETUP=A-kindnet
	$(MAKE) benchmark-base-down
	$(MAKE) up
	$(MAKE) benchmark-run SETUP=B-cilium-nopolicy
	$(MAKE) l34 && $(MAKE) benchmark-run SETUP=C-cilium-l34
	$(MAKE) l7 && $(MAKE) benchmark-run SETUP=D-cilium-l7
	$(MAKE) down
