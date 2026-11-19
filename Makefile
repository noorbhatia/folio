# Folio: ask questions about your documents, entirely on this Mac.
PREFIX ?= $(HOME)/.local/bin

.PHONY: models fixtures build test install

models:        ## Convert the search models to Core AI (dev-time; downloads PyTorch and the weights)
	uv run --python 3.12 Packages/Quire/scripts/convert_models.py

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
