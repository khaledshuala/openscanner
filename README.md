# OpenScanner

Open-source document scanner for Android that runs entirely on your phone.
No account, no cloud, no ads, no tracking.

**Developer:** Khaled Ahmed (خالد أحمد)

## Download
Get the latest APK from [Releases](https://github.com/khaledshuala/openscanner/releases/latest).
The app checks this page for updates and installs new versions itself.

## Features
- **Smart scanner** (Google ML Kit, on-device): edge detection, perspective flattening,
  multi-page, and a Clean tool for stains and intruding objects. Normal camera, gallery
  and PDF/image import are available too.
- **Page tools:** 4-corner and curved crop for bent pages, automatic and manual straightening,
  removal of intruding objects (fingers, hands) with an eraser or automatically,
  colour and light sliders with an Auto button, filters (Auto, Magic colour, Gray, B&W, Lighten).
- **Documents:** folders, merge several documents into one file, reorder pages, rename.
- **Views:** grid, list or large; sort by date, name, pages or size; group by month or folder.
- **Text reading (OCR) and assistant:** Tesseract reads Arabic, English and German on the phone.
  Search all text and ask questions such as "How much was the electricity bill?";
  amounts, dates, IBANs and phone numbers are extracted. Read-aloud. Nothing leaves the phone.
- **Export:** PDF, JPG, PNG, ZIP; high quality or small size for e-mail. Share, print,
  or save to a fixed folder in phone storage.
- **Interface:** Arabic, English and German; light and dark theme.

## Privacy
Scans live in the app's private storage (`allowBackup=false`) and only leave the phone
when you share or save them. The internet permission is used only to check for updates.

## Build
```bash
flutter pub get
flutter test
flutter build apk --release --split-per-abi   # signed with android/key.properties if present
```
See `SPEC.md` for the specification, storage schema and failure analysis.

## License
MIT © 2026 Khaled Ahmed
