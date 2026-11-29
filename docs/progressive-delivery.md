# Progressive Delivery

New versions are released as an Argo Rollouts canary and judged against
live Prometheus metrics. A release that fails its analysis is aborted
automatically and the stable version keeps serving.

## Design

```text
replicas: 5
  step 1  setWeight 20   → 1 of 5 pods on the new version
  step 2  pause 2m
  step 3  setWeight 50   → 3 pods new
  step 4  pause 2m
  done    100%           → promoted, becomes stable

background analysis (from step 1 until done, every 30 s after a 60 s warm-up):
  error-rate   canary 5xx / canary requests       < 5%
  p95-latency  canary request duration, p95       < 0.5 s
  failureLimit 1  → the 2nd failed measurement aborts the rollout
```

- **Canary-only metrics.** The ServiceMonitor copies each pod's
  `rollouts-pod-template-hash` label onto its metrics, and the analysis
  filters on the canary's hash. Healthy stable pods cannot dilute a bad
  release's error rate.
- **Replica-based traffic split.** The Service spreads traffic across all
  pods, so 1 canary pod out of 5 receives about 20% of requests. No ingress
  plugin is needed. Exact percentages would require Traefik weighted
  services.
- **Never below capacity.** `maxUnavailable: 0`, `maxSurge: 1`, a pre-stop
  delay and a PodDisruptionBudget keep 5 ready pods throughout.
- **An idle canary is not failed.** With no traffic, the error-rate query
  evaluates to 0 instead of NaN, so lack of data does not abort a release.

Configuration: `helm/application/templates/deployment.yaml` (the
`rollout.enabled` branch), `analysistemplate.yaml` and `values.yaml`
(`rollout:`).

## Simulating a bad release

The app has a test-only setting, `FAULT_ERROR_RATE` (0.0–1.0, default 0),
that makes that fraction of `GET /` requests return 500. Health endpoints
are unaffected, so a faulty version passes its liveness and readiness
probes. That is exactly the kind of failure that gets past Kubernetes and
must be caught by metrics. Changing it in
`gitops/environments/dev/values.yaml` changes the pod template and triggers
a canary.

## Test 1: good release, promoted

`FAULT_ERROR_RATE: "0"`: the pod template changes, behaviour does not.

| Elapsed | State |
|---|---|
| +29 s | 20%: 1 canary pod, analysis running, paused |
| +162 s | 50%: 3 canary pods, paused |
| +306 s | 100%: Healthy, promoted |

AnalysisRun **Successful**: error-rate 8 of 8 measurements passed (canary
5xx rate 0), p95-latency 8 of 8 passed (about 4.8 ms).

User traffic: 2533 requests OK, 3 failed (0.12%). This could not be
reproduced: a later full restart of all 5 pods under heavier traffic had
0 failures in 1013 requests. The likely cause is a request caught during a
pod scale-down, but it was not confirmed.

## Test 2: bad release, aborted automatically

`FAULT_ERROR_RATE: "0.3"`: 30% of `GET /` on the new version return 500.

| Elapsed | State |
|---|---|
| +40 s | 20%: 1 canary pod, analysis running |
| +132 s | **Aborted**: `Metric "error-rate" assessed Failed due to failed (2) > failureLimit (1)` |
| +139 s | Canary scaled away; all 5 pods on the stable version |

| Metric | Measurements | Result |
|---|---|---|
| error-rate (limit 5%) | 17.1%, 14.3% | Failed |
| p95-latency (limit 0.5 s) | 19 ms, 41 ms | Passed |

The measured error rate is below the injected 30% because Prometheus's own
`/metrics` scrapes, which always succeed, are counted as canary requests.
Excluding `/metrics` from the query would make the check more sensitive.

**User impact:** 31 of 816 requests failed (3.8%), during the roughly 90
seconds the single canary pod was live. With a normal rolling update, all
pods would have reached 30% errors.

### Bringing Git back in line

After an abort, the cluster is safe but Git still describes the bad
version, so Argo CD reports the Rollout as **Degraded**. Recovery is a
`git revert` of the bad commit. The reverted template matched the running
stable version, so the Rollout returned to Healthy with no new canary and
no pod restarts.

## Migration from Deployment

Switching the app from a Deployment to a Rollout caused about 50 s of
downtime in dev. Argo CD pruned the old Deployment before the Rollout
existed. The fix was `PruneLast=true`. See
[lessons learned](lessons-learned.md#1-deployment--rollout-migration-caused-50-s-of-downtime).
