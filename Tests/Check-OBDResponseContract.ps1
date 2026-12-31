param([string]$Root=$PSScriptRoot+'\..')
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Root).Path
function Check([bool]$ok,[string]$label){if(!$ok){throw "FAILED: $label"}; "PASS: $label"}
$m=Get-Content -Raw -LiteralPath "$r\Sources\OBDMode01.swift"
$b=Get-Content -Raw -LiteralPath "$r\Sources\OBDDiscovery.swift"
$ui=Get-Content -Raw -LiteralPath "$r\Sources\RoadSurveyApp.swift"
$rec=Get-Content -Raw -LiteralPath "$r\Sources\RoadRecorder.swift"
$t=Get-Content -Raw -LiteralPath "$r\Tests\main.swift"
$plist=Get-Content -Raw -LiteralPath "$r\Info.plist"
Check ($plist.Contains('<string>2.0.0</string>') -and $plist.Contains('<key>CFBundleVersion</key><string>11</string>')) 'v2.0 build11 candidate'
Check ($m.Contains('(0x7E8...0x7EF).contains(id)') -and $m.Contains('(1...7).contains(length)') -and $m.Contains('dlc == nil || dlc == frame.count') -and $m.Contains('fill.allSatisfy { $0 == 0 }')) 'Only documented standard CAN11 single frame with exact PCI/DLC/zero padding'
Check ($m.Contains('payload.count == expected.dataBytes + 2') -and $m.Contains('payload[0] == 0x41') -and $m.Contains('payload[1] == expected.rawValue')) 'Only exact requested Mode01 payload'
Check ($m.Contains('acceptedSource != replySource') -and $b.Contains('prior != source') -and $b.Contains('response_source_changed')) 'Mixed/moving responders held'
Check ($m.Contains('static let maxBytes = 512') -and $m.Contains('static let maxFragments = 64') -and $m.Contains('fragmentCount: min(Self.maxFragments + 1, fragments)')) 'Bounded bytes/fragments'
$diag=[regex]::Match($m,'(?s)struct ELMReplyDiagnostic: Equatable \{(.*?)\r?\n\}').Groups[1].Value
Check ($diag.Contains('let byteCount: Int') -and $diag.Contains('let fragmentCount: Int') -and $diag.Contains('let lineCount: Int') -and $diag.Contains('let prompt: Bool') -and $diag.Contains('let shape: ELMReplyShape') -and !$diag.Contains('let raw') -and !$diag.Contains('payload') -and !$diag.Contains('let source') -and !$diag.Contains('[UInt8]')) 'Only bounded shape/count diagnostics, no raw bytes/ECU'
Check ($b.Contains('diagnosticSummary = parser.lastDiagnostic?.summary') -and $ui.Contains('Diagnose (ohne Nutzdaten)') -and $rec.Contains('let priorOBDDiagnostic = obd.diagnosticSummary') -and !$rec.Contains('parser.lastDiagnostic')) 'Stationary diagnostic UI and existing status note only'
Check (@([regex]::Matches($b,'writeValue\(')).Count -eq 3) 'One Mode01, one DPN, one explicitly gated header experiment path'
Check ($b.Contains('selected.writeValue(Data(pid.request.utf8), for: tx, type: .withResponse)') -and $m.Contains('String(format: "01%02X\r"') -and $b.Contains('pid == .supported || pid == .speed || pid == .rpm')) 'Mode01 path unchanged, no proprietary PID'
Check ($t.Contains('documented standard single-frame header') -and $t.Contains('nonzero unknown padding rejected') -and $t.Contains('different responder held even identical payload') -and $t.Contains('diagnostic never exposes arbitrary payload')) 'Native positive/negative vectors included'
'New OBD response source contract checks only; native Swift tests require Mac CI.'
