"""Reject zero/skipped tests and verify the actual simulator host entitlements."""
import argparse
import json
import platform
import plistlib
import re
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("--result", required=True, type=Path)
parser.add_argument("--host", required=True, type=Path)
parser.add_argument("--output", required=True, type=Path)
parser.add_argument("--udid", required=True)
parser.add_argument("--stage4", action="store_true")
parser.add_argument("--stage5", action="store_true")
parser.add_argument("--stage6", action="store_true")
parser.add_argument("--stage7", action="store_true")
parser.add_argument("--stage8", action="store_true")
parser.add_argument("--stage9", action="store_true")
arguments = parser.parse_args()


def result_data(kind):
    return json.loads(subprocess.check_output([
        "xcrun", "xcresulttool", "get", "test-results", kind,
        "--path", str(arguments.result)
    ], text=True))


summary = result_data("summary")
tests = result_data("tests")
assert summary["result"] == "Passed", summary
assert summary["failedTests"] == 0 and summary["skippedTests"] == 0, summary
assert summary["expectedFailures"] == 0 and summary["passedTests"] >= 8, summary
assert not summary.get("runtimeWarnings"), summary.get("runtimeWarnings")
devices = [entry["device"] for entry in summary["devicesAndConfigurations"]]
assert devices and all(d["deviceId"] == arguments.udid and d["platform"] == "iOS Simulator" for d in devices), devices


def cases(nodes):
    for node in nodes:
        if node.get("nodeType") == "Test Case":
            yield node
        yield from cases(node.get("children", []))


actual = {node["name"]: node["result"] for node in cases(tests["testNodes"])}
required = {
    "keychainWalletRoundTripAndAttributes()", "hostedKeychainWalletLifecycle()",
    "walletSnapshotPreservesExtensionsAndRevision()", "walletSnapshotRejectsInvalidEnvelopes()",
    "keychainConfigurationRejectsInputBeforeAccess()", "walletWorkerReportsActualCommitAfterCancellation()",
    "walletWorkerDiscardsCancelledComputation()", "walletWorkerRejectsCancellationBeforeDispatch()"
}
if arguments.stage4:
    stage4_sources = ["TransactionDraftTests", "TransactionSigningTests", "ContractParameterTests", "NativePayloadTests", "EthereumTransactionTests", "TransactionDocumentTests"]
    stage4 = set()
    source_root = Path(__file__).resolve().parent.parent / "Tests/OntMigrationTests"
    for name in stage4_sources:
        stage4.update(re.findall(r"@Test func (\w+)\(", (source_root / (name + ".swift")).read_text()))
    assert len(stage4) == 20, stage4
    required.update(name + "()" for name in stage4)
if arguments.stage5:
    assert arguments.stage4, "Phase 5 hosted gate includes prior transaction tests"
    stage5_sources = ["HTTPClientTests", "HTTPLoopbackTests", "NodeClientTests", "NodeClientVectors", "BlockWaitTests", "VMContractTests", "NativeContractTests", "OEP4Tests", "SDKTests", "HTTPProtocolTests"]
    stage5 = set()
    source_root = Path(__file__).resolve().parent.parent / "Tests/OntMigrationTests"
    for name in stage5_sources:
        stage5.update(re.findall(r"@Test\b(?:(?!@Test).)*?\bfunc\s+(\w+)\s*\(", (source_root / (name + ".swift")).read_text(), re.S))
    assert len(stage5) == 27, stage5
    required.update(name + "()" for name in stage5)
    with (arguments.host / "Info.plist").open("rb") as source:
        host_info = plistlib.load(source)
    assert host_info["NSAppTransportSecurity"]["NSAllowsLocalNetworking"] is True
    assert not host_info["NSAppTransportSecurity"].get("NSAllowsArbitraryLoads", False)
if arguments.stage6:
    assert arguments.stage4 and arguments.stage5, "Phase 6 includes prior hosted phases"
    source_root = Path(__file__).resolve().parent.parent / "Tests/OntMigrationTests"
    names = ["ONTIDQueryTests", "ONTIDOperationTests", "ONTIDGroupTests", "ONTIDServiceTests", "ONTIDDocumentTests", "GlobalParametersTests", "NativeAdministrationTests", "Base64Tests"]
    stage6 = set()
    for name in names:
        stage6.update(re.findall(r"@Test\b(?:(?!@Test).)*?\bfunc\s+(\w+)\s*\(", (source_root / (name + ".swift")).read_text(), re.S))
    assert len(stage6) == 23, stage6
    required.update(name + "()" for name in stage6)
if arguments.stage7:
    assert arguments.stage6 and arguments.stage5 and arguments.stage4
    source_root = Path(__file__).resolve().parent.parent / "Tests/OntMigrationTests"
    stage7 = set()
    for source in source_root.glob("WebSocket*Tests.swift"):
        stage7.update(re.findall(r"@Test\b(?:(?!@Test).)*?\bfunc\s+(\w+)\s*\(", source.read_text(), re.S))
    assert len(stage7) == 62, stage7
    assert len([name for name in stage7 if name.startswith('webSocketFoundation')]) == 7
    required.update(name + "()" for name in stage7)
    assert len(required) == 140
    if not arguments.stage8:
        assert set(actual) == required and summary['passedTests'] == 140
if arguments.stage8:
    assert arguments.stage7 and arguments.stage6 and arguments.stage5 and arguments.stage4
    source_root = Path(__file__).resolve().parent.parent / "Tests/OntMigrationTests"
    stage8 = set()
    names = ["CredentialModelTests", "CredentialJWTTests", "CredentialTimeTests", "CredentialConversionTests",
             "CredentialKeyTests", "CredentialServiceTests", "CredentialRecordTests"]
    for name in names:
        stage8.update(re.findall(r"@Test\b(?:(?!@Test).)*?\bfunc\s+(\w+)\s*\(", (source_root / (name + ".swift")).read_text(), re.S))
    assert len(stage8) == 28, stage8
    required.update(name + "()" for name in stage8)
    assert len(required) == 168
    if not arguments.stage9:
        assert set(actual) == required and summary['passedTests'] == 168
if arguments.stage9:
    assert arguments.stage8 and arguments.stage7 and arguments.stage6 and arguments.stage5 and arguments.stage4
    source_root = Path(__file__).resolve().parent.parent / "Packages/ont-layer2/Tests/OntLayer2Tests"
    stage9 = set()
    for source in source_root.glob('*Tests.swift'):
        stage9.update(re.findall(r"@Test\b(?:(?!@Test).)*?\bfunc\s+(\w+)\s*\(", source.read_text(), re.S))
    assert len(stage9) == 12 and len([name for name in stage9 if name.startswith('layer2Foundation')]) == 3
    required.update(name + "()" for name in stage9)
    assert len(required) == 180 and set(actual) == required and summary['passedTests'] == 180
assert all(actual.get(name) == "Passed" for name in required), actual

# Simulator permissions live in the executable's Mach-O section, while
# codesign --entitlements may show an empty dictionary. Inspect the built binary.
executable = arguments.host / "KeychainHost"
lipo = subprocess.check_output(["xcrun", "lipo", "-info", str(executable)], text=True)
if not lipo.startswith("Non-fat file:"):
    thin = arguments.output.parent / "KeychainHost-thin"
    subprocess.run(["xcrun", "lipo", str(executable), "-thin", platform.machine(), "-output", str(thin)], check=True)
    executable = thin
load_commands = subprocess.check_output(["otool", "-l", str(executable)], text=True)
entitlements = None
for section in load_commands.split("Section\n")[1:]:
    if not re.search(r"^\s*sectname __entitlements$", section, re.M):
        continue
    assert re.search(r"^\s*segname __TEXT$", section, re.M), section
    size = int(re.search(r"^\s*size (\S+)", section, re.M).group(1), 16)
    offset = int(re.search(r"^\s*offset (\d+)", section, re.M).group(1))
    entitlements = plistlib.loads(executable.read_bytes()[offset:offset + size].rstrip(b"\0"))
    break
assert entitlements is not None, "Missing simulator host entitlements section"
assert entitlements.get("application-identifier") == "org.ont-sdk.tests.KeychainHost", entitlements
assert entitlements.get("keychain-access-groups") == ["org.ont-sdk.tests.KeychainHost"], entitlements

arguments.output.write_text(json.dumps({
    "resultBundle": str(arguments.result.resolve()),
    "summary": summary, "requiredTests": actual, "simulatorEntitlements": entitlements,
    "scope": "Current iOS Simulator only; minimum iOS 16 and physical device remain separate"
}, indent=2) + "\n")
print(f"Verified {summary['passedTests']} actual hosted simulator tests, zero skipped/failed, and isolated host access group")
