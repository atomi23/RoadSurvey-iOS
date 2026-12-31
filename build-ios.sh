#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
out="${RUNNER_TEMP:-/tmp}/RoadSurvey-build"
mkdir -p "$out" "$out/Payload"
swiftc Sources/RoadMath.swift Sources/OBDMode01.swift Sources/ZipExport.swift Sources/SessionCatalog.swift Sources/PhotoSubmission.swift Tests/main.swift -o "$out/math-tests"
zip_test_dir="$(mktemp -d "$out/zip-contract.XXXXXX")"
ROAD_SURVEY_ZIP_TEST_DIR="$zip_test_dir" "$out/math-tests"
unzip -t "$zip_test_dir/fixture.zip"
unzip -Z1 "$zip_test_dir/fixture.zip" > "$zip_test_dir/entries.txt"
printf '%s\n' RoadSurvey-synthetic.csv manifest.json > "$zip_test_dir/expected-entries.txt"
cmp "$zip_test_dir/entries.txt" "$zip_test_dir/expected-entries.txt"
unzip -p "$zip_test_dir/fixture.zip" RoadSurvey-synthetic.csv > "$zip_test_dir/recovered.csv"
cmp "$zip_test_dir/RoadSurvey-synthetic.csv" "$zip_test_dir/recovered.csv"
unzip -p "$zip_test_dir/fixture.zip" manifest.json > "$zip_test_dir/manifest.json"
expected_sha="$(shasum -a 256 "$zip_test_dir/RoadSurvey-synthetic.csv" | cut -d' ' -f1)"
grep -Fq "$expected_sha" "$zip_test_dir/manifest.json"
expected_crc="$(unzip -v "$zip_test_dir/fixture.zip" | awk '/RoadSurvey-synthetic.csv$/ { print $7 }')"
test -n "$expected_crc"
grep -Fiq "$expected_crc" "$zip_test_dir/manifest.json"
unzip -v "$zip_test_dir/fixture.zip" | awk '/RoadSurvey-synthetic.csv$/ { print $2 }' | grep -Eq '^Defl'
echo "ZIP native extraction, entries, DEFLATE, SHA256 and CRC32 verified"
xcodebuild -project RoadSurvey.xcodeproj -scheme RoadSurvey -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath "$out/DD" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
app="$out/DD/Build/Products/Release-iphoneos/RoadSurvey.app"
test -f "$app/RoadSurvey"
test -f "$app/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")" = com.asphaltpakt.roadsurvey
test "$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$app/Info.plist")" = 16.0
lipo -archs "$app/RoadSurvey" | grep -qw arm64
ditto "$app" "$out/Payload/RoadSurvey.app"
(cd "$out" && zip -qr RoadSurvey-unsigned.ipa Payload)
unzip -t "$out/RoadSurvey-unsigned.ipa"
shasum -a 256 "$out/RoadSurvey-unsigned.ipa" > "$out/RoadSurvey-unsigned.ipa.sha256"
cat "$out/RoadSurvey-unsigned.ipa.sha256"
