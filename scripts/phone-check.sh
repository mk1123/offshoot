#!/bin/bash
# Drives the iPhone app with touches in the simulator. Screenshots go to output/phone-shots.
set -uo pipefail
export PATH=/opt/homebrew/bin:$PATH
cd "$(dirname "$0")/../Phone"
xcodegen generate >/dev/null
# Xcode sometimes runs an older build of the tests after they change, so they are always built again.
rm -rf build/Build/Intermediates.noindex/OffshootPhone.build/*/PhoneTests.build build/Build/Products/*/PhoneTests-Runner.app
rm -rf ../output/phone.xcresult ../output/phone-shots
# Signed for this Mac only, because the Share button and the widget share storage with the app only in a signed build.
xcodebuild -project OffshootPhone.xcodeproj -scheme OffshootMobile -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath build -resultBundlePath ../output/phone.xcresult CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= test "$@" > ../output/phone-test.log 2>&1
result=$?
grep -E "error:|Test Case.*(passed|failed)|encountered an error" ../output/phone-test.log | sort -u | cut -c1-420
xcrun xcresulttool export attachments --path ../output/phone.xcresult --output-path ../output/phone-shots >/dev/null 2>&1
exit $result
