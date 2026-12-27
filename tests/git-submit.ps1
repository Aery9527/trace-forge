# code-mereology-leaf: lisp/sd-leaf-git-submit.md
# 只由 git-query.ps1 -Submit 載入。所有提交只在本次隔離的儲存庫進行。

$mixCases = 'mix-new','mix-edit','mix-block','mix-rename','mix-deny','mix-empty','mix-panel'
$submitCases = 'success','first','reject','lock','merge','again','pre','post','fake','panel','panel-pre'
$submitCases += $mixCases

$addCases = 'add-panel','add-first','add-many','add-lock','add-merge','add-stale','add-dir','add-link','add-partial','add-filter','add-rename'

function New-AddFixtures {
    foreach ($case in $addCases) {
        $repo = New-QueryRepo $case
        if ($case -ne 'add-first') {
            if ($case -eq 'add-rename') {
                [IO.File]::WriteAllText("$repo/old",'want')
                $null = Invoke-QueryGit @('add','old')
            }
            [IO.File]::WriteAllText("$repo/keep",'initial')
            $null = Invoke-QueryGit @('add','keep')
            $null = Invoke-QueryGit @('commit','-qm','initial')
            $oids[$case] = Invoke-QueryGit @('rev-parse','HEAD')
            [IO.File]::WriteAllText("$repo/keep",'staged')
            $null = Invoke-QueryGit @('add','keep')
            [IO.File]::WriteAllText("$repo/keep",'working')
        }
        foreach ($entry in 'want','other','--檔 [1]😀','--檔 1😀') { [IO.File]::WriteAllText("$repo/$entry",$entry) }
        switch ($case) {
            'add-link' {
                $target = [IO.Directory]::CreateDirectory("$lab/outside").FullName
                [IO.File]::WriteAllText("$target/item",'outside')
                [void](New-Item -ItemType Junction -Path "$repo/junction" -Target $target)
            }
            'add-rename' { $null = Invoke-QueryGit @('rm','old') }
            'add-lock' { [IO.File]::WriteAllText("$repo/.git/index.lock",'foreign') }
            'add-merge' { [IO.File]::WriteAllText("$repo/.git/MERGE_HEAD",$oids[$case] + "`n") }
            'add-filter' {
                [IO.File]::WriteAllText("$repo/.gitattributes","want filter=decline`n")
                $null = Invoke-QueryGit @('config','filter.decline.clean','exit 1')
                $null = Invoke-QueryGit @('config','filter.decline.required','true')
            }
        }
    }
}

function Test-AddFixtures {
    foreach ($case in $addCases) {
        $repo = "$lab/$case"
        $expected = @()
        if ($case -ne 'add-first') {
            if ((Invoke-QueryGit @('rev-parse','HEAD')) -cne $oids[$case]) { throw "HEAD 改變 $case" }
            if ((Invoke-QueryGit @('show',':keep')) -cne 'staged' -or
                [IO.File]::ReadAllText("$repo/keep") -cne 'working') { throw "未選取的檔案改變 $case" }
            $expected += 'keep'
        } else {
            $null = Invoke-QueryGit @('rev-parse','--verify','HEAD') 128
        }
        if ($case -eq 'add-rename' -and (Invoke-QueryGit @('diff','--cached','--no-renames','--name-only','--diff-filter=D')) -cne 'old') {
            throw '暫存刪除未保留'
        }
        if ($case -in 'add-panel','add-first','add-many','add-partial','add-rename') {
            if ((Invoke-QueryGit @('show',':want')) -cne 'want') { throw "加入內容錯誤 $case" }
            $expected += 'want'
        }
        if ($case -eq 'add-many') {
            if ((Invoke-QueryGit @('show',':--檔 [1]😀')) -cne '--檔 [1]😀') { throw '特殊檔名內容不符' }
            $expected = @('--檔 [1]😀') + $expected
        }
        $actual = Invoke-QueryGit @('-c','core.quotePath=false','ls-files')
        if ($actual.Replace("`r",'') -cne ($expected -join "`n")) { throw "加入清單錯誤 $case $actual" }
        if ($case -eq 'add-lock' -and [IO.File]::ReadAllText("$repo/.git/index.lock") -cne 'foreign') {
            throw '誤刪外來鎖'
        }
    }
}

function New-SubmitFixtures {
    New-AddFixtures
    foreach ($name in $submitCases) {
        $repo = New-QueryRepo $name
        $null = Invoke-QueryGit @('config','user.name','TraceForge')
        $null = Invoke-QueryGit @('config','user.email','test@example.invalid')
        $null = Invoke-QueryGit @('config','commit.cleanup','strip')
        if ($name -ne 'first') {
            foreach ($file in 'edit','keep','delete','old','--新 [1]😀.txt','--新 1😀.txt') {
                [IO.File]::WriteAllText("$repo/$file",$file)
            }
            $null = Invoke-QueryGit @('add','.')
            $null = Invoke-QueryGit @('commit','-qm','initial')
            $oids[$name] = Invoke-QueryGit @('rev-parse','HEAD')
            [IO.File]::WriteAllText("$repo/edit","modified")
        }
        [IO.File]::WriteAllText("$repo/keep","staged")
        $null = Invoke-QueryGit @('add','keep')
        [IO.File]::WriteAllText("$repo/keep","working")
        if ($name -in 'success','first') {
            [IO.File]::WriteAllText("$repo/new","staged addition")
            $null = Invoke-QueryGit @('add','new')
            [IO.File]::WriteAllText("$repo/new","latest")
        }
        if ($name -in $mixCases) {
            $rename = $name -in 'mix-block','mix-rename'
            if ($rename) { $null = Invoke-QueryGit @('rm','old') }
            [IO.File]::WriteAllText("$repo/want", $(if ($rename) { 'old' } else { 'added' }))
            [IO.File]::WriteAllText("$repo/other",'other')
        }
        switch ($name) {
            'success' {
                $null = Invoke-QueryGit @('mv','old','renamed')
                [IO.File]::Delete("$repo/delete")
                [IO.File]::WriteAllText("$repo/--新 [1]😀.txt","checked")
                [IO.File]::WriteAllText("$repo/--新 1😀.txt","other")
                [IO.File]::WriteAllText("$repo/.git/hooks/pre-commit",@'
#!/bin/sh
test -z "$GIT_LITERAL_PATHSPECS" || exit 1
git -c core.quotepath=false diff --cached --name-only -- '*.txt' > .git/checked
'@.Replace("`r",""))
                [IO.File]::WriteAllText("$repo/.git/hooks/post-commit","#!/bin/sh`necho post-failed >&2`nexit 1`n")
            }
            {$_ -in 'reject','mix-deny'} {
                [IO.File]::WriteAllText("$repo/.git/hooks/pre-commit","#!/bin/sh`necho rejected >&2`nexit 1`n")
            }
            'mix-panel' {
                [IO.File]::WriteAllText("$repo/.git/hooks/pre-commit",@'
#!/bin/sh
test -f .git/rejected && exit 0
touch .git/rejected
echo rejected >&2
exit 1
'@.Replace("`r",""))
            }
            'lock' { [IO.File]::WriteAllText("$repo/.git/index.lock","foreign") }
            'merge' { [IO.File]::WriteAllText("$repo/.git/MERGE_HEAD",$oids[$name] + "`n") }
            'again' {
                $null = Invoke-QueryGit @('rm','--','delete')
                [IO.File]::WriteAllText("$repo/.git/info/exclude","delete`n")
                [IO.File]::WriteAllText("$repo/delete","reappeared")
            }
            {$_ -in 'pre','post','panel-pre'} {
                $hook = if ($name -eq 'post') { 'post-commit' } else { 'pre-commit' }
                [IO.File]::WriteAllText("$repo/.git/hooks/$hook","#!/bin/sh`nexec '$($Python.Replace('\','/'))' -I -S .git/pause.py $name`n")
                [IO.File]::WriteAllText("$repo/.git/pause.py",@'
import os, pathlib, sys, time
assert pathlib.Path.cwd().resolve() == pathlib.Path(__file__).resolve().parents[1]
assert sys.argv[1:] == [pathlib.Path.cwd().name]
pathlib.Path('.git/pending').write_text(f'{os.getpid()} {os.getppid()} {int(time.time())}')
os.replace('.git/pending', '.git/running')
time.sleep(15)
'@)
            }
        }
    }
}

function Test-SubmitFixtures {
    Test-AddFixtures
    foreach ($name in $submitCases) {
        $repo = "$lab/$name"
        $changed = (Invoke-QueryGit @('rev-parse','HEAD')) -cne $oids[$name]
        if ($changed -ne ($name -in 'success','first','post','panel','mix-new','mix-panel','mix-edit','mix-rename')) { throw "HEAD 不符 $name" }
        if ((Invoke-QueryGit @('show',':keep')) -cne 'staged') { throw "未勾選的暫存被更動 $name" }
        if ($changed) {
            if ((Invoke-QueryGit @('log','-1','--format=%B')) -cne "修正`n`n#12") { throw "提交訊息不符 $name" }
            if ($name -notin 'first','mix-new','mix-rename' -and (Invoke-QueryGit @('show','HEAD:edit')) -cne 'modified') { throw "修改沒送出 $name" }
        }
        if ($name -in 'success','first') {
            if ((Invoke-QueryGit @('show','HEAD:new')) -cne 'latest') { throw "新增內容不符 $name" }
            if ($name -eq 'first' -and (Invoke-QueryGit @('ls-tree','--name-only','HEAD')) -cne 'new') {
                throw '首次提交納入未勾選內容'
            }
        }
        if ($name -in $mixCases) {
            if ((Invoke-QueryGit @('status','--short','--','other')) -cne '?? other' -or
                (Invoke-QueryGit @('show','HEAD:keep')) -cne 'keep' -or
                [IO.File]::ReadAllText("$repo/keep") -cne 'working') { throw "未選檔案改變 $name" }
            if ($name -eq 'mix-empty') {
                if ((Invoke-QueryGit @('status','--short','--','want')) -cne '?? want') { throw '空訊息仍加入' }
            } else {
                $want = if ($name -in 'mix-block','mix-rename') { 'old' } else { 'added' }
                if ((Invoke-QueryGit @('show',':want')) -cne $want) { throw "加入未保留 $name" }
            }
            if ($changed) {
                $paths = Invoke-QueryGit @('diff-tree','--no-commit-id','-r','--no-renames','--name-only','HEAD')
                $expected = switch ($name) {
                    'mix-new' { 'want' }
                    {$_ -in 'mix-edit','mix-panel'} { "edit`nwant" }
                    'mix-rename' { "old`nwant" }
                }
                if ($paths.Replace("`r",'') -cne $expected -or
                    (Invoke-QueryGit @('show','HEAD:want')) -cne $want) { throw "提交範圍不符 $name" }
            }
            if ($name -eq 'mix-block' -and
                (Invoke-QueryGit @('diff','--cached','--no-renames','--name-only','--diff-filter=D')) -cne 'old') {
                throw '未確認的刪除未保留'
            }
        }
        if ($name -eq 'success') {
            $files = Invoke-QueryGit @('-c','core.quotepath=false','ls-tree','--name-only','HEAD')
            if ($files.Replace("`r","") -cne "--新 1😀.txt`n--新 [1]😀.txt`nedit`nkeep`nnew`nrenamed") { throw "檔名不符 $files" }
            if ([IO.File]::ReadAllText("$repo/.git/checked").Trim() -cne '--新 [1]😀.txt') { throw '掛鉤萬用字元不符' }
            if ((Invoke-QueryGit @('show','HEAD:--新 1😀.txt')) -cne '--新 1😀.txt') { throw '誤提交相似檔案' }
        }
        if ($name -eq 'lock' -and [IO.File]::ReadAllText("$repo/.git/index.lock") -cne 'foreign') { throw '誤清除外來鎖' }
    }
}
