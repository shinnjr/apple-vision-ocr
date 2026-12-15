# apple-vision-ocr

Zero-dependency macOS command-line OCR using Apple Vision (`VNRecognizeTextRequest`) and PDFKit.

Turns multi-page PDFs and images into clean UTF-8 text or structured JSON using Apple's built-in Vision framework and Neural Engine, without Python libraries, Tesseract binaries, or taking GPU memory away from your local LLM server.

## Why build this

Running OCR through Python wrappers or sending scanned pages to a local vision LLM ties up gigabytes of unified memory and blocks GPU inference. On macOS, `VNRecognizeTextRequest` is already installed on every machine and runs independently. Compiling a 230-line Swift binary gives you fast OCR that composes cleanly inside shell pipelines and batch workers.

## Quickstart

Compile and install to `~/.local/bin/vision-ocr`:

```bash
git clone https://github.com/shinnjr/apple-vision-ocr.git
cd apple-vision-ocr
./scripts/install.sh
```

Or compile directly:

```bash
swiftc -O Sources/vision_ocr.swift -o ~/.local/bin/vision-ocr
```

## Usage

```bash
# Plain UTF-8 text (first 8 pages, 150 DPI, accurate mode)
vision-ocr invoice.pdf

# Custom page cap, DPI, and recognition speed
vision-ocr scan.pdf 20 200 fast

# Flag syntax and structured per-page JSON
vision-ocr scan.pdf --max-pages 4 --dpi 180 --level accurate --json

# Multi-language recognition
vision-ocr receipt.png --langs en-US,es-ES
```

Environment variables:

- `VISION_OCR_LEVEL`: Default recognition level (`accurate` or `fast`, default `accurate`).
- `VISION_OCR_LANGS`: Comma-separated BCP-47 language codes (default `en-US`).

## Verification

The test suite compiles `Sources/vision_ocr.swift`, renders real PNG and multi-page PDF fixtures via CoreGraphics and AppKit, verifies OCR output in both text and `--json` modes, and checks repository hygiene:

```bash
python3 -m unittest discover -s tests -v
```

## License

All Rights Reserved (Source-Available, View-Only). See [LICENSE](LICENSE).
