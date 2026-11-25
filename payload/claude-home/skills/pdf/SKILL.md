---
name: pdf
description: Use to read, extract, merge, split, fill or create PDF files.
---

# PDF files

Python: `__ROOT__\pyenv\Scripts\python.exe` with pypdf, pdfplumber, reportlab. Outputs to `__ROOT__\workspace\outputs\`.

## Read text / tables
```python
import pdfplumber
with pdfplumber.open(r"path.pdf") as pdf:
    print(len(pdf.pages), "pages")
    for i, p in enumerate(pdf.pages[:5], 1):
        print("--- page", i); print((p.extract_text() or "")[:2000])
        for t in p.extract_tables(): print(t[:10])
```
Scanned PDF (no text): render a page to PNG and look at it (vision), or tell the user OCR is needed.

## Merge / split / rotate
```python
from pypdf import PdfReader, PdfWriter
w = PdfWriter()
for f in [r"a.pdf", r"b.pdf"]:
    for pg in PdfReader(f).pages: w.add_page(pg)
w.write(r"__ROOT__\workspace\outputs\merged.pdf")
r = PdfReader(r"a.pdf"); w = PdfWriter(); w.add_page(r.pages[0].rotate(90)); w.write(r"page1.pdf")
```

## Fill form fields
```python
r = PdfReader(r"form.pdf"); print(r.get_fields().keys())
w = PdfWriter(clone_from=r); w.update_page_form_field_values(w.pages[0], {"Name": "Ali"}, auto_regenerate=False)
w.write(r"form-filled.pdf")
```

## Create
```python
from reportlab.lib.pagesizes import A4
from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, Table
from reportlab.lib.styles import getSampleStyleSheet
st = getSampleStyleSheet()
doc = SimpleDocTemplate(r"__ROOT__\workspace\outputs\report.pdf", pagesize=A4)
doc.build([Paragraph("Report", st["Title"]), Spacer(1, 12), Paragraph("Body text.", st["BodyText"]),
           Table([["Item", "Qty"], ["A", "2"]])])
```

## Examples
- "Summarize this PDF" -> extract text page by page, summarize in 5-8 bullets.
- "Merge all PDFs in Downloads\invoices" -> list files sorted by name, merge, give path.
