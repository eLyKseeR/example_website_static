#!/bin/sh
# Pushes data/ to an eLyKseeR archive in out/:
#   out/db            the meta data database (encrypted)
#   out/sink          the chunks (encrypted)
#   out/keys          reader.asc (private key of the reader, for the cluster), signer.asc (public)
#   out/gnupg         the keys of the archive. KEEP THE RECOVERY KEY (and this directory) OFFLINE:
#                     without a private key of the keyring the archive cannot be read any more
#   out/sinks.json    where the sidecar finds the chunks
# Run again after data/ changed: a new snapshot is added (and the sidecar of a new pod shows it).
# Needs docker. LXR_IMAGE: the image with the lxr tools.
set -eu
cd "$(dirname "$0")/.."
OUT=${OUT:-$PWD/out}
IMAGE=${LXR_IMAGE:-ghcr.io/elykseer/elykseer-ml-binaries:main}
ID=${LXR_ID:-01-esa-hubble}

mkdir -p "${OUT}"
chmod 777 "${OUT}"   # the image runs as the user coq (1000)
docker run --rm -e "ID=${ID}" -v "$PWD/data:/data:ro" -v "${OUT}:/out" "${IMAGE}" bash -ec '
  export PATH="$PATH:$HOME/.local/bin" GNUPGHOME=/out/gnupg
  mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"
  fpr() { gpg --batch --with-colons --list-keys "=$1" 2> /dev/null | awk -F: "\$1==\"fpr\"{print \$10; exit}"; }
  # the writer signs the keyring, the reader is for the cluster, the recovery key is for you
  for n in writer reader recovery; do
    [ -n "$(fpr $n)" ] || gpg --batch --pinentry-mode loopback --passphrase "" --quick-gen-key $n default default never > /dev/null 2>&1
  done
  export LXR_SIGNER=$(fpr writer)
  cd /out
  lxr_keyring show -d db -i "$ID" > /dev/null 2>&1 \
    || lxr_keyring init -d db -i "$ID" --recipient "$(fpr reader)" --recipient "$(fpr recovery)"
  # the files of data/ are the top of the archive: /index.html, /images/...
  cd /data
  lxr_backup -x /out/sink -d /out/db -n 16 -i "$ID" -D . -R
  cd /out
  mkdir -p keys
  gpg --batch --armor --export-secret-keys "$(fpr reader)" > keys/reader.asc 2> /dev/null
  gpg --batch --armor --export "$LXR_SIGNER" > keys/signer.asc
  echo "$LXR_SIGNER" > keys/signer.fpr
  echo "{ \"sinks\": [ { \"type\": \"FS\", \"name\": \"s\", \"credentials\": { \"user\": \"*\" }, \"access\": { \"basepath\": \"/repo/sink\" } } ] }" > sinks.json
  gpgconf --kill all
  chmod -R a+rX /out
'
echo "archive in ${OUT}: next, scripts/deploy.sh"
