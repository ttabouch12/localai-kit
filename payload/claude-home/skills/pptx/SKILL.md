---
name: pptx
description: Use to create or edit PowerPoint presentations (.pptx) - slide decks, pitch decks, talks, reports as slides.
---

# Presentations (.pptx)

Python: `__ROOT__\pyenv\Scripts\python.exe` with python-pptx. Outputs to `__ROOT__\workspace\outputs\`.

## Steps
1. Outline first: one line per slide (title + 3-5 bullets max). Show the outline if the deck is long.
2. Build with a consistent look: same fonts, one accent color, 16:9.
3. Verify: re-open, print each slide's title and bullet count.

## Create
```python
from pptx import Presentation
from pptx.util import Inches, Pt
from pptx.dml.color import RGBColor
prs = Presentation(); prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
ACCENT = RGBColor(0x30, 0x54, 0x96)
def title_slide(t, sub):
    s = prs.slides.add_slide(prs.slide_layouts[0]); s.shapes.title.text = t; s.placeholders[1].text = sub
def bullets(t, items):
    s = prs.slides.add_slide(prs.slide_layouts[1]); s.shapes.title.text = t
    s.shapes.title.text_frame.paragraphs[0].font.color.rgb = ACCENT
    tf = s.placeholders[1].text_frame; tf.clear()
    for i, it in enumerate(items):
        p = tf.paragraphs[0] if i == 0 else tf.add_paragraph(); p.text = it; p.font.size = Pt(22)
def image(t, path):
    s = prs.slides.add_slide(prs.slide_layouts[5]); s.shapes.title.text = t
    s.shapes.add_picture(path, Inches(1.5), Inches(1.6), height=Inches(5.3))
title_slide("Home Lab Plan", "November 2026")
bullets("Goals", ["Back up phones nightly", "Monitor the Pi", "One dashboard"])
prs.save(r"__ROOT__\workspace\outputs\deck.pptx")
```
Charts: make a PNG with matplotlib (`plt.savefig(..., dpi=200)`) and add with `image()`.

## Read
```python
from pptx import Presentation
for i, s in enumerate(Presentation(r"path.pptx").slides, 1):
    print(i, [sh.text_frame.text[:80] for sh in s.shapes if sh.has_text_frame])
```

## Examples
- "Make a 6-slide deck about our Docker setup" -> outline, build, verify, give path, `Start-Process` it.
