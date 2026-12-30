# CloudStack iSCSI overlay for Primera / Alletra Storage MP

iSCSI connect overlay for **Apache CloudStack 4.22.2.0** (Debian/Ubuntu) KVM when primary storage is **HPE Primera, 3PAR, Alletra Storage MP, or Alletra 9000** (WSAPI v1).

Stock CloudStack already manages those arrays as **Provider = Primera**. In-tree host scripts only rescan Fibre Channel. On an iSCSI-only hypervisor, attach never sees the LUN. This package rescans iSCSI sessions and does **not** log out the target when one volume detaches (one IQN, many VLUNs).

A sidecar JAR registers a copy of the Primera adapter, with VLUN attach/detach fixes, as **AlletraMP** so Add Primary Storage can show Alletra without renaming an existing `provider=Primera` pool. It is **not** a different API. It is **not** Nimble OS (Alletra 5000/6000). ACS **Protocol = iSCSI** (one shared LUN) is the wrong control; use **Provider = Primera** or **AlletraMP**.

**Install:** this README (deb) · [docs/INSTALL.md](docs/INSTALL.md) (full runbook) · **Build:** [docs/BUILD.md](docs/BUILD.md)

Companion backup plugin: [cloudstack-primera_alletraMP-backup](https://github.com/dahampere/cloudstack-primera_alletraMP-backup). After this iSCSI overlay is in place, backup install is one management deb from that repo (`cloudstack-plugin-backup-alletra`). Follow that repo’s README/INSTALL; do not look for backup steps here.

## Download the debs

Prebuilt packages on GitHub Release [v4.22.2.0-1](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/tag/v4.22.2.0-1). GitHub Release [v4.22.2.0](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/tag/v4.22.2.0) has an older KVM build:

| File | Direct download |
|---|---|
| KVM overlay (required) | [cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/download/v4.22.2.0-1/cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb) |
| AlletraMP management JAR (optional UI name) | [cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/download/v4.22.2.0-1/cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb) |
| Sidecar JAR (git install only) | [cloud-plugin-storage-volume-alletra-mp-4.22.2.0.jar](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/download/v4.22.2.0-1/cloud-plugin-storage-volume-alletra-mp-4.22.2.0.jar) |

```bash
curl -fL -o cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb \
  https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/download/v4.22.2.0-1/cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb
curl -fL -o cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb \
  https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/download/v4.22.2.0-1/cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb
```

Copy each deb onto the host that will install it. `apt-get install ./file.deb` needs the file on that machine.

## Install from the deb

Pin: CloudStack **4.22.2.0**, Debian/Ubuntu. Array host objects, IQNs, and iSCSI login stay in [docs/INSTALL.md](docs/INSTALL.md). The KVM deb is required. The management deb adds the AlletraMP provider **name** and includes VLUN attach/detach fixes for pools that use that provider ([details](docs/INSTALL.md)).

### KVM hosts (required)

On **each** hypervisor, after iSCSI sessions are up:

1. Download or copy `cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb` onto the host.
2. Install the package:

```bash
sudo apt-get install ./cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb
grep -c mp_scan_lun /usr/share/cloudstack-common/scripts/storage/multipath/connectVolume.sh
grep -c mp_stale_candidates /usr/share/cloudstack-common/scripts/storage/multipath/cleanStaleMaps.sh
# expect 1 from each
```

See [Stale-map cleanup](docs/INSTALL.md#stale-map-cleanup) for the recommended cleanup timeout.

3. Do **not** restart `cloudstack-agent`. Do **not** `iscsiadm` logout the array target.

### Management nodes (optional AlletraMP name)

Skip this if you will add pools as **Provider = Primera**.

On **each management node**, one at a time (HAProxy VIP stays up):

1. Download or copy `cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb` onto the node.
2. Install and rolling-restart:

```bash
sudo apt-get install ./cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb
sudo systemctl restart cloudstack-management
```

3. Wait until this node is healthy on the VIP, then the next node.

Then add pools, tags, and offerings in [docs/INSTALL.md](docs/INSTALL.md).

## Already using an older iSCSI deb

If the hosts already have `cloudstack-alletra-mp-kvm` or `cloudstack-plugin-storage-volume-alletra-mp`:

1. Download the current debs from the links above. The KVM deb is `4.22.2.0-1` and upgrades an installed `4.22.2.0`. The management deb stays at `4.22.2.0`; add `--reinstall` to replace an earlier build of it.
2. On each KVM host: `sudo apt-get install ./cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb`. No agent restart.
3. If you use the AlletraMP UI name, on each management node one at a time: install the management deb and rolling-restart `cloudstack-management`.
4. After a `cloudstack-common` upgrade, reinstall the KVM deb if the divert was lost.

## What you get

| Piece | Install on | Artifact |
|---|---|---|
| iSCSI connect overlay (the product) | every KVM host | `dist/cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb` |
| AlletraMP provider (Primera rename) | every management node | `dist/cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb` or the `.jar` |

Stock **Primera** stays installed. Existing `provider=Primera` pools keep working. Those pools keep using the in-tree adapter without the sidecar's VLUN fixes.

CloudStack **4.22.1.1** packages remain on tag [v4.22.1.1-1](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/tag/v4.22.1.1-1).

## License

[Apache License 2.0](LICENSE). The provider is a derivative of Apache CloudStack `plugins/storage/volume/primera`. The host scripts are derived from `scripts/storage/multipath`. See [NOTICE](NOTICE).
