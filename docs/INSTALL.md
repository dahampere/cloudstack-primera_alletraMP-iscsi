# Install the iSCSI overlay (and optional AlletraMP provider)

**Pin:** Apache CloudStack **4.22.2.0** packages (not “any 4.22”). **Debian/Ubuntu** KVM and management nodes (the artifacts are `.deb` + `dpkg-divert`). There is no RPM. CloudStack **4.22.1.1** remains on tag `v4.22.1.1-1`.

HPE Primera / 3PAR / Alletra Storage MP / Alletra 9000 over **iSCSI**. This is **not** ACS Protocol = iSCSI (shared LUN). It is **Provider = Primera** or **AlletraMP** (one array VV per CloudStack volume, path `type=FIBERWWN; address=<WWN>`). It is **not** Nimble Alletra 5k/6k.

The KVM overlay is required. The management JAR adds the **AlletraMP** provider name, and its adapter includes two VLUN fixes that the stock ACS Primera adapter lacks: attach reuses an existing per-host VLUN, and detaching one host leaves other hosts' VLUNs and legacy `set:<hostset>` VLUNs in place (the host-set VLUN is removed when the volume is deleted). These fixes apply only to pools using **Provider = AlletraMP**.

Do **not** rewrite `cloudstack-*.jar`. The provider is a sidecar next to Linstor/Storpool.

Repo: https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi

## 0. Get the packages

Download the prebuilt debs from GitHub Release [v4.22.2.0-1](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/tag/v4.22.2.0-1):

- [cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/download/v4.22.2.0-1/cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb) (every KVM host)
- [cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/download/v4.22.2.0-1/cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb) (optional management UI name)

```bash
curl -fL -o cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb \
  https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/download/v4.22.2.0-1/cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb
curl -fL -o cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb \
  https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/download/v4.22.2.0-1/cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb
```

Copy each deb onto the host that will install it. `apt-get install ./file.deb` needs the file present on that machine. Step-by-step deb install is also on the [README](../README.md).

The KVM deb is `4.22.2.0-1` and the management deb is `4.22.2.0`. GitHub Release [v4.22.2.0](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/tag/v4.22.2.0) has the older KVM build. If a host already has an older iSCSI deb, install the current deb over it. CloudStack **4.22.1.1** packages remain on tag [v4.22.1.1-1](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/tag/v4.22.1.1-1).

To rebuild on a workstation (not on a management node):

```bash
git clone https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi.git
cd cloudstack-primera_alletraMP-iscsi
# sibling ACS 4.22.2.0 + JDK 11 — see docs/BUILD.md
make dist
# dist/*.deb and dist/*.jar
```

## 1. Array

On the array, before CloudStack:

1. Create a **host object for each KVM hypervisor**. The name must match the CloudStack host name (short hostname ACS uses, not an FQDN unless ACS does).
2. Register that host’s **iSCSI initiator IQN** on the host object (`cat /etc/iscsi/initiatorname.iscsi` on the hypervisor).
3. Put those hosts in one **host-set**. The pool URL `hostset=` value is this name.
4. Note the **CPG** CloudStack should provision into.
5. Note the WSAPI URL (`https://<array>/api/v1`, port 443) and a user that can create volumes and VLUNs.

The plugin exports VLUNs **per host** via WSAPI. The array UI may only show host-set exports; that is normal.

## 2. KVM hosts (before the overlay)

On **every** hypervisor:

```bash
sudo apt-get install -y open-iscsi multipath-tools
```

Discover and log in to **all** iSCSI portals for **this array’s** target only. Always set the Alletra/Primera **target IQN**. Set `node.startup = automatic` so sessions survive reboot.

```bash
# example — use your portals and IQN
sudo iscsiadm -m discovery -t st -p PORTAL:3260
sudo iscsiadm -m node -T TARGET_IQN -o update -n node.startup -v automatic
sudo iscsiadm -m node -T TARGET_IQN --login
sudo iscsiadm -m session
```

Or copy `config/environment.example` to `config/environment.local`, set **both** `ISCSI_DISCOVERY_PORTALS` and `ISCSI_TARGET_IQN`, and run `sudo bash scripts/ensure-iscsi-sessions.sh`.

If `ISCSI_TARGET_IQN` is empty, the helper **refuses to log in** (it will not `iscsiadm -m node --login` every discovered target).

**Never log out** of the Alletra/Primera target when detaching a CloudStack volume. One target carries many VLUNs. The overlay will not logout; do not do it by hand either.

Optional: copy `agent/multipath-scsi.properties.example` to `/etc/cloudstack/agent/multipath-scsi.properties`. Defaults already rescan iSCSI when `/sys/class/iscsi_host` exists.

## Network, CHAP, and multipath

| Path | Who | Port |
|---|---|---|
| WSAPI (`https://array/api/v1`) | **management** nodes only | 443 |
| iSCSI portals | **KVM** hosts only | 3260 (or the portal port you use) |

KVM hosts do not need WSAPI. Management nodes do not need 3260 unless they also run the agent.

If the array requires **CHAP**, this overlay does not configure it. Set CHAP on the iSCSI node (`iscsiadm -m node -T TARGET_IQN -o update …`) before login. Empty CHAP on the array is the usual lab path.

Stock CloudStack looks for `/dev/mapper/3<wwn>`. If `multipath.conf` has `user_friendly_names yes`, the map is `mpathX` instead. After discovery the overlay creates a symlink `/dev/mapper/3<wwn>` → that device (disable with `multimap.ensure.wwid.mapper.symlink=false`). You do not have to flip `user_friendly_names` on a live host.

## 3. KVM overlay (required)

The deb overlays **only** `connectVolume.sh`, `disconnectVolume.sh`, `cleanStaleMaps.sh`, and `multipath-common.sh`. Stock ACS `resizeVolume.sh` and `copyVolume.sh` stay in place. Proven path: deploy, attach, detach, live migrate. Volume resize / copy on iSCSI is unproven with this package.

On **each KVM host**:

```bash
sudo apt-get install ./cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb
grep -c mp_scan_lun /usr/share/cloudstack-common/scripts/storage/multipath/connectVolume.sh
grep -c mp_stale_candidates /usr/share/cloudstack-common/scripts/storage/multipath/cleanStaleMaps.sh
# expect 1 from each
```

The original v4.22.2.0 GitHub Release assets predate the `cleanStaleMaps.sh` overlay, so take the debs from [v4.22.2.0-1](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/tag/v4.22.2.0-1). To go back to the original `4.22.2.0` KVM build, run `sudo dpkg -r cloudstack-alletra-mp-kvm` before installing it. A direct downgrade leaves out `cleanStaleMaps.sh`.

No `cloudstack-agent` restart. The package uses `dpkg-divert` so `cloudstack-common` upgrades do not silently restore the FC-only scripts. After a `cloudstack-common` upgrade, reinstall this package if the divert was lost.

From git instead of a deb (after `make dist` or with the tree checked out on the host):

```bash
sudo bash scripts/install-kvm.sh
```

### Stale-map cleanup

`cloudstack-agent` runs `cleanStaleMaps.sh` every 60 seconds. The overlay version removes a map only when all of these hold:

- its WWID starts with `360002ac` (3PAR/Primera/Alletra), whatever its friendly name;
- it has no active paths and its `no_path_retry` countdown has finished;
- nothing has it or its partitions open, and no other device such as LVM is stacked on it. A map held by a running guest is always kept. Idle partition mappings created by kpartx (`mpathX-partN`) are removed with the map.

Existing unused stale maps are removed starting with the next run after install. Inspect them first if you want to keep them for diagnosis. The cleanup only tidies host state; it cannot restore a VLUN the array no longer exports.

`connectVolume.sh` and `disconnectVolume.sh` accept only a 32-hex WWN or that WWN prefixed with `3`. Neither deletes SCSI paths underneath a map that still exists.

A map can outlive its export, because CloudStack does not always disconnect disks when a VM stops. If `connectVolume.sh` finds an unused `360002ac` map for that volume, it checks the path count and asks the paths directly for their identity with `scsi_id`. When no path answers, or one answers as a different volume, it removes the map and its old paths, even during a `no_path_retry` countdown, and discovers the volume again. This is logged as `replacing unused stale map`. A working map on a different LUN than CloudStack passed is kept with a warning.

Before discovery, connect also clears other `360002ac` volumes' unused dead maps and orphan paths from the assigned LUN. It skips this when no map on the host has active paths.

If an unused map still has no active path after about 5 seconds, connect removes it and the attempt fails. Each attempt takes about 20 seconds and `cloudstack-agent` retries up to 10 times. If such a map cannot be removed, connect drops its `/dev/mapper/3<wwn>` symlink. A map held by a running guest is left in place.

**Stopgap until this overlay is installed.** If the journal shows `CS_SCSI_VOL_REMOVE: ab has no active map` (or another short fragment) every minute, the stock cleaner is misreading friendly names. Set `multimap.cleanup.enabled=false` in `/etc/cloudstack/agent/agent.properties` and restart `cloudstack-agent`.

**Keep cleanup enabled with this overlay.** After upgrading, remove `multimap.cleanup.enabled=false` or set it to `true`, then restart `cloudstack-agent`. Connect clears leftovers only for the volume and LUN being attached, so cleanup tidies the rest.

**Recommended timeout.** ACS kills the cleanup after 4 seconds. The overlay stops starting new removals at half that limit and continues on the next run. To allow more per run, add this to `/etc/cloudstack/agent/agent.properties` (`multipath-scsi.properties` is not read by the agent for this key):

```
multimap.cleanup.timeout.secs=30
```

This needs a `cloudstack-agent` restart. Do it outside a backup window.

## 4. Management JAR (optional — UI name AlletraMP)

Skip this section if you will add pools as **Provider = Primera**.

On **each management node**, one at a time (HAProxy VIP stays up):

```bash
sudo apt-get install ./cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb
sudo systemctl restart cloudstack-management
# wait until this node is healthy on the VIP, then the next node
```

From git:

```bash
sudo bash scripts/install-ms.sh dist/cloud-plugin-storage-volume-alletra-mp-4.22.2.0.jar
sudo systemctl restart cloudstack-management
```

Root-admin API keys in `config/environment.local` (copy from `config/environment.example`):

```bash
./scripts/acs-api.sh listStorageProviders type=primary
# must include AlletraMP and Primera
```

After `cloudstack-management` upgrades, reinstall the package if the JAR was removed. The management deb moves any older `cloud-plugin-storage-volume-alletra-mp-*.jar` out of `lib/` so only the current AlletraMP JAR stays on the classpath.

## 5. Zone, pod, cluster IDs

`createStoragePool` (and `scripts/create-alletramp-pool.sh`) need UUIDs, not display names:

```bash
cp config/environment.example config/environment.local
# set ACS_URL, ACS_API_KEY, ACS_SECRET_KEY (root admin)

./scripts/acs-api.sh listZones
./scripts/acs-api.sh listPods
./scripts/acs-api.sh listClusters hypervisor=KVM
```

Put the `id` values into `ACS_ZONE_ID`, `ACS_POD_ID`, `ACS_CLUSTER_ID`. Cluster scope must match the host-set (every KVM host in that cluster must be in the array host-set).

## 6. Add a pool

Do **not** pick Protocol = iSCSI in Add Primary Storage (that is a shared LUN). Use **Provider = Primera** or **AlletraMP**. The Vue form often has no URL field for plugin providers — use the API or the helper script.

Do not put `user:pass@` in the URL if the password contains `@`. Use details:

```text
provider=AlletraMP          # or Primera if you skipped the management JAR
hypervisor=KVM
scope=cluster
url=https://ARRAY:443/api/v1?cpg=CPG&hostset=HOSTSET&api_skiptlsvalidation=true
details[0].api_username=...
details[1].api_password=...
```

If another pool already uses the same `api_url` string, add a dummy query (`&acs_pool=v2`). The adapter ignores unknown query keys.

Helper:

```bash
# also set ALLETRA_WSAPI_URL, ALLETRA_USERNAME, ALLETRA_PASSWORD,
# ALLETRA_CPG, ALLETRA_HOSTSET, ACS_ZONE_ID, ACS_POD_ID, ACS_CLUSTER_ID
./scripts/create-alletramp-pool.sh
```

Leave stock **Primera** installed. Do not SQL-rename an existing `provider=Primera` pool.

## 7. Storage tags and offerings

ACS picks a **pool** from offering **storage tags**. The pool’s provider (Primera vs AlletraMP) comes with the pool. If two pools share a tag such as `iscsi`, a new disk can land on either.

- Give the new pool a **unique** tag, e.g. `alletramp` (do not also leave `iscsi` on that pool if prod already uses `iscsi`).
- Create a **disk offering** with that tag (extra disks).
- Create a **compute offering** with that same storage tag (ROOT disk).
- Deploy a throwaway VM with those offerings.

Existing volumes stay on the pool they were created on. Tags only affect **new** allocate.

## 8. Smoke

Throwaway VM on the new pool: deploy, attach an extra disk, live-migrate. Confirm `volumes.path` is `type=FIBERWWN; address=…`. The guest should see `/dev/mapper/3<wwn>` (or a friendly `mpathX` via the overlay symlink).

## 9. Upgrades

| ACS package upgrade | Restore |
|---|---|
| `cloudstack-common` | reinstall `cloudstack-alletra-mp-kvm` (or `scripts/install-kvm.sh`) |
| `cloudstack-management` | reinstall `cloudstack-plugin-storage-volume-alletra-mp` if you use AlletraMP |

Rolling-restart management only. Do not restart KVM agents for a script overlay. Do not `iscsiadm` logout.

## Troubleshooting

| Symptom | Check |
|---|---|
| Cannot reach the array API | 443 from **management** nodes to WSAPI, not from KVM |
| Discovery/login fails | 3260 from **KVM** to every portal; CHAP if the array requires it |
| Provider AlletraMP missing | JAR in `/usr/share/cloudstack-management/lib/`, management restarted on **that** node (HAProxy can hit another) |
| Attach times out, no `/dev/mapper/3…` | `iscsiadm -m session`; overlay (`mp_scan_lun`); host object name = ACS hostname; IQN on the array host; symlink if maps are `mpathX` |
| Volume on the wrong pool | overlapping storage tags; missing tagged compute/disk offering |
| Second pool rejected | duplicate `api_url` — add `&acs_pool=…` |
| Auth fails, password has `@` | credentials in `details[]`, not in the URL userinfo |
| TLS errors | `api_skiptlsvalidation=true` or install the array CA |
| Scripts reverted to FC-only | `cloudstack-common` upgrade; reinstall the KVM package |
| `ensure-iscsi-sessions.sh` does nothing / refuses login | set **both** `ISCSI_DISCOVERY_PORTALS` and `ISCSI_TARGET_IQN` |
| `CS_SCSI_VOL_REMOVE: <short fragment> has no active map` every minute, or `refusing invalid WWID` | stock `cleanStaleMaps.sh` is active; check `mp_stale_candidates` and reinstall the KVM package |
| A zero-path map stays on the host | it or a partition is probably still open: `sudo dmsetup info -c -o name,open`; match its WWID to a VM and to `showvlun` on the array |
| Resize or copy fails | those scripts are **not** in the KVM deb; stock FC copies remain |
