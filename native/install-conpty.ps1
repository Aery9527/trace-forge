#requires -Version 7.6
<#
.SYNOPSIS
編譯並安裝 TraceForge 本機終端連線程式。
.PARAMETER Gcc
可信任的 GCC 15.2.0 x86_64-w64-mingw32 編譯器完整路徑。
#>
[CmdletBinding()]
param([string]$Gcc = (Join-Path $HOME 'scoop/apps/gcc/current/bin/gcc.exe'))
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'install-helper.ps1') -Tool conpty -Gcc $Gcc
