"""Verify API compatibility and handoff integrity without modifying a model."""
from pathlib import Path
import argparse, hashlib, json

def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def text_sha(path): return hashlib.sha256(path.read_bytes().replace(b'\r\n',b'\n')).hexdigest()
def read(path): return json.loads(path.read_text(encoding="utf-8-sig"))
parser=argparse.ArgumentParser()
parser.add_argument("--byteword-root", type=Path, required=True)
args=parser.parse_args()
mcp=Path(__file__).resolve().parents[1]
bw=args.byteword_root
base=bw/"handoff/mcp-api-separation"
baseline=read(mcp/"docs/role-separation-baseline.json")
api_files=["shared/ToolkitSchemas.json","shared/ToolCatalog.cs","shared/CommandCatalog.cs","shared/ToolkitCatalog.cs"]
for rel in api_files:
    assert text_sha(mcp/rel)==baseline["mcp_api_normalized_sha256"][rel], "MCP API contract changed: "+rel
for rel,expected in baseline["byteword_source_unchanged"].items():
    assert sha(bw/rel)==expected, "Byteword source changed: "+rel
catalog=read(base/"frontend/catalog.json")
api=read(mcp/"shared/ToolkitSchemas.json")
subset=read(base/"contracts/mcp-api-subset.json")
for key,contract in subset.items():assert contract==api[key],"Stale API schema: "+key
features=catalog["features"]
assert len(features)==len({f["id"] for f in features})==18
for row in features:assert row["api"]=="sketchup_"+row["method"] and row["api"] in api
all_tools=read(mcp/"shared/ToolPresentation.json")["tools"]
inventory=read(base/"inventory.json")
assert len(all_tools)==inventory["api_count"]==baseline["api_count"]==72
assert {t["name"] for t in all_tools}=={t["name"] for t in inventory["tools"]}
assert all(t["api_retained"] for t in inventory["tools"])
ref=mcp/"bridge/planning/handoff"
for f in ref.rglob("*"):
    if f.is_file():assert text_sha(f)==text_sha(base/"probe-planning"/f.relative_to(ref)),str(f)
for f in (base/"reference/native_api").glob("*.rb"):
    assert text_sha(f)==text_sha(mcp/"extension/su_pipe_probe"/f.name),"Stale native source: "+f.name
cases=read(ref/"fixtures/golden.json")
assert len(cases)==15 and sum(c["expected"]["ok"] for c in cases)==9
errors={c["id"]:c["expected"].get("code") for c in cases if not c["expected"]["ok"]}
assert errors=={"incomplete-projection":"projection_incomplete","ambiguous-projection":"ambiguous_projection",
 "wrong-direction":"projection_direction","colliding-stairs":"invalid_geometry",
 "conflicting-rise":"invalid_arguments","degenerate-bezier":"invalid_geometry"}, errors
for c in catalog["categories"]:assert (base/"frontend"/c["icon"]).is_file()
manifest=base/"MANIFEST.json"
if manifest.exists():
    for item in read(manifest)["files"]:assert sha(base/item["path"])==item["sha256"],item["path"]
print(json.dumps({"api_count":72,"mcp_api_contract_files":len(api_files),
 "byteword_unchanged_files":len(baseline["byteword_source_unchanged"]),"prepared_actions":18,
 "planner_cases":15,"passed":True},ensure_ascii=False))
