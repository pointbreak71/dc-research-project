"""Build reports/final_report_adjusted3.docx from the authors' draft reports/final_report_adjusted2.docx:
  1. consistency edits (GPUs switched off when there is no grid supply; base case is firm in year 5
     and 144 curtailed hours; construction start years);
  2. append Section 7 Results, written from the CSVs in outputs/ and the figures in outputs/figures/.

Usage: python3 -I scripts/build_report.py      (standard library only; run plot_results.py first)
"""

import csv
import re
import shutil
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import docx_tools as X  # noqa: E402
from results_text import results_xml  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "reports" / "final_report_adjusted2.docx"
DST = ROOT / "reports" / "final_report_adjusted3.docx"


def edits(doc):
    # 4.2: construction start years used in the runs
    doc = X.replace_in_para(
        doc, "Construction of each technology can start in any year s ∈ S ⊆ Y.",
        "Construction of each technology can start in any year s ∈ S ⊆ Y. In our runs S = {1, y_k}: construction "
        "starts either straight away or in the year the grid connection arrives. Between those two dates every year "
        "has the same inputs, so starting at any other time is never better.")
    # 4.3.1: GPUs
    doc = X.replace_in_para(
        doc, "GPUs are never switched off, so the idle fleet still draws about 68 MW.",
        "Whenever the campus has grid power, every GPU stays switched on, so the idle fleet draws about 68 MW even "
        "when there is no work. In hours with no grid supply (before the connection arrives, or when the flexible "
        "offer is curtailed), idle GPUs can be switched off, so only the GPUs that are running draw power.")
    # 4.4: new stage-2 variable after r+/r-
    doc = X.insert_after_para(
        doc, "r⁺_(i,ω,y,t) and r⁻_(i,ω,y,t): increase and decrease",
        lambda p: X.rebuild_para(p, "s_(ω,y,t): idle GPUs switched off in hour t, allowed only in hours with no grid supply. "
                                    "This is a count of GPUs."))
    # C5, C6, C12
    doc = X.set_para_lines(doc, "(C5) GPU capacity.", [
        ("(C5) GPU capacity.", True),
        ("0 ≤ b_t + s_t ≤ C,   s_t = 0 whenever grid supply is available", False),
        ("Busy GPUs and GPUs switched off cannot exceed the installed fleet. When the campus has grid supply, all C GPUs "
         "stay on, so the C − b_t GPUs that are not busy draw idle power. In hours with no grid supply, idle GPUs can be "
         "switched off. Dividing GPU-hours by Δt puts b_t and C on the same GPU-count basis.", False)])
    doc = X.set_para_lines(doc, "(C6) Power balance.", [
        ("(C6) Power balance.", True),
        ("(PUE / 1,000) [ e b_t + e₀ ( C − b_t − s_t ) ] = ∑_i g_(i,t) + q_t", False),
        ("In every hour, the campus’s power demand (busy GPUs, idle GPUs that are switched on, and cooling and overheads) "
         "must equal on-site generation from all technologies plus grid imports. The factor of 1,000 converts kW to MW. "
         "Whenever the grid supplies the campus, the whole fleet is on, so supply covers at least the idle load, "
         "PUE × e₀ × C / 1,000 ≈ 68 MW. In hours without grid supply, idle GPUs are switched off, so on-site generation "
         "only has to cover the GPUs that are running. Within that, C1–C4 determine whether arriving work that supply "
         "cannot serve is deferred or dropped.", False)])
    doc = X.set_para_lines(doc, "(C12) Non-negativity.", [
        ("(C12) Non-negativity.", True),
        ("x_(j,t), u_(j,t), o_(j,t), g_(i,t), q_t, s_t, r⁺_(i,t), r⁻_(i,t), G_(i,s) ≥ 0", False),
        ("All decision variables are non-negative.", False)])
    # Section 6: base case is firm in year 5 and 144 curtailed hours (as in Section 4.3.2 and Table 1)
    doc = X.replace_in_para(doc, "which arrives in year 4,", "which arrives at the start of year 5,")
    doc = X.replace_in_para(doc, "at the base case of 44 curtailed hours a year and a firm connection in year 4.",
                            "at the base case of 144 curtailed hours a year and a firm connection in year 5.")
    return doc


def main():
    tmp = DST.with_suffix(".tmp.docx")
    shutil.copy(SRC, tmp)
    with zipfile.ZipFile(tmp) as z:
        files = {n: z.read(n) for n in z.namelist()}
    doc = files["word/document.xml"].decode("utf8")
    doc = edits(doc)

    # relationships and media for the figures
    rels = files["word/_rels/document.xml.rels"].decode("utf8")
    ids = [int(x) for x in re.findall(r'Id="rId(\d+)"', rels)]
    nxt = max(ids) + 1
    figs = {}
    for name in ("fig1_values.png", "fig2_breakeven.png", "fig3_generation.png"):
        rid = f"rId{nxt}"; nxt += 1
        files[f"word/media/results_{name}"] = (ROOT / "outputs" / "figures" / name).read_bytes()
        rels = rels.replace("</Relationships>",
                            f'<Relationship Id="{rid}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
                            f'Target="media/results_{name}"/></Relationships>')
        figs[name] = (rid, ROOT / "outputs" / "figures" / name)
    files["word/_rels/document.xml.rels"] = rels.encode("utf8")
    ct = files["[Content_Types].xml"].decode("utf8")
    if 'Extension="png"' not in ct:
        ct = ct.replace("<Default Extension=\"xml\"", '<Default Extension="png" ContentType="image/png"/><Default Extension="xml"')
    files["[Content_Types].xml"] = ct.encode("utf8")

    # append the results section before the final sectPr
    body_end = doc.rfind("<w:sectPr")
    doc = doc[:body_end] + results_xml(figs) + doc[body_end:]
    if "xmlns:wp=" not in doc[:2000]:
        pass  # namespaces are declared inline on each drawing
    files["word/document.xml"] = doc.encode("utf8")

    with zipfile.ZipFile(DST, "w", zipfile.ZIP_DEFLATED) as z:
        for n, b in files.items():
            z.writestr(n, b)
    tmp.unlink()
    print("wrote", DST)


if __name__ == "__main__":
    main()
