# loki-config — central logging (platform service)

Loki stores the logs of every pod in the cluster for **14 days**; Grafana Alloy
ships them; Grafana reads them. Stood up because a pod's logs went with it:
the agents' fabricae (ns `legion-fabricae`) are short-lived, and reading what
an agent did meant `kubectl exec` into its pod while it still ran.

## How it's deployed

| | |
|---|---|
| Argo CD apps | `loki-config` (wave 18), `loki` (wave 19), `alloy` (wave 20); project `platform-services` |
| App definitions | [`applications/templates/loki/`](../../applications/templates/loki/) |
| Charts | `grafana/loki` 7.7.0 (Loki 3.6.20), `grafana/alloy` 1.16.1 (Alloy v1.22.1); versions in `.config/shared/values.yaml` `repos.loki` / `repos.alloy` |
| Env values | `.config/<env>/loki.yaml`, `.config/<env>/alloy.yaml` |
| Namespaces | `loki` (Loki), `alloy` (Alloy); both created by this chart, with their CNPs, before the workloads start |
| Images | `grafana/loki:3.6.20`, `grafana/alloy:v1.22.1`: official multi-arch, **linux/arm64 verified** in the registry manifest lists |

- **Loki**: `deploymentMode: SingleBinary`, one replica, `auth_enabled: false`
  (single tenant), schema v13 / TSDB, chunks and index on the filesystem of a
  20Gi Longhorn RWO volume. Retention 336h by the compactor
  (`retention_enabled`). Gateway, MinIO, caches, canary, tests, the rules
  sidecar and the scalable read/write/backend targets are off. No nas-daily
  backup: 14 days of logs are not worth a nightly copy.
- **Alloy**: a DaemonSet, one pod per node. Each pod lists the pods on its own
  node (`discovery.kubernetes`, `spec.nodeName=$K8S_NODE_NAME`) and tails their
  files under `/var/log/pods` (`loki.source.file`, the node's `/var/log`
  mounted read-only). Lines are shipped while the pod runs, so they stay in
  Loki after the pod is removed.
  - Labels: `namespace`, `pod`, `container`, `node`, `app`
    (`app.kubernetes.io/name`, else `app`), and `level` for JSON lines
    (lower-cased).
  - Structured metadata (not labels, to keep the stream count low):
    `trace_id`, `span_id` from JSON lines.

## Endpoints

| What | Address |
|---|---|
| Push (Alloy) | `http://loki.loki.svc.cluster.local:3100/loki/api/v1/push` |
| Query (Grafana) | `http://loki.loki.svc.cluster.local:3100` |
| Metrics | Loki `:3100/metrics`, Alloy `:12345/metrics` (ServiceMonitors, kube-prometheus-stack) |

No UI of its own and no gateway route: Loki is read through Grafana.

## Grafana

`platform/observability-config` provisions the **Loki** datasource (uid
`loki`) by static mount, like Jaeger's. Both ways to traces:

- Logs → trace: the derived field `TraceID` turns a line's `trace_id`
  structured metadata into a link to the Jaeger datasource (uid `jaeger`).
- Trace → logs: the Jaeger datasource's `tracesToLogsV2` opens Loki with
  `{namespace=~".+"} | trace_id="<trace id>"`, the span's window ±5 min.

## Network policies

Ingress-only CNPs (`templates/ciliumnetworkpolicy.yaml`,
`docs/network-policies.md`): Loki takes 3100 from ns `alloy` (push) and ns
`observability` (Grafana queries, Prometheus scrape), and anything from its
own namespace (memberlist/gRPC to itself). Alloy takes 12345 from
`observability` only. Egress stays open, so Alloy reaches the kube-apiserver
and Loki without an egress rule. Kubelet probes come from the host identity,
admitted by default.

## Verify after a release

```sh
kubectl get cnp -n loki; kubectl get cnp -n alloy      # VALID True
kubectl -n loki get pods; kubectl -n alloy get ds alloy  # 1/1, N/N
```

Grafana → Explore → Loki → `{namespace="legion"}`; a JSON line with a
`trace_id` shows a "View trace in Jaeger" link.

## Rollback

Remove `applications/templates/loki/` (Argo prunes the three apps; the Loki
PVC goes with the StatefulSet), the `loki-datasource` mount in
`.config/<env>/observability.yaml` and
`platform/observability-config/templates/grafana-loki-datasource-configmap.yaml`.
