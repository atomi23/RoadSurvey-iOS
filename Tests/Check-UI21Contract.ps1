param([string]$Root = $PSScriptRoot + '\..')
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Root).Path
$m=[IO.File]::ReadAllText("$r/Sources/PhotoSubmission.swift")
$v=[IO.File]::ReadAllText("$r/Sources/PhotoSurveyView.swift")
$h=[IO.File]::ReadAllText("$r/Sources/SurveyHome.swift")
$a=[IO.File]::ReadAllText("$r/Sources/RoadSurveyApp.swift")
$d=[IO.File]::ReadAllText("$r/Sources/DriveUpload.swift")
$proj=[IO.File]::ReadAllText("$r/RoadSurvey.xcodeproj/project.pbxproj")
function Check([bool]$Condition,[string]$Description){if(!$Condition){throw "FAILED: $Description"};Write-Output "PASS: $Description"}
Check ($h.Contains('mainCard(title: "Messfahrt"') -and $h.Contains('mainCard(title: "Foto & Details"') -and $h.Contains('RoadMark()') -and $h.Contains('Einstellungen')) 'Two-card branded home and secondary settings'
Check (!$v.Contains('SecureField') -and !$v.Contains('HTTPS-Serveradresse') -and $h.Contains('PhotoEnrollment.parse(url)')) 'No manual server/key normal workflow'
Check ($m.Contains('c.scheme?.lowercased() == "asphalt-survey"') -and $m.Contains('c.query == nil') -and $m.Contains('fields.count == 2') -and $h.Contains('current != candidate.endpoint')) 'Strict local enrollment, no silent endpoint switching'
Check ($h.Contains('PhotoTokenStore.save(candidate.token, endpoint: candidate.endpoint)') -and $h.Contains('savedHost = candidate.base') -and !$h.Contains('print(')) 'Token only Keychain; no logging'
Check ($proj.Contains('ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon') -and (Test-Path "$r/Sources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")) 'Original app icon configured'
Check ($a.Contains('requestDriveUpload(latest)') -and $a.Contains('DriveUpload.send(source: url') -and $a.Contains('driveUploadConfirm = true')) 'Explicit completed drive upload'
Check ($d.Contains('ZipExport.makeArchive(source: source, maxArchiveBytes: DriveContract.maxZIP)') -and $m.Contains('X-Survey-Recording-Id') -and $m.Contains('X-Survey-SHA256')) 'Exact ZIP route and stable headers'
Check ($m.Contains('ack.recording_id == id, ack.sha256 == sha') -and $m.Contains('httpStatus == 200 && ack.status == "archived"')) 'Only exact quarantined or archived ACK'
Check ($d.IndexOf('try DriveContract.verify(data') -lt $d.IndexOf('try DriveReceiptStore.write(receipt)') -and $d.IndexOf('try DriveReceiptStore.write(receipt)') -lt $d.IndexOf('if cleanup { try? clean(&receipt) }')) 'ACK then durable receipt then cleanup'
Check ($d.Contains('try handle.synchronize()') -and $d.Contains('DriveContract.canCleanup(durableReceipt: true') -and $d.Contains('source.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL')) 'Durable receipt and app-owned exact SHA cleanup'
Check ($d.Contains('cleanupEnabled') -and $d.Contains('items[i].cleanupRequested && !items[i].cleaned') -and $h.Contains('deleteConfirmedUploads = true')) 'Opt-out retention and interrupted cleanup recovery'
Check (!$d.Contains('startUpdatingLocation') -and !$d.Contains('URLSessionConfiguration.background') -and !$d.Contains('removeItem(at: root)')) 'No continuous telemetry or recursive cleanup'
'2.1 structural checks only; physical device and live transmission need separate proof.'
