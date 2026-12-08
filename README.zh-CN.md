# dedupe-field-kit（中文版）

[English](README.md) | 中文版

一套在真实环境中跑通的重复文件清理作业包，专为**超大、杂乱的 Windows
文件夹树**设计——那种一次扫描要跑几个小时、进程中途被杀两次、删错一份
就把软件弄坏的场景。

纯 PowerShell 5.1（Windows 10/11 自带）。零安装、零运行时依赖，扫自己
的文件夹不需要管理员权限。

## 为什么又做一个查重工具？

核心算法刻意*不*求新——按大小分组、哈希、比对（Czkawka、rmlint、
dupeGuru 都做得很好，而且更快）。这套工具补的是它们没覆盖的部分，
来自在真实机器上对 **448,454 个文件 / 653 GB** 的实测：

| 实战中的问题 | 本工具的做法 |
|---|---|
| 扫描进程中途被杀（会话结束、重启、崩溃），几小时哈希白算 | 每个哈希算完**立刻追加写入断点 CSV**，重启 = 续跑 |
| 删个人文件前对哈希碰撞不放心 | 文件只有在与保留份**逐字节比对**一致后才有资格被删；只有哈希相同永远不够 |
| Steam / 软件版本文件夹里的「重复」 | 结果先**分类**；受保护的软件内部路径永不逐个删文件 |
| 先删了再后悔 | 扫描与删除是两个独立工具。默认只预览，正式删除前重新比对当前文件内容，并写**删除审计清单** |
| 长扫描要熬过用户关窗口、注销 | 挂成 **SYSTEM 计划任务**在后台跑——配方见 [docs/field-notes.md](docs/field-notes.md) |

## 方法

1. **先按字节大小精确分组。** 大小唯一的文件不可能有副本，绝大多数
   文件不读一个字节就被排除。
2. **每个候选文件只算一次 SHA-256。** 不用首尾预哈希之类的技巧：
   每个同大小文件恰好哈希一次，结果立即落盘存档。
3. **逐字节确认。** 大小与哈希都相同的候选，与本组的保留份逐块
   比对，只有确认一致的才进入报告。

细节与取舍理由：[docs/method.md](docs/method.md)

## 用法

```powershell
# 1. 扫描（只读；随时可中断，重跑自动续跑）
powershell -ExecutionPolicy Bypass -File .\scripts\Find-Duplicates.ps1 `
  -Roots 'D:\Download','D:\Downloads'

# 结果：%TEMP%\dedupe-scan\results.json（另有 scan.log、hashes.csv）

# 2. 先试运行删除，认真看一遍
.\scripts\Remove-Duplicates.ps1 -ResultsFile $env:TEMP\dedupe-scan\results.json -Roots 'D:\Download','D:\Downloads'

# 3. 正式删除（只在确认预览后运行）
.\scripts\Remove-Duplicates.ps1 -ResultsFile $env:TEMP\dedupe-scan\results.json -Roots 'D:\Download','D:\Downloads' -Apply
```

两个命令都要填扫描时使用的本地绝对路径。旧报告仍可用。不加 `-Apply` 不删除；正式运行时，内容已变、链接路径、超出扫描范围或受保护的文件会被跳过。请勿在其他程序正在修改文件夹时正式运行。

重扫有重叠的目录树？把上次的断点文件喂给新扫描，一个文件都不重复哈希：

```powershell
.\scripts\Find-Duplicates.ps1 -Roots 'D:\' -SeedCheckpoint $env:TEMP\dedupe-scan\hashes.csv
```

## 实测战绩（真实运行，2026-12）

| 扫描范围 | 文件数 | 确认重复 | 腾出空间 |
|---|---|---|---|
| 聊天软件存储目录（微信） | 157,724 | 9,857 组 / 20,162 个文件 | **13.23 GB** |
| 下载文件夹 | 448,454 | 36,472 组 / 64,785 个文件 | 发现 **11.95 GB**，实际删除 8.29 GB* |

\* 其余是软件内部重复（Steam、夸克、钉钉的版本文件夹），刻意未动。
完整记录：[examples/field-results.md](examples/field-results.md)

## 在大目录上跑之前先读

[docs/field-notes.md](docs/field-notes.md)——实战教训：为什么交互会话
会杀掉长扫描（`0xC000013A`）、带电池设置的 SYSTEM 任务配方、含中文
路径的脚本必须存 UTF-8 BOM、为什么逐字节循环比对慢到不可用，等等。

## 许可证

MIT
