import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import time

spec = importlib.util.spec_from_file_location("watch", Path(__file__).resolve().parents[1] / "Tools/field_watch.py")
watch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(watch)
with TemporaryDirectory() as temp:
    watch.SUPPORT = Path(temp)
    watch.ROOT = watch.SUPPORT / "YEOYU Field"
    folder = watch.SUPPORT / "Yeoyu"
    folder.mkdir()
    ledger = folder / "ledger-v1.json"
    s = dict(samples=[dict(cpu=54, spare=9.4, pressure=2)], capacity=3, enabled=True,
             guardResults={"claude": dict(allows=20, holds=500)}, jobs=[{"private":"SENSITIVE"}],
             decisions=[])
    def write():
        ledger.write_text(json.dumps({"boot":"SENSITIVE", "state":s}))
    def row(i, detail):
        return dict(id=str(i), timestamp=10 + i/100, detail="사전 보호 · Claude Code · 셸 작업 " + detail)
    write()
    assert watch.main("sample") == 0
    s["decisions"] = [row(0, "통과")] + [row(i, "보류 · 다른 AI 작업 SENSITIVE") for i in range(1,32)]
    s["claudeRechecks"] = {"allows": 1, "holds": 2}
    s["guardResults"]["claude"] = dict(allows=21, holds=531)
    write()
    assert watch.main("sample") == 0
    assert watch.main("sample") == 0
    data = (watch.ROOT / "totals.json").read_text()
    assert "SENSITIVE" not in data and "Claude Code" not in data
    values = next(iter(json.loads(data)["daily"].values()))
    assert values["rapid_reversal"] == 1 and values["rapid_repeat"] == 30
    assert values["claude_allows"] == 1 and values["claude_holds"] == 31
    assert values["claude_recheck_allows"] == 1 and values["claude_recheck_holds"] == 2
    counts, _ = watch.observe(json.loads(data)["cursor"], s, "reboot", time.time())
    assert not counts["claude_holds"] and counts["baselines"] == 1
    assert watch.main("ready") == 0
    ledger.unlink()
    assert watch.main("sample") == 0 and watch.main("ready") == 1
print("Field watch: privacy, baseline, reset, duplicate burst and offline OK")
