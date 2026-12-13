#!/bin/sh
# Puts the archive of scripts/backup.sh into a cluster, and starts the web server:
# namespace, secrets with the keys, a volume with the database and the chunks, and the deployment.
# Needs kubectl (Kubernetes 1.29 or later; the pod has a privileged sidecar).
#   NS         namespace (default esa-hubble)
#   LXR_ID     identifier of the archive (as for backup.sh)
#   LXR_MOUNT_IMAGE  image of the sidecar
set -eu
cd "$(dirname "$0")/.."
NS=${NS:-esa-hubble}
ID=${LXR_ID:-01-esa-hubble}
MOUNT_IMAGE=${LXR_MOUNT_IMAGE:-ghcr.io/elykseer/elykseer-ml-mount:main}
OUT=${OUT:-$PWD/out}
K() { kubectl -n "${NS}" "$@"; }

[ -f "${OUT}/keys/signer.fpr" ] || { echo "run scripts/backup.sh first" >&2; exit 1; }
kubectl create namespace "${NS}" --dry-run=client -o yaml | kubectl apply -f - > /dev/null
# the sidecar is privileged: the namespace must allow it
kubectl label namespace "${NS}" pod-security.kubernetes.io/enforce=privileged --overwrite > /dev/null

K create configmap lxr-config --from-literal=LXR_ID="${ID}" --from-literal=LXR_SIGNER="$(cat "${OUT}/keys/signer.fpr")" \
  --dry-run=client -o yaml | K apply -f - > /dev/null
K create secret generic lxr-keys --from-file="${OUT}/keys/reader.asc" --from-file="${OUT}/keys/signer.asc" \
  --dry-run=client -o yaml | K apply -f - > /dev/null
K create secret generic lxr-sinks --from-file="${OUT}/sinks.json" \
  --dry-run=client -o yaml | K apply -f - > /dev/null

# the volume with the database ("db") and the chunks ("sink"), filled through a pod
K apply -f deployment/volume.yaml > /dev/null
K delete pod lxr-fill --ignore-not-found > /dev/null
K apply -f - > /dev/null <<EOT
apiVersion: v1
kind: Pod
metadata: { name: lxr-fill }
spec:
  restartPolicy: Never
  containers:
    - name: fill
      image: ${MOUNT_IMAGE}
      command: ["sleep", "infinity"]
      volumeMounts: [ { name: repo, mountPath: /repo } ]
  volumes: [ { name: repo, persistentVolumeClaim: { claimName: lxr-repo } } ]
EOT
K wait --for=condition=Ready pod/lxr-fill --timeout=180s > /dev/null
# the web server must not use the volume while it changes: stop it if it runs
K scale deployment/website --replicas=0 > /dev/null 2>&1 || true
K exec lxr-fill -- rm -rf /repo/db /repo/sink
tar -C "${OUT}" -cf - db sink | K exec -i lxr-fill -- tar --warning=no-unknown-keyword -xf - -C /repo
K delete pod lxr-fill --wait=true > /dev/null

K apply -f deployment/website.yaml > /dev/null
K scale deployment/website --replicas=1 > /dev/null
K rollout status deployment/website --timeout=240s
echo "try:  kubectl -n ${NS} port-forward service/website 8080:80   and open http://localhost:8080/"
