#!/usr/bin/env python3
"""Write a one-page test PDF with one AcroForm text field, for test.sh.

Usage: make_test_pdf.py OUT.pdf
"""
import sys

objs = [
    b"<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [5 0 R] >> >>",
    b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R"
    b" /Resources << /Font << /F1 6 0 R >> >> /Annots [5 0 R] >>",
    None,  # content stream, below
    b"<< /Type /Annot /Subtype /Widget /FT /Tx /T (ethyx-test-field)"
    b" /Rect [72 650 300 680] /P 3 0 R /F 4 >>",
    b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
]
text = b"BT /F1 18 Tf 72 760 Td (ETHYX DocuSeal add-on test) Tj ET"
objs[3] = b"<< /Length %d >>\nstream\n" % len(text) + text + b"\nendstream"

out = bytearray(b"%PDF-1.7\n")
offsets = []
for i, body in enumerate(objs, start=1):
    offsets.append(len(out))
    out += b"%d 0 obj\n" % i + body + b"\nendobj\n"
xref = len(out)
out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1)
for off in offsets:
    out += b"%010d 00000 n \n" % off
out += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, xref)

with open(sys.argv[1], "wb") as f:
    f.write(out)
