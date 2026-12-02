# ntfy Client: build helpers. The Xcode project is generated from project.yml.
DERIVED := build/DerivedData
APP_NAME := ntfy Client.app
APP      := $(DERIVED)/Build/Products/Release/$(APP_NAME)

.PHONY: project build debug test run install icon screenshots release clean

project:
	xcodegen generate --quiet

build: project
	xcodebuild -project NtfyClient.xcodeproj -scheme NtfyClient -configuration Release \
	  -derivedDataPath $(DERIVED) -quiet build

debug: project
	xcodebuild -project NtfyClient.xcodeproj -scheme NtfyClient -configuration Debug \
	  -derivedDataPath $(DERIVED) -quiet build

test: project
	xcodebuild -project NtfyClient.xcodeproj -scheme NtfyClient -derivedDataPath $(DERIVED) -quiet test

run: build
	open "$(APP)"

# Login items and notifications behave best from /Applications.
install: build
	rm -rf "/Applications/$(APP_NAME)"
	cp -R "$(APP)" /Applications/
	open "/Applications/$(APP_NAME)"

icon:
	swift Scripts/make-icon.swift

# App Store screenshots into docs/app-store/screenshots/.
screenshots:
	Scripts/screenshots/render.sh

# make release VERSION=1.2.0 [TARGETS=appstore|github|all]. See Scripts/release.sh --help.
release:
	Scripts/release.sh $(VERSION) $(TARGETS)

clean:
	rm -rf build NtfyClient.xcodeproj
