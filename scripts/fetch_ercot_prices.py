"""Download ERCOT day-ahead hub prices for one year and write an hourly table.

Source: ERCOT report NP4-180-ER "Historical DAM Load Zone and Hub Prices" (report type
13060), one zipped .xlsx per year with a sheet per month and columns
Delivery Date | Hour Ending | Repeated Hour Flag | Settlement Point | Settlement Point Price.

Output: data/ercot_dam_<year>.csv, one row per delivery hour in local time order
(8,760 rows for 2025: the 23-hour March day and the 25-hour November day are kept as
published), one price column per hub (USD/MWh).

Standard library only.  Usage: python3 -I scripts/fetch_ercot_prices.py [year]
"""

import csv
import io
import json
import re
import sys
import urllib.request
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
YEAR = int(sys.argv[1]) if len(sys.argv) > 1 else 2025
RAW = ROOT / "data" / "raw" / "ercot"
LIST_URL = "https://www.ercot.com/misapp/servlets/IceDocListJsonWS?reportTypeId=13060"
DOC_URL = "https://www.ercot.com/misdownload/servlets/mirDownload?doclookupId={}"
NS = {"m": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}


def fetch_zip():
    RAW.mkdir(parents=True, exist_ok=True)
    path = RAW / f"DAMLZHBSPP_{YEAR}.zip"
    if not path.exists():
        docs = json.load(urllib.request.urlopen(LIST_URL, timeout=60))["ListDocsByRptTypeRes"]["DocumentList"]
        doc = next(d["Document"] for d in docs if d["Document"]["FriendlyName"] == f"DAMLZHBSPP_{YEAR}")
        path.write_bytes(urllib.request.urlopen(DOC_URL.format(doc["DocID"]), timeout=300).read())
    return path


def rows(xlsx):
    shared = [
        "".join(t.text or "" for t in si.iter(f"{{{NS['m']}}}t"))
        for si in ET.fromstring(xlsx.read("xl/sharedStrings.xml")).findall("m:si", NS)
    ]
    sheets = sorted((n for n in xlsx.namelist() if re.match(r"xl/worksheets/Sheet\d+\.xml", n)),
                    key=lambda n: int(re.findall(r"\d+", n)[0]))
    for name in sheets:
        root = ET.fromstring(xlsx.read(name))
        for i, row in enumerate(root.iter(f"{{{NS['m']}}}row")):
            if i == 0:
                continue  # header
            vals = []
            for c in row.findall("m:c", NS):
                v = c.find("m:v", NS)
                v = "" if v is None else v.text
                vals.append(shared[int(v)] if c.get("t") == "s" else v)
            yield vals


def main():
    z = zipfile.ZipFile(fetch_zip())
    xlsx = zipfile.ZipFile(io.BytesIO(z.read(z.namelist()[0])))
    table, order = {}, []
    for date, hour, rep, point, price in rows(xlsx):
        if not point.startswith("HB_"):
            continue
        key = (date, hour, rep)
        if key not in table:
            table[key] = {}
            order.append(key)
        table[key][point] = float(price)
    hubs = sorted({p for v in table.values() for p in v})
    out = ROOT / "data" / f"ercot_dam_{YEAR}.csv"
    with open(out, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["idx", "delivery_date", "hour_ending", "repeated_hour"] + hubs)
        for i, key in enumerate(order, 1):
            w.writerow([i, *key] + [table[key].get(h, "") for h in hubs])
    print(f"wrote {out}: {len(order)} hours, hubs {hubs}")


if __name__ == "__main__":
    main()
