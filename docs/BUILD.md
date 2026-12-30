# Build

Produces **Debian** packages for CloudStack **4.22.2.0**. Needs JDK **11**, Maven, `dpkg-deb` (and `fakeroot` if `dpkg-deb` will not run as non-root), and a sibling [Apache CloudStack](https://github.com/apache/cloudstack) tree at tag `4.22.2.0`:

```bash
git clone --branch 4.22.2.0 --depth 1 https://github.com/apache/cloudstack.git ../cloudstack
export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
make dist
# dist/*.jar and dist/*.deb
```

`ACS_DIR` defaults to `../cloudstack`. Override if the ACS tree lives elsewhere:

```bash
make dist ACS_DIR=/path/to/cloudstack
```

`VERSION` and `ACS_REF` are both `4.22.2.0` for this pin. The KVM deb adds a revision (`KVM_VER` in `packaging/build-debs.sh`), currently `4.22.2.0-1`.

`packaging/build-plugin.sh` copies `plugin/alletra-mp` into that ACS tree, inserts the Maven module, and packages. It does not change a running cluster.

Tests:

```bash
make test   # KVM overlay scripts; no root or ACS tree needed
# after building the plugin:
(cd ../cloudstack && mvn -pl plugins/storage/volume/alletra-mp test)
```

GitHub Actions (`.github/workflows/release.yml`) does the same on `main` and `v*` tags and attaches artifacts to the GitHub Release.

Operators should download the prebuilt debs from [`dist/`](../dist/) on `main` (README), not compile on a management node. After `make dist`, commit the updated `dist/*.deb` and `dist/*.jar`. A tagged GitHub Release may also attach those files.
