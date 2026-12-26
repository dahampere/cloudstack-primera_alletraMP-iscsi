# CloudStack iSCSI overlay for Primera / Alletra Storage MP

iSCSI connect overlay for **Apache CloudStack 4.22.2.0** (Debian/Ubuntu) KVM when primary storage is **HPE Primera, 3PAR, Alletra Storage MP, or Alletra 9000** (WSAPI v1).

Stock CloudStack already manages those arrays as **Provider = Primera**. In-tree host scripts only rescan Fibre Channel. On an iSCSI-only hypervisor, attach never sees the LUN. This package rescans iSCSI sessions and does **not** log out the target when one volume detaches (one IQN, many VLUNs).

A sidecar JAR registers the same Primera adapter as **AlletraMP** so Add Primary Storage can show Alletra without renaming an existing `provider=Primera` pool. It is **not** a different API. It is **not** Nimble OS (Alletra 5000/6000). ACS **Protocol = iSCSI** (one shared LUN) is the wrong control; use **Provider = Primera** or **AlletraMP**.

**Install:** [docs/INSTALL.md](docs/INSTALL.md) · **Build:** [docs/BUILD.md](docs/BUILD.md)

Companion backup plugin: [cloudstack-primera_alletraMP-backup](https://github.com/dahampere/cloudstack-primera_alletraMP-backup). After this iSCSI overlay is in place, backup install is one management deb from that repo (`cloudstack-plugin-backup-alletra`). Follow that repo’s INSTALL; do not look for backup steps here.

## What you get

| Piece | Install on | Artifact |
|---|---|---|
| iSCSI connect overlay (the product) | every KVM host | `cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb` |
| AlletraMP provider (Primera rename) | every management node | `cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0-1_all.deb` or the `.jar` |

Stock **Primera** stays installed. Existing `provider=Primera` pools keep working. The management JAR is optional naming.

CloudStack **4.22.1.1** packages remain on tag [v4.22.1.1-1](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases/tag/v4.22.1.1-1).

Until a **v4.22.2.0-1** GitHub Release exists, rebuild with [docs/BUILD.md](docs/BUILD.md). Actions artifacts expire.

## License

[Apache License 2.0](LICENSE). The provider is a derivative of Apache CloudStack `plugins/storage/volume/primera`. The host scripts are derived from `scripts/storage/multipath`. See [NOTICE](NOTICE).
