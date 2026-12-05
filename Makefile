.PHONY: build build-macos build-windows install clean doctor test

build: build-macos build-windows

build-macos:
	@./macos/build.sh

build-windows:
	@./windows/build.sh

install: build-macos
	@./scripts/install-mac.sh

doctor:
	@./cli/chromabridge doctor

test:
	@zsh -n cli/chromabridge macos/build.sh windows/build.sh scripts/install-mac.sh scripts/deploy-via-ssh.sh
	@cd windows && GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go vet ./...

clean:
	@rm -rf build dist
