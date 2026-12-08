# dedupe-field-kit

English | [中文版](README.zh-CN.md)

A field-tested duplicate-file cleanup kit for **very large, messy Windows
folder trees** — the kind where a scan takes hours, the process gets killed
twice, and deleting the wrong copy breaks an app.

Pure PowerShell 5.1 (built into Windows 10/11). No installs, no runtimes,
no admin rights needed for your own folders.

## Why another duplicate finder?

The core algorithm is deliberately *not* new — group by size, hash,
compare (Czkawka, rmlint and dupeGuru all do this well, and are faster).
This kit exists for the parts those tools don't cover, learned by running
real scans over **448,454 files / 653 GB** on a live machine:

| Problem in the field | What this kit does |
|---|---|
| Scan killed mid-run (session ends, reboot, crash) — hours of hashing lost | Every hash is appended to a **checkpoint CSV** the moment it's computed. Restart = resume. |
| Hash collision paranoia before deleting personal files | A file is only deletable after a **byte-for-byte confirmation** against the keeper. Hash match alone is never enough. |
| "Duplicates" inside Steam / app version folders | Results are **categorized**; protected app-internal paths are never deleted file-by-file. |
| Delete first, regret later | Scan and delete are separate tools. Deletion defaults to preview, compares live file contents again when applying, and records deletions in an **audit log**. |
| Long scans must survive the user closing windows / logging off | Run it as a **SYSTEM scheduled task** — recipe in [docs/field-notes.md](docs/field-notes.md). |

## The method

1. **Group by exact size.** Unique size ⇒ cannot have a duplicate. Most
   files are eliminated without reading a single byte.
2. **SHA-256, once per candidate.** No partial/pre-hash tricks: each
   same-size file is hashed exactly once, and the result is journaled to
   disk immediately.
3. **Byte-for-byte confirmation.** Candidates sharing size + hash are
   compared chunk-by-chunk against the group's keeper. Only confirmed
   copies are reported.

Details and the reasoning: [docs/method.md](docs/method.md)

## Usage

```powershell
# 1. Scan (read-only; safe to interrupt and re-run — it resumes)
powershell -ExecutionPolicy Bypass -File .\scripts\Find-Duplicates.ps1 `
  -Roots 'D:\Download','D:\Downloads'

# Results:  %TEMP%\dedupe-scan\results.json  (plus scan.log, hashes.csv)

# 2. Dry-run the deletion and read it
.\scripts\Remove-Duplicates.ps1 -ResultsFile $env:TEMP\dedupe-scan\results.json -Roots 'D:\Download','D:\Downloads'

# 3. Delete for real (only if the preview looks right)
.\scripts\Remove-Duplicates.ps1 -ResultsFile $env:TEMP\dedupe-scan\results.json -Roots 'D:\Download','D:\Downloads' -Apply
```

Both commands take the same absolute local roots as the scan. Old reports still work. Without `-Apply`, nothing is deleted. With it, the script rechecks live bytes and skips changed, linked, out-of-scope, or protected entries. Do not apply while another program is modifying the folders.

Re-scanning an overlapping tree? Seed the new scan with the old checkpoint
so nothing is hashed twice:

```powershell
.\scripts\Find-Duplicates.ps1 -Roots 'D:\' -SeedCheckpoint $env:TEMP\dedupe-scan\hashes.csv
```

## Field results (real runs, 2026-12)

| Scan | Files | Duplicates confirmed | Reclaimed |
|---|---|---|---|
| Chat-app storage (WeChat/Weixin) | 157,724 | 9,857 groups / 20,162 files | **13.23 GB** |
| Download folders | 448,454 | 36,472 groups / 64,785 files | **11.95 GB** found, 8.29 GB deleted* |

\* The rest was app-internal duplicates (Steam, Quark, DingTalk version
folders) — deliberately left untouched. Full notes:
[examples/field-results.md](examples/field-results.md)

## Read before you run it on a big tree

[docs/field-notes.md](docs/field-notes.md) — the operational lessons:
why interactive sessions kill long scans (`0xC000013A`), the SYSTEM-task
recipe with battery settings, the UTF-8 BOM trap for scripts containing
CJK paths, why per-byte comparison loops are hopeless, and more.

## 中文摘要

一套在真实大目录（44.8 万文件）上跑通的 Windows 重复文件清理作业包。
方法：先按文件大小分组（大小唯一的不读内容）→ 对同大小文件各算一次
SHA-256 并逐条落盘存档（进程被杀、重启都能断点续跑）→ 逐字节复核后生成报告。扫描与删除是两个独立脚本：删除需人工看报告确认，软件内部目录
（Steam、夸克、钉钉等）永不逐个删，每组保留一份并留完整删除清单。
零依赖，只用 Windows 自带的 PowerShell 5.1。

## License

MIT
