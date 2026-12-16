# Cloud Shell Desktop - development tasks
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware) - MIT

SHELL := /bin/bash
SCRIPTS := install.sh uninstall.sh cloudshell-desktop.sh bin/cloudshell-desktop \
	$(wildcard lib/*.sh) $(wildcard modules/*/*.sh) $(wildcard tests/*.sh)

.PHONY: help check lint test syntax install uninstall clean

help: ## Show available targets
	@printf 'Targets:\n'
	@grep -E '^[a-z-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-12s %s\n", $$1, $$2}'

check: lint syntax test ## Run all static checks and tests

lint: ## ShellCheck every script
	@shellcheck -x $(SCRIPTS)

syntax: ## Validate Bash syntax for every script
	@for f in $(SCRIPTS); do bash -n "$$f" || exit 1; done
	@echo 'bash -n: clean'

test: ## Run the non-destructive test suite
	@./tests/run-tests.sh

install: ## Install into user-space directories
	@./install.sh $(ARGS)

uninstall: ## Remove the installation (preserves config)
	@./uninstall.sh $(ARGS)

clean: ## Remove local caches and bytecode (does not touch user data)
	@find . -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true
	@rm -f ./*.log
