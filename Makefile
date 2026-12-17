# Folio: ask questions about your documents, entirely on this Mac.
PREFIX ?= $(HOME)/.local/bin
FOLIO_HOME ?= $(HOME)/Library/Application Support/Folio

.PHONY: models model fixtures build app test install local-only

models:        ## Convert the search models to Core AI (dev-time; downloads PyTorch and the weights)
	uv run --python 3.12 Packages/Quire/scripts/convert_models.py

model:         ## Download the answer model into $(FOLIO_HOME)/model (dev-time; about 2.3 GB)
	uvx --from huggingface_hub hf download mlx-community/Qwen3-4B-Instruct-2507-4bit --revision 50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b --local-dir "$(FOLIO_HOME)/model"

fixtures:      ## Regenerate the test documents from their sources
	Packages/Quire/scripts/make_fixtures.sh

XCODEBUILD = -destination 'platform=macOS' -skipMacroValidation -derivedDataPath ../../.build/xcode
PRODUCTS = .build/xcode/Build/Products
APP = -project App/Folio.xcodeproj -scheme Folio -destination 'platform=macOS' -skipMacroValidation -derivedDataPath .build/app

build:         ## xcodebuild, because SwiftPM's command line can't build MLX's Metal shaders
	cd Packages/FolioEngine && xcodebuild build -scheme folio -configuration Release $(XCODEBUILD)

app:           ## Build the Mac app: .build/app/Build/Products/Debug/Folio.app
	xcodebuild build $(APP)

test:
	swift test --package-path Packages/Quire
	rm -rf /tmp/folio-fixtures-docs && cp -R Packages/Quire/Tests/QuireTests/Fixtures/docs /tmp/folio-fixtures-docs  # the test runner can't read ~/Desktop without a privacy prompt
	cd Packages/FolioEngine && TEST_RUNNER_FOLIO_FIXTURES_DOCS=/tmp/folio-fixtures-docs xcodebuild test -scheme FolioEngine-Package -destination 'platform=macOS' -skipMacroValidation -derivedDataPath /tmp/folio-xcode-test -clonedSourcePackagesDirPath ../../.build/xcode/SourcePackages -parallel-testing-enabled NO  # parallel tests hang in Core AI (MPSGraph); products live in /tmp because the runner can't open a bundle under ~/Desktop
	TEST_RUNNER_FOLIO_FIXTURES_DOCS=/tmp/folio-fixtures-docs xcodebuild test $(APP) -parallel-testing-enabled NO

install: build ## Copy folio and its resource bundles to $(PREFIX)
	mkdir -p "$(PREFIX)"
	cp "$(PRODUCTS)/Release/folio" "$(PREFIX)/folio"
	cp -R "$(PRODUCTS)"/Release/*.bundle "$(PREFIX)/"
	@echo "Installed folio to $(PREFIX)"

local-only:    ## Prove Folio needs no network: index, search and ask with networking denied
	@! grep -rnE 'URLSession|import Network|NWConnection|socket\(|URLRequest' Packages/FolioEngine/Sources Packages/Quire/Sources App --include='*.swift' || (echo "networking API found" && false)
	cd Packages/FolioEngine && xcodebuild build -scheme folio -configuration Debug $(XCODEBUILD)
	rm -rf /tmp/folio-local-only
	FOLIO_HOME=/tmp/folio-local-only sandbox-exec -p '(version 1)(allow default)(deny network*)' $(PRODUCTS)/Debug/folio add Packages/Quire/Tests/QuireTests/Fixtures/docs
	FOLIO_HOME=/tmp/folio-local-only FOLIO_MODEL="$(FOLIO_HOME)/model" sandbox-exec -p '(version 1)(allow default)(deny network*)' $(PRODUCTS)/Debug/folio ask "how much is the security deposit?"
	@echo "OK: no networking APIs, and folio works with networking denied"
