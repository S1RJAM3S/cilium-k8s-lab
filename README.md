# Cloud networking for microservices with Kubernetes and Cilium

A lab that deploys the AWS [retail-store-sample-app](https://github.com/aws-containers/retail-store-sample-app) on a 3-node [kind](https://kind.sigs.k8s.io/) cluster with [Cilium](https://cilium.io/) as the CNI (eBPF datapath, kube-proxy replacement, Hubble observability), then applies policies to secure in layers then measures the cost:

1. Default deny in the application namespace (only DNS!)
2. Layer 3 + 4: Only the service-to-service edges the app needs, by label identity and port
3. Layer 7: Only the methods and paths each caller uses
4. Strict DNS: Pods may only look up the names the app needs
5. FQDN Egress: A test pod may only reach `example.com`
6. Tetragon: Applying runtime security so that reading sensitive files (`/etc/shadow`) in the UI container kills the process
8. Benchmark: Page latency with a baseline app, Cilium, Cilium + L3/4, Cilium with all policies


## Architecture

```
                          browser / loadgen
                                  |
                               ui (8080)
        +--------------+----------+-----------+---------------+
        |              |                      |               |
     catalog         carts                checkout -------> orders
        |              |                      |               |
   catalog-mysql  carts-dynamodb       checkout-redis  orders-postgresql
                                                        orders-rabbitmq
```

Every Service listens on port 80 and forwards to the pod's port 8080. Policies select pods by pair `app.kubernetes.io/name` and `app.kubernetes.io/component`, NOT by IP address.


## Setup

Use your favourite package manager here :> (pacman, apt,...)
```bash
sudo pacman install ansible git
git clone https://github.com/S1RJAM3S/cilium-k8s-lab.git && cd cilium-k8s-lab/
ansible-playbook ansible/setup.yaml -K
```

The playbook installs Docker, kind, kubectl, helm, the cilium and hubble CLIs, jq, make, and matplotlib, raises the inotify limits, adds the Cilium Helm repository and runs `make up`. Use `-e run_make_up=false` to skip the cluster.
Here's the list of all the tools used and their usecase:
| Tool | Used for |
|---|---|
| Docker | Runs the kind nodes |
| kind, kubectl, helm | Cluster, App, Cilium + Tetragon installation |
| cilium + hubble CLI | `cilium status` + `hubble observe` |
| jq | Parses benchmark output |
| python + matplotlib | Benchmark plots |


## Quickstart

```bash
make up    # kind cluster + Cilium + Hubble + App (may take a while :<)
cilium status    # Test your Cilium here! (Should be OK)
cilium hubble port-forward &    # Lets the CLI reach Hubble Relay
cilium hubble ui    # Hubble UI, please choose namespace retail-store
kubectl port-forward -n retail-store svc/ui 8080:80    # Shop at http://localhost:8080
make demo    # The full attack demo here!
```

Remove everything with `make down`


## Policies

| Directory | Content |
|---|---|
| `policies/L3-4/` | `default-deny` + 1 allow policy per component (ingress from the caller, egress to its dependencies) |
| `policies/L7/` | Similar, with `rules.http` (method + path regex) on each service's ingress |
| `policies/DNS/` | `default-deny` again, but DNS lookups are limited to the 9 Service names |
| `policies/FQDN/` | `toFQDNs: example.com` plus a DNS rule for a test pod labelled `demo=egress-test` |
| `policies/Tetragon/` | `TracingPolicyNamespaced` that kills a process in the `ui` pods reading `/etc/shadow`, `/etc/sudoers`, `/root/.ssh` |

Apply with `make <policies>` (See Makefile for further information), clear with `make clear-<policies>`

Allowed calls:

| Caller | Callee | Port | L7 routes |
|---|---|---|---|
| ui | catalog | 8080 | GET /topology, /catalog/products, /catalog/products/{id}, /catalog/size, /catalog/tags, /catalog/search |
| ui | carts | 8080 | GET /topology; GET, DELETE /carts/{id}; POST /carts/{id}/items; DELETE /carts/{id}/items/{item} |
| ui | checkout | 8080 | GET /topology, GET /checkout/{id}, POST /checkout/{id}/update, POST /checkout/{id}/submit |
| ui | orders | 8080 | GET /topology only |
| checkout | orders | 8080 | POST /orders |
| catalog | catalog-mysql | 3306 | L4 only |
| carts | carts-dynamodb | 8000 | L4 only |
| orders | orders-postgresql / orders-rabbitmq | 5432 / 5672 | L4 only |
| checkout | checkout-redis | 6379 | L4 only |


## Demo: Attacks and Policies

`make demo` installs Tetragon, then runs the whole sequence and prints each probe's result:
no policy, L3/L4, L3/L4 + L7 + strict DNS, the FQDN demo, then Tetragon. Also checkout `make attack`,
`make fqdn`, `make tetragon-test` for individual tests :> (Remember to keep cilium hubble port-forward` running so the `hubble observe` output appears!)

The attacker is a pod that carries the `ui` labels, simulating the scenario where the `ui` container had been compromised.

| ID | Probe | ATT&CK | No policy | L3/L4 | + L7 + strict DNS | + Tetragon |
|---|---|---|---|---|---|---|
| A1 | connect to `carts-dynamodb:8000` | T1210 | OPEN | BLOCKED | BLOCKED | BLOCKED |
| A2 | `GET http://orders/orders` (a route the UI never uses) | T1210 | OPEN | OPEN | BLOCKED (HTTP 403) | BLOCKED |
| A3 | HTTPS to `example.com` | T1048 | OPEN | BLOCKED | BLOCKED | BLOCKED |
| A4 | DNS lookup of an arbitrary name (`*.exfil.example.org`) | T1071.004 | OPEN | OPEN | BLOCKED (REFUSED) | BLOCKED |
| A5 | `cat /etc/shadow` in the container | T1552 | OPEN | OPEN | OPEN | BLOCKED (killed) |

A2 stays open at L3/L4 because the UI must reach `orders` for its topology page, and only L7 can distinguish between `/topology` from `/orders`. A4 is closed by listing the exact names that may be resolved; Cilium's DNS proxy answers `REFUSED` for everything else. A5 is a host-level action, hence runtime policies (Tetragon) is needed.
Watch drops live with `hubble observe -n retail-store --verdict DROPPED -f`

`make fqdn` starts a pod labelled `demo=egress-test` and checks that `https://example.com` and `https://kubernetes.io` does not.


## Benchmark

A `fortio` client pod requests six UI pages (`/home`, `/catalog`, `/catalog/<id>`, `/cart`, `/checkout`, `/topology`) at a fixed 50 requests per second over 5 connections for 30 seconds, 5 runs per route and setup, after a 5-second warm-up. The UI then calls catalog, carts, checkout, and orders so every backend edge and every L7 rule is tested. The client runs on a different worker node from the UI. Latency percentiles come from fortio's JSON, `ok_pct` is the share of responses with status 200 to 399.

| Setup | Cluster | Policies |
|---|---|---|
| A-kindnet | `base-lab`, kindnet + kube-proxy | none |
| B-cilium-nopolicy | `cilium-lab` | none |
| C-cilium-l34 | `cilium-lab` | default-deny + L3/L4 |
| D-cilium-l7 | `cilium-lab` | default-deny + L3/L4 + L7 HTTP |

```bash
make benchmark-all    # Full benchmark (Very long!)
# Or step by step:
make benchmark-base-up && make benchmark-run SETUP=A-kindnet && make benchmark-base-down
make up && make benchmark-run SETUP=B-cilium-nopolicy
make l34 && make benchmark-run SETUP=C-cilium-l34
make l7  && make benchmark-run SETUP=D-cilium-l7
python benchmarks/plots.py    # See benchmarks/results/summary.png
```

Results (median p50 latency in ms over 5 runs, all responses OK, achieved rate about 49.9 req/s):
 
| Route | A kindnet | B Cilium | C + L3/L4 | D + L7 |
|---|---|---|---|---|
| home | 14.4 | 16.7 | 16.3 | 21.8 |
| catalog | 17.8 | 20.2 | 18.6 | 27.5 |
| product | 20.1 | 23.7 | 23.4 | 31.5 |
| cart | 8.0 | 8.7 | 8.4 | 11.2 |
| checkout | 20.8 | 22.1 | 21.5 | 28.0 |
| topology | 10.2 | 10.8 | 10.3 | 13.3 |
| **mean** | **15.2** | **17.0** | **16.4** | **22.2** |

L3/L4 policy adds no measurable latency over plain Cilium, while L7 adds about 6 ms on average (~25-35%) because requests pass through Cilium's Envoy proxy. Cilium itself is about 2 ms slower than the default stack.


## Limitations :<

- The strict DNS whitelist is manual and must be updated whenever the app gets a new dependency. The default `default-deny` allows any name
- Anyone who can create a pod with the `ui` label gets the UI's rights (labels are identities). Production would need admission control and Kubernetes RBAC.
- L7 rules are also manual. The paths were dervied from the app's OpenAPI specs and code, a new app version would need the list reviewed.
- L7 costs latency (see benchmark)
- Tetragon covers only what its policy lists (three sensitive paths in the `ui` pods) and needs the host `/proc` mounted into the kind nodes


## References
 
- Cilium documentation: https://docs.cilium.io/
- Hubble: https://docs.cilium.io/en/stable/observability/hubble/
- Cilium L7 policy: https://docs.cilium.io/en/stable/security/policy/layer7/
- retail-store-sample-app: https://github.com/aws-containers/retail-store-sample-app
- kind: https://kind.sigs.k8s.io/
- MITRE ATT&CK: https://attack.mitre.org/
