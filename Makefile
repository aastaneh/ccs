SHELLCHECK_IMAGE := koalaman/shellcheck:v0.12.0

.PHONY: lint test
lint: ## bash syntax check + shellcheck (same version as CI)
	bash -n ccs
	bash -n tests/smoke.sh
	@if command -v docker >/dev/null; then \
	  docker run --rm -v "$(CURDIR):/mnt:ro" -w /mnt $(SHELLCHECK_IMAGE) ccs tests/smoke.sh; \
	else \
	  echo "docker not found; using local shellcheck ($$(shellcheck --version | sed -n 2p))"; \
	  shellcheck ccs tests/smoke.sh; \
	fi
	@echo "lint: ok"

test: ## smoke test against the installed tmux (uses a private tmux server)
	tests/smoke.sh ./ccs
