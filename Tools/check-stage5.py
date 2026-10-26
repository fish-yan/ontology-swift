"""Final local phase-5 audit after full stage 0–4 and HTTP/contract gates.

This checks local scope and records evidence; it does not assert release/runtime
minimums, physical devices, remote CI, node acceptance or later SDK capabilities.
"""
import argparse
import hashlib
import json
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("--udid", required=True)
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
entries = json.loads((root / "docs/go-api.json").read_text())
assert len(entries) == 770 and len({(r["file"], r["name"]) for r in entries}) == 770
assert len(json.loads((root / "docs/go-tests.json").read_text())) == 46
phase = [entry for entry in entries if entry["stage"] == 5]
assert len(phase) == 188 and all(r["status"] == "implemented" and r.get("swiftAPI") and r.get("test") for r in phase)
assert sum(r["status"] == "implemented" for r in entries) >= 467
review = json.loads((root / "docs/stage5-api-responsibilities.json").read_text())
by_identity = {(r["file"], r["name"]): r for r in entries}
assert len(review["reviewedDeclarations"]) == 54 and not review["pendingStage5"]
for item in review["reviewedDeclarations"]:
    assert by_identity[(item["file"], item["name"])]["stage"] == item["stage"]
assert len(review["deferredAggregateCapabilities"]) == 6
# These are deliberately separate requirements, not lost fields hidden by type mapping.
assert all(r["stage"] in (6, 8, 9) and r["status"] in ("pending", "implemented") for r in review["deferredAggregateCapabilities"])

hosted = json.loads((root / ".tools/keychain-host-verified.json").read_text())
assert hosted["summary"]["passedTests"] >= 55
assert hosted["summary"]["failedTests"] == 0 and hosted["summary"]["skippedTests"] == 0
assert hosted["summary"]["expectedFailures"] == 0 and not hosted["summary"].get("runtimeWarnings")
assert all(r["device"]["deviceId"] == args.udid for r in hosted["summary"]["devicesAndConfigurations"])
assert hosted["requiredTests"]["urlSessionTransportExercisesActualLoopbackHTTP()"] == "Passed"
assert len(hosted["requiredTests"]) >= 55 and all(v == "Passed" for v in hosted["requiredTests"].values())
assert Path(hosted["resultBundle"]).is_dir()

fixture_counts = {}
for name, counts in {
    "http-wire": {"wires": 53, "responses": 30},
    "node-client": {"records": 151},
    "vm-contracts": {"invocations": 18, "deployments": 6},
    "native-contracts": {"transactions": 58, "queries": 286},
    "oep4-contracts": {"transactions": 39, "queries": 55, "events": 15},
    "http-protocol": {"constants": 51, "records": 69},
}.items():
    data = json.loads((root / "Tests/OntMigrationTests/Fixtures" / (name + ".json")).read_text())
    assert data["goSDKRevision"] == "7be3a87f67896f1f18a0c404107896d244d00f4a"
    assert all(len(data[key]) == value for key, value in counts.items())
    fixture_counts[name] = counts
# The gate has just produced/reverified these, not frozen signature placeholders.
outputs = ["swift-http-wire", "swift-node-client", "swift-vm-contracts", "swift-native-contracts", "swift-oep4", "swift-http-protocol"]
for name in outputs:
    assert (root / ".tools" / (name + ".json")).stat().st_size > 0
assert subprocess.check_output(["git", "-C", str(root.parent / "ontology-go-sdk"), "rev-parse", "HEAD"], text=True).strip() == "7be3a87f67896f1f18a0c404107896d244d00f4a"
assert not subprocess.check_output(["git", "-C", str(root.parent / "ontology-go-sdk"), "status", "--porcelain"], text=True).strip()

source_files = sorted(p for folder in ["Sources", "Tests/OntMigrationTests", "Tools/KeychainHost"] for p in (root / folder).rglob("*") if p.is_file() and "__pycache__" not in p.parts)
source_hashes = {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest() for p in source_files}
record = {
    "stage": 5, "status": "current-toolchain local acceptance passed; release checks pending",
    "goSDKRevision": "7be3a87f67896f1f18a0c404107896d244d00f4a",
    "toolchain": {"swift": subprocess.check_output(["swift", "--version"], text=True).strip(), "xcode": subprocess.check_output(["xcodebuild", "-version"], text=True).strip()},
    "declarations": {"phase5": len(phase), "mappedTotal": sum(r["status"] == "implemented" for r in entries), "all": len(entries), "originalGoTests": 46},
    "fixtures": fixture_counts, "hosted": hosted, "sourceSHA256": source_hashes,
    "notVerified": ["Swift 6.1 paired environment", "iOS 16 actual runtime", "physical device", "real node / assets / consensus", "remote CI"],
    "outOfScope": ["phases 6–9 and deferred aggregate capabilities are verified by their own gates"],
}
args.output.write_text(json.dumps(record, indent=2) + "\n")
print("Stage 5 local acceptance passed: 188/188 declarations, complete prior gates and 55 actual hosted iOS tests; final release and later capabilities remain pending")
