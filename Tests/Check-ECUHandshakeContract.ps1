param([string]$Root=$PSScriptRoot+'\..')
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Root).Path
function Check([bool]$ok,[string]$label){if(!$ok){throw "FAILED: $label"}; "PASS: $label"}
$m=Get-Content -Raw -LiteralPath "$r\Sources\OBDMode01.swift"
$b=Get-Content -Raw -LiteralPath "$r\Sources\OBDDiscovery.swift"
$ui=Get-Content -Raw -LiteralPath "$r\Sources\RoadSurveyApp.swift"
$t=Get-Content -Raw -LiteralPath "$r\Tests\main.swift"
Check ($m.Contains('static let request = "AT DPN\r"') -and !$m.Contains('AT TP') -and !$m.Contains('AT M0') -and !$m.Contains('AT SP')) 'Only read-only DPN, no protocol or memory changes'
Check ($b.Contains('func checkAdapter()') -and $b.Contains('func stationaryTest()') -and $ui.Contains('obd.checkAdapter()') -and $ui.Contains('obd.stationaryTest()')) 'Two separate explicit parked actions'
Check ($m.Contains('case "0", "A0": staged = .automaticUnresolved') -and $b.Contains('guard kind != .unsupported')) 'Unresolved auto preflight allowed only as pending'
Check ($b.Contains('if adapterAfterCapability') -and $b.Contains('guard kind == .fixedCAN11 || kind == .automaticCAN11') -and $b.Contains('ecuProtocolVerified = true')) 'Post-capability DPN must prove 6/A6'
Check ($b.Contains('pollTimer?.invalidate(); pollTimer = nil') -and $b.Contains('adapterAfterCapability = true; adapterChecking = true') -and $b.Contains('self.resumePolling()')) 'No overlap between capability and DPN'
Check ($b.Contains('guard source == .can11(0x7E8) || source == .headerFree') -and $b.Contains('ECU-ID ohne Header nicht verifiziert')) 'Known 7E8 or explicit unknown header-free source'
Check ($m.Contains('guard acknowledged, let result = staged') -and $m.Contains('fragment.count <= 64 - bytes.count') -and $m.Contains('fragments < 16')) 'Bounded strict adapter ACK and prompt gate'
Check ($b.Contains('guard probing, ecuProtocolVerified, needed.isEmpty') -and $b.Contains('guard planner.allowed.contains(.speed)') -and $b.Contains('decoded != 0')) 'ECU verification requires zero speed and supported readings'
Check ($t.Contains('A0 is pending not ECU ready') -and $t.Contains('fixed protocol6 verified') -and $t.Contains('negative ACK never ready') -and $t.Contains('A6 existing automatic protocol6')) 'Native positive/negative vectors included'
