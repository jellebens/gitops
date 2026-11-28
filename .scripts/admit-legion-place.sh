#!/usr/bin/env bash
# Admit the cluster as a place of Legion's (legion legate/README.md, "A place
# is admitted"), seal its centurion's credential, and turn the centurion on in
# .config/lab/legion.yaml (landingzones/legion/README.md, "The centurion").
#
# It asks for the admin token (not shown as you type), calls POST /places on
# legate, and hands the credential the answer shows once straight to kubeseal:
# it is never printed or written to a file. A place is admitted once; a second
# run is refused by legate (409) and changes nothing here.
#
# Usage:  .scripts/admit-legion-place.sh [place] [holds]     (cluster 2)
# Needs: curl, python3, kubeseal with a context that reaches the sealed-secrets
# controller (ns argocd), and WSL trusting the lab CA (it does).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
F=.config/lab/legion.yaml
PLACE=${1:-cluster}
HOLDS=${2:-2}
URL=https://legion.lab.local/api/places
NS=legion-fabricae
[[ "$HOLDS" =~ ^[0-9]+$ ]] || { echo "holds is a whole number" >&2; exit 1; }
grep -q '^centurion:' "$F" && { echo "$F already has a centurion block; the place is admitted" >&2; exit 1; }

CERT=$(mktemp); ANSWER=$(mktemp)
trap 'rm -f "$CERT" "$ANSWER"' EXIT
for try in 1 2 3 4 5 6; do
  if kubeseal --fetch-cert --controller-name sealed-secrets --controller-namespace argocd > "$CERT" 2>/dev/null \
     && grep -q 'BEGIN CERTIFICATE' "$CERT"; then break; fi
  [ "$try" = 6 ] && { echo "cannot reach the sealed-secrets controller (kubectl context? DNS?)" >&2; exit 1; }
  sleep 3
done

read -rsp "Admin token (not shown): " token; echo
kind=cluster; [ "$PLACE" = cluster ] || kind=host
code=$(curl -sS -o "$ANSWER" -w '%{http_code}' -X POST "$URL" \
  -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
  --data "{\"name\":\"$PLACE\",\"kind\":\"$kind\",\"holds\":$HOLDS}")
unset token
if [ "$code" != 201 ]; then
  echo "legate answered $code:" >&2
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("title",""), "-", d.get("detail",""))' "$ANSWER" >&2 || true
  exit 1
fi

S_CRED=$(python3 -c 'import json,sys; sys.stdout.write(json.load(open(sys.argv[1]))["credential"])' "$ANSWER" \
  | kubeseal --raw --cert "$CERT" --namespace "$NS" --name legion-centurion --from-file=/dev/stdin)
: > "$ANSWER"
export S_CRED PLACE HOLDS

python3 - "$F" <<'PY'
import os, sys
path = sys.argv[1]
e = os.environ
lines = open(path, encoding="utf-8").read().rstrip("\n").split("\n")
lines += [
    "",
    "# The cluster's centurion: its place admitted with POST /places, and the",
    "# credential it was shown sealed for the namespace of the fabricae, by",
    "# .scripts/admit-legion-place.sh.",
    "centurion:",
    "  enabled: true",
    '  place: "%s"' % e["PLACE"],
    "  holds: %s" % e["HOLDS"],
    "  secret:",
    "    encryptedData:",
    '      credential: "%s"' % e["S_CRED"],
    "",
]
open(path, "w", encoding="utf-8", newline="\n").write("\n".join(lines))
PY
echo "place $PLACE admitted, holding $HOLDS; its credential is sealed into $F and the centurion is ON there"
echo "next, on a branch off develop:  git add $F && git commit -m 'feat(legion): admit the cluster and run its centurion' && git push, then a PR into develop"
