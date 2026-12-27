# Oracle Cloud Infrastructure

**Region:** ap-sydney-1  
**Tenancy:** `ocid1.tenancy.oc1..aaaaaaaa3t6wd5cb4rcwtko3xeovprpnvf4iixks5ytomyftvulepxxnyt5q`

## CLI Configuration

Installed via `brew install oci-cli`. Config file at `~/.oci/config`:

```ini
[DEFAULT]
user=ocid1.user.oc1..aaaaaaaaszjir6oukoajkrfd4ftanulepcokjrmypv3n5hqg7isafmakalea
fingerprint=a4:54:b1:8d:2f:0c:a9:b3:79:aa:d0:16:78:08:da:e4
tenancy=ocid1.tenancy.oc1..aaaaaaaa3t6wd5cb4rcwtko3xeovprpnvf4iixks5ytomyftvulepxxnyt5q
region=ap-sydney-1
key_file=~/oci.pem
```

The private key + all the above fields are backed up in Vault at `kv/oci/api-key`.
On a fresh machine: `source scripts/vault-env.sh && vlogin && bash scripts/restore-oci-creds.sh`
materializes both `~/.oci/config` and `~/oci.pem`.

## Compartments

| Name | OCID                                                                                  |
| ---- | ------------------------------------------------------------------------------------- |
| main | `ocid1.compartment.oc1..aaaaaaaays62ka24mqjmg7ej5khoswujbqjhwwlvalkjbfm7lz5pkmqugwba` |

## Compute Instances

### ampere-ubuntu

| Property            | Value                                                                                         |
| ------------------- | --------------------------------------------------------------------------------------------- |
| Compartment         | main                                                                                          |
| Shape               | VM.Standard.A1.Flex                                                                           |
| OCPUs               | 4                                                                                             |
| Memory              | 24 GB                                                                                         |
| Processor           | 3.0 GHz Ampere® Altra™                                                                        |
| State               | **TERMINATED** (2026-05-26)                                                                   |
| Availability Domain | AP-SYDNEY-1-AD-1 (CLI form: `tbGS:AP-SYDNEY-1-AD-1` — tenancy-aliased)                        |
| Fault Domain        | FAULT-DOMAIN-2                                                                                |
| Created             | 2023-09-14                                                                                    |
| Terminated          | 2026-05-26                                                                                    |
| Private IP          | 10.0.0.127 (was)                                                                              |
| Public IP           | `<old-ampere-public-ip>` (was — now detached; see Reserved IPs below)                                  |
| Instance OCID       | `ocid1.instance.oc1.ap-sydney-1.anzxsljrxbp2yoqcuh4ka3eoi4novuompif6tkoiqij57zi7fxmh24b5q53a` |
| Services            | **TERMINATED** — all services migrated to OKE. WireGuard replaced by Tailscale.              |
| Boot volume         | Preserved (`--preserve-boot-volume true`); backup taken 2026-05-26.                           |

#### Gotcha: Oracle's Ubuntu image has no logrotate

Oracle Cloud's Ubuntu 22.04 aarch64 cloud image ships **without** the `logrotate`
package and without `/etc/logrotate.conf`. Anything not self-rotated (notably
`/var/log/btmp` and `/var/log/wtmp`) grows unbounded. On 2026-05-23 this filled
`/var/sda1` enough that MicroK8s' kubelet hit its `nodefs.available<1Gi`
eviction threshold and started evicting pods — including `argocd-dex-server`,
which broke GitHub SSO login to ArgoCD.

This was fixed on the now-terminated ampere-ubuntu instance by manually installing
`logrotate`, writing `/etc/logrotate.d/{btmp,wtmp}`, and capping journald at 500 MiB.
**Not applicable to OKE** — node log rotation is managed by OKE's managed node pool.

## OKE Cluster Health & Capacity (homelab)

**Cluster Status:** ACTIVE (v1.36.4 since 2026-10-28: control plane via ORM, both workers replaced onto the 2026.09.18 OL 8.10 image — node IPs change every rebuild/cycle; treat these as point-in-time)

| Node | Internal IP | Status | Capacity | Mem used | CPU used |
|------|-------------|--------|----------|----------|----------|
| FD-1 (10.0.1.32)  | 10.0.1.32  | Ready | 2 OCPU / 12 GB RAM | 4.1 GB (44%) | 16% |
| FD-2 (10.0.1.166) | 10.0.1.166 | Ready | 2 OCPU / 12 GB RAM | 1.0 GB (10%) | 2%  |

**Total Cluster:** 4 OCPU / 24 GB RAM (within Always Free tier). ~36% memory / ~11% CPU in use — roughly **12 GB RAM free** (measured 2026-06-01 via metrics-server). The cluster is *not* memory- or CPU-constrained; an earlier note here claiming "~1.5 GB available / 87% CPU-bound / pods evicting" was inaccurate and has been corrected against live `kubectl top` data.

**Workload Distribution:**
- `argocd` (2 replicas) + `vault` (1) + `vault-secrets-operator` + `caddy` (2 replicas) + `authentik` (server+worker) + `cloudnative-pg` operator (1) + `databases`/`pg-shared` Postgres (1) + `vaultwarden` (1) + `uptime-kuma` (1) + `garmin-mcp` (1) + `homepage` (1) + `metrics-server` (1) + `tailscale-operator` (1)
- Top memory consumers (actual RSS): argocd-application-controller ~317 MB, uptime-kuma ~219 MB, oke-dataplane-observability-agent ~170 MB ×2, vaultwarden ~138 MB, homepage ~106 MB. caddy ~50 MB. (hermes removed 2026-06-06)

**Metrics:** metrics-server is deployed (`apps/metrics-server`, wrapper over the upstream chart, `--kubelet-insecure-tls` for OKE managed kubelets). `kubectl top nodes` / `kubectl top pods -A` work cluster-wide.

### Deployed Applications (Helm Charts)

| Application | Version | Repository | Status |
|-------------|---------|-----------|--------|
| ArgoCD | v3.6.7 | ArgoCD | Manages this cluster |
| Vault | 1.18.1 | HashiCorp | Unsealed with auto-unseal |
| Caddy | 2.11.3 | Custom build | 2 replicas, TLS termination for `*.stevegore.au`; Authentik forward_auth (stateless, see dns.md) |
| Authentik | 2026.5.2 | goauthentik.io | GitHub-federated SSO + forward-auth outpost; Postgres on pg-shared, no Redis; secrets via VSO (`kv/authentik/config`) |
| CloudNativePG | 1.29.1 (chart 0.28.2) | cloudnative-pg | Cluster-wide Postgres operator (CRDs + controller) |
| pg-shared (Postgres) | 16 | CNPG `Cluster` | Shared instance in ns `databases`, 50 GB `oci-bv`; WAL+base backups to OCI Object Storage (`pg-backups` bucket) |
| Tailscale Operator | 1.98.3 | Tailscale | Manages k8s cluster membership on tailnet |
| Vaultwarden | 1.36.0 | — | MySQL backend on OCI via HeatWave; security fixes (SSO CSRF, enumeration) |
| Uptime Kuma | 2.3.2 | — | SQLite backend on 50GB OCI block volume; monitors pico+external services |
| Homepage | 0.10.9 | — | Service dashboard (gated by Authentik) |
| metrics-server | 0.8.0 (chart 3.13.0) | kubernetes-sigs | `kubectl top` / HPA metrics; `--kubelet-insecure-tls` |
| Cilium + Hubble | 1.20.0-rc.0 | Cilium | Policy-only generic-veth chaining over OKE Flannel; Hubble Relay/UI enabled |

ApplicationSet-managed Helm charts are defined in `apps/`; Cilium is the
prune-disabled standalone exception in `cilium/`. See
`argocd/applicationset.yaml` for the `infra-apps` ApplicationSet.

---

## Networking

### VCN: nebula

| Property    | Value                                                                                    |
| ----------- | ---------------------------------------------------------------------------------------- |
| CIDR Block  | 10.0.0.0/16                                                                              |
| DNS Label   | nebula                                                                                   |
| Domain Name | nebula.oraclevcn.com                                                                     |
| VCN OCID    | `ocid1.vcn.oc1.ap-sydney-1.amaaaaaaxbp2yoqa2larzivt567wt2wffa4g6b3iwtrbmjqbiamdsxrawtoa` |

### Subnets

| Name                  | CIDR        | Public Access |
| --------------------- | ----------- | ------------- |
| Public Subnet-nebula  | 10.0.0.0/24 | ✅ Yes        |
| Private Subnet-nebula | 10.0.1.0/24 | ❌ No         |

### Security List: nebula-public

| Protocol | Port(s)       | Source           | Description        |
| -------- | ------------- | ---------------- | ------------------ |
| TCP      | 22            | `var.home_ip_cidr` | SSH (home IP only) |
| TCP      | 80            | 0.0.0.0/0        | HTTP               |
| TCP      | 443           | 0.0.0.0/0        | HTTPS              |
| TCP      | 32400         | 0.0.0.0/0        | Plex               |
| ICMP     | type 3 code 4 | 0.0.0.0/0        | Path MTU Discovery |
| ICMP     | all           | 10.0.0.0/16      | Ping (VCN only)    |

### Security List: nebula-private

| Protocol | Port(s) | Source      | Description     |
| -------- | ------- | ----------- | --------------- |
| TCP      | 22      | 10.0.0.0/16 | SSH (VCN only)  |
| ICMP     | all     | 10.0.0.0/16 | Ping (VCN only) |

### Network Security Groups

| Name              | Purpose                              | VNICs                                          |
| ----------------- | ------------------------------------ | ---------------------------------------------- |
| mysql-heatwave    | MySQL HeatWave NSG                   | OKE private subnet nodes                       |
| oke-workers       | OKE worker nodes                     | OKE node pool                                  |
| oke-api-endpoint  | OKE API endpoint                     | OKE API endpoint VNIC                          |
| fss-mount-target  | NFS ingress for the homelab-fss MT   | `homelab-fss` Mount Target VNIC (Private subnet) |

Ingress on `fss-mount-target`: TCP/UDP 111 + 2048–2050 from the `oke-workers` NSG only. No egress rules (Mount Targets are pure responders). Worker NSG egress is `0.0.0.0/0`, so no worker-side rule change is needed.

Note: `allow-wireguard`, `allow-all-egress`, `allow-ssh`, and `allow-http-https` were deleted 2026-05-26 (all were attached to ampere-ubuntu which was terminated). TF code blocks for those were removed in commit `baf439e` on 2026-06-01.

### Gateways

| Name                    | Type             |
| ----------------------- | ---------------- |
| Internet Gateway-nebula | Internet Gateway |
| NAT Gateway-nebula      | NAT Gateway      |
| Service Gateway-nebula  | Service Gateway  |

## Other Resources

### Public IPs

| Name                   | IP              | Lifetime  | Attached to                          | State    |
| ---------------------- | --------------- | --------- | ------------------------------------ | -------- |
| caddy-nlb-reserved     | `<nlb-public-ip>`    | RESERVED  | OKE Caddy NLB (CCM-managed)         | ASSIGNED |
| publicip20230914115348 | `<old-ampere-public-ip>` | EPHEMERAL | (none — detached when ampere terminated 2026-05-26) | UNASSIGNED |
| (NAT gateway IP)       | `<nat-gateway-ip>`  | EPHEMERAL | NAT-Gateway-nebula                   | ASSIGNED |

`caddy-nlb-reserved` (`<nlb-public-ip>`) is a Terraform-managed reserved IP (`oci_core_public_ip.caddy_nlb` in `nlb.tf`). The Kubernetes CCM creates an NLB and attaches this IP to it when the Caddy `LoadBalancer` service is created. **Important:** when the OKE cluster is rebuilt, the CCM-created NLB is **not** automatically deleted. It must be manually removed so the reserved IP is freed for the new cluster's CCM:

```bash
# Check if IP is still assigned to an old NLB
oci network public-ip get --public-ip-address <nlb-public-ip> --region ap-sydney-1 | grep lifecycle-state
# If ASSIGNED, find and delete the old NLB:
oci nlb network-load-balancer list --compartment-id <compartment-ocid> --region ap-sydney-1 --all \
  | python3 -c "import sys,json; [print(n['id'],n['display-name']) for n in json.load(sys.stdin)['data']['items'] if any(i.get('ip-address')=='<nlb-public-ip>' for i in n.get('ip-addresses',[]))]"
oci nlb network-load-balancer delete --network-load-balancer-id <ID> --region ap-sydney-1 --force
```

### Boot Volumes

| Name                        | State     |
| --------------------------- | --------- |
| ampere-ubuntu (Boot Volume) | AVAILABLE (preserved; backup taken 2026-05-26) |

### Block Storage — Always Free budget ($0, exactly at the cap)

**Always Free cap is 200 GB total for boot + block storage combined.** As of
2026-06-13 we sit **exactly at 200 GB → $0**. Verified against live OCI billing
(Block Storage was ~AUD 0.31/day before the cleanup below):

| Volume | GB | Notes |
| ------ | -- | ----- |
| 2× OKE node boot volumes | 100 | Fixed — 50 GB minimum per node, one per node |
| `databases/pg-shared-1` PVC (oci-bv) | 50 | Postgres data |
| `uptime-kuma/uptime-kuma-data` PVC (oci-bv) | 50 | Over-provisioned — SQLite DB uses a few GB |
| **Total** | **200** | **At the cap → $0** |

**Key fact: OCI block volumes have a 50 GB hard minimum** — there is no small
`oci-bv` volume. Every `oci-bv` PVC therefore burns a full 50 GB slot regardless
of actual data. Boot (100 GB) is unavoidable, so `oci-bv` PVCs must total ≤ 100 GB
to stay at $0. **For small persistent data, use `oci-fss` instead** — it bills on
actual usage under the *separate, near-empty 100 GB FSS Always-Free allotment*,
independent of this block budget. `garmin-mcp` was migrated bv→fss on 2026-06-13
for exactly this reason (its PVC is a few-KB token file); see `apps/garmin-mcp/values.yaml`.
Current `oci-fss` consumers: `authentik-media` (5Gi), `garmin-mcp-data` (1Gi),
`gym-booker-data` (1Gi), `gokapi-data` (20Gi — file-sharing uploads, the only
one expected to hold real volume). Those sizes are requests, not reservations;
FSS bills on what is actually stored.
Caveat: the FSS CSI driver ignores `fsGroup`, so only root (or fsGroup-tolerant)
workloads can write to `oci-fss` — see the FSS non-root gotcha above.

We're now at the cap with no headroom. Before adding another `oci-bv` PVC, either
put it on `oci-fss` or shrink an existing volume first (block volumes can't shrink
in place — back up data, delete PVC, recreate smaller, restore).

**Orphan check:** the BV CSI driver leaves `AVAILABLE` (detached) volumes behind
after cluster rebuilds — these keep billing. On 2026-06-13, three orphans
(150 GB, created 2026-05-25 + 2026-06-01) from the old cluster were deleted.
Audit periodically:

```bash
CID=ocid1.compartment.oc1..aaaaaaaays62ka24mqjmg7ej5khoswujbqjhwwlvalkjbfm7lz5pkmqugwba
# Any AVAILABLE (detached) volume with no matching cluster PV volumeHandle is an orphan
oci bv volume list --compartment-id "$CID" --region ap-sydney-1 --all \
  --query "data[?\"lifecycle-state\"=='AVAILABLE'].{name:\"display-name\",gb:\"size-in-gbs\",id:id}"
export KUBECONFIG=~/.kube/oke-homelab.config
kubectl get pv -o jsonpath='{range .items[*]}{.spec.csi.volumeHandle}{\"\n\"}{end}'   # cross-reference
```

**FSS orphans are a separate failure mode.** The `oci-fss` StorageClass uses
reclaim policy `Retain`, so deleting a PVC leaves the PV `Released` *and* leaves
the underlying OCI file system + export fully intact, still counting against the
100 GB FSS allotment. Deleting the `Released` PV alone does **not** reclaim it —
all three objects have to go.

Cleaned up on 2026-08-25: `csi-fss-5589fcf5-…` (5 GB, `Released`, created
2026-06-06T01:48Z). It was a leftover from the cluster rebuild — the
`authentik-media` PVC was created at 01:48, deleted, then recreated at 02:10
against a *different* file system (`csi-fss-b6c314f3-…`, still live). The
abandoned one was never written to.

Audit and verify-before-delete:

```bash
export KUBECONFIG=~/.kube/oke-homelab.config
kubectl get pv -o custom-columns='NAME:.metadata.name,STATUS:.status.phase,CLAIM:.spec.claimRef.name,RECLAIM:.spec.persistentVolumeReclaimPolicy' | grep fss
# A Released fss PV is a candidate. Get its file system OCID + export path:
kubectl get pv <name> -o jsonpath='{.spec.csi.volumeHandle}'   # <fsOcid>:<mountTargetIp>:<exportPath>
```

**Confirm it is empty before deleting** — mount the export read-only in a throwaway
pod (`spec.volumes[].nfs` with `server: <mountTargetIp>`, `path: <exportPath>`,
`readOnly: true`) and `find /mnt -type f | wc -l`. An untouched FSS export shows
only the `.snapshot` pseudo-directory. Cross-check with
`oci fs file-system get --file-system-id <fsOcid>` → `metered-bytes: 0`, and
`oci fs snapshot list --file-system-id <fsOcid>` (snapshots must be deleted first).

Then remove all three, in order:

```bash
kubectl delete pv <name>
oci fs export delete --force --export-id <exportOcid>          # oci fs export list --compartment-id "$CID" --file-system-id <fsOcid>
oci fs file-system delete --force --file-system-id <fsOcid>
```

Beware: the live and abandoned OCIDs for the same workload differ by only a few
characters in the middle. Match the trailing segment against the PV name first.

### Logging

| Log Group     | Logs                     |
| ------------- | ------------------------ |
| Default_Group | —                        |
| hasslogs      | —                        |
| —             | Public_Subnet_nebula_all |

---

## Key Management (KMS)

### Vault: hashicorp-vault-unseal

| Property            | Value                                                                                                    |
| ------------------- | -------------------------------------------------------------------------------------------------------- |
| Vault OCID          | `ocid1.vault.oc1.ap-sydney-1.fnuxtwyhaahla.abzxsljrvudzw4lbnbgggxygz5icznztgl557ezsbgw4qkp7qbm6fdwvq5da` |
| Vault Type          | DEFAULT                                                                                                  |
| Crypto Endpoint     | `https://fnuxtwyhaahla-crypto.kms.ap-sydney-1.oraclecloud.com`                                           |
| Management Endpoint | `https://fnuxtwyhaahla-management.kms.ap-sydney-1.oraclecloud.com`                                       |
| State               | ACTIVE                                                                                                   |

### Key: vault-auto-unseal

| Property        | Value                                                                                                  |
| --------------- | ------------------------------------------------------------------------------------------------------ |
| Key OCID        | `ocid1.key.oc1.ap-sydney-1.fnuxtwyhaahla.abzxsljrgzjola7olf2nj27fljzgkqx5vdwq5f44g7n6wse3awmsoee2imfa` |
| Algorithm       | AES                                                                                                    |
| Length          | 256-bit (32 bytes)                                                                                     |
| Protection Mode | HSM                                                                                                    |
| State           | ENABLED                                                                                                |
| Purpose         | HashiCorp Vault auto-unseal                                                                            |

---

## Object Storage

### Bucket: vault-storage

| Property      | Value                           |
| ------------- | ------------------------------- |
| Namespace     | `sdajdczqv0qo`                  |
| Compartment   | main                            |
| Versioning    | Enabled                         |
| Public Access | No                              |
| Purpose       | HashiCorp Vault storage backend |

### Bucket: infra-tfstate

| Property      | Value                                                                          |
| ------------- | ------------------------------------------------------------------------------ |
| Namespace     | `sdajdczqv0qo`                                                                 |
| Compartment   | main                                                                           |
| Versioning    | Enabled                                                                        |
| Public Access | No                                                                             |
| Purpose       | Originally provisioned for Terraform s3-backend state, but ORM's job runner    |
|               | doesn't init custom backends — state lives in ORM directly now. Bucket retained |
|               | so the Customer Secret Key (`terraform-state-s3`) and `oci_objectstorage_bucket` |
|               | resource don't need surgery; reuse for future tooling or delete later.         |

---

## File Storage

### Mount Target: homelab-fss

| Property            | Value                                                                                                       |
| ------------------- | ----------------------------------------------------------------------------------------------------------- |
| OCID                | `ocid1.mounttarget.oc1.ap_sydney_1.aaaaaa4np2xizqumon4willqojxwiotboawxg6lenzsxsljrfvqwiljr`                |
| Compartment         | main                                                                                                        |
| Availability Domain | `tbGS:AP-SYDNEY-1-AD-1` (must match the OKE node pool AD)                                                   |
| Subnet              | `Private-Subnet-nebula` (10.0.1.0/24)                                                                       |
| Private IP          | `10.0.1.254`                                                                                                |
| NSG                 | `fss-mount-target` (ingress: TCP/UDP 111, 2048-2050 from `oke-workers` NSG)                                 |
| Purpose             | NFS endpoint for the `oci-fss` Kubernetes StorageClass — RWX, AD-durable, multi-FD via `fss.csi.oraclecloud.com` |

File Systems themselves are dynamically provisioned by the CSI driver on PVC
creation; no per-FS Terraform resource. Cost is $0 under the 100 GB FSS
Always-Free allotment.

Used by: `apps/oci-fss/` Helm chart (StorageClass manifest only — the Mount
Target OCID lives in that chart's `values.yaml`).

#### Gotcha: FSS CSI auth needs a cluster-principal grant, not `service OKE`

The OKE-bundled `fss.csi.oraclecloud.com` provisioner runs on the OKE managed
control plane and authenticates as the **cluster instance principal**, not as
`service OKE`. Granting `Allow service OKE to manage file-family` is necessary
but *not* sufficient — PVCs stall with `HTTP 404 NotAuthorizedOrNotFound` on
`GetMountTarget` until the cluster principal is granted directly. Both
statements are in `oke-service-policy` (see IAM section below); the
load-bearing one is the `any-user where request.principal.type='cluster'` line.

This differs from the BV CSI driver (`blockvolume.csi.oraclecloud.com`), which
*does* work with just `Allow service OKE to manage volume-family`. Verified
empirically 2026-06-01 — commit `d3af061`. Reproduces if you ever recreate the
cluster or test in another tenancy.

---

## Identity & Access Management (IAM)

### Dynamic Group: vault-instances

| Property      | Value                                                                                                         |
| ------------- | ------------------------------------------------------------------------------------------------------------- |
| OCID          | `ocid1.dynamicgroup.oc1..aaaaaaaareb5w5qct2kihtaah6nq6tj5uo4fbeg36df6tmfxk3na44oxrvbq`                        |
| Matching Rule | `instance.compartment.id = 'ocid1.compartment.oc1..aaaaaaaays62ka24mqjmg7ej5khoswujbqjhwwlvalkjbfm7lz5pkmqugwba'` |
| Purpose       | Instance principal auth for Vault auto-unseal (KMS + Object Storage), Caddy ACME storage (Object Storage), and OKE FSS CSI provisioning (File Storage). Broadened from ampere instance OCID to compartment-match so OKE worker nodes inherit the same auth. |

### Policy: vault-kms-objectstorage-policy

| Property    | Value                                                                            |
| ----------- | -------------------------------------------------------------------------------- |
| OCID        | `ocid1.policy.oc1..aaaaaaaa7wstjq64sc4yh3w5ted4yltlgscezbcakm6x7yxqmmfkjteqjkca` |
| Compartment | main                                                                             |
| Statements  |                                                                                  |

```text
Allow dynamic-group vault-instances to use keys in compartment main
Allow dynamic-group vault-instances to manage objects in compartment main where target.bucket.name='vault-storage'
Allow dynamic-group vault-instances to manage objects in compartment main where target.bucket.name='caddy-acme'
Allow dynamic-group vault-instances to read buckets in compartment main
Allow dynamic-group vault-instances to manage file-family in compartment main
```

### Policy: oke-service-policy

| Property    | Value                                                                            |
| ----------- | -------------------------------------------------------------------------------- |
| OCID        | `ocid1.policy.oc1..aaaaaaaahmnm5qw5ntj6pnbuhbrvy7e2hovfc2suzjoxarp4fzym26mjh73a` |
| Compartment | main                                                                             |
| Statements  |                                                                                  |

```text
Allow service OKE to manage virtual-network-family in compartment main
Allow service OKE to manage instance-family in compartment main
Allow service OKE to manage load-balancers in compartment main
Allow service OKE to manage volume-family in compartment main
Allow service OKE to manage cluster-node-pools in compartment main
Allow service OKE to manage file-family in compartment main
Allow any-user to manage file-family in compartment main where ALL {request.principal.type='cluster', request.principal.compartment.id='<main-compartment-ocid>'}
```

The last statement is the one that actually unblocks the FSS CSI provisioner
(see the "FSS CSI auth" gotcha in the File Storage section above). The
`service OKE` `file-family` line is kept for belt-and-suspenders; remove it
once you've confirmed FSS CSI never falls back to the service-principal path.

### MySQL service policy

| Property    | Value                                                                            |
| ----------- | -------------------------------------------------------------------------------- |
| OCID        | (see `terraform/oke-iam.tf` → `oci_identity_policy.mysql_service`)               |
| Purpose     | Grants the MySQL DB Service the access it needs to provision a HeatWave DB system in `main` (VNICs, KMS for at-rest encryption, automatic backups to Oracle-managed Object Storage, work-request tracking). |

### Customer Secret Keys (HMAC creds for S3-compat endpoint)

| Display Name       | Access Key ID                              | Purpose                                                  | Stored in Vault at      |
| ------------------ | ------------------------------------------ | -------------------------------------------------------- | ----------------------- |
| `terraform-state-s3` | `edde148ef34b728522e7ad399f7b5b818bec5754` | Terraform `s3` backend → `infra-tfstate` bucket          | `kv/oci/tf-state-s3`    |

OCI users are capped at 2 active Customer Secret Keys. List + delete via
`oci iam customer-secret-key list --user-id <user-ocid>`.

---

## Kubernetes (OKE)

### Cluster: homelab

| Property                | Value                                                                                                |
| ----------------------- | ---------------------------------------------------------------------------------------------------- |
| OCID                    | `ocid1.cluster.oc1.ap-sydney-1.aaaaaaaayyadaznxbxlzv7qz6drid3w3erh3yunv2zp7wdqzjclxsok2k6nq`         |
| Kubernetes version      | `v1.36.4` (control plane upgraded via ORM 2026-10-28; workers cycled via drain + `delete-node --is-decrement-size false`). **v1.37.0 held:** Cilium 1.20 is only tested against k8s 1.33–1.36 — bump the OKE minor only after a Cilium release lists it. |
| Type                    | BASIC_CLUSTER (free — Enhanced incurs ~$0.15/hr; downgrade requires full cluster rebuild)            |
| API endpoint            | Public, NSG-restricted to the home IP (`var.home_ip_cidr`)                                           |
| CNI                     | OKE `FLANNEL_OVERLAY` remains the primary CNI (pods 10.244.0.0/16, services 10.96.0.0/16); Cilium 1.20.0-rc.0 is chained in policy-only `generic-veth` mode and now enforces NetworkPolicy and supplies Hubble observability. |
| Node pool               | `homelab-arm`, VM.Standard.A1.Flex 2 OCPU / 12 GB, 2 nodes (FD-1 + FD-2 in Private Subnet-nebula)    |
| Worker NSG              | `oke-workers`                                                                                        |
| API endpoint NSG        | `oke-api-endpoint`                                                                                   |
| API endpoint subnet     | `oke-api-endpoint` (10.0.2.0/28)                                                                     |
| StorageClasses          | `oci-bv` (RWO Block, AD-pinned — attaches to any node in AD-1, either FD; default), `oci-fss` (RWX File, AD-durable, Retain reclaim) |
| Managed by              | Terraform (`terraform/oke-*.tf`, `terraform/fss.tf`)                                                  |

### Cilium and Hubble

Cilium is deployed by the standalone, prune-disabled ArgoCD application in
`argocd/cilium-application.yaml`. It uses the 1.20 release line because this
cluster runs Kubernetes 1.36; move from `1.20.0-rc.0` to the final 1.20 release
once published and after the canary sync succeeds.

The installation deliberately augments rather than replaces OKE networking:

- `generic-veth` dynamically copies OKE's live `cbr0` Flannel conflist and
  appends Cilium. Flannel retains pod IPAM, VXLAN, routes, and outbound NAT.
- `externalRouting=true`, endpoint routes disabled, legacy host routing,
  kube-proxy replacement disabled, and Cilium masquerading disabled keep packets in
  the existing Flannel/kube-proxy datapath.
- Cilium's required internal node allocation uses `10.245.0.0/16`; chained pod
  endpoints continue to receive their real addresses from Flannel's
  `10.244.0.0/16` range.
- A DaemonSet canary runs on both nodes. PostSync jobs verify DNS, ClusterIP,
  same-node and cross-node pod traffic, API access, internet egress, and a real
  NetworkPolicy deny before ArgoCD reports the application healthy.

One generic-veth detail matters for probes: OKE/Flannel sources kubelet HTTP
probes from each node's `cni0` bridge gateway, so Cilium sees them as ordinary
`10.244.x` CIDR traffic rather than the host identity. Policy-selected workloads
should use local `exec` probes where practical and test network reachability
separately, as the canary does. `bootstrap/argocd-init.sh` preserves ArgoCD's
upstream policies but rewrites its affected probes to call the same localhost
health endpoints from inside each container.

Every app namespace is default-deny: see [network-policies.md](network-policies.md).

The first workload policy is the `apps/ttyd` CiliumNetworkPolicy guarding the
public shell: ingress only from the Caddy pods on :8788, egress only to the
public internet (`toCIDRSet 0.0.0.0/0` minus `denyCidrs` — RFC1918, link-local
metadata, the Tailscale CGNAT range, and the kube API's public endpoint
`<api-endpoint-public-ip>`; in-cluster identities are unmatchable by CIDR rules
anyway). It replaced the previously inert k8s NetworkPolicy; the in-pod
iptables egress lockdown stays as the engine-independent backstop. Verify live
with `python3 scripts/verify-ttyd-hardening.py`.

Hubble Relay and UI run in `kube-system`; the UI is available at
`https://hubble.stevegore.au` behind Authentik. For CLI checks, run
`cilium-dbg status --brief` or `hubble status` inside a Cilium agent pod.

Rollback is deliberately manual: deleting the ArgoCD `cilium` Application does
not prune its resources. Remove Cilium only during a maintenance window, then
recycle both worker nodes so OKE recreates a pristine Flannel-only CNI state.

### Availability posture: replicas and PodDisruptionBudgets

Almost everything in this cluster is a single-replica Deployment, and that is
mostly deliberate — 2 worker nodes and 12 GB each does not leave room to double
every workload, and most of these apps are single-writer anyway.

The rule this repo follows: **a PDB is only ever added alongside 2+ replicas.**
A `minAvailable: 1` PDB over a single replica permits zero voluntary
disruptions, so `kubectl drain` blocks forever and step 4 below never finishes.
That is strictly worse than having no PDB, so single-replica charts get a
comment in their `values.yaml` explaining why they stay at 1 instead.

Workloads that are 2 replicas + PDB:

| Workload           | Why it earns the second pod                                                                   |
| ------------------ | --------------------------------------------------------------------------------------------- |
| `caddy`            | Only ingress path for every public hostname; stateless since Authentik took over auth and certs moved to Object Storage. |
| `authentik-server` | Every protected vhost forward_auths to it, so it is a dependency of all the others; session/cache/queue all live in pg-shared. |
| `homepage`         | Stateless — config is a ConfigMap copied into emptyDir, no PVC, no server-side session.        |
| `headlamp`         | Stateless in-cluster API proxy, and it is the dashboard you want working *during* a node replacement. |

Spreading is done with `topologySpreadConstraints` (`maxSkew: 1`,
`topologyKey: kubernetes.io/hostname`, `DoNotSchedule`) rather than a required
`podAntiAffinity`, except on `caddy` which predates this and pairs required
anti-affinity with `maxSurge: 0`. The difference matters on 2 nodes: a required
anti-affinity term can never be satisfied by a rolling update's surge pod, so
any chart whose strategy we cannot override (the upstream headlamp and authentik
charts) would wedge with a permanently Pending pod. A skew constraint still
guarantees 1-per-node in steady state while allowing the transient 2/1 split.

`topology.kubernetes.io/zone` is useless as a topology key here — both workers
are in `AP-SYDNEY-1-AD-1` and differ only by fault domain.

Notable workloads deliberately left at 1 replica with **no** PDB: `vaultwarden`
(no native HA, one writer), `uptime-kuma` (no clustering — every replica runs
the full monitor scheduler; RWO `oci-bv` PVC), `gym-booker` (timer-driven
booker, duplicate runs would double-book), `garmin-mcp` (rotates its Garmin
OAuth refresh token in place on the PVC), `adminer` (credentials live in a
server-side PHP session on the pod's own filesystem), `ttyd` (per-pod terminal
sessions), `strava-keeper`, `authentik-worker`, and the leader-elected
singletons (`cloudnative-pg`, `vault-secrets-operator`, `tailscale-operator`,
`metrics-server`, `cilium-operator`).

ArgoCD's own seven pods are out of reach from git — they come from the upstream
install manifest and ArgoCD does not self-manage (see the same note in
`apps/argocd/templates/limitrange.yaml`). They have no replicas or PDBs and a
drain takes them all out; they come back on the replacement node.

### Upgrading Kubernetes (done 2026-07-14, v1.35.2 → v1.36.1)

1. `oci ce cluster get --cluster-id <id>` → `available-kubernetes-upgrades`.
2. Find the matching ARM node image:
   `oci ce node-pool-options get --node-pool-option-id all --query 'data.sources[?contains("source-name", \`OKE-<ver>\`)]'` (pick the `aarch64` OL 8.x one).
3. Bump `oke_kubernetes_version` + `oke_node_image_ocid` defaults in `terraform/oke-cluster.tf`; local plan must show exactly 2 in-place changes; push → ORM plan → ORM apply (upgrades the control plane in-place; node pool change only affects future nodes).
4. BASIC_CLUSTER has **no managed node cycling** — replace workers one at a time:
   - `kubectl cordon <node>`; move `pg-shared` first with `kubectl delete pod pg-shared-1 -n databases` (its CNPG PDB allows 0 disruptions, so `drain` alone hangs forever; deletion bypasses the PDB and CNPG reschedules it — the `oci-bv` PV is AD-pinned, not FD-pinned, so it attaches to the other node).
   - `kubectl drain <node> --ignore-daemonsets --delete-emptydir-data`
   - The `caddy` / `authentik-server` / `homepage` / `headlamp` PDBs allow exactly 1 disruption each, so the *first* drain proceeds normally. Their evicted pods stay **Pending** — the spread constraint counts a cordoned node as a domain, so they will not double up on the survivor — which is expected; `drain` only has to evict, not reschedule.
   - `oci ce node-pool delete-node --node-pool-id <id> --node-id <instance-ocid> --is-decrement-size false --force` → pool backfills a node on the new version/image. Watch for A1 out-of-capacity on the backfill before touching the second node.
   - Check capacity first — a backfill that can't get A1 capacity leaves the cluster on one node: `oci compute compute-capacity-report create --compartment-id <tenancy> --availability-domain tbGS:AP-SYDNEY-1-AD-1 --shape-availabilities '[{"instanceShape":"VM.Standard.A1.Flex","faultDomain":"FAULT-DOMAIN-1","instanceShapeConfig":{"ocpus":2,"memoryInGBs":12}}]'` (repeat for FD-2) must say `AVAILABLE`.
   - On the second node the drain sits on the last `authentik-server` pod after `pg-shared` moves: the other replica crash-loops until the DB is back, so its PDB allows 0. It clears on its own within a few minutes (2026-10-28).
   - **Wait for those Pending pods to go Ready on the replacement node before draining the second one.** If you don't, the second drain will sit retrying evictions instead of completing — that block is the PDBs doing their job, not a hang. `kubectl get pdb -A` shows `ALLOWED DISRUPTIONS 0` while it is unsafe to proceed.
5. Expect ~5–10 min of pod churn after each replacement (1.3 GB authentik image pull is the slowest; Vault auto-unseals via KMS).
6. `authentik-server` / `authentik-worker` may sit in `Init:0/1` for a while — that is the `wait-for-postgres` init container doing its job, not a hang. Authentik's bootstrap gives up and exits 1 after exactly 30 s without a database, and on the 2026-07-14 rebuild `pg-shared` came back *last*, costing 5 restarts and an 8-minute CrashLoopBackOff. The init container converts that into a clean wait. Check it with `kubectl logs -n authentik <pod> -c wait-for-postgres`; it prints one line per attempt and clears itself the moment the DB answers. Since `pg-shared` is single-instance, moving it first (step 4) still shortens the wait.

### Kubeconfig

#### Local (Mac)

| Path                                | Notes                                                                              |
| ----------------------------------- | ---------------------------------------------------------------------------------- |
| `~/.kube/oke-homelab.config`        | Generated locally on the Mac; uses OCI CLI auth (your `~/.oci/config` API key).    |

Regenerate (e.g. on a fresh machine, or to refresh the OCI token cache):

```bash
oci ce cluster create-kubeconfig \
  --cluster-id ocid1.cluster.oc1.ap-sydney-1.aaaaaaaayyadaznxbxlzv7qz6drid3w3erh3yunv2zp7wdqzjclxsok2k6nq \
  --file ~/.kube/oke-homelab.config \
  --region ap-sydney-1 \
  --token-version 2.0.0 \
  --kube-endpoint PUBLIC_ENDPOINT
```

Use:

```bash
export KUBECONFIG=~/.kube/oke-homelab.config
kubectl get nodes
```

Or per-command: `KUBECONFIG=~/.kube/oke-homelab.config kubectl ...`.

#### On Pico (for Stats Server)

Pico has kubeconfig for the stats server to monitor OKE cluster metrics:

| Component | Location | Setup |
|-----------|----------|-------|
| OCI CLI | `~/.local/bin/oci` | Installed via `pipx install oci-cli` |
| OCI credentials | `~/.oci/config`, `~/oci.pem` | Copied from Mac via `scp` |
| Kubeconfig | `~/.kube/oke-homelab.config` | Generated via `oci ce cluster create-kubeconfig` |
| Kubectl | `/home/steve/kubectl` | Pre-downloaded binary |
| Kubectl wrapper | `~/code/infra/scripts/kubectl-wrapper.sh` | Custom script providing PATH for oci plugin |

**Setup on pico (automated):**
```bash
bash ~/code/infra/scripts/setup-pico-stats.sh
```

**Setup on pico (manual):**
1. Copy OCI credentials from Mac: `scp ~/.oci/config ~/oci.pem steve@pico.local:~/`
2. Install OCI CLI: `pipx install oci-cli`
3. Generate kubeconfig:
   ```bash
   oci ce cluster create-kubeconfig \
     --cluster-id ocid1.cluster.oc1.ap-sydney-1.aaaaaaaayyadaznxbxlzv7qz6drid3w3erh3yunv2zp7wdqzjclxsok2k6nq \
     --file ~/.kube/oke-homelab.config \
     --region ap-sydney-1 \
     --token-version 2.0.0 \
     --kube-endpoint PUBLIC_ENDPOINT
   ```
4. Verify: `export KUBECONFIG=~/.kube/oke-homelab.config && /home/steve/kubectl get nodes`

**Access restrictions:**
Access is allowed only from the home IP (`var.home_ip_cidr`); from anywhere else you'll get a TCP timeout on 6443. If the home IP changes, update `home_ip_cidr` in `terraform/terraform.tfvars` (gitignored) and in the ORM stack variables, then apply — that drives both `oke_api_kubectl_home` in `terraform/oke-networking.tf` and the port-22 rule in `terraform/core.tf`.

---

## Terraform / Resource Manager

The OCI footprint (everything in `main` plus the IAM dynamic-group + policy)
is managed by Terraform at `terraform/` in this repo. State lives in the
`infra-tfstate` bucket via the S3-compat endpoint. See `terraform/README.md`
for the local-plan / ORM-apply workflow.

| Component               | Detail                                                                       |
| ----------------------- | ---------------------------------------------------------------------------- |
| ORM Stack display name  | `homelab-tf` (created by `scripts/provision-orm-stack.sh`)                   |
| ORM Stack OCID          | `ocid1.ormstack.oc1.ap-sydney-1.amaaaaaaxbp2yoqaytua3d676bavg2kdjw6oud5srw7egs3iea7q7ppiydoq` |
| State                   | ORM-managed (not a custom backend — see `terraform/README.md`)               |
| GitHub source           | `stevegore/infra`, branch `main`, working directory `terraform/`             |
| GitHub PAT in Vault     | `kv/github/orm-pat`                                                          |
| Resources under control | 30 (see `terraform state list` for the authoritative inventory)              |
