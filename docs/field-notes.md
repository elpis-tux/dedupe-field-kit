# Field notes

Operational lessons from running these scans on a real Windows laptop.
Each one cost real time; all are baked into the scripts or written here
so you don't pay again.

## 1. Long scans die in interactive sessions — run them as SYSTEM tasks

Twice, a multi-hour hashing process running in a normal (even hidden)
PowerShell session was terminated with exit code `3221225786`
(`0xC000013A`, console/session teardown). The scan that finally completed
ran as a **scheduled task in the SYSTEM context with no window**, where
nothing the user does — closing windows, logging off, the shell
restarting — can take it down.

Recipe:

```powershell
$action  = New-ScheduledTaskAction -Execute 'powershell.exe' `
  -Argument '-NoProfile -ExecutionPolicy Bypass -File C:\Tools\Find-Duplicates.ps1 -Roots D:\Download'
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1)
$set     = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
             -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 6)
Register-ScheduledTask -TaskName 'DedupeScan' -Action $action -Trigger $trigger `
  -Settings $set -User 'SYSTEM' -RunLevel Highest
Start-ScheduledTask -TaskName 'DedupeScan'
```

Notes that matter:

- Without `-AllowStartIfOnBatteries -DontStopIfGoingOnBatteries`, the
  task silently stops (or never starts) the moment the laptop unplugs.
- The default execution time limit can kill a long scan; set it
  explicitly (6 h here).
- A task whose script path/arguments contain CJK characters can be
  mangled by `schtasks /create` argument parsing; the
  `Register-ScheduledTask` cmdlets above avoid that.

## 2. Scripts containing CJK string literals need a UTF-8 BOM

Windows PowerShell 5.1 reads BOM-less `.ps1` files as the system ANSI
codepage. A script that contains e.g. Chinese folder names in string
literals will silently corrupt those paths. Save such scripts as
**UTF-8 with BOM**. (This kit's scripts avoid non-ASCII literals for
exactly this reason.)

## 3. Keep-awake: the flag must be a real UInt32

```powershell
[Win32.Power]::SetThreadExecutionState([uint32]2147483649)  # on
[Win32.Power]::SetThreadExecutionState([uint32]2147483648)  # restore
```

Writing `0x80000001` looks equivalent and is not: PowerShell parses the
hex literal as a *signed* Int32 (negative), and the conversion to UInt32
throws. The failure is easy to miss — the scan runs, the laptop sleeps,
the scan stalls.

## 4. Never compare bytes in a per-byte PowerShell loop

A naive `$a[$i] -ne $b[$i]` loop over two multi-hundred-MB files is
effectively forever. Read in 1 MB chunks and use
`[System.Linq.Enumerable]::SequenceEqual` per chunk — orders of
magnitude faster, still exact. (Phase 3 of the download-folder scan
confirmed 36,472 groups this way.)

## 5. Files vanishing mid-scan is normal, not an error condition

On a live disk, chat apps rotate logs, downloads finish, temp files
disappear — all while you hash. Expect a few dozen read failures per
hundred thousand files (we saw 33–40 per run). Count them, log them,
move on. A file that can't be read simply never reaches the results.

## 6. Seed checkpoints across scans

Scanning `D:\Download\WeChat` in the afternoon and `D:\Download` in the
evening? The second scan seeded the first scan's checkpoint CSV and
skipped 129,023 already-hashed files — roughly an hour saved. Keep your
checkpoint CSVs; they are the most valuable artifact a scan produces.

## 7. Pre-allocated download files lie about progress

Not dedupe-specific, but learned the same day: some download clients
(Baidu Netdisk) pre-allocate the full file size and fill blocks in
place. File *size* never changes during such a download — watch the
*mtime*, and treat "the final filename appears" as the only completion
signal.
