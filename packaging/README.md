# Packaging

| Script | Output |
|---|---|
| `build-plugin.sh` | `dist/cloud-plugin-storage-volume-alletra-mp-4.22.2.0.jar` |
| `build-debs.sh` | `cloudstack-alletra-mp-kvm_4.22.2.0-1_all.deb` (KVM overlay) and `cloudstack-plugin-storage-volume-alletra-mp_4.22.2.0_all.deb` (optional AlletraMP JAR) |

`make dist` runs both. `ACS_DIR` defaults to `../cloudstack` (tag 4.22.2.0). JDK 11.

Commit `dist/*.deb` and `dist/*.jar` after `make dist`. Do not commit `dist/stage/`.

GitHub Actions (`.github/workflows/release.yml`) does the same on `main` and `v*` tags.
