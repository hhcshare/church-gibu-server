$ErrorActionPreference = "Stop"
$converter = Join-Path $PSScriptRoot "Convert-DonationApplicationsToCsv.ps1"
$directory = Join-Path ([System.IO.Path]::GetTempPath()) ([System.IO.Path]::GetRandomFileName())
$inputFile = Join-Path $directory "input.json"
$outputFile = Join-Path $directory "input.csv"
$emptyFile = Join-Path $directory "empty.json"
$emptyCsv = Join-Path $directory "empty.csv"
$invalidFile = Join-Path $directory "invalid.json"
$exportFile = Join-Path $directory "export.json"
$exportCsv = Join-Path $directory "export.csv"
$batchFile = Join-Path $directory "Export-DonationApplications.bat"
$batchExporter = Join-Path $directory "Export-DonationApplications.ps1"
$fakeGcloud = Join-Path $directory "fake-gcloud.cmd"

function Assert($condition, $message) {
    if (-not $condition) { throw $message }
}

$null = New-Item -ItemType Directory -Path $directory
try {
    $json = @'
{
  "collectionId": "donationApplications",
  "documents": [{
    "name": "projects/test/databases/(default)/documents/donationApplications/doc1",
    "createTime": "2026-01-01T00:00:00Z",
    "updateTime": "2026-01-01T00:00:01Z",
    "fields": {
      "recordName": {"stringValue": "record"},
      "createdAt": {"timestampValue": "2026-01-01T00:00:00Z"},
      "submission": {"mapValue": {"fields": {
        "personOrCorp": {"stringValue": "person"},
        "name": {"stringValue": "=formula"},
        "ssn": {"stringValue": "0123456789012"},
        "phone": {"stringValue": "01012345678"},
        "area": {"stringValue": "A, \"B\"\nC"},
        "familyTotalRequest": {"stringValue": "yes"},
        "agree": {"booleanValue": true},
        "familyMembers": {"arrayValue": {"values": [
          {"mapValue": {"fields": {"name": {"stringValue": "\uD14C\uC2A4\uD2B8"}, "percentage": {"stringValue": "25.5"}}}}
        ]}}
      }}}
    }
  }]
}
'@
    $export = $json | ConvertFrom-Json
    $second = ($json | ConvertFrom-Json).documents[0]
    $second.name = "projects/test/databases/(default)/documents/donationApplications/doc2"
    $second.fields.submission.mapValue.fields.familyMembers.arrayValue = [pscustomobject]@{}
    $export.documents = @($export.documents[0], $second)
    [System.IO.File]::WriteAllText($inputFile, ($export | ConvertTo-Json -Depth 100))
    & $converter -InputPath $inputFile
    $bytes = [System.IO.File]::ReadAllBytes($outputFile)
    Assert ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) "CSV must use UTF-8 BOM."
    $rows = @(Import-Csv -LiteralPath $outputFile -Encoding UTF8)
    Assert ($rows.Count -eq 2 -and $rows[0].documentId -eq "doc1" -and $rows[1].documentId -eq "doc2") "Document IDs or row count are incorrect."
    Assert ($rows[0].name -eq "'=formula") "Formula protection is missing."
    Assert ($rows[0].ssn -eq "0123456789012" -and $rows[0].phone -eq "01012345678") "Numeric text changed."
    Assert ($rows[0].area -eq "A, `"B`"`nC") "CSV quoting changed the input."
    $members = @($rows[0].familyMembers | ConvertFrom-Json)
    $koreanName = -join @([char]0xD14C, [char]0xC2A4, [char]0xD2B8)
    Assert ($members.Count -eq 1 -and $members[0].name -eq $koreanName -and $members[0].percentage -eq "25.5") "Family members changed."
    Assert ($rows[1].familyMembers -eq "[]") "Empty family members must remain an empty array."

    $failed = $false
    try { & $converter -InputPath $inputFile } catch { $failed = $true }
    Assert $failed "Existing CSV must not be overwritten."

    [System.IO.File]::WriteAllText($emptyFile, '{"collectionId":"donationApplications","documents":[]}')
    & $converter -InputPath $emptyFile
    Assert (@(Get-Content -LiteralPath $emptyCsv -Encoding UTF8).Count -eq 1) "Empty exports must contain a header."

    [System.IO.File]::WriteAllText($invalidFile, '{"collectionId":"donationApplications","documents":[{"name":"doc","fields":{"submission":{"mapValue":{"fields":{}}}}}]}')
    $failed = $false
    try { & $converter -InputPath $invalidFile } catch { $failed = $true }
    Assert ($failed -and -not (Test-Path -LiteralPath (Join-Path $directory "invalid.csv"))) "Invalid exports must fail without a CSV."

    function Test-Gcloud { $global:LASTEXITCODE = 0; "test-token" }
    function Invoke-RestMethod {
        param($Method, $Uri, $Headers, $TimeoutSec)
        [pscustomobject]@{ documents = $export.documents; nextPageToken = "" }
    }
    & (Join-Path $PSScriptRoot "Export-DonationApplications.ps1") -GcloudPath "Test-Gcloud" -OutputPath $exportFile
    Assert ((Test-Path -LiteralPath $exportFile) -and @(Import-Csv -LiteralPath $exportCsv -Encoding UTF8).Count -eq 2) "Export must create both JSON and CSV."
    Remove-Item -LiteralPath $exportFile
    $failed = $false
    try { & (Join-Path $PSScriptRoot "Export-DonationApplications.ps1") -GcloudPath "Test-Gcloud" -OutputPath $exportFile } catch { $failed = $true }
    Assert ($failed -and -not (Test-Path -LiteralPath $exportFile)) "An existing CSV must prevent export."

    Copy-Item -LiteralPath (Join-Path $PSScriptRoot "Export-DonationApplications.bat") -Destination $batchFile
    [System.IO.File]::WriteAllText($batchExporter, 'param([string]$OutputPath) if ($OutputPath -ne "with spaces") { throw "test failure" }')
    $batchOutput = & $env:ComSpec /d /c ('call "' + $batchFile + '" -OutputPath "with spaces" < NUL 2>&1')
    Assert ($LASTEXITCODE -eq 0 -and ($batchOutput -join "`n") -match "Export and CSV conversion completed") "Batch must forward arguments and report success."
    $batchOutput = & $env:ComSpec /d /c ('call "' + $batchFile + '" -OutputPath fail < NUL 2>&1')
    Assert ($LASTEXITCODE -ne 0 -and ($batchOutput -join "`n") -match "Export or CSV conversion failed") "Batch must report failures."

    Copy-Item -LiteralPath (Join-Path $PSScriptRoot "Export-DonationApplications.ps1") -Destination $batchExporter -Force
    [System.IO.File]::WriteAllText($fakeGcloud, "@exit /b 1`r`n")
    $batchOutput = & $env:ComSpec /d /c ('call "' + $batchFile + '" -GcloudPath "' + $fakeGcloud + '" < NUL 2>&1')
    Assert ($LASTEXITCODE -ne 0 -and ($batchOutput -join "`n") -match "Google Cloud authentication failed") "Default output path must work when launched from the batch file."
    Write-Output "CSV conversion tests passed."
} finally {
    foreach ($file in @($inputFile, $outputFile, $emptyFile, $emptyCsv, $invalidFile, $exportFile, $exportCsv, $batchFile, $batchExporter, $fakeGcloud)) {
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    }
    Remove-Item -LiteralPath $directory
}
