# code-mereology-leaf: lisp/sd-leaf-git-submit.md
# 只由 git-query.ps1 -Submit 載入。所有提交只在本次隔離的儲存庫進行。

$submitCases = 'success','first','reject','lock','merge','again','pre','post','fake','panel','panel-pre'

function New-SubmitFixtures {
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
            'reject' {
                [IO.File]::WriteAllText("$repo/.git/hooks/pre-commit","#!/bin/sh`necho rejected >&2`nexit 1`n")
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
    foreach ($name in $submitCases) {
        $repo = "$lab/$name"
        $changed = (Invoke-QueryGit @('rev-parse','HEAD')) -cne $oids[$name]
        if ($changed -ne ($name -in 'success','first','post','panel')) { throw "HEAD 不符 $name" }
        if ((Invoke-QueryGit @('show',':keep')) -cne 'staged') { throw "未勾選的暫存被更動 $name" }
        if ($changed) {
            if ((Invoke-QueryGit @('log','-1','--format=%B')) -cne "修正`n`n#12") { throw "提交訊息不符 $name" }
            if ($name -ne 'first' -and (Invoke-QueryGit @('show','HEAD:edit')) -cne 'modified') { throw "修改沒送出 $name" }
        }
        if ($name -in 'success','first') {
            if ((Invoke-QueryGit @('show','HEAD:new')) -cne 'latest') { throw "新增內容不符 $name" }
            if ($name -eq 'first' -and (Invoke-QueryGit @('ls-tree','--name-only','HEAD')) -cne 'new') {
                throw '首次提交納入未勾選內容'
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
