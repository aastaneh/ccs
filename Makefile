SHELLCHECK_IMAGE := koalaman/shellcheck:v0.12.0

.PHONY: lint
lint: ## bash syntax check + shellcheck (same version as CI)
	bash -n ccs
	@if command -v docker >/dev/null; then \
	  docker run --rm -v "$(CURDIR):/mnt:ro" -w /mnt $(SHELLCHECK_IMAGE) ccs; \
	else \
	  echo "docker not found; using local shellcheck ($$(shellcheck --version | sed -n 2p))"; \
	  shellcheck ccs; \
	fi
	@echo "lint: ok"
