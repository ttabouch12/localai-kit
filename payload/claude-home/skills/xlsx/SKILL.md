---
name: xlsx
description: Use to create, read, clean or analyze Excel/CSV spreadsheets (.xlsx, .csv) - budgets, trackers, data tables, formulas, charts.
---

# Spreadsheets (.xlsx / .csv)

Python: `__ROOT__\pyenv\Scripts\python.exe` with openpyxl and pandas. Outputs to `__ROOT__\workspace\outputs\`.

## Create with formulas and formatting
```python
from openpyxl import Workbook
from openpyxl.styles import Font, PatternFill, Alignment
from openpyxl.chart import BarChart, Reference
wb = Workbook(); ws = wb.active; ws.title = "Budget"
ws.append(["Item", "Monthly", "Yearly"])
for name, m in [("Rent", 900), ("Food", 400), ("Internet", 30)]:
    r = ws.max_row + 1; ws.append([name, m, f"=B{r}*12"])
last = ws.max_row; ws.append(["Total", f"=SUM(B2:B{last})", f"=SUM(C2:C{last})"])
for c in ws[1]: c.font = Font(bold=True, color="FFFFFF"); c.fill = PatternFill("solid", fgColor="305496")
for col in "BC":
    for c in ws[col][1:]: c.number_format = "#,##0"
ws.column_dimensions["A"].width = 18; ws.freeze_panes = "A2"
ch = BarChart(); ch.title = "Monthly"; ch.add_data(Reference(ws, min_col=2, min_row=1, max_row=last), titles_from_data=True)
ch.set_categories(Reference(ws, min_col=1, min_row=2, max_row=last)); ws.add_chart(ch, "E2")
wb.save(r"__ROOT__\workspace\outputs\budget.xlsx")
```
Use formulas for anything the user may change. Never hardcode computed totals.

## Read / analyze
```python
import pandas as pd
df = pd.read_excel(r"path.xlsx", sheet_name=None)      # dict of sheets
for n, d in df.items(): print(n, d.shape); print(d.head(10).to_string())
```
For big data: print `describe()`, group-bys and the top rows only, never the whole table.

## Verify
Re-open with openpyxl, print sheet names, dimensions and a few formulas. Formulas calculate when opened in Excel.

## Examples
- "Make a monthly budget sheet" -> create as above, verify, give path, open with `Start-Process`.
- "Clean this CSV and give me totals per customer" -> pandas: strip, dedupe, groupby, save `outputs\clean.xlsx` with a summary sheet.
