# Append-only save journal: stop rewriting the whole notebook on every save

## Intent
Today every autosave (1.2 s after the user stops drawing) re-encodes and rewrites the whole `notebook.json`: 15 MB for
the 50k-stroke sample board, ~400 ms of encoding in release, even when only one stroke was added. The user's complaint is
the disk-write volume. Goal: a save writes only what changed since the previous save; the full file is rewritten rarely
(compaction).

Measured on the sample board (release): read 5 ms, JSON decode ~230 ms, encode ~400 ms, 15.2 MB, 50k strokes, 494k points.

## Goals
- A save appends a small record (one stroke ≈ a few KB) to `journal.bin` in the notebook folder instead of rewriting
  `notebook.json`.
- Compaction (full `notebook.json` rewrite + journal reset) only when the journal exceeds
  `max(256 KB, 25 % of notebook.json size)`, or when a change cannot be expressed as a delta. Never forced on every close.
- Every reader of a notebook sees base + journal: `NotebookIO.read` is the single read path (editor open, library
  fallback listing, `LibraryStore.load`, rename, duplicate), so replay lives there.
- Crash safety: a torn last record (power loss mid-append) is detected and ignored, earlier records survive; a journal
  left over from an older base (crash between writing the new base and resetting the journal) is ignored.
- Existing notebooks (no journal) load unchanged; `notebook.json` keeps its current format. Old app versions reading a
  folder that has a journal would miss the journal's changes — acceptable (no downgrade path promised), but the base must
  stay readable by them (only add optional keys).

## Non-goals
- No lazy/partial loading; open still decodes the full base (plus replay).
- No binary/compressed base format (could come later).
- No change to undo, rendering, or the editor's in-memory model.

## Design (chosen approach A; B = chunk files, C = binary whole-file were rejected: B still rewrites 60–240 KB per stroke
and needs a z-order scheme; C still rewrites everything, only ~4× smaller)

### Files
- `notebook.json`: base snapshot, same format plus an optional `journalBase: UUID` key (new id on every full write).
- `journal.bin`: header `"INKJ"` + version UInt8 + base UUID (16 bytes), then records framed as
  `[UInt32 LE payload length][UInt32 LE CRC32 of payload][payload]`, payload = JSON of one `JournalRecord`.
- Replay: read base; if `journal.bin` exists and its base UUID == base `journalBase`, apply records in order, stopping at
  the first truncated / CRC-mismatched / undecodable record. Mismatch or bad header → ignore the whole journal.

### Records (Codable, small)
- Page delta: page id, removed stroke ids, removed element ids, added strokes with their index in the new page, added
  elements with index, optional new page meta (background, paperColor, size). Applied with `PageDiff`'s existing
  semantics (remove ids, then insert at ascending indices) — removed content itself is never stored, only ids.
- Notebook header/structure: title, modified, kind, and the page order as ids, plus full `Page` payloads for pages that
  did not exist in the previous saved state. Emitted when title/kind change or pages are added/removed/reordered.
- If a page's surviving strokes or elements change relative order (violates `PageDiff`'s invariant), emit the full page
  as a structure record (or compact) — correctness over size.

### Diffing
- Keep an in-memory copy of the last state successfully persisted (base + journal) — copy-on-write, cheap. On save, diff
  it against the current notebook per page (by page id).
- The comparison must be strict: a stroke counts as unchanged only if id, kind, color, width, style AND points are equal
  (`PageDiff.sameContent` only checks the point count, which is fine for undo but not for persistence). Elements compare
  with `==`.
- The persisted-state mirror, the journal byte offset and the base size belong to one writer object per folder, used only
  on the notebook's serial I/O queue (`NotebookEditor.ioQueue`), so async and sync saves stay ordered.
- After a failed write the mirror is not advanced; the next save diffs from the last good state. Before appending, if the
  file is longer than the last known-good offset (earlier torn write), truncate to that offset first.

### Writes
- Journal append: open, seek to end, write the framed record, `synchronize()`. Then write `meta.json` (small) and
  `thumb.png` as today.
- Full write (`NotebookIO.write`, used by compaction, library create/import, rename, duplicate, samples): write
  `notebook.json` atomically with a fresh `journalBase`, then delete `journal.bin`. Rename/duplicate read via the
  replaying `NotebookIO.read` then full-write, so they compact naturally.
- Duplicate copies the folder (journal included) before rewriting — still consistent.

## Testing (InkNoteCore)
- Round trip: random edit sequences (add/erase/split strokes, lasso move = new ids, recolor, add/move/resize/delete
  text and image elements, page add/delete/reorder/meta change, title change) with a save after each step; reading the
  folder back equals the in-memory notebook every time; bytes written per single-stroke save stay small.
- Compaction triggers at the threshold and leaves no journal; no compaction on plain close below threshold.
- Torn tail (truncate the file mid-record, garbage CRC) → earlier records kept; next append truncates the garbage.
- Stale journal (base UUID mismatch) ignored; missing/garbage header ignored; legacy notebook without journal loads.
- Strict diff: same id + same point count but moved points is persisted.
- Rename / duplicate of a notebook with a pending journal keep the journal's content.
- Benchmark line (not an assertion): bytes written and ms per save on a 50k-stroke board, journal vs full.

## Left to the builder
Exact Codable shapes, writer type name, whether diffing runs on the I/O queue or main (it is O(strokes), a few ms), CRC
implementation (`zlib` is available via `import zlib`? if not, a small table-based CRC32), threshold constants placement.
