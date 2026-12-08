# Method

## The funnel

```
all files
  │  group by exact byte size          (metadata only, reads nothing)
  ▼
same-size candidates                     (typically 60–80% eliminated)
  │  SHA-256, exactly once per file,
  │  journaled to a checkpoint CSV
  ▼
(size, hash) groups
  │  byte-for-byte compare against
  │  the group's keeper
  ▼
confirmed duplicate groups  →  results.json
```

## Why these choices

**Size first.** Two files with different sizes cannot be identical.
Grouping by size costs only directory metadata and removes the majority
of files from consideration before any content is read.

**Full SHA-256, once, no pre-hash.** Many tools hash the first/last few
KB as a cheap pre-filter. That optimizes for CPU-bound scans; on a real
consumer disk the bottleneck is I/O and process survival, not hashing
throughput. Hashing each candidate exactly once keeps the logic simple
and the checkpoint meaningful: one row per file, forever reusable across
later scans of overlapping trees (see `-SeedCheckpoint`).

**Byte-for-byte confirmation as the deletion gate.** SHA-256 collisions
are not a realistic accident — but "the file changed between scan and
delete", "the hash row belongs to a different file after a restore", and
plain operator error are. Comparing bytes immediately before a file is
allowed onto the deletion list removes the entire class of
hash-trusting mistakes for a few extra seconds of I/O.

**Checkpoint everything.** A scan of ~450k files took ~2.5 hours of
hashing. Twice, the hosting process died mid-run (see field-notes.md).
With per-file journaling, each restart cost minutes, not hours. The CSV
format is `"path",size,hash` — path quoted because real paths contain
commas; parsers must split size/hash from the right.

## Safety model

1. **Scan is read-only.** `Find-Duplicates.ps1` never modifies anything
   outside its own work directory.
2. **Deletion is a separate decision.** `Remove-Duplicates.ps1` runs
   in preview mode by default. To delete, pass `-Apply` after review.
   Both paths must be inside explicitly supplied scan roots, avoid links,
   and still match byte-for-byte. Do not apply while other programs are
   modifying the folders: comparison and deletion are not an atomic operation.
3. **One keeper per group, always.** The keeper is never in the deletion
   list; if the keeper has disappeared since the scan, the whole group
   is skipped.
4. **Protected paths.** Files managed by applications — Steam libraries,
   and apps that keep one folder per version (Quark, DingTalk ship the
   same DLL in a dozen version folders) — are never deleted
   individually. The duplicates there are real but the fix is
   uninstalling old versions, not surgery inside the app folder.
   Add extra exclusions via `-ProtectedPattern`.
5. **Audit log.** Every deleted path is recorded, so the operation can
   be reviewed afterwards.
6. **Known exclusions.** Zero-byte files (nothing to reclaim) and live
   database files (`db_storage`, `*.db*` of chat apps) are excluded from
   scanning entirely.

## Honest limitations

- PowerShell is not fast. A compiled tool (Czkawka, rmlint) will finish
  the same scan sooner. This kit trades speed for zero dependencies and
  resumability.
- A seeded checkpoint is trusted: if a file's content changed at the
  same path after the seed scan, it is not re-hashed. The byte-for-byte
  phase still protects deletions, because it compares live bytes.
- Byte comparison uses the first file of a group as keeper. Keeper
  choice is arbitrary; all confirmed members are byte-identical by
  construction.
