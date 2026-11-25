---
name: docx
description: Use to create, read or edit Word documents (.docx) - reports, letters, CVs, proposals, any document the user wants as a Word file.
---

# Word documents (.docx)

Python with python-docx: `__ROOT__\pyenv\Scripts\python.exe`. Save outputs in `__ROOT__\workspace\outputs\` unless the user names a path.

## Steps
1. Write the content plan first: title, headings, body, tables.
2. Write a script to `__ROOT__\workspace\scripts\make_<name>.py`, run it with the pyenv python.
3. Verify: re-open the file and print the headings and paragraph count (see Read below).
4. Tell the user the path. To show it: `Start-Process <path>` (opens Word).

## Create
```python
from docx import Document
from docx.shared import Pt, Cm
from docx.enum.text import WD_ALIGN_PARAGRAPH
doc = Document()
s = doc.styles["Normal"]; s.font.name = "Calibri"; s.font.size = Pt(11)
for sec in doc.sections: sec.left_margin = sec.right_margin = Cm(2.2)
doc.add_heading("Quarterly Report", level=0)
p = doc.add_paragraph("Prepared for "); p.add_run("Acme").bold = True
doc.add_heading("Summary", level=1)
doc.add_paragraph("First point", style="List Bullet")
t = doc.add_table(rows=1, cols=3); t.style = "Light Grid Accent 1"
for c, h in zip(t.rows[0].cells, ["Item", "Qty", "Price"]): c.text = h
for row in [("A", "2", "10"), ("B", "1", "5")]:
    cells = t.add_row().cells
    for c, v in zip(cells, row): c.text = v
doc.add_picture(r"__ROOT__\workspace\outputs\chart.png", width=Cm(15))  # optional
doc.add_page_break()
doc.save(r"__ROOT__\workspace\outputs\report.docx")
```

## Read / edit
```python
from docx import Document
d = Document(r"path.docx")
for p in d.paragraphs[:80]: print(p.style.name, "|", p.text[:120])
for p in d.paragraphs:                      # replace text, keep formatting of runs
    for r in p.runs: r.text = r.text.replace("OLD", "NEW")
d.save(r"path-edited.docx")                 # never overwrite the user's original
```

## PDF export
Word installed: `powershell -Command "$w=New-Object -ComObject Word.Application; $d=$w.Documents.Open('C:\path\a.docx'); $d.SaveAs2('C:\path\a.pdf',17); $d.Close(); $w.Quit()"`. Otherwise build the PDF with the pdf skill.

## Examples
- "Write a one-page cover letter for a DevOps job as Word" -> plan, script, save `outputs\cover-letter.docx`, verify, give path.
- "Fix typos in C:\docs\plan.docx" -> read paragraphs, edit runs, save `plan-fixed.docx`, list changes.
