#!/usr/bin/env bash
# Make the password of the role legion_report, Grafana's reader of legate's
# schema `report` (landingzones/legion/README.md, "The report in Grafana"),
# and seal it twice:
#
#   ns legion,        secret legion-report-db         username, password
#                     -> .config/lab/legion.yaml, postgres.reportRole
#   ns observability, secret grafana-legion-postgres  LEGION_PG_PASSWORD
#                     -> .config/lab/observability.yaml, legionPostgres
#
# Usage:  .scripts/seal-legion-report.sh
# The password is made here from /dev/urandom, goes to kubeseal over stdin
# and is never shown or written in the clear. Re-run to make a new one (a
# rotation): release both files together, or Grafana and the role disagree.
# Needs a kubectl context that can reach the sealed-secrets controller
# (ns argocd).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
LZ=.config/lab/legion.yaml
OBS=.config/lab/observability.yaml
grep -q '# BEGIN .scripts/seal-legion-report.sh' "$LZ" || { echo "$LZ has no block for this script" >&2; exit 1; }
grep -q '^legionPostgres:$' "$OBS" || { echo "$OBS has no legionPostgres block" >&2; exit 1; }

# The controller's public certificate, fetched once with retries (WSL's
# lookup of the API server's name fails now and then).
CERT=$(mktemp)
trap 'rm -f "$CERT"' EXIT
for try in 1 2 3 4 5 6; do
  if kubeseal --fetch-cert --controller-name sealed-secrets --controller-namespace argocd > "$CERT" 2>/dev/null \
     && grep -q 'BEGIN CERTIFICATE' "$CERT"; then break; fi
  [ "$try" = 6 ] && { echo "cannot reach the sealed-secrets controller (kubectl context? DNS?)" >&2; exit 1; }
  sleep 3
done

seal() {  # seal <namespace> <secret name>, the value on stdin
  kubeseal --raw --cert "$CERT" --namespace "$1" --name "$2" --from-file=/dev/stdin
}

# 32 characters of [A-Za-z0-9]: nothing a connection string must escape.
# A fixed read, then a cut: no reader in the pipe closes early, so pipefail
# sees no SIGPIPE (tr | head on /dev/urandom ends the script with exit 141).
password=$(head -c 1024 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9')
password=${password:0:32}
[ ${#password} -eq 32 ] || { echo "could not make a password" >&2; exit 1; }

S_USER=$(printf '%s' legion_report | seal legion legion-report-db)
S_PASS=$(printf '%s' "$password" | seal legion legion-report-db)
S_GRAFANA=$(printf '%s' "$password" | seal observability grafana-legion-postgres)
unset password
export S_USER S_PASS S_GRAFANA

python3 - "$LZ" "$OBS" <<'PY'
import os, sys
lz, obs = sys.argv[1], sys.argv[2]
e = os.environ

lines = open(lz, encoding="utf-8").read().split("\n")
start = next(i for i, l in enumerate(lines) if l.strip() == "# BEGIN .scripts/seal-legion-report.sh")
end = next(i for i, l in enumerate(lines) if l.strip() == "# END .scripts/seal-legion-report.sh")
block = [
    "  # BEGIN .scripts/seal-legion-report.sh",
    "  reportRole:",
    "    enabled: true",
    "    sealedSecret:",
    "      encryptedData:",
    '        username: "%s"' % e["S_USER"],
    '        password: "%s"' % e["S_PASS"],
    "  # END .scripts/seal-legion-report.sh",
]
text = "\n".join(lines[:start] + block + lines[end + 1:])
with open(lz, "w", encoding="utf-8", newline="\n") as f:
    f.write(text)

lines = open(obs, encoding="utf-8").read().split("\n")
start = lines.index("legionPostgres:")
end = start + 1
while end < len(lines) and lines[end].startswith(" "):
    end += 1
block = [
    "legionPostgres:",
    "  sealedSecret:",
    "    encryptedData:",
    '      LEGION_PG_PASSWORD: "%s"' % e["S_GRAFANA"],
]
text = "\n".join(lines[:start] + block + lines[end:])
with open(obs, "w", encoding="utf-8", newline="\n") as f:
    f.write(text)
PY
echo "sealed into $LZ and $OBS"
echo "next:  git add $LZ $OBS && git commit -m 'legion: seal the password of legion_report' && git push"
