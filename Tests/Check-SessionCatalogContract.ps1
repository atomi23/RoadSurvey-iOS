param([string]$Root=$PSScriptRoot+'\..')
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Root).Path
function Check([bool]$ok,[string]$label){if(!$ok){throw "FAILED: $label"}; "PASS: $label"}
$catalog=[IO.File]::ReadAllText("$r\Sources\SessionCatalog.swift")
$ui=[IO.File]::ReadAllText("$r\Sources\RoadSurveyApp.swift")
$rec=[IO.File]::ReadAllText("$r\Sources\RoadRecorder.swift")
$tests=[IO.File]::ReadAllText("$r\Tests\main.swift")
$proj=[IO.File]::ReadAllText("$r\RoadSurvey.xcodeproj\project.pbxproj")
$build=[IO.File]::ReadAllText("$r\build-ios.sh")
Check ($catalog.Contains('calendar.startOfDay(for: $0.date)') -and $catalog.Contains('groups.keys.sorted(by: >)') -and $catalog.Contains('a.date > b.date')) 'Local-calendar day and deterministic descending date sort'
Check ($catalog.Contains('formatter.timeZone = TimeZone(secondsFromGMT: 0)') -and $catalog.Contains('formatter.isLenient = false')) 'UTC filename and strict date parse'
Check ($ui.Contains('ForEach(savedDays)') -and $ui.Contains('savedTripRow(trip)') -and $ui.Contains('onChange(of: recorder.sessions)')) 'Cached per-day UI refresh follows saved list'
Check ($ui.Contains('pendingDeletion = url') -and $ui.Contains('presenting: pendingDeletion') -and $ui.Contains('confirmDelete(url)') -and $ui.Contains('pendingDeletion == url')) 'Selected URL remains exact through confirmation'
Check ($ui.Contains('sharing: Bool { zipBusy || share != nil || splitDirectory != nil || zipDirectory != nil || driveUploading || driveUploadConfirm }') -and $rec.Contains('writer == nil, !sharing')) 'Recording and sharing lock'
Check ($catalog.Contains('known.contains(selection)') -and $catalog.Contains('target.deletingLastPathComponent().path == root.path') -and $catalog.Contains('startDate(target.lastPathComponent) != nil')) 'Explicit known generated-name direct child only'
Check ($catalog.Contains('values.isSymbolicLink == false') -and $catalog.Contains('try regularFile(target)')) 'Reject symlink source and directory'
Check ($catalog.Contains('archiveName = target.deletingPathExtension().lastPathComponent + ".zip"') -and $catalog.Contains('UUID(uuidString:') -and $catalog.Contains('try fm.removeItem(at: archive)') -and !$catalog.Contains('removeItem(at: directory)')) 'Only exact derived file; never recursive directory deletion'
Check ($catalog.IndexOf('try fm.removeItem(at: archive)') -lt $catalog.IndexOf('try fm.removeItem(at: target)')) 'Derived cleanup before original deletion'
Check ($proj.Contains('path = SessionCatalog.swift') -and $proj.Contains('A00000000000000000000038,A00000000000000000000039,A0000000000000000000003A,A0000000000000000000003B,A0000000000000000000003D); runOnlyForDeploymentPostprocessing') -and $build.Contains('Sources/SessionCatalog.swift Sources/PhotoSubmission.swift Tests/main.swift')) 'Native build and test inclusion'
Check ($tests.Contains('local midnight grouping') -and $tests.Contains('busy retains source and ZIP') -and $tests.Contains('other recordings and ZIP retained') -and $tests.Contains('symlink selection blocked')) 'Synthetic positive/negative native fixtures present'
'Catalog structural contract only; native device verification pending.'
