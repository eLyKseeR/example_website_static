# eLyKseeR provided static website (example)

The static website shows images from ESA/Hubble. All the data is provided
through an [eLyKseeR](https://github.com/eLyKseeR/elykseer-ml) archive. The web server (nginx) runs
in Kubernetes. A sidecar container of its pod (`elykseer-ml-mount`) mounts the archive, read only,
at `/lxr/data`; nginx sees it as `/data` and serves it.

```mermaid
flowchart LR
  subgraph local["Workstation"]
    data["data/<br/>index.html, pages, images/"]
    backup["scripts/backup.sh<br/>(docker: elykseer-ml)"]
    out["out/<br/>db, sink, keys, sinks.json<br/>gnupg (keep offline)"]
    deploy["scripts/deploy.sh<br/>(kubectl)"]
    data --> backup --> out
    out --> deploy
  end

  subgraph k8s["Kubernetes, namespace esa-hubble"]
    cm["ConfigMap lxr-config<br/>LXR_ID, LXR_SIGNER"]
    sec["Secrets lxr-keys, lxr-sinks"]
    pvc[("PVC lxr-repo<br/>db + sink chunks")]
    nginxcfg["ConfigMap nginx-site<br/>default.conf"]
    subgraph pod["Pod website (Deployment, 1 replica)"]
      side["sidecar lxr-mount<br/>(privileged)<br/>lxr_mount"]
      shared[/"emptyDir lxr<br/>/lxr/data (FUSE mount)"/]
      nginx["nginx<br/>root /data -> /lxr/data"]
      side -- "mounts, read only<br/>(Bidirectional)" --> shared
      shared -- "HostToContainer" --> nginx
    end
    svc["Service website :80"]
    nginx --> svc
  end

  deploy -- "creates / applies" --> cm
  deploy --> sec
  deploy -- "fills via lxr-fill pod" --> pvc
  deploy -- "applies website.yaml" --> pod
  deploy --> nginxcfg
  cm --> side
  sec --> side
  pvc --> side
  nginxcfg --> nginx
  svc --> browser(["Browser<br/>kubectl port-forward 8080:80"])
```

The images with their original URL:
- [page](https://esahubble.org/images/heic2017a/) [heic2017a.jpg](https://cdn.esahubble.org/archives/images/large/heic2017a.jpg)
  - Credit: NASA, ESA, A. Simon (Goddard Space Flight Center), and M. H. Wong (University of California, Berkeley) and the OPAL team.
- [page](https://esahubble.org/images/heic2007a/) [heic2007a.jpg](https://cdn.esahubble.org/archives/images/publicationjpg/heic2007a.jpg)
  - Credit: NASA, ESA, and STScI
- [page](https://esahubble.org/images/heic1509a/) [heic1509a.jpg](https://cdn.esahubble.org/archives/images/publicationjpg/heic1509a.jpg)
  - Credit: NASA, ESA, the Hubble Heritage Team (STScI/AURA), A. Nota (ESA/STScI), and the Westerlund 2 Science Team
- [page](https://esahubble.org/images/heic1501a/) [heic1501a.jpg](https://cdn.esahubble.org/archives/images/screen/heic1501a.jpg)
  - Credit: [NASA](http://www.nasa.gov/), [ESA/Hubble](http://www.spacetelescope.org/) and the Hubble Heritage Team
- [page](https://esahubble.org/images/potw2050a/) [potw2050a.jpg](https://cdn.esahubble.org/archives/images/large/potw2050a.jpg)
  - Credit: ESA/Hubble & NASA, S. Jha
- [page](https://esahubble.org/images/heic2018b/) [heic2018b.jpg](https://cdn.esahubble.org/archives/images/screen/heic2018b.jpg)
  - Credit: ESA/Hubble & NASA, A. Riess and the SH0ES team
- [page](https://esahubble.org/images/heic0715a/) [heic0715a.jpg](https://cdn.esahubble.org/archives/images/screen/heic0715a.jpg)
  - Credit: NASA, ESA and the Hubble Heritage (STScI/AURA)-ESA/Hubble Collaboration
- [page](https://esahubble.org/images/heic1608a/) [heic1608a.jpg](https://cdn.esahubble.org/archives/images/screen/heic1608a.jpg)
  - Credit: NASA, ESA, Hubble Heritage Team
- [page](https://esahubble.org/images/potw1345a/) [potw1345a.jpg](https://cdn.esahubble.org/archives/images/screen/potw1345a.jpg)
  - Credit: ESA/Hubble & NASA
- [page](https://esahubble.org/images/heic1307a/) [heic1307a.jpg](https://cdn.esahubble.org/archives/images/large/heic1307a.jpg)
  - Credit: NASA, ESA, and the Hubble Heritage Team ([AURA](http://www.aura-astronomy.org/)/[STScI](http://www.stsci.edu/))

## What you need

- `docker`, to run the eLyKseeR tools that make the archive (`scripts/backup.sh`).
- `kubectl`, and a cluster of Kubernetes 1.29 or later (the sidecar is a "native" sidecar).
  It must allow a **privileged** container in the namespace. [`kind`](https://kind.sigs.k8s.io) does.
- The images `ghcr.io/elykseer/elykseer-ml-mount` (the sidecar) and
  `ghcr.io/elykseer/elykseer-ml-binaries` (the tools: `lxr_backup`, `lxr_keyring`, `gpg`). The tools image
  must be a build of the `main` branch of elykseer-ml from December 2026 or later (`lxr_keyring` and
  `gpg` are new there). If `backup.sh` ends without output, the image is older: set `LXR_IMAGE`.

## Data preparation

```sh
scripts/backup.sh
```

This makes the archive of `data/` in `out/`:

| path | what |
|---|---|
| `out/db` | the meta data database (encrypted) |
| `out/sink` | the chunks (encrypted) |
| `out/keys` | `reader.asc` (the private key for the cluster), `signer.asc`, `signer.fpr` (public) |
| `out/sinks.json` | where the sidecar finds the chunks |
| `out/gnupg` | all keys of the archive, **including the recovery key** |

Run it again after `data/` changed: a new snapshot is added to the archive. A pod that starts after
that shows the new files (see below).

Variables: `LXR_ID` (the identifier of the archive, default `01-esa-hubble`; use the same for
`deploy.sh`), `LXR_IMAGE` (the image with the tools), `OUT` (default `out/`).

## Publish on `kind`

```sh
export KUBECONFIG=/tmp/exsite01.kubeconfig
kind create cluster --name exsite01 --wait 4m
```

start the deployment:
```sh
scripts/deploy.sh
```

It makes the namespace `esa-hubble` (labelled `privileged`, for the sidecar), the config map
`lxr-config` (identifier and signer), the secrets `lxr-keys` and `lxr-sinks`, and the claim
`lxr-repo` with `db` and `sink`. Then it applies [`deployment/website.yaml`](deployment/website.yaml)
and waits for the rollout. Look at the site:

```sh
kubectl -n esa-hubble port-forward service/website 8080:80
# open http://localhost:8080/
```

Other clusters: set `KUBECONFIG` (or the context) to the cluster, and `NS` for another namespace.
`LXR_MOUNT_IMAGE` and the image in `website.yaml` choose the sidecar.

Remove everything: `kubectl delete namespace esa-hubble` (or `kind delete cluster --name exsite01`).

## Update the site

Change `data/`, run `scripts/backup.sh`, then `scripts/deploy.sh`. The script replaces `db` and
`sink` on the volume while the web server is stopped, then starts it again. The sidecar mounts
`latest` (`LXR_SNAPSHOT` in `website.yaml`; a time as in the snapshot names pins a version), and a
running mount does not change when new backups appear.

## What is stored in the cluster

Everything on the volume is encrypted. Only the FUSE mount inside the pod shows the readable site.
(Checked on `kind` with `kubectl exec`; a spot check, not a cryptographic audit.)

| Object | Form |
|---|---|
| Deployment `website` (1 replica), Pod 2/2 | sidecar `lxr-mount` (privileged) and `nginx:1.29-alpine` |
| Service `website` | ClusterIP, port 80 |
| PVC `lxr-repo` | 1 Gi, `ReadWriteOnce`: `db/` and `sink/` |
| ConfigMap `lxr-config` | archive ID `01-esa-hubble`, fingerprint of the signer (public) |
| Secret `lxr-keys` | `reader.asc`: the armored PGP **private** key of the reader; `signer.asc`: public key |
| Secret `lxr-sinks` | `sinks.json`: points to `/repo/sink`, holds no credentials |

On the volume (seen from the sidecar, `/repo`):
- `sink/`: 434 chunk files of 256 KiB (31 MB), named by hash (`ab/f9/e535…df9ab.lxr`): no file names.
  The first bytes of a chunk are random (`65 b1 f7 0f 91 19 3b 5e …`), without a magic number.
- `db/`: a git-style object store (461 files) addressed by hash.
- Searching all chunks finds no `<html`, `<img`, `Hubble` or `NASA`, and no JPEG header
  (`FFD8FFE0`/`FFD8FFE1`). Searching `db/` and `sink/` finds no `heic1307a` or `index.html`.

What nginx sees:
- `lxr on /lxr/data type fuse.lxr (ro,…)`, and `/data` is a link to it.
- `index.html` starts with `<!DOCTYPE html>`, `images/heic1307a.jpg` with `ff d8 ff e0 … JFIF`;
  `/data/images` is 11.8 MB of real JPEGs.
- The sidecar decrypts on read, in memory. Its GnuPG home is an in-memory `emptyDir`
  (`medium: Memory`): the private key never reaches a disk.

Limits:
- The cluster holds the reader private key as a Secret: whoever can read secrets in `esa-hubble` can
  decrypt the archive. Someone with only the volume sees ciphertext.
- macOS metadata files (`._db`, `._sink`, `._eb`, …) from `tar` in `deploy.sh` end up on the volume.
  They are harmless and not needed.

## What to consider

- **Keep `out/gnupg` safe and offline**, above all the recovery key. Without a private key of the
  keyring, the archive cannot be read any more. `out/` is in `.gitignore`: never commit it.
  The cluster gets only the reader key (a Secret, in memory in the pod).
- **The sidecar is privileged**: it mounts a file system and passes the mount on to nginx. nginx is
  not privileged and sees the files read only. For pods without a privileged container, use the CSI
  plugin of elykseer-ml (`deploy/csi`), which is not used in this example.
- **`/data` is a link** to `/lxr/data`: a mount reaches the other container only when it lies below
  the mount point of the shared volume. A mount directly at `/data` shows nginx an empty directory.
- **Chunks and database are on one volume** (`lxr-repo`, 1 Gi, `ReadWriteOnce`): fine for this
  example. For more data, put the chunks into S3 or another sink (`sinks.json`, see the documents of
  elykseer-ml) and keep only `db` on the volume. The deployment has one replica and the strategy
  `Recreate`, because of the single-node volume.
- **Files are read with the owner and permissions recorded** in the archive. nginx reads them as
  "other": keep `data/` readable by everyone (`0644`, directories `0755`).
- **A missing or damaged chunk gives an I/O error** (a failed request), never other data.
- **The scripts on Linux**: `out/` belongs to the user 1000 of the tools image.
- Tested with `kind` (v0.33) on macOS (arm64) only.

## License

The images are from [ESA/Hubble](https://esahubble.org/copyright/), licensed under
[CC BY 4.0](http://creativecommons.org/licenses/by/4.0/); the credits are above. The scripts and
manifests: see `LICENSE`.
