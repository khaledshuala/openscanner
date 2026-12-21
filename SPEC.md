# OpenScanner — SPEC (v1.0)

Open-source, fully local document scanner for Android (tested target: Samsung phones).
No account, no cloud, no analytics. All documents stay in the app's private storage
until the user exports them.

## 1. Inputs
| Input | Source | Validation |
|---|---|---|
| Camera scan (multi-page) | Google ML Kit Document Scanner (on-device, Play services module) | result paths must exist and be non-empty JPEGs |
| Gallery import | ML Kit scanner gallery mode, or `image_picker` fallback | same |
| Page edits | filter enum, rotation 0..3 quarter turns, reorder, delete | enum parsed defensively; rotation `% 4` |
| Rename | free text | trimmed, 1..120 chars, path-unsafe chars stripped only in export filenames |

## 2. Outputs
| Output | Detail |
|---|---|
| PDF | one page per scan, A4 (auto portrait/landscape) or original size; quality High / Email (≤1600 px, q70) |
| JPG / PNG | one file per page |
| ZIP | all pages as JPG |
| Share | Android share sheet (Gmail, WhatsApp, Drive …) |
| Print | Android print service (any printer / Save as PDF) |
| Save to device | Storage Access Framework dialog, no storage permission needed |

## 3. Image pipeline (pure Dart, runs in a background isolate)
1. ML Kit: edge detection, perspective correction ("flattening"), auto-capture, and the
   **Clean** tool that erases fingers, stains and marks (full scanner mode).
2. OpenScanner filters on top of the original:
   - `original` — untouched
   - `auto` — percentile contrast stretch
   - `magic` — background estimation (max-filter + blur at low resolution) and division:
     removes shadows and uneven light, whitens paper, keeps stamps/signatures in colour
   - `gray` — same as magic on luminance
   - `bw` — magic gray + Otsu threshold (crisp text, small files)
   - `lighten` — gamma brighten for dark photos
3. Rotation by quarter turns. Max processed edge 3500 px (OOM guard).

## 4. Storage schema
```
<appDocs>/openscanner/
  docs/<docId>/meta.json        # ScanDocument JSON, schemaVersion = 1
  docs/<docId>/orig/<pageId>.jpg
  docs/<docId>/out/<pageId>.jpg # rendered (filter + rotation)
```
`ScanDocument{schemaVersion,id,title,createdAt,updatedAt,pages[]}`
`ScanPage{id,filter,rotation,renderKey}`

## 5. State transitions
`scanning → importing (copy to orig/) → rendering → saved`. A page whose `out/` file is
missing or whose `renderKey` is stale is re-rendered lazily.

## 6. Unified errors
All service calls return `Result<T>`; failures carry
`{ success:false, errorCode, message (Arabic, user friendly), debugContext }`.
Codes: `ERR_SCANNER_UNAVAILABLE, ERR_SCAN_CANCELLED, ERR_IMAGE_DECODE, ERR_STORAGE_IO,
ERR_META_CORRUPT, ERR_EXPORT_FAILED, ERR_SHARE_FAILED, ERR_PRINT_FAILED, ERR_NOT_FOUND`.

## 7. Out of scope (v1)
- Cloud sync, accounts, servers of any kind
- OCR / searchable PDF (ML Kit OCR has no Arabic; planned with Tesseract in v2)
- Manual re-crop after the scan (crop is done in the scanner preview)
- Password-protected PDFs, signatures, iOS/desktop builds

## 8. Pre-mortem (top 5 failure modes → guard)
1. **Scanner module missing / no Play services / first use offline** → catch
   `PlatformException`, fall back to `image_picker` + OpenScanner filters, explain in Arabic.
2. **OOM on large photos (Samsung 50–200 MP)** → decode in isolate, downscale to 3500 px
   before any filtering, process one page at a time.
3. **Corrupted metadata after app kill mid-write (Android kills background apps)** →
   atomic write (`meta.json.tmp` → rename), corrupt docs skipped and reported, not crashing the list.
4. **Race conditions (double tap export, filter changes while rendering)** → single
   serialising lock in `DocumentStore`; render keys make late results harmless.
5. **Cache files deleted by OS (scanner returns files in cache dir)** → pages are copied
   into private app storage immediately after the scan, before any processing.
