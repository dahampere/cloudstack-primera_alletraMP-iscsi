# Contributing

This repo is an overlay on Apache CloudStack **4.22.1.1**, not a CloudStack fork.

- Pin stays `4.22.1.1` unless you are deliberately retargeting a new ACS release.
- Do not vendor the CloudStack tree. Clone it as a sibling to build (`docs/BUILD.md`).
- Do not commit `config/environment.local`, API keys, array passwords, or site inventory.
- The KVM scripts are the product. The AlletraMP JAR is the in-tree Primera adapter under a new provider name — keep it a rename, not a second WSAPI client.
- This tree does not include backup/NAS overlays.

Build with `make dist` and run `bash -n` on the shell scripts you touch.

`scripts/ensure-iscsi-sessions.sh` must require `ISCSI_TARGET_IQN` before login. Do not add an `iscsiadm -m node --login` fallback.

Debian/Ubuntu `.deb` is the supported package form unless you are adding RPM on purpose.

