param([string]$Root=$PSScriptRoot+'\..')
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Root).Path
function Check([bool]$ok,[string]$label){if(!$ok){throw "FAILED: $label"}; "PASS: $label"}
Check (Test-Path -LiteralPath "$r\Sources\ZipExport.swift") 'ZIP export source'
$zip=Get-Content -Raw -LiteralPath "$r\Sources\ZipExport.swift"
$ui=Get-Content -Raw -LiteralPath "$r\Sources\RoadSurveyApp.swift"
$build=Get-Content -Raw -LiteralPath "$r\build-ios.sh"
Check ($zip.Contains('OutputFilter(.compress, using: .zlib') -and $zip.Contains('read(upToCount:')) 'Streaming raw DEFLATE'
Check ($zip.Contains('0x04034b50') -and $zip.Contains('0x02014b50') -and $zip.Contains('0x06054b50') -and $zip.Contains('0x08074b50')) 'Standard ZIP local/central/end/descriptor'
Check ($zip.Contains('CRC32') -and $zip.Contains('SHA256') -and $zip.Contains('manifest.json')) 'CRC and manifest integrity'
Check ($zip.Contains('isRegularFile') -and $zip.Contains('isSymbolicLink') -and $zip.Contains('maxSourceBytes') -and $zip.Contains('maxArchiveBytes')) 'Source and archive admission bounds'
Check ($zip.Contains('FileHandle(forReadingFrom: source)') -and !$zip.Contains('FileHandle(forWritingTo: source)')) 'Original never written'
Check ($zip.Contains('completeUntilFirstUserAuthentication') -and $zip.Contains('isExcludedFromBackup')) 'Temporary exports protected and excluded from backup'
Check ($ui.Contains('ZIP teilen') -and $ui.Contains('ZIP per E-Mail') -and $ui.Contains('zipBusy')) 'Explicit local export UI protected during work'
Check ($ui.Contains('MFMailComposeViewController.canSendMail()') -and $ui.Contains('addAttachmentData') -and $ui.Contains('UIActivityViewController')) 'Native mail compose and share fallback'
Check (!$ui.Contains('setToRecipients(') -and !$ui.Contains('URLSession') -and !$zip.Contains('URLSession')) 'No recipients or transmission code'
Check ($ui.Contains('Teilen in Teilen') -and $ui.Contains('SplitExport.makeParts')) 'Original multipart retained'
Check ($build.Contains('unzip -t') -and $build.Contains('cmp ') -and $build.Contains('zip-contract')) 'Native extraction/byte equality test wired into build'
'ZIP source checks; not native execution'