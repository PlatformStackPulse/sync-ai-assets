# sync-assets — build & install the Go CLI
# ---------------------------------------------------------------------------
# Common targets:
#   make build      compile ./bin/sync-assets
#   make install    install onto your PATH (go install -> $GOBIN or ~/go/bin)
#   make uninstall  remove the installed binary
#   make run ARGS=  run without installing (e.g. make run ARGS="codex --dry-run")
#   make fmt vet    format / static-check
#   make clean      remove build artifacts
# ---------------------------------------------------------------------------

BINARY      := sync-assets
PKG         := .
BIN_DIR     := bin
GOBIN       := $(shell go env GOBIN)
ifeq ($(GOBIN),)
GOBIN       := $(shell go env GOPATH)/bin
endif
INSTALL_PATH := $(GOBIN)/$(BINARY)

# Embed version (git tag if available, else date).
VERSION ?= $(shell git describe --tags --always 2>/dev/null || date +%Y%m%d)
LDFLAGS := -s -w -X main.version=$(VERSION)

.DEFAULT_GOAL := build

.PHONY: build
build: ## Compile the binary into ./bin
	@mkdir -p $(BIN_DIR)
	go build -ldflags "$(LDFLAGS)" -o $(BIN_DIR)/$(BINARY) $(PKG)
	@echo "✓ built $(BIN_DIR)/$(BINARY) ($(VERSION))"

.PHONY: install
install: ## Install onto PATH via go install
	go install -ldflags "$(LDFLAGS)" $(PKG)
	@echo "✓ installed -> $(INSTALL_PATH)"
	@case ":$$PATH:" in \
	  *":$(GOBIN):"*) : ;; \
	  *) echo "⚠  $(GOBIN) is not on your PATH. Add to your shell rc:"; \
	     echo "     export PATH=\"$(GOBIN):\$$PATH\"";; \
	esac

.PHONY: uninstall
uninstall: ## Remove the installed binary
	@rm -f "$(INSTALL_PATH)" && echo "✓ removed $(INSTALL_PATH)" || true

.PHONY: run
run: ## Run without installing: make run ARGS="claude --dry-run"
	go run $(PKG) $(ARGS)

.PHONY: fmt
fmt: ## gofmt the sources
	gofmt -w .

.PHONY: vet
vet: ## go vet static checks
	go vet ./...

.PHONY: test
test: ## run tests (if any)
	go test ./...

.PHONY: clean
clean: ## remove build artifacts
	@rm -rf $(BIN_DIR) && echo "✓ cleaned"

.PHONY: help
help: ## list targets
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
	  | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'
