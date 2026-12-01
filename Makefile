# Folio: ask questions about your documents, entirely on this Mac.
PREFIX ?= $(HOME)/.local/bin
FOLIO_HOME ?= $(HOME)/Library/Application Support/Folio

.PHONY: models model fixtures build test install local-only

models:        ## Convert the search models to Core AI (dev-time; downloads PyTorch and the weights)
	uv run --python 3.12 Packages/Quire/scripts/convert_models.py

model:         ## Download the answer model into $(FOLIO_HOME)/model (dev-time; about 2.3 GB)
	uvx --from huggingface_hub hf download mlx-community/Qwen3-4B-Instruct-2507-4bit --revision 50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b --local-dir "$(FOLIO_HOME)/model"

fixtures:      ## Regenerate the test documents from their sources
	Packages/Quire/scripts/make_fixtures.sh

build:
	swift build -c release

test:
	swift test --package-path Packages/Quire
	swift test

install: build ## Copy folio and Quire's model bundle to $(PREFIX)
	mkdir -p $(PREFIX)
	cp .build/release/folio $(PREFIX)/folio
	rm -rf $(PREFIX)/Quire_Quire.bundle && cp -R .build/release/Quire_Quire.bundle $(PREFIX)/
	@echo "Installed folio to $(PREFIX)"

local-only:    ## Prove Folio needs no network: index, search and ask with networking denied
	@! grep -rnE 'URLSession|import Network|NWConnection|socket\(|URLRequest' Sources Packages/Quire/Sources --include='*.swift' || (echo "networking API found" && false)
	swift build
	rm -rf /tmp/folio-local-only
	FOLIO_HOME=/tmp/folio-local-only sandbox-exec -p '(version 1)(allow default)(deny network*)' .build/debug/folio add Packages/Quire/Tests/QuireTests/Fixtures/docs
	FOLIO_HOME=/tmp/folio-local-only sandbox-exec -p '(version 1)(allow default)(deny network*)' .build/debug/folio ask "how much is the security deposit?"
	@echo "OK: no networking APIs, and folio works with networking denied"
