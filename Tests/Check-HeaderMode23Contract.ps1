param([string]$Root=$PSScriptRoot+'\..')
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Root).Path
function Check([bool]$ok,[string]$label){if(!$ok){throw "FAILED: $label"}; "PASS: $label"}
$m=[IO.File]::ReadAllText("$r\Sources\OBDMode01.swift")
$b=[IO.File]::ReadAllText("$r\Sources\OBDDiscovery.swift")
$ui=[IO.File]::ReadAllText("$r\Sources\RoadSurveyApp.swift")
$rec=[IO.File]::ReadAllText("$r\Sources\RoadRecorder.swift")
Check ($m.Contains('case baseline = "0100\r"') -and $m.Contains('case enable = "AT H1\r"') -and $m.Contains('case restore = "AT H0\r"') -and @([regex]::Matches($b,'writeValue\(')).Count -eq 3) 'Three exact typed experiment commands; three transport paths total'
Check ($b.Contains('guard !surveyActive, profileReady, adapterReady, !headerGate.active') -and $b.Contains('activeReadTarget == .verifiedPriusECM') -and $b.Contains('["vlinker fd-ios", "vlinker fd+"].contains(selectedAdapterName ?? "")') -and $b.Contains('reportedCAN11 = kind == .fixedCAN11 || kind == .automaticCAN11')) 'Exact selected profile and protocol, no driving setting changes'
Check ($ui.Contains('confirmationDialog("Fahrzeug steht sicher? Nur eigener vLinker FD+."') -and $ui.Contains('obd.startExperimentalHeaderMode()') -and $ui.Contains('obd.restoreHeaderMode()')) 'Two separate user stand confirmations'
Check ($m.Contains('guard replies.count > 1') -and $m.Contains('guard lines == ["OK"]') -and $m.Contains('guard acknowledged, staged, let command = request') -and $b.Contains('headerBaselineProven = true')) 'Pure header-free conflict, exact prompt and successful ACK, no bitmap returned'
Check ($b.Contains('guard !headerEnabled || source == .can11(0x7E8)') -and $m.Contains('accepted = primary; acceptedSource = .can11(0x7E8)')) 'Primary 7E8 and existing source continuity strict'
Check ($b.Contains('headerChangePossible = true') -and $b.Contains('Header-Anzeige nach Abbruch/Trennung unbekannt') -and $b.Contains('headerBaselineProven, headerEnabled, headerChangePossible') -and $b.Contains('headerChangePossible = false')) 'Restore only original header-free proof, unknown on disconnect'
Check ($b.Contains('!surveyActive && !busy && !probing && !parkedHold.active') -and $b.Contains('latestSpeed == 0') -and $b.Contains('headerRestorePending') -and $b.Contains('No traffic after recording')) 'H0 separate parked only with fresh zero speed; no traffic after recording'
Check ($rec.Contains('let obdStatus = obd.beginSurvey()') -and $rec.Contains('location.startUpdatingLocation()') -and $rec.Contains('obd.endSurvey()')) 'GPS/motion recorder remains independent'
'Header experiment source contract only; actual FD+ firmware and native Swift build remain unverified.'
