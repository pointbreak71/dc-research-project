"""Small WordprocessingML helpers (standard library only) used by scripts/build_report.py to edit
the authors' Word draft and append the results section in the draft's own styles."""

import re
import struct
from xml.sax.saxutils import escape

NS_DRAWING = ('xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
              'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
              'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"')

BODY_PPR = '<w:pPr><w:pStyle w:val="NormalWeb"/><w:jc w:val="both"/></w:pPr>'


def para_text(p):
    return "".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", p))


def _run(text, bold=False, italic=False, size=None, color=None, br_before=False):
    rpr = ""
    if bold or italic or size or color:
        rpr = "<w:rPr>" + ("<w:b/>" if bold else "") + ("<w:i/>" if italic else "") + \
              (f'<w:color w:val="{color}"/>' if color else "") + \
              (f'<w:sz w:val="{size}"/><w:szCs w:val="{size}"/>' if size else "") + "</w:rPr>"
    br = "<w:br/>" if br_before else ""
    return f'<w:r>{rpr}{br}<w:t xml:space="preserve">{escape(text)}</w:t></w:r>'


def runs(text, size=None, color=None):
    """**bold** and _italic_ markup to runs."""
    out = []
    for part in re.split(r"(\*\*[^*]+\*\*)", text):
        if not part:
            continue
        if part.startswith("**"):
            out.append(_run(part[2:-2], bold=True, size=size, color=color))
        else:
            out.append(_run(part, size=size, color=color))
    return "".join(out)


def P(text, ppr=BODY_PPR, size=None, color=None):
    return f"<w:p>{ppr}{runs(text, size, color)}</w:p>"


def H1(text):
    return f'<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>{_run(text)}</w:p>'


def H2(text):
    rpr = '<w:rPr><w:rFonts w:ascii="Aptos Display" w:hAnsi="Aptos Display"/><w:color w:val="0F4761"/><w:sz w:val="22"/></w:rPr>'
    return (f'<w:p><w:pPr><w:pStyle w:val="Heading2"/><w:spacing w:before="360"/>{rpr}</w:pPr>'
            f'<w:r>{rpr}<w:t xml:space="preserve">{escape(text)}</w:t></w:r></w:p>')


def caption(label, text, keep_next=True):
    kn = "<w:keepNext/>" if keep_next else ""
    return (f'<w:p><w:pPr>{kn}<w:spacing w:before="120" w:after="80"/></w:pPr>'
            f'{_run(label + " ", bold=True, size=18)}{runs(text, size=18)}</w:p>')


def png_size(path):
    with open(path, "rb") as f:
        head = f.read(24)
    w, h = struct.unpack(">II", head[16:24])
    return w, h


def image(rid, docpr_id, path, width_in):
    w, h = png_size(path)
    cx = int(width_in * 914400)
    cy = int(cx * h / w)
    return (f'<w:p><w:pPr><w:keepNext/><w:spacing w:before="120" w:after="0"/><w:jc w:val="center"/></w:pPr><w:r><w:drawing>'
            f'<wp:inline distT="0" distB="0" distL="0" distR="0" {NS_DRAWING}><wp:extent cx="{cx}" cy="{cy}"/>'
            f'<wp:docPr id="{docpr_id}" name="Figure {docpr_id}"/>'
            f'<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
            f'<pic:pic><pic:nvPicPr><pic:cNvPr id="{docpr_id}" name="fig{docpr_id}.png"/><pic:cNvPicPr/></pic:nvPicPr>'
            f'<pic:blipFill><a:blip r:embed="{rid}"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
            f'<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="{cx}" cy="{cy}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>'
            f'</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>')


def table(header, rows, widths, left_cols=1, size=16):
    """Table in the draft's style: rules above and below, a rule under the header row."""
    total = sum(widths)
    grid = "".join(f'<w:gridCol w:w="{w}"/>' for w in widths)

    def cell(txt, i, head):
        jc = "left" if i < left_cols else "right"
        border = '<w:tcBorders><w:bottom w:val="single" w:sz="6" w:space="0" w:color="000000"/></w:tcBorders>' if head else ""
        body = _run(str(txt), bold=head, size=size) if head else runs(str(txt), size=size)
        return (f'<w:tc><w:tcPr><w:tcW w:w="{widths[i]}" w:type="dxa"/>{border}</w:tcPr>'
                f'<w:p><w:pPr><w:spacing w:before="20" w:after="20"/><w:jc w:val="{jc}"/></w:pPr>{body}</w:p></w:tc>')

    head = '<w:tr><w:trPr><w:tblHeader/></w:trPr>' + "".join(cell(h, i, True) for i, h in enumerate(header)) + "</w:tr>"
    body = "".join('<w:tr><w:trPr><w:cantSplit/></w:trPr>' + "".join(cell(v, i, False) for i, v in enumerate(r)) + "</w:tr>"
                   for r in rows)
    return (f'<w:tbl><w:tblPr><w:tblW w:w="{total}" w:type="dxa"/><w:tblBorders>'
            '<w:top w:val="single" w:sz="8" w:space="0" w:color="000000"/><w:left w:val="nil"/>'
            '<w:bottom w:val="single" w:sz="8" w:space="0" w:color="000000"/><w:right w:val="nil"/>'
            '<w:insideH w:val="nil"/><w:insideV w:val="nil"/></w:tblBorders><w:tblLayout w:type="fixed"/>'
            f'<w:tblLook w:val="04A0" w:firstRow="1" w:lastRow="0" w:firstColumn="1" w:lastColumn="0" w:noHBand="0" w:noVBand="1"/>'
            f'</w:tblPr><w:tblGrid>{grid}</w:tblGrid>{head}{body}</w:tbl>')


def replace_in_para(doc, find_text, new_text):
    """Replace find_text inside the paragraph that contains it. Tries a single <w:t> first; if the
    phrase spans runs, rebuilds the paragraph's runs as plain text (keeping pPr and a leading bold
    label run if present)."""
    paras = list(re.finditer(r"<w:p[ >].*?</w:p>", doc, flags=re.S))
    for mt in paras:
        p = mt.group(0)
        if find_text not in para_text(p):
            continue
        for tm in re.finditer(r"(<w:t[^>]*>)([^<]*)(</w:t>)", p):
            if find_text in tm.group(2):
                newp = p[:tm.start(2)] + tm.group(2).replace(find_text, escape(new_text)) + p[tm.end(2):]
                return doc[:mt.start()] + newp + doc[mt.end():]
        full = para_text(p).replace(find_text, new_text)
        return doc[:mt.start()] + rebuild_para(p, full) + doc[mt.end():]
    raise ValueError(f"not found: {find_text[:60]}")


def rebuild_para(p, text, label=None, lines=None):
    """Rebuild a paragraph's runs; keeps its <w:pPr>. `lines` = list of (text, bold) separated by breaks."""
    ppr = re.search(r"<w:pPr>.*?</w:pPr>", p, flags=re.S)
    ppr = ppr.group(0) if ppr else ""
    head = re.match(r"<w:p[^>]*>", p).group(0)
    if lines is None:
        lines = [(text, False)]
    body = "".join(_run(t, bold=b, br_before=(i > 0)) for i, (t, b) in enumerate(lines))
    return f"{head}{ppr}{body}</w:p>"


def set_para_lines(doc, find_text, lines):
    paras = list(re.finditer(r"<w:p[ >].*?</w:p>", doc, flags=re.S))
    for mt in paras:
        if find_text in para_text(mt.group(0)):
            return doc[:mt.start()] + rebuild_para(mt.group(0), None, lines=lines) + doc[mt.end():]
    raise ValueError(f"not found: {find_text[:60]}")


def insert_after_para(doc, find_text, new_xml_fn):
    """Insert XML after the paragraph containing find_text; new_xml_fn(paragraph_xml) -> xml."""
    for mt in re.finditer(r"<w:p[ >].*?</w:p>", doc, flags=re.S):
        if find_text in para_text(mt.group(0)):
            return doc[:mt.end()] + new_xml_fn(mt.group(0)) + doc[mt.end():]
    raise ValueError(f"not found: {find_text[:60]}")


# ---------------------------------------------------------------- styles of final-project.docx
DOC_PPR = '<w:pPr><w:ind w:left="0" w:firstLine="0"/></w:pPr>'


def Pd(text):
    """Body paragraph in final-project.docx's style (default paragraph style, no indent)."""
    return f"<w:p>{DOC_PPR}{runs(text)}</w:p>"


def caption_d(label, text, keep_next=True):
    kn = "<w:keepNext/>" if keep_next else ""
    return (f'<w:p><w:pPr>{kn}<w:spacing w:before="200" w:after="80"/><w:ind w:left="0" w:firstLine="0"/></w:pPr>'
            f'{_run(label + " ", bold=True, size=20)}{runs(text, size=20)}</w:p>')


def table_d(header, rows, widths, left_cols=1, size=18):
    """Table in final-project.docx's style: rules above and below the header row and under the last row."""
    total = sum(widths)
    grid = "".join(f'<w:gridCol w:w="{w}"/>' for w in widths)
    rule = '<w:{0} w:val="single" w:sz="8" w:space="0" w:color="000000"/>'

    def cell(txt, i, head, last):
        jc = "left" if i < left_cols else "right"
        b = (rule.format("top") + rule.format("bottom")) if head else (rule.format("bottom") if last else "")
        border = f"<w:tcBorders>{b}</w:tcBorders>" if b else ""
        body = _run(str(txt), bold=True, size=size) if head else runs(str(txt), size=size)
        return (f'<w:tc><w:tcPr><w:tcW w:w="{widths[i]}" w:type="dxa"/>{border}<w:vAlign w:val="center"/></w:tcPr>'
                f'<w:p><w:pPr><w:spacing w:before="40" w:after="40"/><w:ind w:left="0" w:firstLine="0"/>'
                f'<w:jc w:val="{jc}"/></w:pPr>{body}</w:p></w:tc>')

    head = ('<w:tr><w:trPr><w:cantSplit/><w:tblHeader/><w:jc w:val="center"/></w:trPr>' +
            "".join(cell(h, i, True, False) for i, h in enumerate(header)) + "</w:tr>")
    body = "".join('<w:tr><w:trPr><w:cantSplit/><w:jc w:val="center"/></w:trPr>' +
                   "".join(cell(v, i, False, n == len(rows) - 1) for i, v in enumerate(r)) + "</w:tr>"
                   for n, r in enumerate(rows))
    return (f'<w:tbl><w:tblPr><w:tblW w:w="{total}" w:type="dxa"/><w:jc w:val="center"/><w:tblLayout w:type="fixed"/>'
            '<w:tblCellMar><w:left w:w="80" w:type="dxa"/><w:right w:w="80" w:type="dxa"/></w:tblCellMar>'
            '<w:tblLook w:val="0000" w:firstRow="0" w:lastRow="0" w:firstColumn="0" w:lastColumn="0" w:noHBand="0" w:noVBand="0"/>'
            f'</w:tblPr><w:tblGrid>{grid}</w:tblGrid>{head}{body}</w:tbl>')
