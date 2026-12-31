# NeoQuest — Test runner
#
# Requirements:
#   - nvim >= 0.9.0 on PATH
#   - plenary.nvim installed (lazy.nvim, packer, .deps/plenary.nvim, or PLENARY_DIR)
#
# Usage:
#   make test              # run all spec files
#   make test FILE=badges  # run tests/neoquest/badges_spec.lua only
#   make test FILE=combo   # run tests/neoquest/combo_spec.lua only

NVIM       := nvim
GO         := $(if $(GOROOT),$(GOROOT)/bin/go,go)
INIT       := tests/minimal_init.lua
TESTS_DIR  := tests/neoquest

ifdef FILE
  TARGET := $(TESTS_DIR)/$(FILE)_spec.lua
  RUN_CMD := PlenaryBustedFile $(TARGET)
else
  TARGET  := $(TESTS_DIR)
  RUN_CMD := PlenaryBustedDirectory $(TARGET) {sequential=true}
endif

.PHONY: test
test:
	@echo "Running NeoQuest tests: $(TARGET)"
	@$(NVIM) --headless -i NONE -u $(INIT) -c "$(RUN_CMD)" -c "qa!"

.PHONY: test-verbose
test-verbose:
	@$(NVIM) --headless -i NONE -u $(INIT) \
		-c "lua require('plenary.test_harness').test_directory('$(TESTS_DIR)', {sequential=true})" \
		-c "qa!"

.PHONY: test-engineering
test-engineering:
	@d=$$(mktemp -d) || exit 1; trap 'rm -rf "$$d"' EXIT; \
	NQ_TEST_HOME="$$d" XDG_DATA_HOME="$$d" $(NVIM) --headless -u NONE -i NONE -n -l tests/engineering.lua

.PHONY: test-forge
test-forge:
	@d=$$(mktemp -d) || exit 1; trap 'rm -rf "$$d"' EXIT; \
	NQ_TEST_HOME="$$d" XDG_DATA_HOME="$$d" $(NVIM) --headless -u NONE -i NONE -n -l tests/forge.lua

.PHONY: test-arcade
test-arcade:
	@d=$$(mktemp -d) || exit 1; trap 'rm -rf "$$d"' EXIT; \
	NQ_TEST_HOME="$$d" XDG_DATA_HOME="$$d" $(NVIM) --headless -u NONE -i NONE -n -l tests/arcade.lua
	@for t in tests/arcade/*.lua; do \
		d=$$(mktemp -d) || exit 1; \
		NQ_TEST_HOME="$$d" XDG_DATA_HOME="$$d" $(NVIM) --headless -u NONE -i NONE -n -l "$$t"; rc=$$?; \
		rm -rf "$$d"; [ "$$rc" -eq 0 ] || exit "$$rc"; \
	done
	@$(NVIM) --headless -u NONE -i NONE -n -l scripts/check-chapter.lua

.PHONY: test-install
test-install:
	@sh tests/install.sh

.PHONY: test-deck
test-deck:
	@d=$$(mktemp -d) || exit 1; trap 'rm -rf "$$d"' EXIT; \
	HOME="$$d" XDG_DATA_HOME="$$d" $(NVIM) --headless -u NONE -i NONE -n -l tests/deck.lua
	@cd link && $(GO) test -v -race ./internal/deck/...

.PHONY: test-duel
test-duel:
	@d=$$(mktemp -d) || exit 1; trap 'rm -rf "$$d"' EXIT; \
	HOME="$$d" XDG_DATA_HOME="$$d" $(NVIM) --headless -u NONE -i NONE -n -l tests/duel.lua

# No VCS stamp or debug info, so the same source always gives the same bytes.
LINK_FLAGS := -trimpath -buildvcs=false -ldflags "-s -w"

.PHONY: link
link:
	@cd link && CGO_ENABLED=0 $(GO) build $(LINK_FLAGS) -o neoquest-link .

.PHONY: link-release
link-release:
	@rm -rf dist/link && mkdir -p dist/link
	@for pair in "darwin arm64" "darwin amd64" "linux arm64" "linux amd64"; do \
		os=$${pair%% *}; arch=$${pair##* }; \
		out="dist/link/neoquest-link-$${os}-$${arch}"; \
		echo "Building $$out..."; \
		(cd link && CGO_ENABLED=0 GOOS="$$os" GOARCH="$$arch" $(GO) build $(LINK_FLAGS) -o "../$$out" .) || exit 1; \
	done
	@cd dist/link && (command -v sha256sum >/dev/null 2>&1 && sha256sum neoquest-link-* || shasum -a 256 neoquest-link-*) > SHA256SUMS
	@cat dist/link/SHA256SUMS

# Rebuilds the helper for every platform and checks it against the SHA-256 pins in install.sh.
.PHONY: check-link-pins
check-link-pins: link-release
	@while read -r sum name; do \
		grep -A2 "LINK_ASSET=\"$$name\"" install.sh | grep -q "LINK_SHA256=\"$$sum\"" \
			|| { echo "install.sh pin is wrong for $$name (built $$sum)"; exit 1; }; \
	done < dist/link/SHA256SUMS
	@echo "OK: install.sh pins match the source build"
