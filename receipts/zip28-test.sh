#!/usr/bin/env bash
set -euo pipefail
cd /tmp/RoadSurvey-v1.4.0-zip28
echo "===== HOST ====="
uname -a
uname -m
xcodebuild -version
swiftc --version
echo "===== COMPILE ====="
swiftc ZipExport.swift harness.swift -o zip28-harness
echo "===== RUN HARNESS ====="
./zip28-harness
echo "===== POST HASHES ====="
CSV=/tmp/RoadSurvey-v1.4.0-zip28/RoadSurvey-synthetic-28m.csv
ZIP1=$(find /tmp/RoadSurvey-v1.4.0-zip28/staging -name 'RoadSurvey-synthetic-28m.zip' | sort | head -n 1)
echo "CSV_SIZE=$(stat -f %z "$CSV")"
shasum -a 256 "$CSV"
echo "ZIP1=$ZIP1"
echo "ZIP1_SIZE=$(stat -f %z "$ZIP1")"
shasum -a 256 "$ZIP1"
unzip -t "$ZIP1"
echo "ZIP_ENTRIES:"
unzip -Z1 "$ZIP1"
echo "===== MANIFEST ====="
unzip -p "$ZIP1" manifest.json
echo "===== CMP ====="
unzip -p "$ZIP1" RoadSurvey-synthetic-28m.csv > /tmp/RoadSurvey-v1.4.0-zip28/recovered-shell.csv
cmp /tmp/RoadSurvey-v1.4.0-zip28/RoadSurvey-synthetic-28m.csv /tmp/RoadSurvey-v1.4.0-zip28/recovered-shell.csv
echo "SHELL_CMP=equal"
