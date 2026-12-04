"""Build reports/final-project-results.docx from the authors' draft reports/final-project.docx
(a copy of ../final-project.docx): the results are inserted under the three existing Section 6
headings. Nothing else in the document is changed.

Usage: python3 -I scripts/build_report.py      (standard library only; run plot_results.py first)
"""

import re
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import docx_tools as X  # noqa: E402
from results_text import section_xml  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "reports" / "final-project.docx"
DST = ROOT / "reports" / "final-project-results.docx"
FIGS = ("fig1_base.png", "fig2_curtailment.png", "fig3_urgent.png", "fig4_generation.png")
HEADINGS = {"no_gen": "NPV of fixed and firm contracts – no generation",
            "gen": "NPV of fixed and firm contracts – with generation",
            "sens": "Sensitivity of results to curtailable hours and share of urgent work"}


def main():
    with zipfile.ZipFile(SRC) as z:
        files = {n: z.read(n) for n in z.namelist()}
    doc = files["word/document.xml"].decode("utf8")

    rels = files["word/_rels/document.xml.rels"].decode("utf8")
    nxt = max(int(x) for x in re.findall(r'Id="rId(\d+)"', rels)) + 1
    figs = {}
    for name in FIGS:
        rid = f"rId{nxt}"; nxt += 1
        files[f"word/media/results_{name}"] = (ROOT / "outputs" / "figures" / name).read_bytes()
        rels = rels.replace("</Relationships>",
                            f'<Relationship Id="{rid}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
                            f'Target="media/results_{name}"/></Relationships>')
        figs[name] = (rid, ROOT / "outputs" / "figures" / name)
    files["word/_rels/document.xml.rels"] = rels.encode("utf8")
    ct = files["[Content_Types].xml"].decode("utf8")
    if 'Extension="png"' not in ct:
        ct = ct.replace('<Default Extension="xml"', '<Default Extension="png" ContentType="image/png"/><Default Extension="xml"')
    files["[Content_Types].xml"] = ct.encode("utf8")

    for key, heading in HEADINGS.items():
        doc = X.insert_after_para(doc, heading, lambda p, key=key: section_xml(key, figs))
    files["word/document.xml"] = doc.encode("utf8")

    with zipfile.ZipFile(DST, "w", zipfile.ZIP_DEFLATED) as z:
        for n, b in files.items():
            z.writestr(n, b)
    print("wrote", DST)


if __name__ == "__main__":
    main()
