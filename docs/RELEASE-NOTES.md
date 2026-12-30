Apache CloudStack **4.22.2.0** iSCSI overlay for HPE Primera / Alletra Storage MP, plus optional AlletraMP provider JAR.

This `v4.22.2.0-1` release keeps live multipath maps during iSCSI cleanup and attach. GitHub Release [v4.22.2.0](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/tag/v4.22.2.0) still has the older KVM build.

## Fixes

- The KVM overlay now also replaces `cleanStaleMaps.sh`. Stock cleanup misreads friendly names (`mpathab` becomes `ab`) and can flush maps that still have holders.
- Cleanup now matches `360002ac` WWIDs, skips maps that are open or stacked, and stays inside the ACS cleanup timeout.
- Connect and disconnect accept only a real WWID, refuse to tear down a live map, and replace an unused stale map before rediscovery.
- The AlletraMP adapter reuses an existing per-host VLUN on attach. A host-scoped detach leaves other hosts and `set:<hostset>` VLUNs in place.

## Upgrade

Install `cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb` over an existing `4.22.2.0` KVM package. No `cloudstack-agent` restart is required for the script overlay. If `multimap.cleanup.enabled` was set to `false` as a stopgap, set it back to `true` and restart `cloudstack-agent` outside a backup window.

VLUN fixes apply only to pools using **Provider = AlletraMP**. If that provider is in use, reinstall `cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb` with `--reinstall` and rolling-restart `cloudstack-management`. Pools that stay on **Provider = Primera** keep the in-tree adapter.

## Artifacts

| File | Install on |
|---|---|
| `cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb` | every KVM host (required) |
| `cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb` | every management node (optional UI name) |
| `cloud-plugin-storage-volume-alletra-mp-4.22.2.0.jar` | same as the management deb, if you copy the JAR by hand |

Debian/Ubuntu only. See docs/INSTALL.md. Do not rewrite `cloudstack-*.jar`. Do not log out the array iSCSI target.

CloudStack 4.22.1.1 packages remain on tag v4.22.1.1-1. Do not install 4.22.1.1 packages on a 4.22.2.0 host.
