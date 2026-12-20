"""Compare the exported workflow's literal demo articles without running its JavaScript."""
from pathlib import Path
import json, re, sys
root=Path(__file__).resolve().parents[1]
def check(workflow):
    data=json.loads(workflow.read_text(encoding="utf-8-sig"))
    node,=[n for n in data["nodes"] if n["name"]=="Prepare demo articles"]
    code=node["parameters"]["jsCode"]
    rows=json.JSONDecoder().raw_decode(re.split(r"const\s+docs\s*=\s*",code,maxsplit=1)[1])[0]
    expected=json.loads((root/"knowledge-base/demo-v1.json").read_text(encoding="utf-8"))
    if rows!=expected or len(rows)!=10 or any(len(r)!=3 for r in rows):
        sys.exit("CHECK: article text, order or count differs. Review locally.")
    print("PASS | 10 articles | 20 sections | workflow text matches demo-v1.json")
if __name__=="__main__":
    try: check(root/"workflows/02-knowledge-ingestion.json")
    except (OSError,ValueError,TypeError,KeyError,IndexError):
        sys.exit("CHECK: workflow, article block or reference file unavailable or changed.")
