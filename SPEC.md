# OpenScanner — SPEC (v1.0 → v1.3)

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

---

## 9. v1.1 additions
- Page editors: manual 4-corner crop + perspective warp; eraser strokes + automatic removal of intruding objects (skin mask touching the border → push-pull inpaint); colour sliders (brightness, contrast, shadows, saturation, warmth, sharpness) with an Auto button.
- PDF import (rasterised at 200 dpi) and convert to JPG/PNG/ZIP/PDF.
- Grid/list views, sorting, settings screen, persistent SAF save folder, in-app updates from GitHub Releases (`khaledshuala/openscanner`, https only, prefers an `arm64` asset, `.part` download + size check).
- `PageEdits` is part of `renderKey` via an FNV fingerprint, so any edit invalidates the cached render.

## 10. v1.2 additions
- **Bent pages:** `CropQuad` carries optional edge mid-points; warp adds Coons-blended quadratic bumps in rectified space. Auto-detection scans the edge mid-points of the found page.
- **Tilted pages:** `PageEdits.angle` (−20..20°). `detectSkew` uses a projection profile (±15°); auto-deskew on import only when 0.5° < |angle| < 15°.
- **Merge:** `mergeDocuments(ids, title)` copies originals, renders and OCR text into a new document; sources stay untouched. Multi-select can also export several documents as one file.
- **Folders:** `folders.json` (id, name, parentId, createdAt); `ScanDocument.folderId`; schemaVersion 2 (v1 docs load with folderId = null). Deleting a folder moves its documents and sub-folders to the parent.
- **OCR:** Tesseract (bundled tessdata_fast ara/eng/deu) through a native MethodChannel on one background thread. Text is stored per page in `text/<pageId>.json` with the page's `renderKey`; a mismatch marks it stale and re-queues it.
- **Assistant:** fully local, no LLM. Normalisation (Arabic letters, digits, umlauts), cross-language synonyms, BM25-like ranking, intent parsing (find / amount / date / contact) and extraction of amounts, dates, IBANs, phones and e-mails. Read-aloud via the phone TTS.
- **Views:** grid, list, large; sort by modified/created/name/pages/size, ascending or descending; group by none/month/folder.
- **Languages:** Arabic (source keys), English and German via `tr()`; setting `system|ar|en|de`; the app rebuilds with the right text direction.

### Out of scope (v1.2)
- Cloud sync, accounts, online LLMs, handwriting recognition, iOS/desktop builds.

### Pre-mortem (v1.2)
1. OCR blocks the UI or crashes on huge pages → single native worker thread, pages rendered ≤ 3500 px, errors become `ERR_OCR_FAILED` and the page is skipped.
2. Stale text after edits → text stored with renderKey; mismatch = re-OCR.
3. Merge or folder delete half-done after a crash → atomic writes under the store lock; sources never modified during merge.
4. Old v1 documents after upgrade → schemaVersion 2 reads v1 JSON with defaults; newer schemas are rejected, not misread.
5. Missing translation → `tr()` falls back to Arabic; tests check en/de key parity and placeholders.

## 11. v1.3 — Fill & sign
**Inputs:** a rendered page; the user's taps, text and choices; "My details" (`profile.json`); saved signatures (`signatures/<id>.png` + `index.json`, app-private support folder); OCR words with boxes (Tesseract `RIL_WORD`).
**Outputs:** `ScanPage.form` (JSON key `form`): a list of annotations, each anchored at a normalised point:
- `text` (text, font sans/serif/mono/hand, size as a fraction of page width, ARGB colour, bold, align start/center/end; the anchor is the left edge, centre or right edge),
- `mark` (check/cross/dot, size, colour),
- `sign` (signature id, width fraction, angle −45..45°).
The form is **not** part of `renderKey`: editing it never re-renders the scan. Quarter turns rotate the anchors. Display and export use one painter (`FormPainter`), so the exported file looks like the editor; composites are cached by render key + form fingerprint.

**Auto fill:** OCR words → lines → label phrases (de/en/ar, composite first: "Name/Vorname", "Straße/Hausnr.", "PLZ/Wohnort", "Ort/Datum", then single fields) → value from the profile placed after the label (before it for Arabic labels), sized to the label and shrunk to fit before the next label. A label only counts when it ends with ":" or is followed by empty room. Fields that already have writing are skipped. Missing values are listed, never invented. Every proposal goes through a review list (keep / untick / edit) and the whole fill is one undo step.

**Profile suggestions:** IBANs (mod-97 checked), e-mails, "12345 City", "…straße 5", and "Label: value" lines from OCR text. Shown with their source documents; the user picks.

**Signatures:** drawn (smoothed strokes → trimmed transparent PNG) or lifted from a photo (local paper level per 32 px block, soft alpha, trim). Kept only in the app.

### Out of scope (v1.3)
Real PDF form fields (AcroForm), digital/qualified e-signatures, handwriting recognition, cloud sync of the profile.

### Pre-mortem (v1.3)
1. Wrong value in a legal form → nothing is added without review; values come only from the user's confirmed profile.
2. Label false positives in body text → label must end with ":" or have empty room after it; whole-word matches only.
3. Signature leaks → stored in app-private storage, never in exports unless placed; deleting it removes it from future composites.
4. Text in the export differs from the screen → one painter for editor, thumbnails and export; composite tests check pixels.
5. Rotation or re-crop breaks placement → anchors are normalised and turn with the page; re-cropping keeps them (user can move them).
