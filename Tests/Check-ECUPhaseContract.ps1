param([string]$Root=$PSScriptRoot+'\..')
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Root).Path
function Check([bool]$ok,[string]$label){if(!$ok){throw "FAILED: $label"}; "PASS: $label"}
$m=[IO.File]::ReadAllText("$r\Sources\OBDMode01.swift")
$b=[IO.File]::ReadAllText("$r\Sources\OBDDiscovery.swift")
$ui=[IO.File]::ReadAllText("$r\Sources\RoadSurveyApp.swift")
$t=[IO.File]::ReadAllText("$r\Tests\main.swift")
Check ($b.Contains('ecuTrace.end(code: code, link: linkEnd)') -and $b.Contains('linkEnd = .transportDisconnect') -and $b.Contains('linkEnd = .applicationDisconnect')) 'Disconnect origin recorded before transport teardown'
Check ($b.Contains('ecuTrace.end(code: "adapter_ready_guard", link: .noConnection)') -and $b.Contains('ecuTrace.beginECU()')) 'Previously silent explicit ECU tap rejection visible'
Check ($b.Contains('ecuTrace.mark(.protocolRecheck)') -and $b.Contains('ecuTrace.mark(.stationaryReadings)') -and $b.Contains('ecuTrace.mark(.verified)') -and $b.Contains('ecuTrace.mark(.survey)')) 'Distinct actual phase transitions'
Check ($m.Contains('safeCodes.contains(code) ? code : "other"') -and $m.Contains('if failure != nil { return }') -and $ui.Contains('obd.ecuTrace.summary')) 'Sanitized first terminal reason retained across rescans and visibly shown'
Check ($m.Contains('now - time <= 0.5') -and $m.Contains('fragments < 4') -and $m.Contains('fragment.count <= 64 - bytes') -and $b.Contains('planner.pendingPID == nil')) 'Whitespace-only idle framing acceptance tightly bounded'
Check ($m.Contains('if staged != nil') -and $m.Contains('fragment.allSatisfy({ [UInt8(9),10,13,32].contains($0) })') -and $m.Contains('guard acknowledged, let result = staged')) 'DPN post-prompt fragments remain ACK gated'
Check (@([regex]::Matches($b,'central\.connect\(')).Count -eq 1 -and $b.Contains('guard !surveyActive, selected == nil') -and @([regex]::Matches($b,'writeValue\(')).Count -eq 3) 'No additional connection; three typed write paths with experimental display'
Check ($t.Contains('reconnect retains last ECU failure') -and $t.Contains('actual transport disconnect distinguished') -and $t.Contains('second prompt not ignored') -and $t.Contains('non-whitespace after staged prompt still rejected')) 'Synthetic regression vectors present'
'ECU phase source contract only; real vehicle and native build unverified.'
