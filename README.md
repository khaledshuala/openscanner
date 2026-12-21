# OpenScanner

Open-source document scanner for Android that runs entirely on your phone.
No account, no cloud, no ads, no tracking.

## Features
- **Smart scanner** (Google ML Kit, on-device): automatic edge detection, perspective
  flattening, auto-capture, multi-page, and a **Clean** tool that erases fingers, stains and marks.
- **Enhancement filters** (pure Dart, open source): Auto, Magic colour (shadow removal,
  white paper, coloured stamps kept), Gray, Black & White (Otsu), Lighten. Rotate pages.
- **Documents**: multi-page, reorder by drag, add pages later, rename, search, delete.
- **Export**: PDF (A4 or image size), JPG, PNG, ZIP; high quality or small size for e-mail.
- **Share** to any app (Gmail, WhatsApp, Drive…), **print** to any printer, **save** anywhere
  via the system file picker (no storage permission).
- Arabic RTL interface, light/dark theme.

## Privacy
Scans live in the app's private storage (`allowBackup=false`) and only leave the phone
when you share or save them.

## Fallback
Without Google Play services the app falls back to the normal camera / gallery and applies
its own filters (no automatic crop).

## Build
```bash
flutter pub get
flutter test
flutter build apk --release   # signed with android/key.properties if present, else debug keys
```
See `SPEC.md` for the specification, storage schema and failure analysis.

## License
MIT
