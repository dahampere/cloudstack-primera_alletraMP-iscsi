# Packaging

| Script | Output |
|---|---|
| `build-plugin.sh` | `dist/cloud-plugin-storage-volume-alletra-mp-4.22.1.1.jar` |
| `build-debs.sh` | `cloudstack-alletra-mp-kvm_*.deb` (KVM overlay) and `cloudstack-plugin-storage-volume-alletra-mp_*.deb` (optional AlletraMP JAR) |

`make dist` runs both. `ACS_DIR` defaults to `../cloudstack` (tag 4.22.1.1). JDK 11.

GitHub Actions (`.github/workflows/release.yml`) does the same on `main` and `v*` tags.
