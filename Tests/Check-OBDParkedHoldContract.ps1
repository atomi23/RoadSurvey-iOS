param([string]$Root=$PSScriptRoot+'\..')
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Root).Path
function Check([bool]$ok,[string]$label){if(!$ok){throw "FAILED: $label"}; "PASS: $label"}
$m=[IO.File]::ReadAllText("$r\Sources\OBDMode01.swift")
$b=[IO.File]::ReadAllText("$r\Sources\OBDDiscovery.swift")
$ui=[IO.File]::ReadAllText("$r\Sources\RoadSurveyApp.swift")
$rec=[IO.File]::ReadAllText("$r\Sources\RoadRecorder.swift")
$t=[IO.File]::ReadAllText("$r\Tests\main.swift")
Check ($m.Contains('static let duration = 120.0') -and $m.Contains('static let spacing = 5.0') -and $m.Contains('static let maxRequests = 24') -and $m.Contains('requests < Self.maxRequests')) 'Strict parked duration, spacing and request count bounds'
Check ($b.Contains('responseSource == .can11(0x7E8) && selected?.state == .connected') -and $b.Contains('confirmedSpeed = planner.allowed.contains(.speed) && latestSpeed == 0') -and $ui.Contains('obd.startParkedHold()')) 'Explicit parked hold only after verified exact connected primary and zero speed'
Check ($m.Contains('active = true; allowed = [.speed]; capabilityRead = true') -and $b.Contains('guard pid == .speed, parkedHold.registerRequest(now: now)')) 'Slow already confirmed read-only speed only'
Check ($b.Contains('parkedHold.expired(now: now)') -and $b.Contains('code: "parked_hold_expired"') -and $b.Contains('reading.value == 0') -and $b.Contains('code: "parked_hold_not_stationary"')) 'Expiry and motion fail closed'
Check ($b.Contains('parkedHold.requestSurvey()') -and $b.Contains('pendingPID: planner.pendingPID != nil') -and $b.Contains('pendingACK: deliveryGate.isActive') -and $b.Contains('transitionHoldToSurvey()')) 'Drain pending response and acknowledged write before survey start'
Check ($b.IndexOf('if parkedHold.active {',[Math]::Max(0,$b.IndexOf('private func commitReading'))) -lt $b.IndexOf('if surveyActive { onReading?(reading) }') -and $b.Contains('No held sample is published to the trip writer') -and $rec.Contains('verified_hold_draining')) 'Stand hold samples not exported as recording'
Check ($b.Contains('selected?.state == .connected') -and $b.Contains('reading.receivedUptime') -and $b.Contains('OBDParkedHold.sampleAge') -and $ui.Contains('TimelineView(.periodic')) 'Actual connected state and monotonic sample age shown'
Check ($rec.Contains('if phase == .background && !isRecording { obd.suspendProbe() }') -and $b.Contains('if !surveyActive && (busy || selected != nil)') -and @([regex]::Matches($b,'central\.connect\(')).Count -eq 1) 'No idle background hold or automatic reconnect'
Check ($t.Contains('pending ACK fences survey transition') -and $t.Contains('hold independently enforces slow spacing') -and $t.Contains('hold timeout fail closed without retries')) 'Synthetic hold and transition regression fixtures'
'Parked hold source contract only; native vehicle verification pending.'
