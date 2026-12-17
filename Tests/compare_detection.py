"""Compile only three reviewed agtop modules against synthetic rows.

No process sampling, cargo dependencies, vendoring or network calls.
Run from a checkout as documented in docs/comparison.md.
"""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

# agtop 0.3.0, MIT, Copyright (c) 2026 HaziApp. Upstream commit
# https://github.com/nqhung291/agtop/tree/3c285614f947a7e2923fa9b1e1028a394832dc7b
modules = {
    "model": "eb65e47aaefc58ccbbba4bf5e0b319f344defd00c9f92165ee51979ce4d281a8",
    "rules": "4785797babf87a6b1c0c64d58fcce035ac44eed267d5671e88c4b7137edb5991",
    "tree": "854d86119df996952a02e07a32da4541f317178d32018f8c47f78be06ac9eed5",
}

driver = """
#![allow(dead_code)]
mod model;
mod rules;
mod tree;
use std::collections::BTreeMap;
fn main() {
    let mut cases = BTreeMap::<String, Vec<model::ProcInfo>>::new();
    for line in std::io::stdin().lines() {
        let line = line.unwrap();
        if line.starts_with('#') {continue;}
        let x: Vec<_> = line.split_ascii_whitespace().collect();
        assert_eq!(x.len(), 6);
        let mut cmd = vec![x[4].to_string()];
        if x[5] != "-" {cmd.push(x[5].to_string());}
        cases.entry(x[0].into()).or_default().push(model::ProcInfo {
            key: model::ProcKey { pid: x[1].parse().unwrap(), start_us: x[3].parse().unwrap() },
            ppid: x[2].parse().unwrap(), name: x[4].into(), exe: Some(x[4].into()), cmd,
            rss_bytes: 1048576, ..Default::default()
        });
    }
    for (name, rows) in cases {
        let result = tree::build_live_trees(&rows, &rules::builtin_rules());
        let members: usize = result.iter().map(|t| t.members.len()).sum();
        println!("agtop replay {name} roots={} members={members}", result.len());
    }
}
"""

if len(sys.argv) != 2:
    raise SystemExit("Pass the path to the pinned agtop checkout.")
fixture = Path(__file__).with_name("fixtures") / "detection.txt"
with tempfile.TemporaryDirectory() as folder:
    base = Path(folder)
    for name, digest in modules.items():
        filename = name + ".rs"
        data = (Path(sys.argv[1]) / "src" / filename).read_bytes()
        if hashlib.sha256(data).hexdigest() != digest:
            raise SystemExit(f"{filename} differs from reviewed upstream")
        (base / filename).write_bytes(data)
    (base / "main.rs").write_text(driver)
    subprocess.run(["rustc", "--edition=2024", "main.rs", "-o", "replay"], cwd=base, check=True)
    subprocess.run([base / "replay"], cwd=base, input=fixture.read_bytes(), env={}, check=True)
