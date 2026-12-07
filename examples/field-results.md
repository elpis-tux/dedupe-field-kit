# Field results

Two real runs on the same Windows laptop (2026-12-07), using exactly the
scripts in this repo. Aggregate numbers only — no filenames.

Context: the drive (731.7 GB) started the day at 78.7 GB free and ended
at 131.86 GB free. Deduplication contributed 21.5 GB of that; the rest
came from emptying the recycle bin (32.71 GB) and removing installer
archives whose apps were already installed.

## Run 1 — chat-app storage folders

Folders where a messaging app stores every received/forwarded file —
the same attachment is stored again on every forward, so duplication is
extreme.

| | |
|---|---|
| Files enumerated | 157,724 |
| Same-size candidates hashed | ~129,000 |
| Confirmed groups (byte-verified) | 9,857 |
| Duplicate files deleted | 20,162 |
| **Reclaimed** | **13.23 GB** |
| Deletion failures | 0 |

Notable: one 0.6 MB cache file existed in **486 copies**; several
300+ MB presentation decks existed in 2–4 copies each.

## Run 2 — download folders (`Download` + a second downloads folder)

| | |
|---|---|
| Files enumerated | 448,454 |
| Same-size candidates | 368,653 (129,023 hashes reused from Run 1's checkpoint) |
| Confirmed groups | 36,472 |
| Duplicate files | 64,785 |
| Total duplicate bytes | 11.95 GB |

Split by category — the step most tools skip:

| Category | Size | Files | Action |
|---|---|---|---|
| User files (documents, archives, media) | 8.71 GB | 46,176 | Deleted 45,485 → **8.29 GB reclaimed**; 664 skipped (inside protected folders), 27 failed (in use) |
| App-internal (Steam library 1.15 GB; Quark/DingTalk multi-version DLLs, e.g. one DLL ×27 copies) | 3.24 GB | 18,609 | **Left untouched** — managed by the apps; deleting individual files risks breaking updates |

## Timeline honesty

Run 2's hashing phase took ~87 minutes *with* the seeded checkpoint
(~129k files skipped) and ~2.5 hours of wall time across restarts
without it. The first two attempts died with the interactive session
(`0xC000013A`) before the SYSTEM-task recipe in
[docs/field-notes.md](../docs/field-notes.md) was adopted; the
checkpoint journal is what made those deaths cheap.
