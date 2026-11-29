# legion-config

Cluster-scoped prerequisites for the [Legion](../../landingzones/legion)
landing zone, deployed by the Argo app `legion-config` (project
platform-services, wave 29, before `legion` at 30). They live here because the
`landing-zones` AppProject only allows Namespaces at cluster scope. The app
exists when `legion.enabled` is true (`.config/lab/apps.yaml`).

| Object | Why |
|---|---|
| StorageClass `longhorn-legion-workspace` | Longhorn class for each fabrica's workspace claim: reclaim **Delete** (the default `longhorn` class is Retain, which left one Released 10Gi volume per ended fabrica), 1 replica, `dataLocality: best-effort`, `WaitForFirstConsumer`. |

Values: [`values.yaml`](values.yaml), lab overrides in
`.config/lab/legion-config.yaml` (optional, not present).

Volumes made before this class existed are on `longhorn` and stay Released
after their fabrica ends; the owner deletes them by hand
(`kubectl get pv | grep legion-fabricae`, then `kubectl delete pv <name>`).
A storage class of a claim cannot change, so a fabrica running when this
lands keeps its old volume until it ends.
