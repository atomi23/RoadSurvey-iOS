param([string]$Root=$PSScriptRoot+'\..')
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Root).Path
function Check([bool]$ok,[string]$label){if(!$ok){throw "FAILED: $label"}; "PASS: $label"}
$plist=[xml](Get-Content -Raw -LiteralPath "$r\Info.plist")
Check ($plist.plist.dict.key -contains 'NSBluetoothAlwaysUsageDescription') 'Bluetooth permission text'
Check ($plist.plist.dict.array.string -contains 'bluetooth-central') 'BLE central mode'
Check ($plist.plist.dict.array.string -contains 'location') 'Existing background GPS retained'
$ble=Get-Content -Raw -LiteralPath "$r\Sources\OBDDiscovery.swift"
$ui=Get-Content -Raw -LiteralPath "$r\Sources\RoadSurveyApp.swift"
$rec=Get-Content -Raw -LiteralPath "$r\Sources\RoadRecorder.swift"
$math=Get-Content -Raw -LiteralPath "$r\Sources\OBDMode01.swift"
Check ($ble.Contains('func scan()') -and $ble.Contains('CBCentralManager(delegate: self, queue: .main)')) 'Explicit opt in creates central only at scan'
Check ($ble.Contains('func select(') -and $ble.Contains('discoverServices(nil)') -and $ble.Contains('discoverCharacteristics(nil')) 'User selected discovery only'
Check (!$ble.Contains('writeValue(') -and !$ble.Contains('setNotifyValue(') -and !$ble.Contains('readValue(')) 'No unverified characteristic access'
Check ($ble.Contains('cancelPeripheralConnection') -and $ble.Contains('profile_unverified') -and $ble.Contains('DispatchWorkItem')) 'Timeout and unverified profile HOLD'
Check ($ui.Contains('OBDDiscoveryView') -and $ui.Contains('recorder.isRecording')) 'BLE control UI gated during trip'
Check ($rec.Contains('obd_status') -and $rec.Contains('obd.endSurvey()')) 'Real diagnostic metadata and stop'
Check ($math.Contains('verifiedTransport') -and $math.Contains('case supported = 0x00')) 'Read-only capability planner requires verified transport'
Check ($math.Contains('timeout') -and $math.Contains('minimumSpacing')) 'Bounded single request state machine'
Check ($ui.Contains('Teilen in Teilen') -and (Test-Path -LiteralPath "$r\Sources\SplitExport.swift")) 'Lossless local access by small part'
'OBD structural contract checks, not native/device integration'