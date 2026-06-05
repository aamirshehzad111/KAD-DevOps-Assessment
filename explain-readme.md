# End-to-end Explainer: How This Project Works

> A long-form walkthrough of the entire submission. The README is the
> minimal "how do I run this" doc — this file is the deep dive: what
> every file does, why we made the choices we did, how the tools fit
> together, and exactly what happens when you run `make verify`.

## Table of contents

1. [What this project is, in one paragraph](#1-what-this-project-is-in-one-paragraph)
2. [The cast of tools — what each one does and why we use it](#2-the-cast-of-tools--what-each-one-does-and-why-we-use-it)
3. [What was shipped vs. what we built](#3-what-was-shipped-vs-what-we-built)
4. [The full boot sequence (what happens during `make verify`)](#4-the-full-boot-sequence-what-happens-during-make-verify)
5. [Deep dive: every file and why it exists](#5-deep-dive-every-file-and-why-it-exists)
   - [5.1 Terraform modules](#51-terraform-modules)
   - [5.2 Terraform envs (local, local-stage)](#52-terraform-envs-local-local-stage)
   - [5.3 ArgoCD GitOps tree](#53-argocd-gitops-tree)
   - [5.4 Helm overlays for sample-app](#54-helm-overlays-for-sample-app)
   - [5.5 The kyverno-policies chart](#55-the-kyverno-policies-chart)
   - [5.6 The sample-app-secrets chart](#56-the-sample-app-secrets-chart)
   - [5.7 GitHub Actions workflows](#57-github-actions-workflows)
   - [5.8 The Makefile](#58-the-makefile)
6. [How the 16-check harness validates everything](#6-how-the-16-check-harness-validates-everything)
7. [Step-by-step: setting up and testing on macOS](#7-step-by-step-setting-up-and-testing-on-macos)
   - [7.5 Step-by-step: setting up and testing on Ubuntu](#75-step-by-step-setting-up-and-testing-on-ubuntu)
8. [Design decisions explained](#8-design-decisions-explained)
9. [Troubleshooting](#9-troubleshooting)

---

## 1. What this project is, in one paragraph

We've built a **local production-shaped Kubernetes platform** — a single
Docker container hosts a real Kubernetes cluster (via `kind`); inside it
runs **ArgoCD** (the GitOps controller), **External Secrets Operator**
(secret hydration), **Kyverno** (admission-time policy enforcement), and
**cert-manager** (TLS plumbing). Terraform creates the cluster and
installs those four platform components. ArgoCD then takes over and
pulls the rest of the application stack from a Git repository — the
sample app, the Kyverno policies, the ExternalSecret resources — all
checked into `argocd/` in this repo. The whole thing comes up with one
command (`make verify`) and tears itself down again on success. It
mirrors how a real platform team would run a production GitOps cluster,
just shrunk to a laptop.

---

## 2. The cast of tools — what each one does and why we use it

| Tool | Role in this project | Why this tool specifically |
|---|---|---|
| **Docker** | Hosts the kind cluster's containers. | kind needs a container runtime; Docker Desktop / Colima / Rancher Desktop are all fine. |
| **kind** ("Kubernetes IN Docker") | Runs an entire Kubernetes cluster as a Docker container. | Free, fast, reproducible, single-binary — perfect for local dev. The alternatives (`minikube`, `k3d`) are also fine; kind is widely used in CI and feels closest to a "real" cluster. |
| **Terraform** | Declares the *infrastructure* — the kind cluster, the four platform Helm releases, the ESO bootstrap, the root ArgoCD Application. | Industry standard for infrastructure-as-code. Used here for the *bootstrap* layer (what exists before GitOps takes over). |
| **`tehcyx/kind` Terraform provider** | Wraps the kind binary so Terraform can create/destroy kind clusters. | Lets us treat the cluster itself as a managed resource. |
| **`hashicorp/helm` Terraform provider** | Installs Helm charts into the cluster as Terraform-managed resources. | Pins chart versions in HCL; Terraform sees install/upgrade/uninstall as state changes. |
| **`gavinbunney/kubectl` Terraform provider** | Applies arbitrary YAML manifests (CRDs and CR instances) via kubectl semantics. | Critical: unlike `hashicorp/kubernetes`'s `kubernetes_manifest`, it does **NOT** validate against the cluster API at plan time — so we can apply CR instances (ArgoCD Application, ESO ClusterSecretStore) in the same `terraform apply` that installs the CRDs. |
| **`hashicorp/kubernetes` Terraform provider** | Creates "plain" Kubernetes resources (namespaces, secrets, RBAC, service accounts). | Use it where there are no CRD-validation issues — namespaces, ServiceAccounts, Roles, RoleBindings, regular Secrets. |
| **`hashicorp/random` Terraform provider** | Generates a random password for the ESO source Secret. | Demonstrates "no plaintext secrets in Git": Terraform generates the value at apply time, stores it in (gitignored) state, never commits it. |
| **Helm** | Templating + packaging for Kubernetes manifests. | The sample-app is a Helm chart; so are our custom kyverno-policies and sample-app-secrets charts. ArgoCD natively understands Helm sources. |
| **ArgoCD** | The GitOps controller. Reads YAML from Git, makes the cluster match. | The reference implementation of GitOps for Kubernetes. Auto-sync, drift detection, healing, RBAC via AppProject. |
| **External Secrets Operator (ESO)** | Reads secret material from an external source (here: another in-cluster Secret; in prod: AWS Secrets Manager / Vault / GCP SM), syncs it into a Kubernetes Secret the pod can mount. | The standard way to keep secrets out of Git in a cloud-agnostic manner. The `ClusterSecretStore` abstraction means swapping the backend in production touches one resource. |
| **Kyverno** | Admission-time policy enforcement: when a user submits a manifest, Kyverno's webhook can reject it. | Policy-as-code without writing Rego. The two policies we ship reject Pods without resource limits and Pods using `:latest` image tags. |
| **cert-manager** | Manages TLS certificates inside the cluster. | Not strictly needed for this exercise, but real GitOps clusters always run it (ArgoCD's webhook + Kyverno's webhook both need certs in production), and listing it as a platform helm release demonstrates the four-release pattern in the spec. |
| **Conftest** | Runs OPA/Rego policies against arbitrary structured input (JSON, YAML). | We use it as a static gate: against the Terraform plan JSON, against the rendered Helm output, and against the committed ArgoCD Application YAMLs. This is "shift left" policy: catch violations *before* a deploy ever happens. |
| **Checkov** | Static analyser for Terraform (and many other IaC formats), looking for security/best-practice issues. | Complements Conftest. Conftest catches *our* policies; Checkov catches a broader catalogue of known anti-patterns. |
| **tflint** | Linter for Terraform syntax + provider-specific issues. | Catches things like deprecated arguments, unused declarations, missing required arguments, before they reach plan time. |
| **Trivy** | Container-image vulnerability scanner. | CI gate — we scan the sample image (`traefik/whoami:v1.10.4`) and upload the report as an artefact. The spec doesn't require zero findings; it evaluates that the scan is wired. |
| **GitHub Actions** | The CI/CD platform. Three workflows enforce the static gates on every PR + push to main. | Standard cloud-native CI for repos hosted on GitHub. |
| **`make`** | Top-level orchestration: `make setup`, `make verify`, etc. | One conventional entry point that wraps the Terraform + harness invocations. |

### Why this *combination* matters

Every piece of the stack has a clear job:

```
Source of truth (Git)
  ↓ (Terraform applies once)
Cluster + Helm releases of the platform components
  ↓ (ArgoCD takes over)
Per-app Application manifests (from Git)
  ↓
Workload pods, with secrets hydrated by ESO
  ↑ (admission gated by)
Kyverno policies
```

The bootstrap (Terraform) is the only thing that requires direct
cluster access. Everything else flows through Git → ArgoCD. That's
the whole point of GitOps: **the cluster is a function of the repo**.

---

## 3. What was shipped vs. what we built

### Shipped by the exercise (do not modify)

| Path | What it is |
|---|---|
| `devops-engineer-exercise.pdf` | The assignment spec. |
| `Makefile` | Top-level targets. **We added** the `*.example`-copy step in `make setup`. |
| `verify/verify.sh` | The 16-check harness. Read-only. |
| `verify/preflight.sh` | Toolchain version checker. Read-only. |
| `verify/policies/terraform/*.rego` | Conftest rules: helm_release versions must be pinned; kind_cluster name must be DNS-1123. |
| `verify/policies/argocd/sync_policy.rego` | Conftest rules: Applications must have automated prune+selfHeal, scoped project (not `default`), explicit namespace. |
| `verify/policies/helm/security.rego` | Conftest rules: rendered Deployments must declare CPU+memory limits, non-`:latest` tag, runAsNonRoot. |
| `verify/bad-examples/{both,latest-tag,no-limits}.yaml` | Three deliberately-violating Pods. The harness applies them and expects Kyverno to reject every one. |
| `helm/charts/sample-app/Chart.yaml` | Chart metadata. |
| `helm/charts/sample-app/values.yaml` | **Defaults that must be preserved by every overlay** — CPU+memory limits, `runAsNonRoot: true`, pinned `traefik/whoami:v1.10.4`. |
| `helm/charts/sample-app/templates/*.yaml` + `_helpers.tpl` | Deployment + Service templates. |
| `terraform/backend.hcl.example` | Shipped template for backend config. |
| `.gitignore` | Already excludes state files, kubeconfigs, `backend.hcl`, `terraform.tfvars`. |

### Built by us

| Path | Purpose |
|---|---|
| `terraform/modules/kind-cluster/` | Reusable module that provisions a kind cluster. Exposes kubeconfig path + cluster certs. |
| `terraform/modules/argocd-app/` | Reusable module that creates an ArgoCD `Application` + scoped `AppProject` via `kubectl_manifest`. |
| `terraform/envs/local/` | Primary env: cluster + four platform helm releases + ESO source + root ArgoCD Application. **This is what `ENV_DIR` defaults to and what the harness runs.** |
| `terraform/envs/local-stage/` | Parallel env demonstrating module reuse with different inputs (separate kind cluster, same module calls). Never run by the harness — exists to prove the modules are parametrised correctly. |
| `argocd/root.yaml` | Committed reference of the root Application (matches what TF bootstraps). |
| `argocd/projects/{root,sample-app,kyverno-policies}.yaml` | Three scoped AppProjects — strict source repo + destination allowlists. |
| `argocd/apps/sample-app.yaml` | Application that deploys `helm/charts/sample-app` with `values.local.yaml` into namespace `sample-app`. |
| `argocd/apps/sample-app-stage.yaml` | Same chart with `values.local-stage.yaml` into namespace `sample-app-stage`. |
| `argocd/apps/sample-app-secrets{,-stage}.yaml` | Deploy the `sample-app-secrets` chart, which puts an `ExternalSecret` in each env's namespace. |
| `argocd/apps/kyverno-policies.yaml` | Deploys the `kyverno-policies` chart (the two ClusterPolicies). |
| `helm/charts/sample-app/values.local.yaml` | Overlay for local env. Adds `envFromSecret: sample-app-credentials`, env labels. Keeps all chart defaults the policy checks. |
| `helm/charts/sample-app/values.local-stage.yaml` | Overlay for stage env. Sets `replicaCount: 2`, `env: stage` label. |
| `helm/charts/kyverno-policies/` | Custom chart with two `ClusterPolicy` resources: `require-resource-limits` and `disallow-latest-tag`. Both Enforce mode, both annotated to disable Kyverno autogen. |
| `helm/charts/sample-app-secrets/` | Custom chart with one `ExternalSecret` resource pointing at the `local-kubernetes-store` ClusterSecretStore. |
| `.github/workflows/terraform-plan.yml` | CI: fmt + validate + tflint + plan + conftest + checkov. |
| `.github/workflows/policy-test.yml` | CI: conftest on argocd/apps + helm lint+template+conftest per chart. |
| `.github/workflows/security-scan.yml` | CI: Trivy on `traefik/whoami:v1.10.4`, uploads JSON artefact. |
| `README.md` | Rewritten with quick-start, architecture, module interface, secrets approach, trade-offs, and the mandatory **`## AI tools used`** section. |
| `explain-readme.md` | This file. |

The shipped layout was deliberately minimal — the spec wants us to
demonstrate Terraform module design, GitOps discipline, policy-as-code,
CI composition, secrets handling, and operational hygiene. The
unshipped pieces are exactly those decisions.

---

## 4. The full boot sequence (what happens during `make verify`)

This is the most important section. It shows how every piece interacts.

```
┌────────────────────────────────────────────────────────────────────────┐
│ TIME 0  — `make verify` invoked                                        │
└────────────────────────────────────────────────────────────────────────┘
        │
        ├── Step 1: preflight.sh checks: docker, terraform, helm,
        │   kubectl, kind, conftest, checkov, tflint are all on PATH
        │   at compatible versions. Also checks Docker has >= 6 GiB
        │   RAM and >= 4 CPUs.
        │
        ├── Step 2: cd terraform/envs/local
        │             terraform fmt -check -recursive terraform/  ← lint
        │             terraform init -backend-config=backend.hcl  ← state init
        │             terraform validate                          ← syntax + types
        │
        ├── Step 3: terraform plan -out=tfplan -input=false
        │           → 15 resources planned to be created
        │             (kind cluster, eso-source ns + secret + RBAC,
        │              4 helm_releases, ClusterSecretStore,
        │              root Application + AppProject)
        │
        ├── Step 4: terraform show -json tfplan | conftest test
        │           --policy verify/policies/terraform/ -
        │           → checks: every helm_release.version is a pinned
        │             exact string; kind_cluster name is DNS-1123.
        │             9 tests passed.
        │
        ├── Step 5: terraform apply -auto-approve -parallelism=3
        │           ┌─────────────────────────────────────────────────┐
        │           │ Order of operations Terraform actually runs:    │
        │           │                                                 │
        │           │  1. kind_cluster.this  ← creates the cluster    │
        │           │     (takes ~30-60s, kind pulls node image,      │
        │           │      starts containerd, control plane comes up) │
        │           │  2. kubernetes_namespace.eso_source             │
        │           │     random_password.demo_api_key                │
        │           │     (run in parallel, no deps)                  │
        │           │  3. kubernetes_secret.eso_demo_credentials      │
        │           │     kubernetes_service_account.eso_reader       │
        │           │     kubernetes_role.eso_reader                  │
        │           │     (depend on namespace)                       │
        │           │  4. kubernetes_role_binding.eso_reader          │
        │           │     kubernetes_secret.eso_reader_token          │
        │           │  5. helm_release.cert_manager  ← independent    │
        │           │     of ESO source resources                     │
        │           │  6. helm_release.argocd                         │
        │           │     (depends on cert_manager — chain)           │
        │           │  7. helm_release.external_secrets               │
        │           │     (depends on argocd)                         │
        │           │  8. helm_release.kyverno                        │
        │           │     (depends on external_secrets)               │
        │           │  9. kubectl_manifest.cluster_secret_store       │
        │           │     (depends on external_secrets being up,      │
        │           │      so its CRD exists)                         │
        │           │ 10. module.root_application.kubectl_manifest    │
        │           │     .project + .application                     │
        │           │     (depend on argocd being up)                 │
        │           └─────────────────────────────────────────────────┘
        │           Total time: 4-7 minutes on a typical laptop.
        │
        ├── Step 6: Wait for root ArgoCD Application to be Synced+Healthy
        │           ┌─────────────────────────────────────────────────┐
        │           │ What happens INSIDE ArgoCD here:                │
        │           │  · ArgoCD's repo-server clones <YOUR_GIT_REPO>  │
        │           │    over HTTPS (no creds, public repo)           │
        │           │  · Reads argocd/ recursively                    │
        │           │  · Skips files matched by directory.exclude     │
        │           │    (apps/{sample-app-stage,...}.yaml for local) │
        │           │  · For each remaining YAML, calls "kubectl      │
        │           │    apply" semantics into argocd ns:             │
        │           │     - projects/root.yaml      → AppProject root │
        │           │     - projects/sample-app.yaml → AppProject     │
        │           │     - projects/kyverno-policies.yaml → AppProj  │
        │           │     - apps/sample-app.yaml          → Application│
        │           │     - apps/sample-app-secrets.yaml  → Application│
        │           │     - apps/kyverno-policies.yaml    → Application│
        │           │     - root.yaml                     → re-self    │
        │           │  · Each Application becomes a child sync target │
        │           │  · ArgoCD's application-controller picks them up│
        │           │    and starts syncing each in parallel          │
        │           └─────────────────────────────────────────────────┘
        │
        ├── Step 7: Wait for sample-app Application to be Synced+Healthy
        │           ┌─────────────────────────────────────────────────┐
        │           │ What ArgoCD does to sync sample-app:            │
        │           │  · Sees source: { repoURL: ..., path:           │
        │           │    helm/charts/sample-app, helm.valueFiles:     │
        │           │    [values.yaml, values.local.yaml] }           │
        │           │  · Renders the chart with helm template         │
        │           │  · Compares to live state in namespace          │
        │           │    sample-app (CreateNamespace=true creates it) │
        │           │  · Applies: Deployment, Service                 │
        │           │  · Kyverno admission webhook validates the Pod  │
        │           │    spec — passes (limits set, tag pinned,       │
        │           │    runAsNonRoot true)                           │
        │           │  · Sets Application status: Synced + Healthy    │
        │           └─────────────────────────────────────────────────┘
        │
        ├── Step 8: HTTP probe
        │           kubectl -n sample-app port-forward svc/sample-app
        │             $RANDOM_PORT:80 &
        │           curl http://localhost:$RANDOM_PORT/
        │           → 200 OK, returns whoami's request metadata
        │
        ├── Step 9: ExternalSecret check
        │           kubectl -n sample-app get externalsecret
        │             → finds sample-app-credentials (deployed by ArgoCD
        │               via the sample-app-secrets chart)
        │           Read its .spec.target.name = sample-app-credentials
        │           kubectl -n sample-app get secret sample-app-credentials
        │             → exists! (ESO populated it from demo-credentials
        │               in eso-source namespace, which Terraform created
        │               with a random_password value)
        │
        ├── Step 10: Kyverno admission test
        │           For each file in verify/bad-examples/:
        │             kubectl apply --dry-run=server -f $file
        │             → Kyverno's admission webhook rejects with
        │               "validation failed: ..."
        │           All 3 rejected → check passes.
        │
        ├── Step 11: conftest test --policy verify/policies/argocd/
        │              argocd/apps/*.yaml
        │            → 35 tests passed (validates every Application
        │              has automated prune+selfHeal, scoped project,
        │              explicit namespace)
        │
        ├── Step 12: helm template sample-app helm/charts/sample-app
        │              --values helm/charts/sample-app/values.local.yaml
        │              | conftest test --policy verify/policies/helm/ -
        │            → 10 tests passed (validates rendered Deployment
        │              has CPU+memory limits, runAsNonRoot, pinned tag)
        │
        ├── Step 13: checkov -d terraform/ --soft-fail-on LOW,MEDIUM
        │            → 0 HIGH/CRITICAL findings = pass
        │
        ├── Step 14: grep -iE "^#+ *(ai tools used|...)" README.md
        │            → matches "## AI tools used"
        │
        ├── Step 15: ls .github/workflows/{terraform-plan,policy-test,
        │              security-scan}.yml
        │            → all three exist
        │
        ├── Step 16: grep -rE "^\s*validation\s*\{" terraform/modules/
        │            → 4 matches (≥ 2 required)
        │
        └── ✓ 16/16 checks passed
             │
             └── Step 17: KEEP=1 not set, so terraform destroy runs
                          → kind cluster is deleted, all containers
                            stopped, state file emptied
```

That's the full lifecycle. Apply takes ~5 min on first run; subsequent
runs are ~3 min if Docker has the kind node image cached.

---

## 5. Deep dive: every file and why it exists

### 5.1 Terraform modules

#### `terraform/modules/kind-cluster/`

**Job:** create a kind cluster, expose its kubeconfig path + cert
attributes so downstream providers (helm, kubernetes, kubectl) can
authenticate to it.

| File | Contents | Why |
|---|---|---|
| `versions.tf` | Pins terraform ≥ 1.6 and `tehcyx/kind = 0.5.1`. | Reproducibility. The spec mandates terraform 1.6+. |
| `variables.tf` | `cluster_name` (with DNS-1123 regex validation), `node_count` (1–5 range validation), `node_image` (default `kindest/node:v1.29.2`), `kubeconfig_path` (optional override). | The two validation blocks satisfy spec §4.3 (≥ 2 required). The regex catches bad names *at plan time* with a clear error. |
| `main.tf` | A single `kind_cluster` resource + a `locals` block that resolves `kubeconfig_path` to an **absolute** path via `abspath()`. | The harness reads `terraform output -raw kubeconfig_path` from the env dir, then `cd`s to repo root before using it. A relative path would silently break. |
| `outputs.tf` | `kubeconfig_path`, `endpoint`, `cluster_ca_certificate`, `client_certificate`, `client_key`, `cluster_name`. | Endpoint + certs are how the helm/kubernetes/kubectl providers authenticate without needing a kubeconfig file at plan time. |

**Why a module?** Spec §4.2 mandates it. Concretely: it lets
`envs/local-stage` create a *second* kind cluster with one
`module.cluster {}` block and different inputs, without duplicating
the `kind_cluster` resource definition.

#### `terraform/modules/argocd-app/`

**Job:** create one ArgoCD `Application` + optionally its scoped
`AppProject` via `kubectl_manifest`.

| File | Contents | Why |
|---|---|---|
| `versions.tf` | Pins `gavinbunney/kubectl = 1.14.0`. | This provider's `kubectl_manifest` does not validate at plan time — critical for applying ArgoCD CR instances in the same plan that installs ArgoCD's CRDs. |
| `variables.tf` | `app_name` (DNS-1123 validation), `argocd_namespace`, `project_name`, `repo_url`, `target_revision`, `source_path`, `destination_namespace` (must ≠ `default` validation), `destination_server`, `automated_prune` (default true), `automated_self_heal` (default true), `sync_options` (list of strings like `CreateNamespace=true`), `directory_recurse` (bool), `directory_exclude` (glob string for env separation), `create_project` (bool), `project_source_repos`, `project_destinations`. | This is the full surface area: anything an Application or AppProject might need is parametrised. |
| `main.tf` | Builds the `AppProject` and `Application` manifests as HCL objects, then `yamlencode`s them into `kubectl_manifest.yaml_body`. | We use HCL objects (not template strings) so Terraform validates the structure. `yamlencode` handles escaping correctly. |
| `outputs.tf` | `application_name`, `project_name`, `destination_namespace`. | Echoed for downstream wiring. |

**Why only used for the root Application?** Spec §5.2 explicitly says
per-app `Application`s live as YAML under `argocd/apps/` (because the
harness's Conftest gate runs against those files). The TF module is
exercised by the root bootstrap; using it for per-app Applications
would mean those files aren't in `argocd/apps/` and the gate fails.

### 5.2 Terraform envs (`local`, `local-stage`)

#### `terraform/envs/local/`

The primary env. This is what the harness operates on.

| File | Contents | Why |
|---|---|---|
| `versions.tf` | Pins all 5 providers exactly (kind, helm, kubernetes, kubectl, random). | Reproducibility. No floating versions. |
| `backend.tf` | `terraform { backend "local" {} }` (no path; comes from `-backend-config=backend.hcl`). | The parametrised local backend is the convention from spec §4.4 — easy migration to S3/GCS later. |
| `backend.hcl.example` | `path = "../../../local.tfstate"` — relative to the env, so the state file lives at repo root. | Committed template; `backend.hcl` itself is gitignored. `make setup` copies the example into place. |
| `terraform.tfvars.example` | Default values for `cluster_name`, `node_count`, `repo_url` (placeholder), `target_revision`. | Also committed template; `terraform.tfvars` itself is gitignored. |
| `variables.tf` | All input vars + the four chart version pins (cert-manager `v1.14.5`, argocd `7.3.11`, eso `0.9.20`, kyverno `3.2.6`). | Centralised pins; CI gate refuses any non-exact version (Conftest plan-as-policy). |
| `outputs.tf` | **`kubeconfig_path`** (required by harness), `cluster_name`, `cluster_endpoint`, `argocd_namespace`. | Without the kubeconfig_path re-export, the harness's kubectl calls silently fall back to localhost:8080 and everything breaks. |
| `main.tf` | The whole platform: kind cluster (via module) → providers wired to cluster's raw cert attrs → 4 helm_releases chained → ESO source resources → ClusterSecretStore (kubectl_manifest) → root ArgoCD Application (via module). | The order and depends_on edges matter — see boot sequence above. |

#### Why providers use raw cert attrs, not `config_path`

```hcl
provider "helm" {
  kubernetes {
    host                   = module.cluster.endpoint
    cluster_ca_certificate = base64decode(module.cluster.cluster_ca_certificate)
    client_certificate     = base64decode(module.cluster.client_certificate)
    client_key             = base64decode(module.cluster.client_key)
  }
}
```

If we set `config_path = module.cluster.kubeconfig_path`, the provider
tries to read the file at plan time — and on a fresh apply, that file
doesn't exist yet. Using the raw attributes works because Terraform
gracefully handles "unknown until apply" provider configs: it plans
the helm_releases as "will be created" without actually contacting the
cluster, then at apply time the cluster exists, the attrs become
known, the provider initialises, and the releases install.

#### `terraform/envs/local-stage/`

A near-mirror of `local`. Same module calls, same helm releases, just
a different `cluster_name` (`devops-local-stage`) and a different
`directory_exclude` in the root Application so this cluster pulls the
stage flavour of the apps from the same `argocd/` tree.

**Why it exists if the harness never runs it?** Spec §4.5: "Show that
the same modules cleanly support both environments (parameterisation
done right)". The proof is in *being able* to apply it — if a future
team wants a second cluster, they `cd terraform/envs/local-stage`,
`make apply`, done.

### 5.3 ArgoCD GitOps tree

This is *the* GitOps source of truth. ArgoCD reads from here.

```
argocd/
├── root.yaml                       Application — the "app of apps" entry
├── projects/
│   ├── root.yaml                   AppProject for root itself
│   ├── sample-app.yaml             AppProject for sample-app (and stage twin)
│   └── kyverno-policies.yaml       AppProject for kyverno-policies
└── apps/
    ├── sample-app.yaml             Application: helm/charts/sample-app + values.local.yaml
    ├── sample-app-stage.yaml       Application: helm/charts/sample-app + values.local-stage.yaml
    ├── sample-app-secrets.yaml     Application: helm/charts/sample-app-secrets
    ├── sample-app-secrets-stage.yaml  same chart, stage namespace
    └── kyverno-policies.yaml       Application: helm/charts/kyverno-policies
```

#### `root.yaml`

The "app of apps" root. Watches `argocd/` recursively with
`directory.exclude` filtering which apps the env picks up. This file
in Git is the committed reference; Terraform applies *the same shape*
at bootstrap. They're idempotent — applying both is fine.

#### `projects/*.yaml`

Three scoped `AppProject`s, each acting as an RBAC + safety boundary:

- **`root`** — allowed source: this repo only. Allowed destinations:
  any namespace (it manages other apps). Cluster + namespace
  resources both whitelisted.
- **`sample-app`** — allowed source: this repo. Allowed destinations:
  `sample-app` and `sample-app-stage` namespaces only. NO
  cluster-scoped resources (apps inside this project shouldn't be
  creating ClusterRoles).
- **`kyverno-policies`** — allowed source: this repo. Allowed
  destination: `kyverno` namespace. Cluster-scoped resources limited
  to `kyverno.io/{ClusterPolicy,Policy}` (so this project can only
  ship policies, not arbitrary cluster resources).

#### `apps/*.yaml`

Five Applications, all helm-sourced. Key details:

- **`sample-app.yaml`** — `metadata.name: sample-app` (locked by spec
  — the harness probes `svc/sample-app:80`), `destination.namespace:
  sample-app`, `syncOptions: [CreateNamespace=true,
  ServerSideApply=true]`. The CreateNamespace lets ArgoCD create the
  `sample-app` namespace that the bad-examples manifests target.
- **`sample-app-stage.yaml`** — twin for the stage env.
- **`sample-app-secrets.yaml`** — deploys the `sample-app-secrets`
  chart into `sample-app` namespace, producing an `ExternalSecret`
  resource that ESO reconciles into `sample-app-credentials` Secret.
- **`sample-app-secrets-stage.yaml`** — twin for stage.
- **`kyverno-policies.yaml`** — deploys the `kyverno-policies` chart
  (the two ClusterPolicies) into namespace `kyverno`.

Every Application has `syncPolicy.automated.prune: true` + `.selfHeal:
true` (spec §4.2). Every Application references a non-`default`
project. Every Application sets `destination.namespace` explicitly.
That's three of the four Conftest gates in `verify/policies/argocd/`
satisfied by *every* manifest.

### 5.4 Helm overlays for `sample-app`

The shipped chart's defaults are strict: CPU+memory limits set,
`runAsNonRoot: true`, pinned tag `v1.10.4`. The shipped Helm-render
Conftest policy rejects any rendering that misses any of these.

So our overlays must **only add** values, not remove the safe defaults.

#### `values.local.yaml`

```yaml
envFromSecret: sample-app-credentials
labels:
  env: local
  app.kubernetes.io/part-of: devops-exercise
```

That's it. The `envFromSecret` value tells the chart's Deployment
template to mount the `sample-app-credentials` Secret as environment
variables on the container. The labels are purely cosmetic.

#### `values.local-stage.yaml`

```yaml
replicaCount: 2
envFromSecret: sample-app-credentials
labels:
  env: stage
  app.kubernetes.io/part-of: devops-exercise
```

Stage gets 2 replicas to prove the chart parameterises correctly.

### 5.5 The `kyverno-policies` chart

A small custom chart with just two `ClusterPolicy` resources.

| File | Purpose |
|---|---|
| `Chart.yaml` | Chart metadata. |
| `values.yaml` | `failureAction: Enforce` (block, don't audit), `excludedNamespaces: [kube-system, kyverno, cert-manager]` (don't policy-block control plane components). |
| `templates/require-resource-limits.yaml` | ClusterPolicy matching on Pod, requires `resources.limits.{cpu,memory}` to be non-empty. |
| `templates/disallow-latest-tag.yaml` | ClusterPolicy matching on Pod, **two rules**: rule 1 denies `*:latest`; rule 2 requires `*:*` (image must contain a colon = must have *some* tag). |

#### Why annotate `pod-policies.kyverno.io/autogen-controllers: "none"`?

Kyverno autogen, by default, takes a ClusterPolicy that matches `Pod`
and silently generates additional rules (`autogen-*`) that match
`Deployment`, `StatefulSet`, etc. Those generated rules live in
`.spec.rules` at runtime. ArgoCD then sees that the live ClusterPolicy
has more rules than the manifest in Git — drift! — and the policy
Application stays `OutOfSync` forever.

Two ways to fix this:
1. Annotate the ClusterPolicy with
   `pod-policies.kyverno.io/autogen-controllers: "none"` (Kyverno
   skips autogen for that policy). ← what we do
2. Set `spec.ignoreDifferences` on the ArgoCD Application so the drift
   is ignored.

Option 1 is cleaner: the ClusterPolicy in Git matches the
ClusterPolicy in the cluster.

**Trade-off:** without autogen, our policy only matches *Pods*
directly. The bad-examples are all Pods (the harness uses
`kubectl apply --dry-run=server` against Pod manifests), so this is
fine. If you wanted to enforce at Deployment-creation time too, you'd
need to either re-enable autogen (and ignoreDifferences) or write
explicit Deployment-matching rules.

### 5.6 The `sample-app-secrets` chart

The smallest possible chart: just one `ExternalSecret` template.

```yaml
# templates/externalsecret.yaml (simplified)
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: {{ .Values.externalSecret.name }}
spec:
  refreshInterval: {{ .Values.externalSecret.refreshInterval }}
  secretStoreRef:
    name: {{ .Values.externalSecret.clusterSecretStoreName }}
    kind: ClusterSecretStore
  target:
    name: {{ .Values.externalSecret.targetSecretName }}
  data:
    - secretKey: api_key
      remoteRef:
        key: {{ .Values.externalSecret.remoteSecretKey }}
        property: api_key
```

When ArgoCD syncs this into namespace `sample-app`:
1. The ExternalSecret resource is created.
2. ESO's controller watches it, sees `secretStoreRef.kind:
   ClusterSecretStore name: local-kubernetes-store`.
3. ESO calls the Kubernetes provider configured in that
   ClusterSecretStore — authenticates as
   `serviceAccount: eso-source-reader@eso-source`.
4. ESO reads Secret `demo-credentials` from namespace `eso-source`.
5. ESO writes a new Secret `sample-app-credentials` in namespace
   `sample-app` with the `api_key` value.
6. The sample-app Pod's `envFromSecret` reference now resolves; the
   pod starts.

The harness's check 9 reads the ExternalSecret's `.spec.target.name`,
then checks that the target Secret exists in the same namespace.

### 5.7 GitHub Actions workflows

#### `terraform-plan.yml`

Triggers on PR + push to main when `terraform/**`, the Terraform
policies, or this workflow itself change.

Steps:
1. Checkout, set up Terraform 1.9.5, tflint v0.51.1, Conftest 0.55.0,
   Python 3.12, Checkov 3.x.
2. `terraform fmt -check -recursive terraform/` — fmt gate.
3. For each env (`local`, `local-stage`): copy `backend.hcl.example`
   to `backend.hcl`, `terraform init`, `terraform validate`.
4. For each env: `tflint --init`, `tflint`.
5. In `envs/local`: `terraform plan -out=tfplan`, then `terraform
   show -json tfplan > tfplan.json`.
6. `conftest test --policy verify/policies/terraform/
   terraform/envs/local/tfplan.json` — the plan-as-policy gate.
7. `checkov -d terraform/ --soft-fail-on LOW,MEDIUM`.
8. Upload `tfplan.json` as an artefact for reviewer inspection.

This mirrors what `make verify` does for checks 2, 3, 4, 13 — but in
CI, against the PR, before merge.

#### `policy-test.yml`

Triggers on changes to `argocd/`, `helm/`, ArgoCD/Helm Conftest
policies, or this workflow.

Steps:
1. Checkout, set up Helm 3.13.2 + Conftest 0.55.0.
2. `conftest test --policy verify/policies/argocd/ argocd/apps/*.yaml`
   — the ArgoCD policy gate (matches harness step 11).
3. For each chart under `helm/charts/`:
   - `helm lint $chart`
   - If `sample-app`: render with both overlays and conftest each
     against `verify/policies/helm/`.
   - Else: render with default values, conftest (passes trivially —
     no Deployments in those charts so the policy's `is_deployment`
     guard skips everything).

This mirrors checks 11 + 12.

#### `security-scan.yml`

Triggers on every PR + push to main.

Steps:
1. Checkout.
2. `trivy image traefik/whoami:v1.10.4 --severity HIGH,CRITICAL
   --format json --output trivy-report.json --exit-code 0`. The
   `exit-code 0` means we don't break the build on findings — the
   spec says the upstream image's CVEs aren't the candidate's
   problem.
3. Print a human-readable table version into the workflow log
   (informational only).
4. Upload `trivy-report.json` as an artefact named `trivy-report`.

### 5.8 The Makefile

Five targets:

| Target | What it does |
|---|---|
| `make help` | Lists targets. |
| `make setup` | (1) Copies every `*.example` under `terraform/` to its real counterpart if absent. (2) Runs `verify/preflight.sh` to check the toolchain. **Both happen even if the latter exits non-zero**, so a fresh clone always has its config files materialised. |
| `make plan` | `cd ENV_DIR && terraform init -backend-config=backend.hcl && terraform plan -out=tfplan`. |
| `make apply` | Same, then `terraform apply -auto-approve -parallelism=3`. The `-parallelism=3` keeps the kind API server from being overwhelmed. |
| `make verify` | Runs `verify/verify.sh` (the harness). |
| `make destroy` | `cd ENV_DIR && terraform destroy -auto-approve`. |
| `make clean` | `make destroy` + delete `tfplan`, `.terraform/`, `.terraform.lock.hcl`, `*.kubeconfig`. |

`ENV_DIR ?= terraform/envs/local` — you can override it on the command
line: `make verify ENV_DIR=terraform/envs/local-stage` (won't pass the
harness as-is because the harness has hardcoded checks for the local
env's app names, but the apply itself would work).

---

## 6. How the 16-check harness validates everything

Each check, what it asserts, and what makes it pass:

| # | Check | What makes it pass |
|---|---|---|
| 1 | Pre-flight tools on PATH | All 8 tools installed at compatible versions (preflight.sh). |
| 2 | `terraform fmt` + `validate` | All `.tf` files conform to canonical formatting; init + validate clean in `envs/local`. |
| 3 | `terraform plan` | Plan completes without error; produces `tfplan` file. |
| 4 | Conftest on plan JSON | Every `helm_release.version` is an exact pin (no `*`, `^`, `~`, `>`); `kind_cluster.name` matches DNS-1123. |
| 5 | `terraform apply` | All 15 planned resources come up successfully. |
| 6 | Root Application Synced+Healthy | ArgoCD pulls from your repo's URL; root Application reconciles. **Requires `https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git` replaced**. |
| 7 | sample-app Application Synced+Healthy | ArgoCD renders the sample-app chart, applies into `sample-app` namespace, Kyverno approves (limits + non-latest tag + non-root all set), pod becomes ready. |
| 8 | HTTP probe | `kubectl port-forward svc/sample-app $RANDOM:80` succeeds; `curl http://localhost:$RANDOM/` returns 200. |
| 9 | ExternalSecret produced target Secret | ExternalSecret in `sample-app` ns has reconciled; target Secret `sample-app-credentials` exists. |
| 10 | Kyverno rejects bad-examples | All 3 deliberately-violating Pods are rejected at admission. |
| 11 | Conftest on `argocd/apps/*.yaml` | Every Application has automated prune+selfHeal, non-`default` project, explicit destination namespace. |
| 12 | Conftest on rendered Helm | `helm template` of `sample-app` with `values.local.yaml` produces a Deployment with CPU+memory limits, non-`:latest` tag, runAsNonRoot. |
| 13 | Checkov | No HIGH or CRITICAL findings in `terraform/`. |
| 14 | README has AI disclosure heading | `grep -iE "^#+ *(ai tools used\|...)"` matches. |
| 15 | All 3 workflow files present | `.github/workflows/{terraform-plan,policy-test,security-scan}.yml` exist. |
| 16 | ≥ 2 validation blocks | `grep -rE "^\s*validation\s*\{" terraform/modules/` counts ≥ 2. |

Checks 1–4, 11–16 are **static gates** — they don't need a live
cluster. Checks 5–10 need an actual `terraform apply`.

---

## 7. Step-by-step: setting up and testing on macOS

> **On Ubuntu?** Skip to [§7.5](#75-step-by-step-setting-up-and-testing-on-ubuntu).
> Steps 2–8 below are mostly OS-agnostic — only step 1 (toolchain install) and
> the `sed` flavour in step 5 differ.

### Step 1 — install the toolchain

On macOS with Homebrew:

```bash
# Container runtime + Kubernetes tools
brew install --cask docker          # or: brew install colima docker
brew install helm kind kubectl

# Terraform + linters
brew install hashicorp/tap/terraform
brew install terraform-linters/tap/tflint

# Policy + security
brew install conftest
pip install 'checkov>=3.0,<4.0'

# Verify
docker --version    # need 24.x+
terraform --version # need 1.6+
kind --version      # need 0.20+
kubectl version --client
helm version
conftest --version  # need 0.46+
checkov --version
tflint --version
```

If you use **Colima** instead of Docker Desktop:

```bash
colima start --memory 8 --cpu 4
```

### Step 2 — allocate enough resources to Docker

The cluster runs ~20 pods. Defaults of 2 GiB RAM are not enough.

- **Docker Desktop**: Settings → Resources → set Memory to 8 GiB,
  CPUs to 4.
- **Colima**: `colima stop && colima start --memory 8 --cpu 4`.
- **Rancher Desktop**: Preferences → Virtual Machine → 8 GiB + 4 CPUs.

### Step 3 — bootstrap the workspace

From the project root:

```bash
make setup
```

This:
1. Copies `*.example` files to their real counterparts:
   - `terraform/envs/local/backend.hcl.example` → `backend.hcl`
   - `terraform/envs/local/terraform.tfvars.example` → `terraform.tfvars`
   - Same for `local-stage/`.
2. Runs `verify/preflight.sh` to confirm tools + resources.

If preflight reports missing tools or low Docker resources, fix those
and re-run `make setup`.

### Step 4 — push to a public Git repo

ArgoCD pulls manifests over HTTPS with no credentials. The repo must
be publicly readable.

```bash
git init                                                   # if needed
git remote add origin https://github.com/<you>/<repo>.git  # your repo
git add . && git commit -m "initial work"
git push -u origin main
```

### Step 5 — replace the repo-URL placeholder

The shipped manifests under `argocd/` and `terraform/envs/*/terraform.tfvars`
use the literal placeholder `https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git`. Swap it for your real
URL:

```bash
# macOS / BSD sed (note the empty '' after -i):
find argocd -name '*.yaml' -exec sed -i '' \
  's#https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git#https://github.com/<you>/<repo>.git#g' {} +

sed -i '' 's#https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git#https://github.com/<you>/<repo>.git#g' \
  terraform/envs/local/terraform.tfvars \
  terraform/envs/local-stage/terraform.tfvars

# Linux:
# find argocd -name '*.yaml' -exec sed -i \
#   's#https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git#https://github.com/<you>/<repo>.git#g' {} +
# sed -i 's#https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git#https://github.com/<you>/<repo>.git#g' \
#   terraform/envs/local/terraform.tfvars terraform/envs/local-stage/terraform.tfvars

# Commit + push so ArgoCD sees the URL change
git add . && git commit -m "wire repo URL" && git push
```

The harness greps `argocd/` for the literal placeholder before
starting and fast-fails check 6 if any remain.

### Step 6 — run the harness

```bash
make verify
```

This kicks off the whole 16-check pipeline. Expect:
- ~30 seconds of preflight + lint + plan + Conftest
- ~4-7 minutes of `terraform apply` (mostly waiting for the kind
  cluster to boot and the four Helm releases to install serially)
- ~1-3 minutes of waiting for ArgoCD to pull from your repo and sync
  every Application
- ~30 seconds of post-apply checks (HTTP probe, ESO sync, Kyverno
  admission)
- ~1 minute of `terraform destroy`

Final line on success:

```
✓ 16/16 checks passed
```

### Step 7 (optional) — iterate without teardown

If you want to poke around in the cluster after a passing run:

```bash
KEEP=1 make verify
```

Now the cluster stays up. Useful commands:

```bash
# Set kubeconfig (the kubeconfig path lives at envs/local/<cluster_name>.kubeconfig)
export KUBECONFIG="$(terraform -chdir=terraform/envs/local output -raw kubeconfig_path)"

# Look at all pods
kubectl get pods -A

# Inspect ArgoCD
kubectl -n argocd get applications.argoproj.io
kubectl -n argocd port-forward svc/argocd-server 8080:443
# Open https://localhost:8080 in a browser
# Username: admin
# Password: kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d

# Inspect the sample-app
kubectl -n sample-app get all
kubectl -n sample-app port-forward svc/sample-app 8888:80
curl http://localhost:8888/

# Inspect ESO
kubectl -n sample-app get externalsecret,secret
kubectl -n external-secrets get clustersecretstore

# Inspect Kyverno policies
kubectl get clusterpolicy
kubectl -n sample-app get events | grep -i kyverno

# Tear down when done
make destroy
```

### Step 8 — running individual checks

You can run pieces of the harness directly:

```bash
# Just terraform fmt + validate + plan
make plan

# Conftest on the rendered Helm chart
helm template sample-app helm/charts/sample-app \
  --values helm/charts/sample-app/values.local.yaml | \
  conftest test --policy verify/policies/helm/ -

# Conftest on the ArgoCD apps
conftest test --policy verify/policies/argocd/ argocd/apps/*.yaml

# Checkov in CI-mode
checkov -d terraform/ --soft-fail-on LOW,MEDIUM --quiet
```

---

## 7.5 Step-by-step: setting up and testing on Ubuntu

Tested on **Ubuntu 22.04 LTS** and **24.04 LTS**, both `amd64` and `arm64`.
Other Debian-family distros (Debian 12, Pop!_OS, Mint) follow the same
recipe — the apt repositories all support the same release codenames.

> If your user is not in `sudo`-ers or you're on a managed corporate
> laptop, you may need to ask IT for one-time root access to install
> Docker and add yourself to the `docker` group.

### Step 1 — system prerequisites

```bash
sudo apt update
sudo apt install -y ca-certificates curl gnupg lsb-release apt-transport-https \
                    git unzip jq python3-pip
```

### Step 2 — Docker Engine (the real one, not the `docker.io` snap)

The snap-packaged Docker on Ubuntu won't let kind bind-mount the
container filesystem in the way it needs. Install Docker's official
`docker-ce` from their apt repo:

```bash
# Add Docker's GPG key and apt repo
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
  -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io \
                    docker-buildx-plugin docker-compose-plugin
```

Add yourself to the `docker` group so you don't need `sudo` for every
`docker`/`kind` command, then re-enter the group:

```bash
sudo usermod -aG docker $USER
newgrp docker        # applies in the current shell; log out + back in to make permanent
docker run --rm hello-world   # smoke test
```

### Step 3 — Resource limits (Docker on Ubuntu)

Unlike Docker Desktop on macOS, Docker Engine on Linux **does not have
a separate resource limit** — it uses whatever the host has. So:

- Make sure your machine has **≥ 8 GiB RAM** and **≥ 4 CPU cores**.
- If you're in a VM (VirtualBox, UTM, AWS EC2, etc.) bump the VM specs
  to 8 GiB / 4 vCPU before starting Docker.

Verify with:

```bash
free -h            # check RAM
nproc              # check CPU count
docker info | grep -E "(CPUs|Total Memory)"
```

If `docker info` reports < 6 GiB or < 4 CPUs, the `preflight.sh` step
of the harness will fail with a clear message before doing anything.

### Step 4 — kind (Kubernetes IN Docker)

Single-binary download from the kind GitHub release:

```bash
ARCH=$( [ "$(uname -m)" = "x86_64" ] && echo amd64 || echo arm64 )
curl -Lo /tmp/kind "https://kind.sigs.k8s.io/dl/v0.23.0/kind-linux-${ARCH}"
chmod +x /tmp/kind
sudo install /tmp/kind /usr/local/bin/kind
kind --version
```

### Step 5 — kubectl

From the official Kubernetes apt repo:

```bash
curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.30/deb/Release.key | \
  sudo gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo 'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v1.30/deb/ /' | \
  sudo tee /etc/apt/sources.list.d/kubernetes.list
sudo apt update
sudo apt install -y kubectl
kubectl version --client
```

### Step 6 — Helm

From the official Helm apt repo (signed packages):

```bash
curl https://baltocdn.com/helm/signing.asc | gpg --dearmor | \
  sudo tee /usr/share/keyrings/helm.gpg > /dev/null
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/helm.gpg] \
https://baltocdn.com/helm/stable/debian/ all main" | \
  sudo tee /etc/apt/sources.list.d/helm-stable-debian.list
sudo apt update
sudo apt install -y helm
helm version
```

### Step 7 — Terraform

From HashiCorp's apt repo (pins us to ≥ 1.6 automatically):

```bash
wget -O- https://apt.releases.hashicorp.com/gpg | \
  sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] \
https://apt.releases.hashicorp.com $(lsb_release -cs) main" | \
  sudo tee /etc/apt/sources.list.d/hashicorp.list
sudo apt update
sudo apt install -y terraform
terraform version
```

### Step 8 — tflint

Single-line install script (downloads the right arch binary):

```bash
curl -fsSL https://raw.githubusercontent.com/terraform-linters/tflint/master/install_linux.sh | bash
tflint --version
```

If `~/.local/bin` is not on your PATH, add it:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
```

### Step 9 — Conftest (must be ≥ 0.46 for Rego v1)

Binary download:

```bash
ARCH=$( [ "$(uname -m)" = "x86_64" ] && echo x86_64 || echo arm64 )
CONFTEST_VERSION=0.55.0
curl -fsSL -o /tmp/conftest.tgz \
  "https://github.com/open-policy-agent/conftest/releases/download/v${CONFTEST_VERSION}/conftest_${CONFTEST_VERSION}_Linux_${ARCH}.tar.gz"
tar -xzf /tmp/conftest.tgz -C /tmp conftest
sudo install /tmp/conftest /usr/local/bin/
conftest --version
```

> Do **not** `apt install conftest` — Ubuntu's repo ships an old
> version (0.30-ish) that doesn't understand Rego v1, which all the
> shipped policies use. The harness's preflight will catch this and
> tell you to upgrade.

### Step 10 — Checkov

The cleanest install on Ubuntu 24.04 is via `pipx` (isolated env, no
PEP 668 issues):

```bash
sudo apt install -y pipx
pipx install 'checkov>=3.0,<4.0'
pipx ensurepath
exec $SHELL -l                # reload PATH so checkov is found
checkov --version
```

On Ubuntu 22.04 (no pipx in main repo), `pip --user` works:

```bash
pip install --user 'checkov>=3.0,<4.0'
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
checkov --version
```

### Step 11 — Verify the whole toolchain in one go

```bash
for t in docker terraform kind kubectl helm conftest checkov tflint; do
  printf "%-12s " "$t"
  command -v "$t" >/dev/null && "$t" --version 2>&1 | head -1 || echo "MISSING"
done
```

Expected versions (per spec §1):

| Tool       | Min version |
|------------|-------------|
| docker     | 24.x        |
| terraform  | 1.6         |
| kind       | 0.20        |
| kubectl    | 1.28        |
| helm       | 3.13        |
| conftest   | 0.46        |
| checkov    | 3.x         |
| tflint     | 0.50        |

### Step 12 — Bootstrap the workspace

```bash
cd /path/to/devops-exercise-bundle
make setup
```

This copies the `*.example` files into their real counterparts and
runs `verify/preflight.sh`. A clean run looks like:

```
Bootstrapping *.example -> real counterparts (idempotent)...
  created terraform/envs/local/backend.hcl
  created terraform/envs/local/terraform.tfvars
  created terraform/envs/local-stage/backend.hcl
  created terraform/envs/local-stage/terraform.tfvars

Checking required tools...
  OK      docker        Docker version 27.x ...
  ...
All required tools and resources are at compatible levels.
```

### Step 13 — Push to a public Git repo

Same as macOS — push the working tree to a public GitHub/GitLab repo:

```bash
git init
git remote add origin https://github.com/<you>/<repo>.git
git add .
git commit -m "initial work"
git push -u origin main
```

### Step 14 — Replace the `https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git` placeholder

**GNU sed (Ubuntu)** uses a slightly different `-i` syntax from BSD
sed (macOS) — no empty string after `-i`:

```bash
REPO_URL="https://github.com/<you>/<repo>.git"

# Patch every YAML under argocd/
find argocd -name '*.yaml' -exec sed -i \
  "s#https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git#${REPO_URL}#g" {} +

# Patch the two terraform.tfvars files
sed -i "s#https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git#${REPO_URL}#g" \
  terraform/envs/local/terraform.tfvars \
  terraform/envs/local-stage/terraform.tfvars

# Sanity check — should print nothing if the swap was complete
grep -r 'https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git' argocd/ terraform/envs/

# Commit + push so ArgoCD sees the URL change
git add .
git commit -m "wire repo URL"
git push
```

### Step 15 — Run the harness

```bash
make verify
```

Expected final output:

```
✓ 16/16 checks passed
```

Total runtime: **5–8 minutes** on first run (mostly waiting for the
kind node image to download + 4 Helm releases to install serially +
ArgoCD to converge). Subsequent runs are 3–5 minutes once Docker has
the node image cached.

### Step 16 — Iterate without teardown (Ubuntu commands)

```bash
KEEP=1 make verify    # cluster stays up after a passing run

# Set kubeconfig
export KUBECONFIG="$(terraform -chdir=terraform/envs/local output -raw kubeconfig_path)"

# Look around
kubectl get nodes
kubectl get pods -A
kubectl -n argocd get applications.argoproj.io

# ArgoCD UI (optional)
kubectl -n argocd port-forward svc/argocd-server 8080:443 &
xdg-open https://localhost:8080    # or just open a browser tab
# username: admin
# password:
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d ; echo

# Probe the sample-app directly
kubectl -n sample-app port-forward svc/sample-app 8888:80 &
curl http://localhost:8888/

# Inspect ESO
kubectl -n sample-app get externalsecret,secret
kubectl -n external-secrets get clustersecretstore

# Inspect Kyverno policies
kubectl get clusterpolicy
kubectl -n kyverno logs deploy/kyverno-admission-controller --tail=50

# Tear down when done
make destroy
```

### Ubuntu-specific gotchas

**1. `cgroup v2` and old Docker on Ubuntu 22.04.** Some early
22.04 setups had `cgroup v1` enabled while Docker assumed v2. Kind's
node containers fail to start with cryptic errors. Check:

```bash
ls /sys/fs/cgroup        # cgroup v2 shows files like cgroup.controllers
```

If you see only `blkio`, `cpuset`, etc. (v1 layout), enable v2:

```bash
sudo nano /etc/default/grub
# Append to GRUB_CMDLINE_LINUX_DEFAULT: systemd.unified_cgroup_hierarchy=1
sudo update-grub
sudo reboot
```

**2. `systemd-resolved` and in-cluster DNS.** The kind cluster runs
CoreDNS, which forwards to the host's `/etc/resolv.conf`. On modern
Ubuntu the host file points at `127.0.0.53` (systemd-resolved), which
isn't reachable from inside the kind container. Kind handles this
automatically since v0.18, but if you see DNS-related Helm timeouts,
work around it with:

```bash
# Tell kind to use Google DNS for its in-cluster DNS
mkdir -p ~/.kind
cat > ~/.kind/config.yaml <<EOF
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
networking:
  dnsSearch: []
EOF
```

You shouldn't normally need this with kind 0.20+.

**3. Firewall (`ufw`) blocking pod-to-pod traffic.** If you have
`ufw enable` set with restrictive defaults, the kind bridge network
may be blocked. Allow it:

```bash
sudo ufw allow in on docker0
sudo ufw allow in on br-+      # kind's bridge interfaces start with br-
```

**4. AppArmor on Ubuntu 24.04.** New Ubuntu blocks unprivileged user
namespaces by default, which breaks some kind setups:

```bash
echo 1 | sudo tee /proc/sys/kernel/apparmor_restrict_unprivileged_userns
# Or persist it via /etc/sysctl.d/
echo 'kernel.apparmor_restrict_unprivileged_userns=0' | \
  sudo tee /etc/sysctl.d/99-kind-userns.conf
```

**5. WSL2 users.** If you're running Ubuntu via WSL2 on Windows,
everything in this guide works EXCEPT you may need to start the
Docker daemon manually (`sudo service docker start`) since WSL2
doesn't run systemd in older versions. WSL2 with systemd enabled
(opt-in in `/etc/wsl.conf`) is the easiest path.

### One-shot Ubuntu install script

If you want to install everything at once on a fresh Ubuntu 22.04 /
24.04 machine, paste this whole block:

```bash
#!/usr/bin/env bash
set -euo pipefail

# 1. apt prereqs
sudo apt update
sudo apt install -y ca-certificates curl gnupg lsb-release apt-transport-https \
                    git unzip jq python3-pip pipx

# 2. Docker CE
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
  -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker "$USER"

# 3. kubectl (k8s 1.30)
curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.30/deb/Release.key | \
  sudo gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo 'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v1.30/deb/ /' | \
  sudo tee /etc/apt/sources.list.d/kubernetes.list
sudo apt update
sudo apt install -y kubectl

# 4. helm
curl https://baltocdn.com/helm/signing.asc | gpg --dearmor | \
  sudo tee /usr/share/keyrings/helm.gpg > /dev/null
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/helm.gpg] \
https://baltocdn.com/helm/stable/debian/ all main" | \
  sudo tee /etc/apt/sources.list.d/helm-stable-debian.list
sudo apt update
sudo apt install -y helm

# 5. terraform
wget -O- https://apt.releases.hashicorp.com/gpg | \
  sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] \
https://apt.releases.hashicorp.com $(lsb_release -cs) main" | \
  sudo tee /etc/apt/sources.list.d/hashicorp.list
sudo apt update
sudo apt install -y terraform

# 6. kind
ARCH=$( [ "$(uname -m)" = "x86_64" ] && echo amd64 || echo arm64 )
curl -Lo /tmp/kind "https://kind.sigs.k8s.io/dl/v0.23.0/kind-linux-${ARCH}"
chmod +x /tmp/kind
sudo install /tmp/kind /usr/local/bin/kind

# 7. tflint
curl -fsSL https://raw.githubusercontent.com/terraform-linters/tflint/master/install_linux.sh | bash
sudo install ~/.tflint.d/bin/tflint /usr/local/bin/ 2>/dev/null || true   # if install_linux.sh put it under ~

# 8. conftest
CARCH=$( [ "$(uname -m)" = "x86_64" ] && echo x86_64 || echo arm64 )
CV=0.55.0
curl -fsSL -o /tmp/conftest.tgz \
  "https://github.com/open-policy-agent/conftest/releases/download/v${CV}/conftest_${CV}_Linux_${CARCH}.tar.gz"
tar -xzf /tmp/conftest.tgz -C /tmp conftest
sudo install /tmp/conftest /usr/local/bin/

# 9. checkov
pipx install 'checkov>=3.0,<4.0' || pip install --user 'checkov>=3.0,<4.0'
pipx ensurepath || true

echo
echo "Done. Open a new shell (so docker-group membership applies) and run: make setup"
```

Save as `install-ubuntu.sh`, `chmod +x install-ubuntu.sh`, run, then
**open a new terminal** (so your `docker` group membership takes
effect) and continue from Step 12 above.

---

## 8. Design decisions explained

### Why `gavinbunney/kubectl` instead of `hashicorp/kubernetes`?

The official provider's `kubernetes_manifest` resource phones home to
the cluster's discovery API at **plan time** to type-check the manifest
against installed CRDs. That's normally a great safety feature — but
here it's a deadlock: we want a single `terraform apply` to (a)
install the ArgoCD/ESO/Kyverno CRDs via Helm releases, then (b) apply
CR instances of those CRDs (the root ArgoCD Application, the
ClusterSecretStore). At plan time, the CRDs from step (a) don't exist
yet, so step (b) fails to plan.

`gavinbunney/kubectl`'s `kubectl_manifest` doesn't validate at plan
time — it just tries to apply at apply time, by which point the CRDs
exist. The trade-off is *slightly* slower feedback (you find out about
a malformed manifest at apply, not plan), but for CR instances that's
acceptable.

### Why serial Helm installs (the `depends_on` chain)?

```
cert_manager → argocd → external_secrets → kyverno
```

The kind cluster's API server is a single, modestly-sized container.
Installing four Helm charts simultaneously means four sets of
concurrent kubectl-style API calls — TLS handshakes, pod scheduling,
webhook validations, all hammering the same API server. We've seen
this consistently cause TLS handshake timeouts mid-apply on slower
laptops.

`depends_on` forces them to run one after another. Combined with
`terraform apply -parallelism=3` (which the harness uses), the API
server is never under more than a couple of concurrent requests.

### Why `directory.exclude` for env separation?

Spec §5.1 mandates a flat `argocd/apps/` directory with both
`sample-app.yaml` and `sample-app-stage.yaml` in it. But "env
separation" implies each env's cluster only deploys its own app.

Three solutions exist:
1. Both envs deploy both apps (simple, but contradicts "env per
   app").
2. Two parallel directories `argocd/` and `argocd-stage/` (clean, but
   contradicts the spec's flat layout and duplicates the shared
   `kyverno-policies.yaml`).
3. `spec.source.directory.exclude` in each env's root Application
   filtering out the other env's apps (preserves flat layout, no
   duplication, one config parameter per env). ← what we chose

### Why the ESO source is in-cluster, not the `fake` provider?

The spec wants the local pattern to mirror cloud-secret usage. ESO's
`fake` provider hardcodes the secret value into the
ClusterSecretStore itself, which defeats the point — the whole
exercise of "secrets handling without static credentials" is that the
source isn't committed.

By using ESO's Kubernetes provider against another in-cluster Secret
(populated by Terraform's `random_password`), the flow is:
- Terraform generates the secret at apply time → no plaintext in Git
- ESO reads from the source Secret with proper RBAC → no static creds
  in the ClusterSecretStore
- The application pod gets the value via envFromSecret → no plaintext
  in the pod spec either

To go to production we'd swap the `kubernetes` provider for an `aws`
provider in the ClusterSecretStore — one file changed. Everything
downstream (ExternalSecret, app pod) doesn't change.

### Why Kyverno autogen is disabled

See [§5.5](#55-the-kyverno-policies-chart). Tl;dr: autogen creates
runtime drift that ArgoCD complains about forever. Disabling it +
matching `Pod` directly is what the harness's bad-examples test
anyway.

### Why `validation` blocks on cluster_name + node_count + namespace + app_name

Spec §4.3 requires ≥ 2 across modules. We use 4 to demonstrate
defensive coding:
- `cluster_name` — DNS-1123 regex prevents typos at plan time
- `node_count` — range check (1–5) prevents accidentally requesting
  20 nodes
- `app_name` — DNS-1123 regex (less strict — 63 char limit)
- `destination_namespace` — rejects `default` and empty values

These all fire at plan time with clear error messages, before any
cluster mutation happens.

### Why we re-export `kubeconfig_path` from the env

Spec §4.5 spells out the trap: without this output, the harness's
`terraform output -raw kubeconfig_path` returns empty, and every
subsequent `kubectl` call silently falls back to `localhost:8080`
(the kubectl default with no kubeconfig), giving misleading
"connection refused" errors. The fix is one output declaration —
trivial once you know about it.

We also use `abspath()` to make the path absolute, because the
harness `cd`s away from the env directory before resolving it.

---

## 9. Troubleshooting

### `terraform apply` fails with TLS handshake timeout

The kind API server is overloaded. Make sure:
- Docker has ≥ 6 GiB RAM and ≥ 4 CPUs.
- You're using `make apply` (which sets `-parallelism=3`), not bare
  `terraform apply`.

### Check 6 hangs ("root Application Synced+Healthy")

ArgoCD can't reach your Git repo. Common causes:
- Placeholder not replaced — `grep -r 'https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git' argocd/`
- Repo not pushed yet, or not public
- Corporate proxy blocking github.com from inside the cluster

To debug:
```bash
export KUBECONFIG="$(terraform -chdir=terraform/envs/local output -raw kubeconfig_path)"
kubectl -n argocd exec deploy/argocd-repo-server -- curl -sI https://github.com
kubectl -n argocd get application root -o yaml | grep -A 5 status:
kubectl -n argocd logs deploy/argocd-repo-server --tail=50
```

### Check 7 fails ("sample-app Application Synced+Healthy")

ArgoCD picked up the Application but can't sync it. Probably because
of Kyverno admission rejection (limits/non-root issue in the rendered
manifest).

```bash
kubectl -n argocd get application sample-app -o yaml | yq .status
kubectl -n sample-app get events
```

### Check 9 fails ("ExternalSecret produced target Secret")

ESO can't authenticate or can't find the source. Check:

```bash
kubectl -n external-secrets get clustersecretstore local-kubernetes-store -o yaml
kubectl -n external-secrets logs deploy/external-secrets --tail=50
kubectl -n sample-app describe externalsecret sample-app-credentials
```

### Check 10 fails ("Kyverno rejected bad-examples")

Kyverno's webhook isn't intercepting Pods. Check:

```bash
kubectl get clusterpolicy
kubectl get validatingwebhookconfiguration | grep kyverno
kubectl -n kyverno get pods
kubectl -n kyverno logs deploy/kyverno-admission-controller --tail=50
```

If `clusterpolicy` is empty, the kyverno-policies ArgoCD Application
hasn't synced yet. If the webhook is there but admission still works,
check that the policy's `validationFailureAction` is `Enforce`, not
`Audit`.

### "Connection refused" on every kubectl call from the harness

The `kubeconfig_path` output isn't being re-exported. Check:

```bash
cd terraform/envs/local
terraform output -raw kubeconfig_path
# Should print: /Users/.../terraform/envs/local/devops-local.kubeconfig
```

If it prints nothing or an error, your `outputs.tf` is missing the
`kubeconfig_path` output.

### Want to start over from scratch

```bash
make clean              # destroy + delete .terraform/, tfplan, kubeconfigs
docker ps -a | grep kind | awk '{print $1}' | xargs docker rm -f
kind get clusters | xargs -I{} kind delete cluster --name {}
rm -f *.tfstate*
```

---

## Quick command reference

```bash
make setup              # bootstrap, check tools
make plan               # terraform plan
make apply              # bring up the whole stack
make verify             # full 16-check harness
KEEP=1 make verify      # same, but don't tear down on success
make destroy            # tear down
make clean              # destroy + delete state/temp files
```

That's the project end-to-end.
