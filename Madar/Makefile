.DEFAULT_GOAL := generate
IPHONE_SIMULATOR := 75357395-546A-4BF5-AB25-5C9BCF59609B
IPAD_SIMULATOR := E2227D87-39BF-4E51-ABB5-409971A5F28C
SIMULATOR := $(IPHONE_SIMULATOR)
ifeq ($(filter $(SIMULATOR),$(IPHONE_SIMULATOR) $(IPAD_SIMULATOR)),)
$(error Only the two approved Madar iOS 27.2 simulators may be used)
endif
.PHONY: fonts generate build preview check test test-ios test-ipad test-links cloud-device cloud-mac
fonts:
	python3 scripts/prepare-workspace.py
generate: fonts
	xcodegen generate
build: generate
	xcodebuild -project Madar.xcodeproj -scheme Madar -destination 'generic/platform=iOS Simulator' -derivedDataPath DerivedData CODE_SIGNING_ALLOWED=NO build
preview: generate
	xcodebuild -project Madar.xcodeproj -scheme Madar -destination 'platform=iOS Simulator,id=$(SIMULATOR)' -derivedDataPath DerivedData CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES build
	xcrun simctl bootstatus $(SIMULATOR) -b
	xcrun simctl install $(SIMULATOR) DerivedData/Build/Products/Debug-iphonesimulator/Madar.app
	xcrun simctl launch $(SIMULATOR) com.alqzan.madar2
# Fast, simulator-free sanity check.
check:
	python3 scripts/check-number-separators.py
	python3 scripts/check-review-contracts.py
	python3 scripts/check-shipping-sources.py
	python3 -m unittest discover -s scripts/tests
	swift test --package-path Packages/MadarCore
	swift test --package-path Packages/MadarPrayer
	swift test --package-path Packages/MadarQuran
	swift test --package-path Packages/MadarMoney
	swift test --package-path Packages/MadarInbox
	swift test --package-path Packages/MadarSnapshots

test:
	swift test --package-path Packages/MadarCore
	swift test --package-path Packages/MadarData
	swift test --package-path Packages/MadarSnapshots
	swift test --package-path Packages/MadarCommands
	swift test --package-path Packages/MadarMoney
	swift test --package-path Packages/MadarPrayer
	swift test --package-path Packages/MadarQuran
	swift test --package-path Packages/MadarInbox
	swift test --package-path Packages/MadarSync
	python3 scripts/inbox-process-test.py
test-ios: generate
	xcodebuild -project Madar.xcodeproj -scheme Madar -destination 'platform=iOS Simulator,id=$(SIMULATOR)' -derivedDataPath DerivedData -resultBundlePath Artifacts/M0-tests-$$(date +%s).xcresult CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES test
test-ipad:
	$(MAKE) test-ios SIMULATOR=$(IPAD_SIMULATOR)
test-links: generate
	SIMULATOR=$(SIMULATOR) python3 scripts/deep-link-test.py
# Owner authorized development-environment testing with synthetic stores on 15 Nov; keep the guard to prevent accidental use later.
cloud-device:
	@test "$(CLOUDKIT_OWNER_AUTHORIZED)" = "YES" || (echo "CloudKit is deferred under RA1; explicit owner authorization required."; exit 1)
	$(MAKE) generate
	xcodebuild -project Madar.xcodeproj -scheme Madar -destination 'generic/platform=iOS' -derivedDataPath DerivedData -allowProvisioningUpdates DEVELOPMENT_TEAM=$(TEAM) MADAR_CLOUDKIT_CONTAINER=iCloud.com.alqzan.madar2 MADAR_APP_ENTITLEMENTS=App/Madar-CloudKit.entitlements build
cloud-mac:
	@test "$(CLOUDKIT_OWNER_AUTHORIZED)" = "YES" || (echo "CloudKit is deferred under RA1; explicit owner authorization required."; exit 1)
	$(MAKE) generate
	xcodebuild -project Madar.xcodeproj -scheme MadarMac -destination 'generic/platform=macOS' -derivedDataPath DerivedData -allowProvisioningUpdates DEVELOPMENT_TEAM=$(TEAM) MADAR_CLOUDKIT_CONTAINER=iCloud.com.alqzan.madar2 MADAR_MAC_ENTITLEMENTS=MacApp/MadarMac-CloudKit.entitlements build
