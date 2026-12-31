param([string]$Root = $PSScriptRoot + '\..')
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Root).Path
$m=[IO.File]::ReadAllText("$r/Sources/PhotoSubmission.swift")
$v=[IO.File]::ReadAllText("$r/Sources/PhotoSurveyView.swift")
$app=[IO.File]::ReadAllText("$r/Sources/RoadSurveyApp.swift")
$homeUI=[IO.File]::ReadAllText("$r/Sources/SurveyHome.swift")
$rec=[IO.File]::ReadAllText("$r/Sources/RoadRecorder.swift")
$tests=[IO.File]::ReadAllText("$r/Tests/main.swift")
$proj=[IO.File]::ReadAllText("$r/RoadSurvey.xcodeproj/project.pbxproj")
function Check([bool]$Condition,[string]$Description){if(!$Condition){throw "FAILED: $Description"};Write-Output "PASS: $Description"}
Check ($v.Contains('Schritt ') -and $v.Contains('Neue Fotomeldung starten (einmaliges GPS)') -and $v.Contains('Neue Fotomeldung ohne GPS starten')) 'Three-step optional guided GPS workflow'
Check ($v.Contains('requestWhenInUseAuthorization()') -and $v.Contains('manager.requestLocation()') -and !$v.Contains('startUpdatingLocation()') -and !$v.Contains('allowsBackgroundLocationUpdates')) 'One-shot foreground-only GPS'
Check ($v.Contains('horizontalAccuracy') -and $v.Contains('timeIntervalSinceNow) <= 30') -and $v.Contains('position.cancel(); consent = false; step = 3')) 'Fresh GPS accuracy and immutable review snapshot'
Check ($v.Contains('PhotosPicker(selection: $selection') -and $v.Contains('item.loadTransferable(type: Data.self)') -and !$v.Contains('PHPhotoLibrary') -and !$v.Contains('UIImageWriteToSavedPhotosAlbum')) 'Only deliberate selected/camera photo'
Check ($v.Contains('CGImageSourceCreateThumbnailWithTransform') -and $v.Contains('kCGImageSourceThumbnailMaxPixelSize: 2048') -and $v.Contains('PhotoJPEG.withoutMetadata') -and $m.Contains('marker == 0xfe')) 'Reencode new JPEG pixels and strip metadata'
Check ($v.Contains('privacyConfirmed') -and $v.Contains('consent') -and $m.Contains('guard consent && privacyConfirmed')) 'Explicit privacy and upload confirmation'
Check ($m.Contains('c.scheme?.lowercased() == "https"') -and $m.Contains('["v1", "photos"]') -and $m.Contains('c.user == nil') -and $v.Contains('completionHandler(nil)')) 'HTTPS only, prefix preserved, no redirects'
Check ($v.Contains('kSecAttrAccessibleWhenUnlockedThisDeviceOnly') -and $v.Contains('SecItemCopyMatching') -and !$v.Contains('SecureField') -and $homeUI.Contains('PhotoTokenStore.save(candidate.token, endpoint: candidate.endpoint)') -and !$m.Contains('UserDefaults')) 'Device-only unlocked Keychain token'
Check ($v.Contains('FileProtectionType.complete') -and $v.Contains('isExcludedFromBackup = true') -and $v.Contains('.completeFileProtection') -and $v.Contains('list.count <= 10')) 'Protected bounded queue excluded from backup'
Check ($m.Contains('request.httpBody = body') -and $v.Contains('try queue.enqueue(pending)') -and $v.Contains('if sendNow { send(pending) }') -and $v.Contains('try queue.remove(item.id)')) 'Persist exact body before explicit direct upload'
Check ($m.Contains('httpStatus == 200 || httpStatus == 201') -and $m.Contains('ack.submission_id == expectedID') -and $m.Contains('ack.sha256 == expectedSHA') -and $m.Contains('ack.status == "quarantined"')) 'Only matching quarantine ACK removes pending'
Check ($m.Contains('2 * 1024 * 1024') -and $m.Contains('3 * 1024 * 1024') -and $v.Contains('data.count < 65536')) 'Strict photo/request/response bounds'
Check ($m.Contains('let location: PhotoPoint?') -and $m.Contains('let accuracy_m: Double?') -and $m.Contains('let shot_type: PhotoShot?') -and $m.Contains('let view_direction_deg: Double?')) 'Backend optional location, shot and direction fields'
Check ($homeUI.Contains('PhotoSurveyView()') -and $homeUI.Contains('disabled(recorder.isRecording || recorder.requestingPermission)') -and !$rec.Contains('PhotoSubmission') -and !$rec.Contains('URLSession')) 'Measurement recorder isolated and photo entry blocked while recording'
Check ($app.Contains('CFBundleShortVersionString') -and $app.Contains('CFBundleVersion') -and $proj.Contains('path = PhotoSubmission.swift') -and $proj.Contains('path = PhotoSurveyView.swift')) 'Version visible and both Swift sources registered'
Check ($tests.Contains('strip metadata, preserve stuffed and restart scan data') -and $tests.Contains('offline retries preserve exact body/UUID/hash') -and $tests.Contains('foreign JPEG hash rejected')) 'Native synthetic tests wired'
'Photo survey structural checks only; no native compilation, server or device exercised.'
