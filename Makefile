.DEFAULT_GOAL := help
.PHONY: help ci listing project test build archive package upload

help:     ## Show the commands
	@grep -E '^[a-z]+: .*##' $(MAKEFILE_LIST) | sed -E 's/:.*## /\t/' | expand -t 10

ci: listing test build ## Everything GitHub checks

listing:  ## Check the App Store listing against Apple's limits
	@python3 scripts/check_listing.py

project:  ## Generate the Xcode project (needs XcodeGen)
	@cd App && xcodegen generate --quiet

test:     ## Run the package's tests
	@cd OpenRestoreKit && swift test

build: project ## Build the app from source, with everything unlocked
	@cd App && xcodebuild build -project OpenRestore.xcodeproj -scheme OpenRestore -configuration Release \
	 -destination 'generic/platform=macOS' -derivedDataPath Build/DerivedData CODE_SIGNING_ALLOWED=NO -quiet

# The build number must rise with every upload to App Store Connect: the date and time do.
BUILD ?= $(shell date +%y%m%d%H%M)

# An App Store Connect API key signs in without Xcode's saved login: API_KEY=<key id> API_ISSUER=<issuer id>
# API_KEY_FILE=<path to AuthKey_<id>.p8>.
AUTH = -allowProvisioningUpdates $(if $(API_KEY),-authenticationKeyPath $(API_KEY_FILE) -authenticationKeyID $(API_KEY) -authenticationKeyIssuerID $(API_ISSUER))
# Xcode shells out to rsync, and Homebrew's does not take the flags it passes: export with the system tools only.
EXPORT = env PATH=/usr/bin:/bin:/usr/sbin:/sbin xcodebuild -exportArchive -archivePath Build/OpenRestore.xcarchive

archive: project ## Archive the App Store build (starts free, sells Pro); BUILD=<number> to set the build number
	@cd App && rm -rf Build/OpenRestore.xcarchive && xcodebuild archive -project OpenRestore.xcodeproj \
	 -scheme OpenRestore -destination 'generic/platform=macOS' -archivePath Build/OpenRestore.xcarchive \
	 $(AUTH) CURRENT_PROJECT_VERSION=$(BUILD) -quiet

package: archive ## Archive and export the signed .pkg, for the Transporter app
	@cd App && sed 's#<string>upload</string>#<string>export</string>#' ExportOptions.plist > Build/ExportOptions-pkg.plist \
	 && rm -rf Build/Export && $(EXPORT) -exportOptionsPlist Build/ExportOptions-pkg.plist -exportPath Build/Export

upload: archive ## Archive and send it to App Store Connect (TestFlight)
	@cd App && $(EXPORT) -exportOptionsPlist ExportOptions.plist -exportPath Build/Export $(AUTH)
