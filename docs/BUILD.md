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

`VERSION` is the Debian package revision (`4.22.2.0-1`). `ACS_REF` is the CloudStack tag (`4.22.2.0`).

`packaging/build-plugin.sh` copies `plugin/alletra-mp` into that ACS tree, inserts the Maven module, and packages. It does not change a running cluster.

GitHub Actions (`.github/workflows/release.yml`) does the same on `main` and `v*` tags and attaches artifacts to the GitHub Release.

Operators should consume a [GitHub Release](https://github.com/dahampere/cloudstack-primera_alletraMP-iscsi/releases), not a compile on a management node. Maintainers: `git tag v4.22.2.0-1 && git push origin v4.22.2.0-1` attaches the debs.
