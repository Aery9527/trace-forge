#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-completion.md

# 在新的量測目錄內匯出指定版本。未指定時沿用已核對的儲存庫。
function Get-BenchmarkProduct([string]$Repository, [string]$Folder, [string]$Revision) {
    if (!$Revision) { return $Repository }
    if ($Revision -notmatch '^[a-fA-F0-9]{40}$') { throw '請提供完整提交識別碼' }
    $type = git -C $Repository cat-file -t $Revision
    if ($LASTEXITCODE -or $type -ne 'commit') { throw '指定的版本不是本機提交' }
    $dest = Join-Path $Folder 'product'
    $archive = Join-Path $Folder 'product.zip'
    [void][IO.Directory]::CreateDirectory($Folder)
    git -C $Repository archive --format=zip --output=$archive $Revision -- `
        scripts/start.ps1 scripts/bootstrap.el scripts/check-go-workspace.ps1 scripts/workspace-paths.ps1 `
        native/traceforge-shift.el 'lisp/traceforge-*.el' scripts/check-python-workspace.ps1
    if ($LASTEXITCODE) { throw '無法匯出指定版本。請檢查 Git 錯誤，僅支援 229ba75 起具備相容啟動結構的提交。' }
    [IO.Compression.ZipFile]::ExtractToDirectory($archive, $dest)
    return $dest
}
