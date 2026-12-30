[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$InputPath,
    [string]$OutputPath
)

$ErrorActionPreference = "Stop"

$inputFile = [System.IO.Path]::GetFullPath($InputPath)
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = [System.IO.Path]::ChangeExtension($inputFile, ".csv")
}
$outputFile = [System.IO.Path]::GetFullPath($OutputPath)
if (Test-Path -LiteralPath $outputFile) {
    throw "Output already exists. Choose a new OutputPath."
}

$export = Get-Content -LiteralPath $inputFile -Raw -Encoding UTF8 | ConvertFrom-Json
if ($null -eq $export -or $export.collectionId -ne "donationApplications" -or
    $null -eq $export.documents -or $export.documents -isnot [array]) {
    throw "Input is not a donationApplications export."
}

function Protect-SpreadsheetValue($value) {
    $text = [string]$value
    if ($text -match '^[\s]*[=+\-@]' -or $text -match '^[\t\r\n]') {
        return "'$text"
    }
    return $text
}

$columns = [ordered]@{
    documentId = ""
    recordName = ""
    createdAt = ""
    personOrCorp = ""
    name = ""
    ssn = ""
    phone = ""
    area = ""
    familyTotalRequest = ""
    familyMembers = ""
    agree = ""
    createTime = ""
    updateTime = ""
}
$rows = @(
    foreach ($document in $export.documents) {
        $fields = $document.fields
        $submission = $fields.submission.mapValue.fields
        if ($null -eq $fields -or $null -eq $submission -or
            [string]::IsNullOrWhiteSpace($document.name)) {
            throw "A document is missing its name or submission fields."
        }
        foreach ($fieldName in @("personOrCorp", "name", "ssn", "phone", "area", "familyTotalRequest")) {
            if ($null -eq $submission.$fieldName.stringValue) {
                throw "A submission is missing the string field '$fieldName'."
            }
        }
        if ($null -eq $submission.agree.booleanValue -or $null -eq $submission.familyMembers.arrayValue) {
            throw "A submission is missing its consent or family members."
        }
        $members = @(
            foreach ($member in $submission.familyMembers.arrayValue.values) {
                if ($null -eq $member.mapValue.fields.name.stringValue -or
                    $null -eq $member.mapValue.fields.percentage.stringValue) {
                    throw "A family member is missing a name or percentage."
                }
                [ordered]@{
                    name = $member.mapValue.fields.name.stringValue
                    percentage = $member.mapValue.fields.percentage.stringValue
                }
            }
        )
        [pscustomobject][ordered]@{
            documentId = Protect-SpreadsheetValue ($document.name -replace '^.*/', '')
            recordName = Protect-SpreadsheetValue $fields.recordName.stringValue
            createdAt = Protect-SpreadsheetValue $fields.createdAt.timestampValue
            personOrCorp = Protect-SpreadsheetValue $submission.personOrCorp.stringValue
            name = Protect-SpreadsheetValue $submission.name.stringValue
            ssn = Protect-SpreadsheetValue $submission.ssn.stringValue
            phone = Protect-SpreadsheetValue $submission.phone.stringValue
            area = Protect-SpreadsheetValue $submission.area.stringValue
            familyTotalRequest = Protect-SpreadsheetValue $submission.familyTotalRequest.stringValue
            familyMembers = ConvertTo-Json -InputObject $members -Depth 10 -Compress
            agree = $submission.agree.booleanValue
            createTime = Protect-SpreadsheetValue $document.createTime
            updateTime = Protect-SpreadsheetValue $document.updateTime
        }
    }
)

$csv = if ($rows.Count -eq 0) {
    @([pscustomobject]$columns | ConvertTo-Csv -NoTypeInformation)[0]
} else {
    $rows | ConvertTo-Csv -NoTypeInformation
}
$directory = [System.IO.Path]::GetDirectoryName($outputFile)
$null = [System.IO.Directory]::CreateDirectory($directory)
$temporaryFile = Join-Path $directory ([System.IO.Path]::GetRandomFileName())
try {
    [System.IO.File]::WriteAllLines($temporaryFile, [string[]]$csv, (New-Object System.Text.UTF8Encoding($true)))
    [System.IO.File]::Move($temporaryFile, $outputFile)
} finally {
    if (Test-Path -LiteralPath $temporaryFile) {
        Remove-Item -LiteralPath $temporaryFile
    }
}

Write-Output ("Converted {0} documents to {1}" -f $rows.Count, $outputFile)
