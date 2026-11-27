# 自动获取当前脚本所在的文件夹路径
$baseDir = $PSScriptRoot
if ([string]::IsNullOrEmpty($baseDir)) { $baseDir = (Get-Location).Path }

Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host "     Win10 微软拼音小鹤音形（简繁双库）一键部署工具     " -ForegroundColor Cyan
Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "请选择要执行的操作模式：" -ForegroundColor Yellow
Write-Host "  [1] 新装模式 - 写入双拼注册表 + 开启兼容模式 + 编译词库 + 生成快捷方式" -ForegroundColor White
Write-Host "  [2] 更新脚本 - 跳过注册表与词库编译，仅更新切换脚本与桌面快捷方式" -ForegroundColor White
Write-Host "  [3] 词库更新 - 跳过注册表，重新编译 clean_cht.txt + 更新快捷方式（默认）" -ForegroundColor Green
$choice = Read-Host "`n请输入 1、2 或 3（直接按回车默认为 3）"
if ([string]::IsNullOrWhiteSpace($choice)) { $choice = "3" }

$regPath = "HKCU:\Software\Microsoft\InputMethod\Settings\CHS"

# =========================================================================
# 第一步：仅当选择 [1] 新装模式时，写入注册表与开启 Win10 兼容模式
# =========================================================================
if ($choice -eq "1") {
    Write-Host "`n=== 第一步：正在配置小鹤双拼注册表与 Win10 兼容模式 ===" -ForegroundColor Cyan
    if (!(Test-Path $regPath)) { New-Item -Path $regPath -Force | Out-Null }

    # 写入小鹤双拼键位映射方案
    Set-ItemProperty -Path $regPath -Name "UserDefinedDoublePinyinScheme0" -Value "Flypy*2*^*iuvdjhcwfg^xmlnpbksqszxkrltvyovt" -Type String
    Set-ItemProperty -Path $regPath -Name "DoublePinyinScheme" -Value 10 -Type DWord
    Set-ItemProperty -Path $regPath -Name "Enable Double Pinyin" -Value 1 -Type DWord
    
    # 关闭云候选、动态排名与自学习，确保辅助码候选项绝对固定
    Set-ItemProperty -Path $regPath -Name "Enable Cloud Candidate" -Value 0 -Type DWord
    Set-ItemProperty -Path $regPath -Name "Enable Dynamic Candidate Ranking" -Value 0 -Type DWord
    Set-ItemProperty -Path $regPath -Name "EnableSmartSelfLearning" -Value 0 -Type DWord
    Set-ItemProperty -Path $regPath -Name "Enable self-learning" -Value 0 -Type DWord
    Set-ItemProperty -Path $regPath -Name "Enable EUDP" -Value 1 -Type DWord
    
    # 自动开启“使用以前版本的微软拼音”兼容模式
    Set-ItemProperty -Path $regPath -Name "EnableLegacyIME" -Value 1 -Type DWord -ErrorAction SilentlyContinue
    Write-Host "注册表与兼容模式配置完成！" -ForegroundColor Green
} else {
    Write-Host "`n=== 第一步：已跳过注册表配置 ===" -ForegroundColor DarkGray
}

# =========================================================================
# 第二步：当选择 [1] 新装 或 [3] 词库更新时，编译 clean_cht.txt -> flypy_cht.lex
# =========================================================================
$chtTxt = Join-Path $baseDir "clean_cht.txt"
$chtLex = Join-Path $baseDir "flypy_cht.lex"
$chsLex = Join-Path $baseDir "original_backup.lex"

if ($choice -eq "1" -or $choice -eq "3") {
    Write-Host "`n=== 第二步：正在将 clean_cht.txt 编译为二进制词库 ===" -ForegroundColor Cyan
    if (Test-Path $chtTxt) {
        $lines = Get-Content $chtTxt -Encoding UTF8
        $list = New-Object System.Collections.Generic.List[Object]
        
        # 逐行解析 "编码,位置=词条" 格式（使用 Substring 防止编码冲突）
        foreach ($l in $lines) {
            $t = $l.Trim()
            $commaIdx = $t.IndexOf(',')
            $eqIdx = $t.IndexOf('=')
            if ($commaIdx -gt 0 -and $eqIdx -gt ($commaIdx + 1)) {
                $c = $t.Substring(0, $commaIdx).ToLower()
                $pStr = $t.Substring($commaIdx + 1, $eqIdx - $commaIdx - 1)
                $w = $t.Substring($eqIdx + 1)
                $pInt = 1
                if ([int]::TryParse($pStr, [ref]$pInt)) {
                    $p = [byte]([Math]::Min([Math]::Max($pInt, 1), 255))
                    $list.Add([PSCustomObject]@{ c = $c; p = $p; w = $w })
                }
            }
        }
        
        # 必须按编码与候选位置升序排列，否则微软拼音无法正常检索
        $sorted = $list | Sort-Object c, p
        $count = [uint32]$sorted.Count
        $indexOffset = [uint32]64
        $dataOffset = [uint32](64 + ($count * 4))

        $msIndex = New-Object System.IO.MemoryStream
        $bwIndex = New-Object System.IO.BinaryWriter($msIndex)
        $msData = New-Object System.IO.MemoryStream
        $bwData = New-Object System.IO.BinaryWriter($msData, [System.Text.Encoding]::Unicode)

        # 写入单条词库记录（严格对齐 16 字节记录头）
        $off = [uint32]0
        foreach ($item in $sorted) {
            $bwIndex.Write($off)
            $cb = [System.Text.Encoding]::Unicode.GetBytes($item.c + "`0")
            $wb = [System.Text.Encoding]::Unicode.GetBytes($item.w + "`0")
            $bwData.Write([uint16]16); $bwData.Write([uint16]16); $bwData.Write([uint16](16 + $cb.Length))
            $bwData.Write([byte]$item.p); $bwData.Write([byte]6); $bwData.Write([uint64]0)
            $bwData.Write($cb); $bwData.Write($wb)
            $off += [uint32](16 + $cb.Length + $wb.Length)
        }
        $indexBytes = $msIndex.ToArray(); $dataBytes = $msData.ToArray()
        $totalSize = [uint32](64 + $indexBytes.Length + $dataBytes.Length)

        # 写入 64 字节文件头（严格对齐兼容模式结构，第 28 字节为词条总数）
        $fs = [System.IO.File]::Open($chtLex, 'Create'); $bw = New-Object System.IO.BinaryWriter($fs)
        $bw.Write([System.Text.Encoding]::ASCII.GetBytes("mschxudp"))
        $bw.Write([uint32]0x00600002); $bw.Write([uint32]1)
        $bw.Write($indexOffset); $bw.Write($dataOffset); $bw.Write($totalSize); $bw.Write($count)
        $bw.Write([uint32]([DateTimeOffset]::Now.ToUnixTimeSeconds())); $bw.Write([byte[]]::new(28))
        $bw.Write($indexBytes); $bw.Write($dataBytes); $bw.Close(); $fs.Close()
        Write-Host "词库编译成功！共写入 $count 条词条至 flypy_cht.lex" -ForegroundColor Green
    } else {
        Write-Host "警告：未找到 clean_cht.txt，将直接使用现有的 flypy_cht.lex。" -ForegroundColor Yellow
    }
} else {
    Write-Host "`n=== 第二步：已跳过词库编译（仅更新脚本模式） ===" -ForegroundColor DarkGray
}

# =========================================================================
# 第三步：无论选择 1/2/3，均生成最新的自动刷新切换脚本与桌面快捷方式
# =========================================================================
Write-Host "`n=== 第三步：正在生成后台切换脚本与桌面快捷方式 ===" -ForegroundColor Cyan
$chsPs1 = Join-Path $baseDir "switch_chs.ps1"
$chtPs1 = Join-Path $baseDir "switch_cht.ps1"

# 定义无嵌套的 C# 窗口消息调用代码，防止多行字符串冲突
$csharpDef = 'using System; using System.Runtime.InteropServices; public class ImeRefresh { [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam); [DllImport("user32.dll")] public static extern IntPtr LoadKeyboardLayout(string pwszKLID, uint Flags); public static void Reload() { IntPtr hwnd = GetForegroundWindow(); PostMessage(hwnd, 0x0050, IntPtr.Zero, LoadKeyboardLayout("00000409", 1)); System.Threading.Thread.Sleep(150); PostMessage(hwnd, 0x0050, IntPtr.Zero, LoadKeyboardLayout("00000804", 1)); } }'

# 生成【切换简体】后台脚本
$chsScript = @"
# 结束输入法进程解除文件占用
Stop-Process -Name 'ChsIME','ctfmon' -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 400

# 替换原版简体词库，并修改注册表锁定为简体输出（注意 Output CharSet 中间带空格）
Copy-Item -LiteralPath '$chsLex' -Destination "`$env:APPDATA\Microsoft\InputMethod\Chs\ChsPinyinEUDPv1.lex" -Force
`$reg = 'HKCU:\Software\Microsoft\InputMethod\Settings\CHS'
Set-ItemProperty -Path `$reg -Name 'Output CharSet' -Value 0 -Type DWord -ErrorAction SilentlyContinue
Set-ItemProperty -Path `$reg -Name 'OutputCharSet' -Value 0 -Type DWord -ErrorAction SilentlyContinue
Start-Process 'ctfmon.exe'
Start-Sleep -Milliseconds 300

# 向当前前台窗口发送系统消息，免手动按 Win+Space 自动刷新重载词库
Add-Type -TypeDefinition '$csharpDef'
[ImeRefresh]::Reload()

# 弹出右下角系统通知气泡确认切换结果
Add-Type -AssemblyName System.Windows.Forms
`$n = New-Object System.Windows.Forms.NotifyIcon
`$n.Icon = [System.Drawing.SystemIcons]::Information; `$n.Visible = `$true
`$n.ShowBalloonTip(2000, '小鹤音形已切换', '当前模式：简体中文 (CHS)', [System.Windows.Forms.ToolTipIcon]::Info)
Start-Sleep -Seconds 2; `$n.Dispose()
"@
[System.IO.File]::WriteAllText($chsPs1, $chsScript, [System.Text.UTF8Encoding]::new($true))

# 生成【切换繁体】后台脚本
$chtScript = @"
# 结束输入法进程解除文件占用
Stop-Process -Name 'ChsIME','ctfmon' -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 400

# 替换台湾正体词库，并修改注册表锁定为繁体输出（注意 Output CharSet 中间带空格）
Copy-Item -LiteralPath '$chtLex' -Destination "`$env:APPDATA\Microsoft\InputMethod\Chs\ChsPinyinEUDPv1.lex" -Force
`$reg = 'HKCU:\Software\Microsoft\InputMethod\Settings\CHS'
Set-ItemProperty -Path `$reg -Name 'Output CharSet' -Value 1 -Type DWord -ErrorAction SilentlyContinue
Set-ItemProperty -Path `$reg -Name 'OutputCharSet' -Value 1 -Type DWord -ErrorAction SilentlyContinue
Start-Process 'ctfmon.exe'
Start-Sleep -Milliseconds 300

# 向当前前台窗口发送系统消息，免手动按 Win+Space 自动刷新重载词库
Add-Type -TypeDefinition '$csharpDef'
[ImeRefresh]::Reload()

# 弹出右下角系统通知气泡确认切换结果
Add-Type -AssemblyName System.Windows.Forms
`$n = New-Object System.Windows.Forms.NotifyIcon
`$n.Icon = [System.Drawing.SystemIcons]::Information; `$n.Visible = `$true
`$n.ShowBalloonTip(2000, '小鹤音形已切换', '当前模式：台湾正体 (CHT)', [System.Windows.Forms.ToolTipIcon]::Info)
Start-Sleep -Seconds 2; `$n.Dispose()
"@
[System.IO.File]::WriteAllText($chtPs1, $chtScript, [System.Text.UTF8Encoding]::new($true))

# 自动获取当前账号的真实桌面路径并创建快捷方式
$desk = (Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders").Desktop
$wsh = New-Object -ComObject WScript.Shell

$s1 = $wsh.CreateShortcut("$desk\Flypy_CHS.lnk")
$s1.TargetPath = "powershell.exe"
$s1.Arguments = "-WindowStyle Hidden -ExecutionPolicy Bypass -File `"$chsPs1`""
$s1.Save()

$s2 = $wsh.CreateShortcut("$desk\Flypy_CHT.lnk")
$s2.TargetPath = "powershell.exe"
$s2.Arguments = "-WindowStyle Hidden -ExecutionPolicy Bypass -File `"$chtPs1`""
$s2.Save()

# =========================================================================
# 第四步：立即执行一次繁体切换并刷新生效
# =========================================================================
Write-Host "`n=== 第四步：正在激活台湾正体模式 ===" -ForegroundColor Cyan
& $chtPs1
Write-Host "`n全部部署与更新操作已完成！" -ForegroundColor Green
Start-Sleep -Seconds 2
