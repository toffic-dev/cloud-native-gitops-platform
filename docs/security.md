# Security

Security controls at each stage, from source code to running pod, with the
tests that verified them.

## 1. Supply chain (CI)

| Control | Implementation |
|---|---|
| Pinned dependencies | Exact versions in `requirements*.txt`, Helm chart versions and provider lock file |
| Pinned CI actions | Every GitHub Action pinned to a commit SHA, not a movable tag |
| Least-privilege CI tokens | Default `contents: read`; jobs opt in to `packages: write` (push image), `security-events: write` (upload SARIF), `contents: write` (promotion commit) |
| Vulnerability gate | Trivy fails the build on HIGH/CRITICAL CVEs that have a fix (`security/trivy/trivy.yaml`) |
| Full visibility | Every finding, including unfixed ones, is uploaded to GitHub code scanning |
| Publish only what passed | Images are pushed to GHCR only after tests, a smoke test and the Trivy gate pass, and only from `main` |
| Immutable tags | Images are tagged `sha-<commit>` and deployed by that tag |
| No cluster credentials in CI | CI commits a tag to Git; Argo CD deploys |

**Finding during the build:** the first scan found 6 fixable HIGH CVEs, all
in pip's vendored libraries and one Debian package. pip is only needed at
build time, so the runtime image now removes pip and `ensurepip` and applies
OS updates. The gate was tested both ways: the old image fails, the new one
passes. About 130 HIGH CVEs with no available fix remain in Debian base
packages. They are reported, not blocking. A distroless base image would
remove most of them.

## 2. Container hardening

The image and the Helm chart enforce:

- non-root user with fixed UID/GID 10001
- read-only root filesystem, with a small `emptyDir` for `/tmp`
- `allowPrivilegeEscalation: false`, all Linux capabilities dropped,
  `RuntimeDefault` seccomp profile
- no ServiceAccount token mounted (`automountServiceAccountToken: false`)
- CPU/memory requests, a memory limit, and startup, liveness and readiness
  probes

## 3. Admission control (Kyverno)

Five CEL-based `ValidatingPolicy` resources in `security/kyverno/policies/`,
all in **Deny** mode. They apply to every namespace except the system
namespaces (`kube-system`, `argocd`, `kyverno`), so new namespaces are
covered by default.

| Policy | Rule |
|---|---|
| `pod-security-hardening` | No privileged containers, host namespaces or hostPath; must run as non-root, disallow privilege escalation and drop ALL capabilities |
| `require-resources` | CPU and memory requests and a memory limit on every container, Jobs included |
| `require-probes` | Liveness and readiness probes on long-running workloads; pods owned by Jobs are exempt |
| `disallow-mutable-image-tags` | An explicit tag other than `latest`, or a digest |
| `restrict-image-registries` | Namespaces labelled `platform.toffic.dev/workload=application` may only run `ghcr.io/toffic-dev/*`, i.e. images that passed CI |

The policies were rolled out in **Audit** mode first. Once the app passed
all of them and a deliberately insecure deployment failed all of them, they
were switched to **Deny**. Kyverno also generates the equivalent rules for
Deployments, StatefulSets and other controllers, so a bad Deployment is
rejected outright instead of failing silently at the pod level.

**Enforcement test:** 7 Deployments, each breaking one rule, were all
rejected with a specific message. A compliant control was admitted. The app
then completed a rolling restart under enforcement with 0 of 531 requests
failing.

### Exceptions

Two `PolicyException` resources in `exceptions-monitoring.yaml`, each with a
written justification:

| Exception | Why |
|---|---|
| node-exporter: `pod-security-hardening` | It reads node metrics, which needs host network, host PID and read-only host paths. It still runs non-root with all capabilities dropped. |
| Grafana, Alloy, Prometheus, Alertmanager: `require-probes` | Their config-reloader and dashboard sidecars have no health endpoints, and the charts offer no probe settings. The main containers are probed. |

Kyverno only honours exceptions created in the `kyverno` namespace
(`--exceptionNamespace=kyverno`), so a workload owner cannot exempt their
own workload.

The policies also caught real gaps in third-party charts: missing resource
limits on the Prometheus Operator's injected `config-reloader` sidecar, and
Alloy's non-root setting being under a different chart key than expected.
Both were fixed in configuration rather than exempted.

## 4. Secrets (HashiCorp Vault)

```text
VSO ──TokenRequest──▶ Kubernetes API     short-lived SA token, audience "vault"
VSO ──login(JWT)────▶ Vault              auth/kubernetes-gitops, role per app
Vault ─TokenReview──▶ Kubernetes API     verifies the token is genuine and not revoked
VSO ──read──────────▶ Vault              only the app's own path
VSO ──sync──────────▶ Kubernetes Secret  env var in the pod
```

- **No static Vault tokens in the cluster.** Workloads authenticate with
  their own Kubernetes identity.
- **One role and one read-only policy per workload**, bound to exactly one
  ServiceAccount in one namespace (`infrastructure/terraform/vault`).
- **Terraform manages access, not values.** Secret values are written with
  the Vault CLI, so they never appear in the Terraform state.
- **TLS everywhere.** VSO verifies Vault's certificate against the lab CA.
  Only the CA's public certificate is in Git.
- **The app never exposes the value.** `API_KEY` has `repr=False` and is
  never logged; `GET /` returns only an 8-character SHA-256 fingerprint so
  rotation can be verified. Tests assert the value never appears in
  responses or `repr()`.
- **Grafana's admin password** comes from Vault through its own identity
  (`monitoring/grafana-vault`) rather than the chart's default password.

**Tests:**

| Attempt | Result |
|---|---|
| App identity reads its own secret | allowed |
| App identity reads `secret/devops-lab` | 403 |
| App identity writes its own secret | 403 |
| App identity lists all secrets | 403 |
| `dev/default` ServiceAccount logs in with the app's role | denied: "service account name not authorized" |
| App ServiceAccount token without the `vault` audience | denied: "invalid audience" |
| Secret rotated in Vault | synced 24 s later; Rollout restarted; new fingerprint |

## 5. GitOps access boundaries

| Argo CD project | Sources | Destinations | Cluster-scoped resources |
|---|---|---|---|
| `platform` (application) | this repository only | `dev` | Namespace only |
| `infrastructure` (operators) | this repository + named Helm repos | named platform namespaces | allowed (CRDs, ClusterRoles, webhooks) |

Argo CD reverts manual changes (`selfHeal`) and deletes resources removed
from Git (`prune`). Both were tested: a manual scale-up was reverted in
about 2 s, and a deleted Service was recreated in about 1 s.

## 6. Repository hygiene

- `.gitignore` excludes Terraform state and plans, `.env` files, keys,
  kubeconfigs and local backups.
- Line endings are normalised to LF (`.gitattributes`) so scripts and YAML
  behave the same in Linux containers.
- Vault admin tokens are entered with `read -rsp`, never echoed, and unset
  afterwards. No token was ever committed or pasted into a file.

## Known gaps

- Local Terraform state contains the token-reviewer JWT. A shared, encrypted
  backend would be needed beyond a single machine.
- No image signing or verification (for example Cosign with a Kyverno
  `ImageValidatingPolicy`).
- No NetworkPolicies by default. K3s enforces them (used for the alert
  test), but none restrict traffic permanently.
- Argo CD and Grafana UIs are plain HTTP on `localhost`. TLS would be
  required anywhere else.
- `/metrics` is reachable through the ingress.
