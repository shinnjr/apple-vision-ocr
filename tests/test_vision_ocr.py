"""Integration and hygiene tests for apple-vision-ocr."""

from __future__ import annotations

import json
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SWIFT_SRC = ROOT / "Sources" / "vision_ocr.swift"

FIXTURE_GEN_SWIFT = r"""
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3 else { exit(2) }
let outPng = URL(fileURLWithPath: args[1])
let outPdf = URL(fileURLWithPath: args[2])

func drawTextImage(text: String, width: Int, height: Int) -> CGImage {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 42, nil)
    let attrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrStr)
    ctx.textPosition = CGPoint(x: 36, y: 55)
    CTLineDraw(line, ctx)
    return ctx.makeImage()!
}

let img1 = drawTextImage(text: "HELLO VISION OCR 2026", width: 800, height: 150)
let img2 = drawTextImage(text: "SECOND PAGE SAMPLE 99", width: 800, height: 150)

if let dest = CGImageDestinationCreateWithURL(outPng as CFURL, UTType.png.identifier as CFString, 1, nil) {
    CGImageDestinationAddImage(dest, img1, nil)
    CGImageDestinationFinalize(dest)
}

var mediaBox = CGRect(x: 0, y: 0, width: 800, height: 150)
if let pdf = CGContext(outPdf as CFURL, mediaBox: &mediaBox, nil) {
    pdf.beginPDFPage(nil)
    pdf.draw(img1, in: mediaBox)
    pdf.endPDFPage()
    pdf.beginPDFPage(nil)
    pdf.draw(img2, in: mediaBox)
    pdf.endPDFPage()
    pdf.closePDF()
}
"""


class TestAppleVisionOCR(unittest.TestCase):
    tmp_dir: tempfile.TemporaryDirectory[str]
    bin_path: Path
    sample_png: Path
    sample_pdf: Path

    @classmethod
    def setUpClass(cls) -> None:
        cls.tmp_dir = tempfile.TemporaryDirectory()
        tmp = Path(cls.tmp_dir.name)
        cls.bin_path = tmp / "vision-ocr"
        subprocess.run(
            ["swiftc", "-O", str(SWIFT_SRC), "-o", str(cls.bin_path)],
            check=True,
        )
        gen_src = tmp / "make_fixture.swift"
        gen_bin = tmp / "make_fixture"
        gen_src.write_text(FIXTURE_GEN_SWIFT, encoding="utf-8")
        subprocess.run(["swiftc", str(gen_src), "-o", str(gen_bin)], check=True)
        cls.sample_png = tmp / "sample.png"
        cls.sample_pdf = tmp / "sample.pdf"
        subprocess.run([str(gen_bin), str(cls.sample_png), str(cls.sample_pdf)], check=True)

    @classmethod
    def tearDownClass(cls) -> None:
        cls.tmp_dir.cleanup()

    def test_help_version_and_missing_file(self) -> None:
        h = subprocess.run([str(self.bin_path), "--help"], capture_output=True, text=True, check=False)
        self.assertEqual(h.returncode, 0)
        self.assertIn("vision-ocr", h.stdout)

        v = subprocess.run([str(self.bin_path), "--version"], capture_output=True, text=True, check=False)
        self.assertEqual(v.returncode, 0)
        self.assertEqual(v.stdout.strip(), "1.0.0")

        missing = subprocess.run(
            [str(self.bin_path), str(self.sample_png) + ".missing"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(missing.returncode, 1)

    def test_ocr_png_and_pdf_json(self) -> None:
        png_res = subprocess.run(
            [str(self.bin_path), str(self.sample_png), "1", "150", "fast"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(png_res.returncode, 0, png_res.stderr)
        self.assertIn("HELLO", png_res.stdout.upper())
        self.assertIn("2026", png_res.stdout)

        pdf_p1 = subprocess.run(
            [str(self.bin_path), str(self.sample_pdf), "1", "150", "fast", "--json"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(pdf_p1.returncode, 0, pdf_p1.stderr)
        data1 = json.loads(pdf_p1.stdout)
        self.assertEqual(data1["pages_total"], 2)
        self.assertEqual(data1["pages_processed"], 1)
        self.assertEqual(data1["level"], "fast")
        self.assertIn("HELLO", data1["text"].upper())

        pdf_p2 = subprocess.run(
            [str(self.bin_path), str(self.sample_pdf), "2", "150", "fast", "--json"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(pdf_p2.returncode, 0, pdf_p2.stderr)
        data2 = json.loads(pdf_p2.stdout)
        self.assertEqual(data2["pages_processed"], 2)
        self.assertIn("SECOND", data2["text"].upper())

    def test_repo_has_zero_dashes_and_zero_private_strings(self) -> None:
        banned_dashes = ("\u2014", "\u2013")
        secret_patterns = (
            re.compile(r"\x2fUsers\x2f[A-Za-z0-9._-]+"),
            re.compile(r"\b100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+\b"),
            re.compile(r"\b(?:sk_live|sk_test|gho_|ghp_|xoxb-|AKIA)[A-Za-z0-9_-]{8,}\b"),
        )
        for path in ROOT.rglob("*"):
            if not path.is_file() or ".git" in path.parts or "__pycache__" in path.parts:
                continue
            text = path.read_text(encoding="utf-8", errors="ignore")
            for ch in banned_dashes:
                self.assertNotIn(ch, text, f"Banned dash {ch!r} found in {path}")
            for pat in secret_patterns:
                m = pat.search(text)
                if m is not None:
                    self.fail(f"Disallowed literal {m.group(0)!r} found in {path}")


if __name__ == "__main__":
    unittest.main()
