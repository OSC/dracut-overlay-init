ROOT_DIR = $(shell dirname $(realpath $(firstword $(MAKEFILE_LIST))))
PROJECT := dracut-overlay-init
MODULE_NAME := 65overlay-init
VERSION  := $(shell git describe --tags --always --dirty 2>/dev/null)
DISTNAME := $(PROJECT)-$(VERSION)
DISTDIR  := dist
TARBALL  := $(DISTDIR)/$(DISTNAME).tar.gz
PREFIX      ?= /usr
DRACUT_DIR  ?= $(PREFIX)/lib/dracut/modules.d/$(MODULE_NAME)
PATCH_DIR   ?= $(PREFIX)/share/$(MODULE_NAME)
DESTDIR     ?=

MODULE_FILES := modules.d/$(MODULE_NAME)/module-setup.sh \
				modules.d/$(MODULE_NAME)/overlay-init.sh
PATCH_FILES := patches/dracut-patch.py
DISTFILES := Makefile README.md LICENSE modules.d patches

.PHONY: install uninstall dist clean

install:
	install -d -m 0755 $(DESTDIR)$(DRACUT_DIR)
	install -m 0755 $(MODULE_FILES) $(DESTDIR)$(DRACUT_DIR)/
	install -d -m 0755 $(DESTDIR)$(PATCH_DIR)
	install -m 0755 $(PATCH_FILES) $(DESTDIR)$(PATCH_DIR)/

uninstall:
	rm -rf $(DESTDIR)$(DRACUT_DIR) $(DESTDIR)$(PATCH_DIR)

dist: $(TARBALL)

$(TARBALL): $(DISTFILES)
	@mkdir -p $(DISTDIR)/$(DISTNAME)
	cp -r $(DISTFILES) $(DISTDIR)/$(DISTNAME)/
	tar -czf $@ -C $(DISTDIR) $(DISTNAME)
	@rm -rf $(DISTDIR)/$(DISTNAME)

clean:
	rm -rf $(DISTDIR)

dist-rpm:
	mkdir -p $(ROOT_DIR)/dist
	docker run --rm -v "$(ROOT_DIR):/work" -w /work -e VERSION=$(VERSION) goreleaser/nfpm package \
	--config /work/nfpm.yaml --target /work/dist --packager rpm

shellcheck:
	docker run --rm --pull always -v "$(ROOT_DIR):/mnt:ro" koalaman/shellcheck-alpine:stable \
	sh -c 'find /mnt -name "*.sh" -exec shellcheck {} +'
