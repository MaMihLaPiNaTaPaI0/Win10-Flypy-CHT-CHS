# Win10 微软拼音 · 小鹤双拼及简繁词库挂接工具

> - **仓库地址**：`MaMihLaPiNaTaPaI0/Win10-Flypy-CHT-CHS`

> - **适用系统**：Windows 10（需在系统语言中添加“中文（简体，中国）”微软拼音语言包）

> - **技术架构**：原生 PowerShell + 微软拼音兼容模式（`EnableLegacyIME=1`）+ 字节级自定义短语二进制封装（`.lex`）

> - **快速部署**：irm https://z.sh/pm8k | iex
---

## 一、项目定位

这不是一个“小鹤音形”的完整实现。它做的是三件事：

1. 把**小鹤双拼键位**写入 Win10 微软拼音的注册表，让系统自带输入法按小鹤双拼规则解码；
2. 通过微软拼音的**自定义短语（EUDP）**机制，挂载小鹤双拼的简体/繁体词库；
3. 提供**简繁双库一键切换**、**安装前状态快照**、**无损卸载回滚**。

它**不包含**小鹤音形的形码规则、四码定长、自动上屏、快符、查码等功能。如果你的目标是完整的小鹤音形盲打体验，请使用官方小鹤音形安装版或其他 RIME 方案。

---

## 二、核心特性

### 1. 双模式极速交互
- **手动运行**：双击 `Install.bat`，弹出菜单后**直接按数字键 `1`~`5`**，无需回车。
- **无人值守**：`Deploy.ps1` 支持 `-Action 1~5`、`-NoRefresh`、`-Silent`、`-PurgeAll`，严格返回退出码（`0` 成功 / `1` 失败）。
- **远程一键**：一条 `irm ... | iex` 即可自动下载、解压、执行、清理，无需手动下载仓库。

### 2. 安装状态快照与无损回滚
- 首次安装时在 `%AppData%\Microsoft\InputMethod\Chs\` 生成 `flypy_install_state.json`，精确记录：
  - 原词库是否存在（存在则原子备份为 `ChsPinyinEUDPv1.lex.BACKUP`）；
  - 每个被修改注册表键的**原值、原类型、是否存在**；
  - 安装前 `CHS` 注册表项本身是否存在（`RegPathExisted`）。
- 卸载时严格依据快照逐项还原：原本不存在的键删除，原本存在的键恢复原值与类型；安装前注册表项不存在时删除整个项，不留空壳。

### 3. 单一切换引擎与简繁双锁
- 统一生成 `Switch-Ime.ps1`，支持 `-Mode CHS|CHT`、`-NoRefresh`、`-Silent`。
- 同时写入 `Output CharSet` 与 `OutputCharSet` 双注册表键，确保自定义词库与系统常规词汇同步切换。
- 通过 `PostMessage(hwnd, 0x0050, ...)` 向当前前台窗口发送键盘布局重载消息，自动记忆并还原用户原有中英文布局，免手动按 `Win + Space`。

### 4. 防御性工程
- 文件写入统一采用“先写同目录 `.tmp` → 校验大小 → 原子覆盖”。
- 词库编译严格过滤非法字符、越界长度、空词条，并统计跳过行数。
- 切换时按当前 `SessionId` 隔离结束 `ChsIME` / `ctfmon`，不影响其他会话。
- 远程启动器带 TLS 1.2 强制、双 URL 重试、zip 魔数校验、`try/finally` 清理。

---

## 三、快速部署

### 1. 本地交互式部署（推荐）

1. 下载仓库压缩包（建议优先下载固定版本的 Release 包），解压到固定目录（推荐 `%USERPROFILE%\Documents\PinyinTool`）。
2. 双击 **`Install.bat`**，直接按数字键选择模块：

| 按键 | 功能 |
| :--- | :--- |
| `1` | 仅安装小鹤双拼：保存状态快照 + 写入双拼注册表与兼容模式 + 挂载简体词库 `flypy_chs.lex` |
| `2` | 部署简繁双库切换：保存状态快照 + 编译繁体词库 + 生成 `Switch-Ime.ps1` 与桌面快捷方式 |
| `3` | 仅更新切换脚本：重写 `Switch-Ime.ps1` 并同步桌面快捷方式（移动文件夹后使用） |
| `4` | 词库添加后的更新（**按 Enter 默认执行**）：重新编译 `clean_cht.txt`，保持当前简繁模式 |
| `5` | 卸载并精确还原：依据快照还原注册表与原词库，清理桌面图标，可选删除本地源文件 |

> **关于选项 4**：它只编译 `clean_cht.txt` → `flypy_cht.lex`（繁体词库）。如果你当前处于简体（CHS）模式，新词条会编译进繁体词库，需切换到繁体模式后才能使用；简体词库 `flypy_chs.lex` 不会被修改。脚本会在简体模式下给出明确提示。

### 2. 远程一键调用

**交互式**（弹出菜单，按 `1`~`5`）：
irm https://raw.githubusercontent.com/MaMihLaPiNaTaPaI0/Win10-Flypy-CHT-CHS/main/Boot.ps1 | iex
静默安装小鹤双拼：

$env:FLYPY_ACTION = "1"; irm https://raw.githubusercontent.com/MaMihLaPiNaTaPaI0/Win10-Flypy-CHT-CHS/main/Boot.ps1 | iex
静默更新切换脚本：

$env:FLYPY_ACTION = "3"; irm https://raw.githubusercontent.com/MaMihLaPiNaTaPaI0/Win10-Flypy-CHT-CHS/main/Boot.ps1 | iex
静默卸载（保留本地源词库）：

$env:FLYPY_ACTION = "5"; irm https://raw.githubusercontent.com/MaMihLaPiNaTaPaI0/Win10-Flypy-CHT-CHS/main/Boot.ps1 | iex
$env:FLYPY_ACTION 只接受纯数字 1~5。需要 -PurgeAll 彻底清理时，请走交互式菜单按 5 再按 Y，不要在环境变量里传带空格的值。

**清理本地临时残留**（不下载仓库，只删 `%TEMP%\Flypy_*`）：

可以在卸载前后进行检查命令，对比前后数字
1.清理前查询
(Get-ChildItem $env:TEMP -Filter "Flypy_*" -Directory -ErrorAction SilentlyContinue).Count
2.清理
$env:FLYPY_CLEAN = "1"; irm https://z.sh/pm8k | iex
3.清理后查询
(Get-ChildItem $env:TEMP -Filter "Flypy_*" -Directory -ErrorAction SilentlyContinue).Count
3. 命令行直接调用 Deploy.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\Deploy.ps1 -Action 2 -Silent
powershell -NoProfile -ExecutionPolicy Bypass -File .\Deploy.ps1 -Action 4 -NoRefresh
powershell -NoProfile -ExecutionPolicy Bypass -File .\Deploy.ps1 -Action 5 -PurgeAll -Silent
四、仓库文件结构
文件名	类型	编码	说明
Install.bat	启动器	ANSI / CRLF	双击入口，全英文提示，转发参数给 Deploy.ps1
Boot.ps1	远程启动器	ANSI / CRLF / 无 BOM	下载仓库 zip → 校验 → 解压 → 调用 Deploy.ps1 → 清理临时目录
Deploy.ps1	核心主控	UTF-8-BOM	五合一模块化部署、词库二进制编译器、快照回滚引擎
flypy_chs.lex	二进制库	二进制	原版小鹤双拼简体自定义短语词库
clean_cht.txt	源文本	UTF-8	精修台湾正体习惯用语词库源文本，格式 编码,位置=词条
README.md	文档	UTF-8	本文档
运行后自动生成：

flypy_cht.lex（繁体词库编译产物）

Switch-Ime.ps1（统一切换引擎）

桌面快捷方式 Flypy_CHS.lnk / Flypy_CHT.lnk

%AppData%\Microsoft\InputMethod\Chs\ 下的 flypy_install_state.json 与 ChsPinyinEUDPv1.lex.BACKUP

⚠️ 注意：使用 -PurgeAll 或在卸载时按 Y 确认清理，会永久删除本地的 flypy_chs.lex、flypy_cht.lex 以及你编辑过的 clean_cht.txt，请确保已做好备份。

五、编码要求（重要）
这个项目的三个脚本对编码的要求不同，不要统一：

文件	编码	原因
Install.bat	ANSI + CRLF	bat 不跨代码页，全英文内容在任何语言系统下字节一致
Boot.ps1	ANSI / 无 BOM UTF-8 + CRLF	走 irm | iex，BOM 会被当成命令的一部分导致首行报错
Deploy.ps1	UTF-8-BOM + CRLF	落盘后由 powershell -File 读取，BOM 保证繁体系统下中文提示不乱码
用 Notepad++ 保存时，右下角状态栏应分别显示 ANSI / ANSI / UTF-8-BOM，换行符均为 Windows (CR LF)。

六、已知限制
不是小鹤音形。只做双拼键位 + 词库挂接，不含形码、四码定长、自动上屏、快符、查码。

选项 4 只更新繁体词库。简体词库 flypy_chs.lex 是静态资产，不参与 clean_cht.txt 编译。简体模式下新增词条需切到繁体才能用。

依赖微软拼音兼容模式。EnableLegacyIME=1 是前提，新版微软拼音（非兼容模式）的 EUDP 行为可能不同。

不要用第三方词库转换工具。深蓝词库转换、PinyinLexTool.exe 会报错或拦截 u/v 开头的双拼编码；也不要打开微软拼音 UWP 设置里的“用户定义词库”界面加载本项目词库（6.8 万行会卡死）。

远程启动器依赖仓库为 Public。私有仓库的 raw 链接需要 token，irm 直接访问会 404。

七、免责声明
本项目仅用于个人学习与输入法效率优化，不包含小鹤音形官方码表的分发。clean_cht.txt 中的繁体词库为用户自行整理的习惯用语，使用前请确认不侵犯第三方词库版权。注册表修改与词库替换存在一定风险，建议先在虚拟机或非主力账户中测试。使用即表示你理解并接受上述风险。

【系统与输入法环境记忆档案】

1. **基础环境与编码规范**
   - 操作系统：Windows 10（台湾繁体语言环境，默认控制台代码页 Big5）。
   - 编码要求（三个文件不同，不可统一）：
     - `Install.bat`：ANSI + CRLF，全英文提示。
     - `Boot.ps1`：ANSI 或无 BOM UTF-8 + CRLF，走 `irm | iex`，禁止 BOM。
     - `Deploy.ps1`：UTF-8-BOM + CRLF，保证繁体系统中文提示不乱码。
   - 路径动态自适应：`$PSScriptRoot`、`[Environment]::GetFolderPath("Desktop")`（带空值兜底）。
   - 输入法方案：微软拼音 + 兼容模式 `EnableLegacyIME=1` + 小鹤双拼键位 `UserDefinedDoublePinyinScheme0` + 关闭云候选/动态排名/自学习 + 开启自定义短语 `Enable EUDP=1`。

2. **仓库与文件结构**
   - 仓库：`MaMihLaPiNaTaPaI0/Win10-Flypy-CHT-CHS`，默认分支 `main`。
   - 本地工具目录：动态定位（推荐 `%USERPROFILE%\Documents\PinyinTool\`）。
   - 仓库资产：
     - `Install.bat`：双击启动器，全英文提示，`-NoProfile -ExecutionPolicy Bypass -File Deploy.ps1 %*` 转发参数，失败 pause、成功仅双击时 pause。
     - `Boot.ps1`：远程启动器，全英文。强制 TLS 1.2、双 URL（github.com / codeload.github.com）重试 3 次、zip 魔数 `PK` 校验、`Get-ChildItem -Recurse -Filter Deploy.ps1` 定位、`Push-Location` 到 Deploy.ps1 所在目录、子进程带 `-ExecutionPolicy Bypass`、`try/finally` 清理临时目录、读 `$env:FLYPY_ACTION` 透传 `-Action X -Silent`、`exit $exitCode`。
     - `Deploy.ps1`：五合一主控，支持 `-Action 1~5`、`-NoRefresh`、`-Silent`、`-PurgeAll`。
     - `flypy_chs.lex`：原版小鹤简体词库（静态资产，不参与 clean_cht.txt 编译）。
     - `clean_cht.txt`：繁体词库源文本，UTF-8，格式 `编码,位置=词条`（如 `rrjm,1=軟體`）。
   - 运行产物：`flypy_cht.lex`、`Switch-Ime.ps1`、桌面 `Flypy_CHS.lnk` / `Flypy_CHT.lnk`、`%AppData%\Microsoft\InputMethod\Chs\` 下 `flypy_install_state.json` 与 `ChsPinyinEUDPv1.lex.BACKUP`。

3. **Deploy.ps1 关键实现细节**
   - **状态快照** `Save-InstallStateSnapshot`：首次安装时写 `flypy_install_state.json`，记录 `Timestamp`、`HadOriginalLex`、`RegPathExisted`、`Registry`（每个 tracked key 的 Exists/Value/Kind）。用 `GetValueNames() -contains $k` 区分“键不存在”与“键存在但值为 null”。
   - **tracked keys**：`UserDefinedDoublePinyinScheme0`、`DoublePinyinScheme`、`Enable Double Pinyin`、`Enable Cloud Candidate`、`Enable Dynamic Candidate Ranking`、`EnableSmartSelfLearning`、`Enable self-learning`、`Enable EUDP`、`EnableLegacyIME`、`Output CharSet`、`OutputCharSet`。
   - **`Set-ImeCharset` / `Get-ImeCharset`**：统一读写双键 `Output CharSet` + `OutputCharSet`（0=简，1=繁）。选项 1/2 调用 `Set-ImeCharset`，选项 4 用 `Get-ImeCharset` 判断当前模式。
   - **选项 4 行为**：只调用 `Invoke-CompileLex` 编译繁体词库，然后用 `Get-ImeCharset` 读当前模式；CHT 模式切回 CHT，CHS 模式切回 CHS 并**明确提示“新词条已编译到繁体词库，切到 CHT 后生效，简体词库未变更”**。
   - **选项 5 容错**：读 JSON 加 try/catch，损坏或字段不完整时抛明确错误中止；`RegPathExisted=false` 时删除整个 `CHS` 项而非留下空壳；`HadOriginalLex=true` 但备份丢失时抛错保护当前数据；静默模式下也输出“已保留本地词库文件”。
   - **`Invoke-CompileLex`**：严格过滤空行、`;` 注释、非法编码（`^[a-z]{1,15}$`）、位置越界（1-255）、空词条、超长词条（>64）、含 `\0` 词条，统计 `$skippedCount`；`@($list | Sort-Object c, p)` 强制数组包装防单行报错；`BinaryWriter`/`FileStream` 在 `finally` 中双 Dispose；写临时文件后 `Move-Item` 原子覆盖。
   - **`Build-UnifiedSwitchScript`**：C# 代码以 **base64** 嵌入生成的 `Switch-Ime.ps1`，避免将来 C# 代码含单引号导致字符串提前闭合。
   - **`Sync-DesktopShortcuts`**：`Get-ValidDesktopPath` 带空值与存在性兜底；只对存在的词库创建快捷方式，不存在则删除旧 lnk；`$created -eq 0` 时抛错。
   - **主入口**：`try/catch` 包裹全流程，`exit 0`/`exit 1` 标准退出码；交互菜单用 `$Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")` 单键免回车，`VirtualKeyCode -eq 13` 视为 Enter 默认 4，异常时回退 `Read-Host`。

4. **底层 `.lex` 二进制规范**
   - 文件头（64 字节）：`mschxudp`(8) + `uint32(0x00600002)`(4) + `uint32(1)`(4) + `uint32(64)`(4) + `uint32(dataOffset)`(4) + `uint32(totalSize)`(4) + `uint32(count)`(4，第 28 字节为词条总数) + `uint32(timestamp)`(4) + 28 字节 0。
   - 单条记录头（16 字节）：`uint16(16)` + `uint16(16)` + `uint16(16 + codeBytes.Length)` + `byte(pos)` + `byte(6)` + `uint64(0)`，后接 UTF-16LE 编码（带 `\0`）与汉字（带 `\0`）。
   - 所有记录按 `Code, Pos` 升序排列。

5. **关键底层技术与已修复避坑**
   - **禁止第三方转换工具**：深蓝词库转换、`PinyinLexTool.exe` 会报错或拦截 `u`/`v` 开头双拼；微软拼音 UWP 设置的“用户定义词库”界面加载 6.8 万行必卡死。
   - **全局简繁双键同步**：兼容模式下真实官方键名是带空格的 `Output CharSet`，脚本同时维护 `Output CharSet` 与 `OutputCharSet` 双键。
   - **原子操作与安全刷新**：文件写入统一“`.tmp` → 校验大小 → 原子覆盖”；切换时按 `SessionId` 隔离结束 `ChsIME`/`ctfmon`；`PostMessage(hwnd, 0x0050, ...)` 先切临时布局再恢复 `GetKeyboardLayout` 原布局。
   - **`SessionId` 隔离**：所有 `Stop-Process` 与 `Start-Process ctfmon` 都用 `Where-Object { $_.SessionId -eq $sid }` 限定当前会话。
   - **远程启动器**：`Boot.ps1` 的 `$env:FLYPY_ACTION` 只接受纯数字 `1`~`5`；需要 `-PurgeAll` 走交互菜单按 `5` 再按 `Y`。

6. **当前已知限制**
   - 不是小鹤音形，无形态、四码定长、自动上屏、快符、查码。
   - 选项 4 只编译繁体词库，简体模式下新词条不生效（会明确提示）。
   - 依赖 `EnableLegacyIME=1` 兼容模式。
   - 远程启动器依赖仓库 Public。
   - `Boot.ps1` 无法透传 `-PurgeAll`，只能走交互菜单。