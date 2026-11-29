# Lessons Learned

Problems found while building and testing the platform, what caused them
and what changed. Most only showed up because the behaviour was tested
under load instead of assumed.

## 1. Deployment → Rollout migration caused ~50 s of downtime

**What happened:** switching the app from a Deployment to an Argo Rollout
failed 55 of 160 requests.

**Cause:** Argo CD prunes resources removed from Git early in a sync by
default. It deleted the Deployment about 20 s before the Rollout was
created, and the new pods then needed time to pass their probes.

**Fix:** `PruneLast=true` on the application, so pruning happens only after
every new resource is Healthy.

**Lesson:** replacing a workload with a different kind of resource is a
migration, not a normal release. Test it under traffic and check the
order in which resources are pruned.

## 2. Policies rejected legitimate workloads

**What happened:** the Vault Secrets Operator would not install, and later
Prometheus and Alertmanager were never created.

**Cause:** the first probes policy required liveness and readiness probes
on every container, including Helm hook Jobs that run once and exit. Later,
the Prometheus Operator's injected `config-reloader` sidecar had no resource
limits.

**Fix:** split the policy so probes apply only to long-running workloads.
Jobs are exempt by owner, while resource limits still apply to everything.
For the sidecar, the chart now sets its resources instead of exempting it.

**Lesson:** test policies against third-party charts with a server-side
dry run before enforcing them. Where a rule is valid, fix the chart's
configuration. Where it genuinely doesn't fit, use a narrow, justified
exception.

## 3. Argo CD fought itself over finalizers

**What happened:** the Kyverno Application was updated about 40 times in a
loop.

**Cause:** Argo CD adds `pre-delete-finalizer` entries to Applications whose
charts include pre-delete hooks. The root app-of-apps saw that as drift and
removed them, and the child app added them back.

**Fix:** the root app ignores exactly those controller-added finalizers
(`ignoreDifferences` with a jq expression and `RespectIgnoreDifferences`).

**Lesson:** when one controller manages another controller's objects, check
which fields each of them writes.

## 4. Terraform failed confusingly during disaster recovery

**What happened:** `terraform plan` failed with `Attempt to index null value`.

**Cause:** it ran before Argo CD had recreated the token-reviewer Secret.
The `kubernetes_secret_v1` data source returns empty data for a missing
Secret instead of an error.

**Fix:** a precondition now fails with "wait until vault-config is Synced",
and the runbook tells you to check that first.

**Lesson:** a disaster-recovery drill tests the procedure as much as the
platform. This would have cost time in a real incident.

## 5. Chart defaults that didn't hold up

| Component | Problem | Fix |
|---|---|---|
| Grafana 13 | OOM-killed at 256 Mi during startup migrations | 512 Mi; it uses about 313 Mi |
| Grafana sidecars | OOM-killed at 96 Mi watching ConfigMaps cluster-wide | 192 Mi |
| Alloy | Pod security context ignored | This chart version reads it from `global.podSecurityContext` |
| Alloy | Read-only root filesystem but writes state to `/tmp` | Added an `emptyDir` |
| Kyverno | PolicyExceptions disabled by default | Enabled, restricted to the `kyverno` namespace |
| Grafana | Default admin password `prom-operator` | Password from Vault |

**Lesson:** render charts and read the result before deploying. Several of
these would have been silent misconfigurations.

## 6. Smaller findings

- **Base image CVEs.** The first Trivy scan failed on 6 fixable HIGH CVEs,
  all in pip and one Debian library. The runtime image no longer ships pip.
- **One dropped request during pod replacement** before the Helm chart
  existed. Fixed with a pre-stop delay and a PodDisruptionBudget, then
  verified with 0 failures over 927 requests.
- **Analysis dilution.** Prometheus's own scrapes count as canary requests
  and lowered the measured error rate from 30% to 14–17%. It was still
  well over the threshold, but the query should exclude `/metrics`.
- **Path-filtered workflows don't run after a force push.** Rewriting
  history to fix commit authorship triggered no CI. The workflows have a
  manual trigger for that case.
- **Windows tooling quirks.** Git Bash rewrites `/paths` passed to Docker
  (`MSYS_NO_PATHCONV=1`), and Windows `curl` checks certificate revocation,
  which a private CA can't answer (`--ssl-no-revoke`).
