# 支持静默自动化传参（不传参数时默认弹出单键免回车交互菜单）
param(
    [string]$Action = "",
    [switch]$NoRefresh,
    [switch]$Silent,
    [switch]$PurgeAll
)

$ErrorActionPreference = "Stop"
$baseDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }

$regPath = "HKCU:\Software\Microsoft\InputMethod\Settings\CHS"
$sysDir = Join-Path $env:APPDATA "Microsoft\InputMethod\Chs"
$sysLex = Join-Path $sysDir "ChsPinyinEUDPv1.lex"
$sysBak = Join-Path $sysDir "ChsPinyinEUDPv1.lex.BACKUP"
$stateFile = Join-Path $sysDir "flypy_install_state.json"

$chtTxt = Join-Path $baseDir "clean_cht.txt"
$chtLex = Join-Path $baseDir "flypy_cht.lex"
$chsLex = Join-Path $baseDir "flypy_chs.lex"
$switchPs1 = Join-Path $baseDir "Switch-Ime.ps1"

$csCode = @'
using System;
using System.Runtime.InteropServices;
public class ImeRefresh {
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, IntPtr ProcessId);
    [DllImport("user32.dll")] public static extern IntPtr GetKeyboardLayout(uint idThread);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] public static extern IntPtr LoadKeyboardLayout(string pwszKLID, uint Flags);
    public static void Reload() {
        IntPtr h = GetForegroundWindow();
        if (h == IntPtr.Zero) return;
        uint tid = GetWindowThreadProcessId(h, IntPtr.Zero);
        IntPtr origHkl = GetKeyboardLayout(tid);
        IntPtr tempHkl = LoadKeyboardLayout("00000409", 1);
        IntPtr chsHkl = LoadKeyboardLayout("00000804", 1);
        if (origHkl == tempHkl) { tempHkl = chsHkl; }
        PostMessage(h, 0x0050, IntPtr.Zero, tempHkl);
        System.Threading.Thread.Sleep(150);
        if (origHkl != IntPtr.Zero) {
            PostMessage(h, 0x0050, IntPtr.Zero, origHkl);
        } else {
            PostMessage(h, 0x0050, IntPtr.Zero, chsHkl);
        }
    }
}
'@

function Get-ValidDesktopPath {
    $d = [Environment]::GetFolderPath("Desktop")
    if ([string]::IsNullOrWhiteSpace($d)) { $d = Join-Path $env:USERPROFILE "Desktop" }
    if ([string]::IsNullOrWhiteSpace($d) -or !(Test-Path $d)) {
        throw "无法定位有效的当前用户桌面目录 ($d)。"
    }
    return $d
}

function Copy-FileAtomic([string]$Source, [string]$Destination) {
    if (!(Test-Path -LiteralPath $Source)) { throw "源文件不存在: $Source" }
    $srcItem = Get-Item -LiteralPath $Source
    if ($srcItem.Length -eq 0) { throw "源文件为空 (0 字节): $Source" }
    $destDir = Split-Path -Parent $Destination
    if (!(Test-Path -LiteralPath $destDir)) { New-Item -Path $destDir -ItemType Directory -Force | Out-Null }
    $tmpFile = "$Destination.tmp_$([Guid]::NewGuid().ToString('N').Substring(0,8))"
    try {
        Copy-Item -LiteralPath $Source -Destination $tmpFile -Force
        $tmpItem = Get-Item -LiteralPath $tmpFile
        if ($tmpItem.Length -ne $srcItem.Length) { throw "临时文件校验大小不一致。" }
        Move-Item -LiteralPath $tmpFile -Destination $Destination -Force
    } finally {
        if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
    }
}

function Save-InstallStateSnapshot {
    if (Test-Path -LiteralPath $stateFile) { return }

    if (!(Test-Path -LiteralPath $sysDir)) { New-Item -Path $sysDir -ItemType Directory -Force | Out-Null }
    $hadLex = Test-Path -LiteralPath $sysLex
    if ($hadLex) {
        Copy-FileAtomic -Source $sysLex -Destination $sysBak
        if (!$Silent) { Write-Host ">>> 已创建系统原词库校验备份: $sysBak" -ForegroundColor Yellow }
    }

    $trackedKeys = @(
        "UserDefinedDoublePinyinScheme0", "DoublePinyinScheme", "Enable Double Pinyin",
        "Enable Cloud Candidate", "Enable Dynamic Candidate Ranking", "EnableSmartSelfLearning",
        "Enable self-learning", "Enable EUDP", "EnableLegacyIME", "Output CharSet", "OutputCharSet"
    )

    $regSnapshot = @{}
    $regPathExisted = Test-Path -LiteralPath $regPath

    if ($regPathExisted) {
        $regKeyObj = Get-Item -LiteralPath $regPath
        $valueNames = @($regKeyObj.GetValueNames())
        foreach ($k in $trackedKeys) {
            if ($valueNames -contains $k) {
                $val = $regKeyObj.GetValue($k, $null, "DoNotExpandEnvironmentNames")
                $kind = $regKeyObj.GetValueKind($k).ToString()
                $regSnapshot[$k] = @{ Exists = $true; Value = $val; Kind = $kind }
            } else {
                $regSnapshot[$k] = @{ Exists = $false; Value = $null; Kind = $null }
            }
        }
    } else {
        foreach ($k in $trackedKeys) {
            $regSnapshot[$k] = @{ Exists = $false; Value = $null; Kind = $null }
        }
    }

    $state = @{
        Timestamp      = (Get-Date).ToString("o")
        HadOriginalLex = $hadLex
        RegPathExisted = $regPathExisted
        Registry       = $regSnapshot
    }
    $state | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $stateFile -Encoding UTF8
    if (!$Silent) { Write-Host ">>> 已记录安装前系统状态快照: $stateFile" -ForegroundColor DarkGray }
}

function Set-ImeCharset([int]$val) {
    if (Test-Path -LiteralPath $regPath) {
        Set-ItemProperty -Path $regPath -Name "Output CharSet" -Value $val -Type DWord -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $regPath -Name "OutputCharSet" -Value $val -Type DWord -ErrorAction SilentlyContinue
    }
}

function Get-ImeCharset {
    if (Test-Path -LiteralPath $regPath) {
        $p1 = Get-ItemProperty -Path $regPath -Name "Output CharSet" -ErrorAction SilentlyContinue
        $p2 = Get-ItemProperty -Path $regPath -Name "OutputCharSet" -ErrorAction SilentlyContinue
        if (($null -ne $p1 -and [int]$p1."Output CharSet" -eq 1) -or ($null -ne $p2 -and [int]$p2."OutputCharSet" -eq 1)) {
            return 1
        }
    }
    return 0
}

function Invoke-CompileLex {
    if (!$Silent) { Write-Host "`n>>> 正在校验并编译 clean_cht.txt ..." -ForegroundColor Cyan }
    if (!(Test-Path -LiteralPath $chtTxt)) { throw "未找到词库源文本: $chtTxt" }

    $list = New-Object System.Collections.Generic.List[Object]
    $skippedCount = 0

    foreach ($l in (Get-Content -LiteralPath $chtTxt -Encoding UTF8)) {
        $t = $l.Trim()
        if ([string]::IsNullOrWhiteSpace($t) -or $t.StartsWith(";")) { continue }

        $cIdx = $t.IndexOf(',')
        $eIdx = $t.IndexOf('=')
        if ($cIdx -le 0 -or $eIdx -le ($cIdx + 1)) { $skippedCount++; continue }

        $code = $t.Substring(0, $cIdx).Trim().ToLower()
        $posStr = $t.Substring($cIdx + 1, $eIdx - $cIdx - 1).Trim()
        $word = $t.Substring($eIdx + 1)

        $posInt = 0
        if (![int]::TryParse($posStr, [ref]$posInt) -or $posInt -lt 1 -or $posInt -gt 255) { $skippedCount++; continue }
        if ($code -notmatch "^[a-z]{1,15}$" -or [string]::IsNullOrEmpty($word) -or $word.Length -gt 64) { $skippedCount++; continue }
        if ($code.Contains("`0") -or $word.Contains("`0")) { $skippedCount++; continue }

        $list.Add([PSCustomObject]@{ c = $code; p = [byte]$posInt; w = $word })
    }

    if ($list.Count -eq 0) { throw "clean_cht.txt 中未解析到任何有效词条 (跳过 $skippedCount 行)。" }

    $sorted = @($list | Sort-Object c, p)
    $count = [uint32]$sorted.Count
    $dataOffset = [uint32](64 + ($count * 4))

    $msIdx = New-Object System.IO.MemoryStream
    $bwIdx = New-Object System.IO.BinaryWriter($msIdx)
    $msDat = New-Object System.IO.MemoryStream
    $bwDat = New-Object System.IO.BinaryWriter($msDat, [System.Text.Encoding]::Unicode)

    $off = [uint32]0
    foreach ($item in $sorted) {
        $bwIdx.Write($off)
        $cb = [System.Text.Encoding]::Unicode.GetBytes($item.c + "`0")
        $wb = [System.Text.Encoding]::Unicode.GetBytes($item.w + "`0")
        $recLen = 16 + $cb.Length + $wb.Length
        if ($recLen -gt 65535) { throw "词条记录超出二进制长度上限: $($item.c)=$($item.w)" }

        $bwDat.Write([uint16]16); $bwDat.Write([uint16]16); $bwDat.Write([uint16](16 + $cb.Length))
        $bwDat.Write([byte]$item.p); $bwDat.Write([byte]6); $bwDat.Write([uint64]0)
        $bwDat.Write($cb); $bwDat.Write($wb)
        $off += [uint32]$recLen
    }

    $idxBytes = $msIdx.ToArray()
    $datBytes = $msDat.ToArray()
    $bwIdx.Dispose(); $bwDat.Dispose()
    $msIdx.Dispose(); $msDat.Dispose()

    $tmpLex = "$chtLex.tmp_$([Guid]::NewGuid().ToString('N').Substring(0,8))"
    $fs = $null
    $bw = $null
    try {
        $fs = [System.IO.File]::Open($tmpLex, 'Create')
        $bw = New-Object System.IO.BinaryWriter($fs)
        $bw.Write([System.Text.Encoding]::ASCII.GetBytes("mschxudp"))
        $bw.Write([uint32]0x00600002)
        $bw.Write([uint32]1)
        $bw.Write([uint32]64)
        $bw.Write($dataOffset)
        $bw.Write([uint32](64 + $idxBytes.Length + $datBytes.Length))
        $bw.Write($count)
        $bw.Write([uint32]([DateTimeOffset]::Now.ToUnixTimeSeconds()))
        $bw.Write([byte[]]::new(28))
        $bw.Write($idxBytes)
        $bw.Write($datBytes)
        $bw.Close(); $bw = $null
        $fs.Close(); $fs = $null
        Move-Item -LiteralPath $tmpLex -Destination $chtLex -Force
    } finally {
        if ($null -ne $bw) { try { $bw.Dispose() } catch {} }
        if ($null -ne $fs) { try { $fs.Dispose() } catch {} }
        if (Test-Path -LiteralPath $tmpLex) { Remove-Item -LiteralPath $tmpLex -Force -ErrorAction SilentlyContinue }
    }

    if (!$Silent) {
        Write-Host "词库编译成功！有效写入: $count 条 | 过滤跳过: $skippedCount 行" -ForegroundColor Green
    }
}

function Build-UnifiedSwitchScript {
    $safeChs = $chsLex.Replace("'", "''")
    $safeCht = $chtLex.Replace("'", "''")
    $csB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($csCode))

    $scriptContent = @(
        'param([ValidateSet("CHS","CHT")][string]$Mode = "CHT", [switch]$NoRefresh, [switch]$Silent)',
        '$ErrorActionPreference = "Stop"',
        'try {',
        "    `$chsFile = '$safeChs'",
        "    `$chtFile = '$safeCht'",
        '    $targetSrc = if ($Mode -eq "CHT") { $chtFile } else { $chsFile }',
        '    $charVal = if ($Mode -eq "CHT") { 1 } else { 0 }',
        '    if (!(Test-Path -LiteralPath $targetSrc) -or (Get-Item -LiteralPath $targetSrc).Length -eq 0) {',
        '        throw "目标词库文件不存在或为空: $targetSrc"',
        '    }',
        '    $reg = "HKCU:\Software\Microsoft\InputMethod\Settings\CHS"',
        '    if (!(Test-Path -LiteralPath $reg)) { New-Item -Path $reg -Force | Out-Null }',
        '    $sysDir = Join-Path $env:APPDATA "Microsoft\InputMethod\Chs"',
        '    if (!(Test-Path -LiteralPath $sysDir)) { New-Item -Path $sysDir -ItemType Directory -Force | Out-Null }',
        '    $sysLex = Join-Path $sysDir "ChsPinyinEUDPv1.lex"',
        '    $sid = [System.Diagnostics.Process]::GetCurrentProcess().SessionId',
        '    Get-Process -Name "ChsIME","ctfmon" -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $sid } | Stop-Process -Force -ErrorAction SilentlyContinue',
        '    Start-Sleep -Milliseconds 350',
        '    $tmp = "$sysLex.tmp_$([Guid]::NewGuid().ToString(''N'').Substring(0,8))"',
        '    Copy-Item -LiteralPath $targetSrc -Destination $tmp -Force',
        '    Move-Item -LiteralPath $tmp -Destination $sysLex -Force',
        '    Set-ItemProperty -Path $reg -Name "Output CharSet" -Value $charVal -Type DWord',
        '    Set-ItemProperty -Path $reg -Name "OutputCharSet" -Value $charVal -Type DWord',
        '    if (!$Silent) { Write-Host "配置已成功写入磁盘，目标模式: $Mode" -ForegroundColor Green }',
        '    if (!$NoRefresh) {',
        '        if (!(Get-Process -Name "ctfmon" -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $sid })) { Start-Process "ctfmon.exe" }',
        '        Start-Sleep -Milliseconds 250',
        "        `$csB64 = '$csB64'",
        '        if (-not ("ImeRefresh" -as [type])) {',
        '            $cs = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($csB64))',
        '            Add-Type -TypeDefinition $cs',
        '        }',
        '        [ImeRefresh]::Reload()',
        '        if (!$Silent) {',
        '            try {',
        '                Add-Type -AssemblyName System.Windows.Forms, System.Drawing',
        '                $n = New-Object System.Windows.Forms.NotifyIcon',
        '                $n.Icon = [System.Drawing.SystemIcons]::Information; $n.Visible = $true',
        '                $msg = if ($Mode -eq "CHT") { "已写入台湾正体 (CHT) 配置并请求刷新" } else { "已写入简体中文 (CHS) 配置并请求刷新" }',
        '                $n.ShowBalloonTip(2000, "微软拼音双拼切换", $msg, [System.Windows.Forms.ToolTipIcon]::Info)',
        '                Start-Sleep -Seconds 2; $n.Dispose()',
        '            } catch {}',
        '        }',
        '    }',
        '    exit 0',
        '} catch {',
        '    Write-Error "切换失败: $($_.Exception.Message)"',
        '    exit 1',
        '}'
    )
    [System.IO.File]::WriteAllLines($switchPs1, $scriptContent, [System.Text.UTF8Encoding]::new($true))
}

function Sync-DesktopShortcuts {
    $desk = Get-ValidDesktopPath
    $wsh = New-Object -ComObject WScript.Shell
    $created = 0

    $lnkChs = Join-Path $desk "Flypy_CHS.lnk"
    if (Test-Path -LiteralPath $chsLex) {
        $s1 = $wsh.CreateShortcut($lnkChs)
        $s1.TargetPath = "powershell.exe"
        $s1.Arguments = "-NoProfile -WindowStyle Hidden -File `"$switchPs1`" -Mode CHS"
        $s1.Save()
        $created++
    } elseif (Test-Path -LiteralPath $lnkChs) {
        Remove-Item -LiteralPath $lnkChs -Force
    }

    $lnkCht = Join-Path $desk "Flypy_CHT.lnk"
    if (Test-Path -LiteralPath $chtLex) {
        $s2 = $wsh.CreateShortcut($lnkCht)
        $s2.TargetPath = "powershell.exe"
        $s2.Arguments = "-NoProfile -WindowStyle Hidden -File `"$switchPs1`" -Mode CHT"
        $s2.Save()
        $created++
    } elseif (Test-Path -LiteralPath $lnkCht) {
        Remove-Item -LiteralPath $lnkCht -Force
    }

    if ($created -eq 0) { throw "未找到任何有效词库文件 (flypy_chs.lex / flypy_cht.lex)，无法创建快捷方式。" }
    if (!$Silent) { Write-Host "桌面快捷方式已同步更新 ($created 个有效图标位于 $desk)" -ForegroundColor Green }
}

# =========================================================================
# 主入口事务控制（支持单键免回车选择 + 统一异常退出码）
# =========================================================================
try {
    if ([string]::IsNullOrWhiteSpace($Action)) {
        Write-Host "=================================================================" -ForegroundColor Cyan
        Write-Host "      Win10 微软拼音 · 小鹤双拼及简繁词库挂接工具        " -ForegroundColor Cyan
        Write-Host "=================================================================" -ForegroundColor Cyan
        Write-Host ""
        Write-Host "请选择要执行的操作模块：" -ForegroundColor Yellow
        Write-Host "  1. 仅安装小鹤双拼 (保存状态快照 + 写入双拼注册表 + 挂载简体词库)" -ForegroundColor White
        Write-Host "  2. 部署简繁双库切换 (保存状态快照 + 校验双库 + 创建桌面切换图标)" -ForegroundColor White
        Write-Host "  3. 仅更新切换脚本 (重写 Switch-Ime.ps1 并同步桌面快捷方式)" -ForegroundColor White
        Write-Host "  4. 词库添加后的更新 (重新编译 clean_cht.txt 并保持当前简繁模式，默认)" -ForegroundColor Green
        Write-Host "  5. 卸载并精确还原 (依据安装快照还原注册表与原词库，可选清理源文件)" -ForegroundColor Red

        Write-Host "`n请直接按键盘数字键 [1-5] 选择（按 Enter 默认执行 4）：" -ForegroundColor Yellow -NoNewline
        try {
            $key = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
            Write-Host " $($key.Character)" -ForegroundColor Cyan
            $choice = if ($key.VirtualKeyCode -eq 13) { "4" } else { $key.Character.ToString() }
        } catch {
            $choice = Read-Host "`n请输入 1、2、3、4 或 5（直接按回车默认为 4）"
            if ([string]::IsNullOrWhiteSpace($choice)) { $choice = "4" }
        }
    } else {
        $choice = $Action.Trim()
    }

    switch ($choice) {
        "1" {
            if (!(Test-Path -LiteralPath $chsLex)) { throw "缺少基础简体词库: $chsLex" }
            Save-InstallStateSnapshot
            if (!(Test-Path -LiteralPath $regPath)) { New-Item -Path $regPath -Force | Out-Null }

            Set-ItemProperty -Path $regPath -Name "UserDefinedDoublePinyinScheme0" -Value "Flypy*2*^*iuvdjhcwfg^xmlnpbksqszxkrltvyovt" -Type String
            Set-ItemProperty -Path $regPath -Name "DoublePinyinScheme" -Value 10 -Type DWord
            Set-ItemProperty -Path $regPath -Name "Enable Double Pinyin" -Value 1 -Type DWord
            Set-ItemProperty -Path $regPath -Name "Enable Cloud Candidate" -Value 0 -Type DWord
            Set-ItemProperty -Path $regPath -Name "Enable Dynamic Candidate Ranking" -Value 0 -Type DWord
            Set-ItemProperty -Path $regPath -Name "EnableSmartSelfLearning" -Value 0 -Type DWord
            Set-ItemProperty -Path $regPath -Name "Enable self-learning" -Value 0 -Type DWord
            Set-ItemProperty -Path $regPath -Name "Enable EUDP" -Value 1 -Type DWord
            Set-ItemProperty -Path $regPath -Name "EnableLegacyIME" -Value 1 -Type DWord
            Set-ImeCharset 0

            Build-UnifiedSwitchScript
            $argsList = @("-NoProfile", "-File", $switchPs1, "-Mode", "CHS")
            if ($NoRefresh) { $argsList += "-NoRefresh" }
            if ($Silent) { $argsList += "-Silent" }
            & powershell.exe @argsList
            if ($LASTEXITCODE -ne 0) { throw "切换脚本执行失败 (退出码: $LASTEXITCODE)" }

            if (!$Silent) { Write-Host "`n[完成] 小鹤双拼注册表与简体词库配置已写入。" -ForegroundColor Green }
        }
        "2" {
            if (!(Test-Path -LiteralPath $chsLex)) { throw "部署双库切换必须同时具备简体词库: $chsLex" }
            Save-InstallStateSnapshot
            if (!(Test-Path -LiteralPath $regPath)) { New-Item -Path $regPath -Force | Out-Null }

            Set-ItemProperty -Path $regPath -Name "UserDefinedDoublePinyinScheme0" -Value "Flypy*2*^*iuvdjhcwfg^xmlnpbksqszxkrltvyovt" -Type String
            Set-ItemProperty -Path $regPath -Name "DoublePinyinScheme" -Value 10 -Type DWord
            Set-ItemProperty -Path $regPath -Name "Enable Double Pinyin" -Value 1 -Type DWord
            Set-ItemProperty -Path $regPath -Name "Enable Cloud Candidate" -Value 0 -Type DWord
            Set-ItemProperty -Path $regPath -Name "Enable Dynamic Candidate Ranking" -Value 0 -Type DWord
            Set-ItemProperty -Path $regPath -Name "EnableSmartSelfLearning" -Value 0 -Type DWord
            Set-ItemProperty -Path $regPath -Name "Enable self-learning" -Value 0 -Type DWord
            Set-ItemProperty -Path $regPath -Name "Enable EUDP" -Value 1 -Type DWord
            Set-ItemProperty -Path $regPath -Name "EnableLegacyIME" -Value 1 -Type DWord
            Set-ImeCharset 1

            Invoke-CompileLex
            Build-UnifiedSwitchScript
            Sync-DesktopShortcuts

            $argsList = @("-NoProfile", "-File", $switchPs1, "-Mode", "CHT")
            if ($NoRefresh) { $argsList += "-NoRefresh" }
            if ($Silent) { $argsList += "-Silent" }
            & powershell.exe @argsList
            if ($LASTEXITCODE -ne 0) { throw "切换脚本执行失败 (退出码: $LASTEXITCODE)" }

            if (!$Silent) { Write-Host "`n[完成] 简繁双库与桌面快捷方式已部署，当前模式：台湾正体 (CHT)。" -ForegroundColor Green }
        }
        "3" {
            Build-UnifiedSwitchScript
            Sync-DesktopShortcuts
            if (!$Silent) { Write-Host "`n[完成] 统一切换脚本 Switch-Ime.ps1 与桌面图标已刷新。" -ForegroundColor Green }
        }
        "4" {
            $isCht = ((Get-ImeCharset) -eq 1)
            $targetMode = if ($isCht) { "CHT" } else { "CHS" }

            Invoke-CompileLex
            Build-UnifiedSwitchScript
            Sync-DesktopShortcuts

            if ($isCht) {
                if (!(Test-Path -LiteralPath $chtLex)) { throw "当前模式 (CHT) 对应的目标词库文件不存在: $chtLex" }
                $argsList = @("-NoProfile", "-File", $switchPs1, "-Mode", "CHT")
                if ($NoRefresh) { $argsList += "-NoRefresh" }
                if ($Silent) { $argsList += "-Silent" }
                & powershell.exe @argsList
                if ($LASTEXITCODE -ne 0) { throw "刷新目标模式 (CHT) 失败 (退出码: $LASTEXITCODE)" }
                if (!$Silent) { Write-Host "`n[完成] 最新繁体词库已编译写入，并保持 [CHT] 模式。" -ForegroundColor Green }
            } else {
                if (!$Silent) {
                    Write-Host "`n[提示] 当前为简体 (CHS) 模式。新增词条已编译到繁体词库 flypy_cht.lex，" -ForegroundColor Yellow
                    Write-Host "       切换到繁体模式 (CHT) 后即可使用新词条。简体词库 flypy_chs.lex 未变更。" -ForegroundColor Yellow
                }
                $argsList = @("-NoProfile", "-File", $switchPs1, "-Mode", "CHS")
                if ($NoRefresh) { $argsList += "-NoRefresh" }
                if ($Silent) { $argsList += "-Silent" }
                & powershell.exe @argsList
                if ($LASTEXITCODE -ne 0) { throw "刷新目标模式 (CHS) 失败 (退出码: $LASTEXITCODE)" }
                if (!$Silent) { Write-Host "`n[完成] 最新繁体词库已编译，当前保持 [CHS] 模式。" -ForegroundColor Green }
            }
        }
        "5" {
            if (!(Test-Path -LiteralPath $stateFile)) {
                throw "未找到安装状态快照 ($stateFile)。为防止误删您原有的系统词库或覆盖个人设置，已中止自动卸载。"
            }
            try {
                $state = Get-Content -LiteralPath $stateFile -Encoding UTF8 -Raw | ConvertFrom-Json
            } catch {
                throw "安装状态快照文件损坏 ($stateFile)：$($_.Exception.Message)。请手动检查或删除该文件后重试。"
            }
            if ($null -eq $state.Registry -or $null -eq $state.HadOriginalLex) {
                throw "安装状态快照内容不完整 ($stateFile)。已中止自动卸载。"
            }
            $regPathExisted = $true
            if ($null -ne $state.PSObject.Properties['RegPathExisted']) {
                $regPathExisted = [bool]$state.RegPathExisted
            }

            $sid = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
            Get-Process -Name "ChsIME","ctfmon" -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $sid } | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 350

            if ($state.HadOriginalLex) {
                if (!(Test-Path -LiteralPath $sysBak)) {
                    throw "快照记录安装前存在原词库，但备份文件已丢失 ($sysBak)，已中止还原以保护当前数据。"
                }
                Copy-FileAtomic -Source $sysBak -Destination $sysLex
                Remove-Item -LiteralPath $sysBak -Force
                if (!$Silent) { Write-Host ">>> 已依据快照无损还原原始系统词库。" -ForegroundColor Yellow }
            } else {
                if (Test-Path -LiteralPath $sysLex) { Remove-Item -LiteralPath $sysLex -Force }
                if (!$Silent) { Write-Host ">>> 快照记录安装前无自定义词库，已清理项目部署的词库文件。" -ForegroundColor Yellow }
            }

            if ($regPathExisted) {
                if (Test-Path -LiteralPath $regPath) {
                    foreach ($prop in $state.Registry.PSObject.Properties) {
                        $kName = $prop.Name
                        $kInfo = $prop.Value
                        if ($kInfo.Exists) {
                            Set-ItemProperty -Path $regPath -Name $kName -Value $kInfo.Value -Type $kInfo.Kind
                        } else {
                            Remove-ItemProperty -Path $regPath -Name $kName -ErrorAction SilentlyContinue
                        }
                    }
                }
                if (!$Silent) { Write-Host ">>> 已依据安装快照逐项精确还原所有注册表键值。" -ForegroundColor Yellow }
            } else {
                if (Test-Path -LiteralPath $regPath) { Remove-Item -LiteralPath $regPath -Recurse -Force }
                if (!$Silent) { Write-Host ">>> 安装前 CHS 注册表项不存在，已删除整个项。" -ForegroundColor Yellow }
            }

            try {
                $d = Get-ValidDesktopPath
                Remove-Item (Join-Path $d "Flypy_CHS.lnk"), (Join-Path $d "Flypy_CHT.lnk") -Force -ErrorAction SilentlyContinue
            } catch {
                if (!$Silent) { Write-Host "提示：跳过桌面快捷方式清理 ($($_.Exception.Message))" -ForegroundColor DarkGray }
            }
            Remove-Item -LiteralPath $switchPs1, $stateFile -Force -ErrorAction SilentlyContinue

            $doPurge = $PurgeAll.IsPresent
            if ([string]::IsNullOrWhiteSpace($Action) -and !$doPurge) {
                Write-Host "`n[卸载清理选项] 本地工具目录位于: $baseDir" -ForegroundColor Cyan
                Write-Host "是否一并彻底删除本地双库与源文本 (flypy_chs.lex / flypy_cht.lex / clean_cht.txt)？按 Y 删除，其他键保留：" -ForegroundColor Yellow -NoNewline
                try {
                    $dk = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
                    Write-Host " $($dk.Character)" -ForegroundColor Cyan
                    if ($dk.Character -match "^[Yy]$") { $doPurge = $true }
                } catch {
                    $delChoice = Read-Host "`n输入 Y 删除，直接回车保留"
                    if ($delChoice -match "^[Yy]$") { $doPurge = $true }
                }
            }

            if ($doPurge) {
                Remove-Item -LiteralPath $chsLex, $chtLex, $chtTxt -Force -ErrorAction SilentlyContinue
                Write-Host ">>> 已彻底删除本地双库与源词库文件。" -ForegroundColor Yellow
            } else {
                Write-Host ">>> 已保留本地词库文件 (flypy_chs.lex / flypy_cht.lex / clean_cht.txt)。" -ForegroundColor Gray
                if (!$Silent) {
                    Write-Host "    如需彻底清除或手动管理，请前往目录: $baseDir" -ForegroundColor White
                }
            }

            if (!$NoRefresh) {
                if (!(Get-Process -Name "ctfmon" -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $sid })) { Start-Process "ctfmon.exe" }
                Start-Sleep -Milliseconds 250
                if (-not ("ImeRefresh" -as [type])) { Add-Type -TypeDefinition $csCode }
                [ImeRefresh]::Reload()
            }

            if (!$Silent) { Write-Host "`n[完成] 卸载与快照回滚已全部完成。" -ForegroundColor Green }
        }
        default {
            throw "无效的操作选项: '$choice' (有效值为 1-5)。"
        }
    }

    if ([string]::IsNullOrWhiteSpace($Action) -and !$Silent) { Start-Sleep -Seconds 2 }
    exit 0
} catch {
    Write-Host "`n[错误] 操作失败: $($_.Exception.Message)" -ForegroundColor Red
    if ([string]::IsNullOrWhiteSpace($Action) -and !$Silent) { Start-Sleep -Seconds 3 }
    exit 1
}