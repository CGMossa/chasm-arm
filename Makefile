# clean and uninstall work anywhere; everything else needs the target.
HOST := $(shell uname -sm)
ifneq ($(HOST),Darwin arm64)
ifneq ($(filter-out clean uninstall,$(or $(MAKECMDGOALS),all)),)
$(error chasm-arm targets Darwin arm64; this is $(HOST))
endif
endif

CC := clang
PREFIX ?= $(HOME)/.local
BINDIR ?= $(PREFIX)/bin

TOOLS := arm-echo arm-cat arm-upper arm-lines
BINARIES := $(addprefix bin/,$(TOOLS))

.PHONY: all test install uninstall clean
.SECONDARY:

all: $(BINARIES)

build bin:
	mkdir -p $@

build/arm-%.o: src/arm_%.S src/common.S | build
	$(CC) -arch arm64 -Isrc -c $< -o $@

bin/%: build/%.o | bin
	$(CC) -arch arm64 $< -o $@

test: all
	./scripts/test.sh

install: all
	mkdir -p "$(DESTDIR)$(BINDIR)"
	install -m 755 $(BINARIES) "$(DESTDIR)$(BINDIR)"

uninstall:
	for t in $(TOOLS); do rm -f "$(DESTDIR)$(BINDIR)/$$t"; done

clean:
	rm -rf build bin
