param([string]$Root=$PSScriptRoot+'\..')
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Root).Path
function Check([bool]$ok,[string]$label){if(!$ok){throw "FAILED: $label"}; "PASS: $label"}
$m=[IO.File]::ReadAllText("$r\Sources\OBDMode01.swift")
$b=[IO.File]::ReadAllText("$r\Sources\OBDDiscovery.swift")
$ui=[IO.File]::ReadAllText("$r\Sources\RoadSurveyApp.swift")
$t=[IO.File]::ReadAllText("$r\Tests\main.swift")
Check ($m.Contains('policy: ELMResponsePolicy = .singleResponder') -and $m.Contains('selected: ELMResponsePolicy = .singleResponder') -and $m.Contains('acceptedSource != replySource')) 'Public generic default remains strict'
Check ($m.Contains('guard parked, active == nil') -and $b.Contains('guard !surveyActive, !busy, !probing, !stationaryPassed') -and $b.Contains('targetSelection.lock(parked: true)') -and $b.Contains('targetSelection.release()')) 'Explicit parked target lock through active request or survey'
Check ($ui.Contains('ECU-Leseziel') -and $ui.Contains('ELMResponsePolicy.allCases') -and $ui.Contains('obd.setReadTarget($0)') -and $ui.Contains('.disabled(obd.busy || obd.stationaryPassed)')) 'Visible manual vehicle target before ECU check'
Check ($m.Contains('case .can11(let id):') -and $m.Contains('validCANReplies[0x7E8]') -and $m.Contains('accepted = primary; acceptedSource = .can11(0x7E8)')) 'Explicit primary required; no unidentified headerless fallback'
Check ($m.Contains('if let prior = validCANReplies[id], prior != payload') -and $m.Contains('validCANReplies[id] = payload') -and $m.Contains('validCANReplies.count > 1')) 'Per-source duplicate coherence and sanitized multi shape'
Check ($m.IndexOf('payload[0] == 0x41, payload[1] == expected.rawValue') -lt $m.IndexOf('if policy == .verifiedPriusECM') -and $m.Contains('payload.count == expected.dataBytes + 2') -and $m.Contains('if payload.first == 0x7F')) 'Every responder must pass original exact payload and negative-response guards before selection'
Check ($m.Contains('requiredSource == nil || requiredSource == acceptedSource') -and $b.Contains('policy: policy, requiredSource: responseSource') -and $b.Contains('prior != source')) 'Source continuity retained from capability to all later speed and RPM'
Check (@([regex]::Matches($b,'writeValue\(')).Count -eq 3 -and @([regex]::Matches($b,'central\.connect\(')).Count -eq 1 -and $m.Contains('static let request = "AT DPN\r"')) 'No additional connection; three typed write paths including experimental gated display'
Check ($t.Contains('conflicting secondary duplicate fails closed') -and $t.Contains('other-only responders never replace primary') -and $t.Contains('explicit Prius mode requires CAN header even on first request') -and $t.Contains('three fragmented two-responder capture with coherent primary selected')) 'Synthetic multi responder positive and negative vectors'
Check ($m.Contains('headeredMultiResponder') -and $m.Contains('headerFreeConflict') -and $m.Contains('mixedFraming') -and $m.Contains('primaryHeaderRequired') -and $m.Contains('validatedCANCount.map { min(8, max(0, $0)) }')) 'Fixed framing diagnoses and bounded addressed responder counts without identities or values'
'ECM selection source contract only; real vehicle and native build unverified.'
