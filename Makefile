VERSION ?= 0.1.4
CLANG_CACHE ?= /tmp/clang-module-cache
SPM_CACHE ?= /tmp/spm-cache

.PHONY: build test app status brew-install brew-uninstall release clean

build:
	CLANG_MODULE_CACHE_PATH=$(CLANG_CACHE) swift build -c release --disable-sandbox --cache-path $(SPM_CACHE) --manifest-cache local

test:
	CLANG_MODULE_CACHE_PATH=$(CLANG_CACHE) swift test --disable-sandbox --enable-swift-testing --disable-xctest --cache-path $(SPM_CACHE) --manifest-cache local

app:
	chmod +x scripts/build-app.sh
	VERSION=$(VERSION) ./scripts/build-app.sh

status: build
	.build/release/magic-mouse-silence-click --status

brew-install:
	chmod +x scripts/build-app.sh scripts/install-brew-local.sh
	VERSION=$(VERSION) ./scripts/install-brew-local.sh

brew-uninstall:
	brew uninstall --cask magic-mouse-silence-click || true

release:
	chmod +x scripts/publish-release.sh
	./scripts/publish-release.sh $(VERSION)

clean:
	rm -rf .build dist
