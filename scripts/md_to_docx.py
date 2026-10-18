#!/usr/bin/env python3
"""把最新设计文档 MD 转成 Word（spec 全文转储版）。
⚠ 注意：`胶片相机App设计说明.docx`（给外部看的精编叙述版）由
`node scripts/create-design-docx.js <输出路径>` 生成，两个脚本输出不同内容；
除非明确要 spec 全文转储，否则不要运行本脚本覆盖该文件。"""
import re
from pathlib import Path
from docx import Document
from docx.shared import Pt, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH

SRC = Path("docs/superpowers/specs/2026-10-18-胶片相机App-design.md")
DST = Path("胶片相机App设计说明.docx")

text = SRC.read_text(encoding="utf-8")
lines = text.splitlines()

doc = Document()

# 基础样式：中文友好的字体与字号
style = doc.styles["Normal"]
style.font.name = "PingFang SC"
style.font.size = Pt(10.5)

def add_heading(t, level):
    h = doc.add_heading(t, level=level)
    for run in h.runs:
        run.font.color.rgb = RGBColor(0x33, 0x33, 0x33)
    return h

def flush_table(tbl_lines):
    """把连续的 markdown 表格行渲染成 Word 表格。"""
    rows = []
    for ln in tbl_lines:
        cells = [c.strip() for c in ln.strip().strip("|").split("|")]
        # 跳过分隔行 |---|---|
        if all(re.fullmatch(r":?-{2,}:?", c or "---") for c in cells):
            continue
        rows.append(cells)
    if not rows:
        return
    ncols = max(len(r) for r in rows)
    table = doc.add_table(rows=len(rows), cols=ncols)
    table.style = "Light Grid Accent 1"
    for i, r in enumerate(rows):
        for j in range(ncols):
            cell = table.cell(i, j)
            cell.text = r[j] if j < len(r) else ""
            for p in cell.paragraphs:
                for run in p.runs:
                    run.font.size = Pt(9)
                    if i == 0:
                        run.font.bold = True
    doc.add_paragraph("")  # 表后空行

i = 0
first_h1_done = False
while i < len(lines):
    ln = lines[i]

    # 表格块
    if ln.lstrip().startswith("|"):
        tbl = []
        while i < len(lines) and lines[i].lstrip().startswith("|"):
            tbl.append(lines[i])
            i += 1
        flush_table(tbl)
        continue

    # 标题
    m = re.match(r"^(#{1,4})\s+(.*)", ln)
    if m:
        level = len(m.group(1))
        t = m.group(2).strip()
        if level == 1 and not first_h1_done:
            # 文档大标题
            p = doc.add_heading(t, level=0)
            p.alignment = WD_ALIGN_PARAGRAPH.CENTER
            first_h1_done = True
        else:
            add_heading(t, min(level, 4))
        i += 1
        continue

    # 分隔线
    if re.fullmatch(r"\s*-{3,}\s*", ln):
        i += 1
        continue

    # 列表
    if re.match(r"^\s*[-*]\s+", ln):
        t = re.sub(r"^\s*[-*]\s+", "", ln)
        doc.add_paragraph(t, style="List Bullet")
        i += 1
        continue
    if re.match(r"^\s*\d+\.\s+", ln):
        t = re.sub(r"^\s*\d+\.\s+", "", ln)
        doc.add_paragraph(t, style="List Number")
        i += 1
        continue

    # 代码块原样收进等宽段
    if ln.strip().startswith("```"):
        i += 1
        while i < len(lines) and not lines[i].strip().startswith("```"):
            p = doc.add_paragraph()
            run = p.add_run(lines[i])
            run.font.name = "Menlo"
            run.font.size = Pt(9)
            i += 1
        i += 1
        continue

    # 普通段落
    if ln.strip():
        doc.add_paragraph(ln.strip())
    i += 1

doc.save(DST)

# 校验
from docx import Document as D2
check = D2(DST)
print(f"PASSED: {DST} 段落数={len(check.paragraphs)} 表格数={len(check.tables)}")
