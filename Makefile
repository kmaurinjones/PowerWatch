APP := .build/PowerWatch.app
BIN := $(APP)/Contents/MacOS/PowerWatch
VERSION := $(shell plutil -extract CFBundleShortVersionString raw Info.plist)
BUILD := $(shell plutil -extract CFBundleVersion raw Info.plist)
SPARKLE = $(firstword $(wildcard .build/artifacts/*/Sparkle))
FRAMEWORK := $(APP)/Contents/Frameworks/Sparkle.framework
SIGN_IDENTITY ?= -
SIGN = codesign --force $(if $(filter-out -,$(SIGN_IDENTITY)),--options runtime) --sign "$(SIGN_IDENTITY)"
DIST := .build/updates/$(VERSION)
FEED := $(shell plutil -extract SUFeedURL raw Info.plist)
DOWNLOAD := https://github.com/kmaurinjones/PowerWatch-macOS/releases/download/v$(VERSION)/
LOCAL := http://127.0.0.1:48736/
NAME := PowerWatch-$(VERSION)
.PHONY: app dmg updates preview version compile

version:
	@ruby -e 'versions = File.read("CHANGELOG.md").scan(/^## (\S+) · /).flatten; \
		abort "Changelog must start with the app version" unless versions.first == ARGV[0]; \
		part = /0|[1-9]\d*/; \
		abort "Expected MAJOR.MINOR.PATCH" unless versions.all? { |v| v.match?(/\A(#{part})\.(#{part})\.(#{part})\z/) }; \
		numbers = versions.map { |v| v.split(".").map(&:to_i) }; \
		abort "List each release once, newest first" unless numbers.each_cons(2).all? { |a,b| (a <=> b) == 1 }; \
		abort "Invalid build number" unless ARGV[1].match?(/\A[1-9]\d*\z/)' "$(VERSION)" "$(BUILD)"
	@echo "PowerWatch $(VERSION) (build $(BUILD))"

compile: version
	swift build -c release -j 2

app: compile
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources" "$(APP)/Contents/Frameworks" .build/PowerWatch.iconset
	cp .build/release/PowerWatch "$(BIN)"
	cp Info.plist "$(APP)/Contents/"
	cp CHANGELOG.md "$(APP)/Contents/Resources/"
	cp "$(SPARKLE)/LICENSE" "$(APP)/Contents/Resources/Sparkle-LICENSE.txt"
	swift Icon.swift
	iconutil -c icns .build/PowerWatch.iconset -o "$(APP)/Contents/Resources/PowerWatch.icns"
	ditto .build/release/Sparkle.framework "$(FRAMEWORK)"
	$(SIGN) "$(FRAMEWORK)/Versions/B/XPCServices/Downloader.xpc" --preserve-metadata=entitlements
	$(SIGN) "$(FRAMEWORK)/Versions/B/XPCServices/Installer.xpc" --preserve-metadata=entitlements
	$(SIGN) "$(FRAMEWORK)/Versions/B/Autoupdate"
	$(SIGN) "$(FRAMEWORK)/Versions/B/Updater.app"
	$(SIGN) "$(FRAMEWORK)"
	$(SIGN) "$(APP)"
	codesign --verify --deep --strict "$(APP)"

dmg: app
	hdiutil create -ov -volname PowerWatch -srcfolder "$(APP)" -format UDZO .build/$(NAME).dmg
	hdiutil verify .build/$(NAME).dmg

preview: app
	plutil -replace SUFeedURL -string "$(LOCAL)appcast.xml" "$(APP)/Contents/Info.plist"
	$(SIGN) "$(APP)"
	$(MAKE) updates DIST=.build/preview DOWNLOAD="$(LOCAL)" FEED="$(LOCAL)appcast.xml"

updates: version
	test "$$(plutil -extract CFBundleShortVersionString raw "$(APP)/Contents/Info.plist")" = "$(VERSION)"
	test "$$(plutil -extract CFBundleVersion raw "$(APP)/Contents/Info.plist")" = "$(BUILD)"
	cmp CHANGELOG.md "$(APP)/Contents/Resources/CHANGELOG.md"
	test "$$("$(SPARKLE)/bin/generate_keys" --account app.powerwatch.monitor -p)" = "$$(plutil -extract SUPublicEDKey raw "$(APP)/Contents/Info.plist")"
	test "$$(plutil -extract SUFeedURL raw "$(APP)/Contents/Info.plist")" = "$(FEED)"
	codesign --verify --deep --strict "$(APP)"
	mkdir -p "$(DIST)"
	ditto -c -k --keepParent "$(APP)" "$(DIST)/$(NAME).zip"
	awk '/^## / { if (++n == 2) exit; next } n == 1' CHANGELOG.md > "$(DIST)/$(NAME).md"
	if test -f "$(DIST)/appcast.xml"; then mv "$(DIST)/appcast.xml" .build/previous-appcast.xml; fi
	"$(SPARKLE)/bin/generate_appcast" --account app.powerwatch.monitor --embed-release-notes --maximum-deltas 0 --download-url-prefix "$(DOWNLOAD)" "$(DIST)"
	"$(SPARKLE)/bin/sign_update" --account app.powerwatch.monitor --verify "$(DIST)/appcast.xml"
	"$(SPARKLE)/bin/sign_update" --account app.powerwatch.monitor --verify "$(DIST)/$(NAME).zip" "$$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$(DIST)/appcast.xml")"
