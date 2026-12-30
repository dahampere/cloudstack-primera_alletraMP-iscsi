# Build AlletraMP sidecar JAR and KVM iSCSI overlay debs against ACS 4.22.2.0
ACS_REF ?= 4.22.2.0
ACS_DIR ?= $(CURDIR)/../cloudstack
export ACS_REF ACS_DIR

.PHONY: plugin debs dist test clean

test:
	bash test/test-multipath.sh

plugin:
	bash packaging/build-plugin.sh

debs: plugin
	bash packaging/build-debs.sh

dist: debs

clean:
	rm -rf dist
