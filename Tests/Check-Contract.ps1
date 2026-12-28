param([string]$Root = $PSScriptRoot + '\..')
$ErrorActionPreference='Stop'
$root = (Resolve-Path -LiteralPath $Root).Path
$required = @('Sources/RoadMath.swift','Sources/SessionWriter.swift','Sources/RoadRecorder.swift','Sources/RoadSurveyApp.swift','Info.plist','RoadSurvey.xcodeproj/project.pbxproj','Tests/main.swift','build-ios.sh','CI/road-survey-ios.yml')
foreach($file in $required){if(!(Test-Path -LiteralPath (Join-Path $root $file) -PathType Leaf)){throw "Missing required file: $file"}}
function Check([bool]$Condition,[string]$Description){if(!$Condition){throw "FAILED: $Description"};Write-Output "PASS: $Description"}
$rec=Get-Content -Raw -LiteralPath (Join-Path $root 'Sources/RoadRecorder.swift')
$writer=Get-Content -Raw -LiteralPath (Join-Path $root 'Sources/SessionWriter.swift')
$ui=Get-Content -Raw -LiteralPath (Join-Path $root 'Sources/RoadSurveyApp.swift')
$build=Get-Content -Raw -LiteralPath (Join-Path $root 'build-ios.sh')
$workflow=Get-Content -Raw -LiteralPath (Join-Path $root 'CI/road-survey-ios.yml')
$proj=Get-Content -Raw -LiteralPath (Join-Path $root 'RoadSurvey.xcodeproj/project.pbxproj')
[xml]$plist=Get-Content -Raw -LiteralPath (Join-Path $root 'Info.plist')
Check ($plist.plist.dict.key -contains 'NSLocationWhenInUseUsageDescription') 'Location opt-in reason'
Check ($plist.plist.dict.key -contains 'NSMotionUsageDescription') 'Motion opt-in reason'
Check ($plist.plist.dict.key -contains 'UIBackgroundModes') 'Required background location mode'
Check ($plist.plist.dict.array.string -contains 'location') 'Actual location background mode'
Check ($rec.Contains('1.0 / 50.0') -and $rec.Contains('data.timestamp')) 'Actual 50Hz motion request and delivered timestamp'
Check ($rec.Contains('data.userAcceleration') -and $rec.Contains('data.gravity') -and $rec.Contains('data.attitude.quaternion')) 'Gravity-separated acceleration and orientation'
Check ($rec.Contains('location.timestamp') -and $rec.Contains('location.horizontalAccuracy') -and $rec.Contains('location.speed')) 'Timestamped GPS quality and speed'
Check ($rec.Contains('stopDeviceMotionUpdates()') -and $rec.Contains('stopUpdatingLocation()')) 'Both sensors stop'
Check ($ui.Contains('sceneChanged') -and !$ui.Contains('stop(reason: "app_background")')) 'Background keeps user session active'
Check ($ui.Contains('UIActivityViewController') -and !$rec.Contains('URLSession')) 'Explicit local export; no uploader'
Check ($writer.Contains('synchronize()') -and $writer.Contains('isExcludedFromBackup')) 'Regular persistence; backup exclusion'
Check ($proj.Contains('IPHONEOS_DEPLOYMENT_TARGET = 16.0')) 'iOS 16 deployment floor'
Check ($build.Contains('CODE_SIGNING_ALLOWED=NO') -and $build.Contains('RoadSurvey-unsigned.ipa')) 'Unsigned IPA only'
Check ($workflow.Contains('workflow_dispatch:') -and !$workflow.Contains('push:')) 'One explicit manual CI build'
Check ($rec.Contains('allowsBackgroundLocationUpdates = true') -and $rec.Contains('allowsBackgroundLocationUpdates = false')) 'Enable background only in session; disable on stop'
Check ($rec.Contains('motion_gap') -and $rec.Contains('gps_gap') -and $rec.Contains('scene_background') -and $rec.Contains('scene_active')) 'Explicit timestamp gap and lifecycle rows'
Check ($rec.Contains('stop(reason: "location_permission_revoked")') -and $rec.Contains('stopUpdatingLocation()')) 'Permission revocation stops both services'
Check ($writer.Contains('func flush()') -and $writer.Contains('completeUntilFirstUserAuthentication')) 'Lock-compatible private file protection and durable lifecycle flush'
'All portable structural contract checks passed (not native compilation or device test).'
