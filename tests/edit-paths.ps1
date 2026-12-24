#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-edit-paths.md
# 以合成目錄項目核對 Windows 檔案屬性，不讀取任何雲端目錄。
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../scripts/check-edit-paths.ps1')

# 核對一個同名一般檔案的屬性及拒絕原因。
function Test-EntryStatus([uint32]$Flags, [uint32]$Tag, [string]$Expected) {
    $entry = [pscustomobject]@{ flags = $Flags; tag = $Tag; name = 'A.txt' }
    $result = Get-EditEntryStatus $entry $entry.name $false
    if ($result -cne $Expected) {
        [Console]::WriteLine("失敗 $Flags $Tag 預期 $Expected，實際 $result")
        return $false
    }
    [Console]::WriteLine("通過 $Flags $Tag $Expected")
    return $true
}

$checks = @(
    Test-EntryStatus 0x400 0x9000001Au ok
    Test-EntryStatus 0x400 0xA0000003u link
    Test-EntryStatus 0x1000 0 offline
    Test-EntryStatus 0x40000 0 offline
    Test-EntryStatus 0x400000 0 offline
)
if ($checks -contains $false) { exit 1 }
