#!/usr/bin/env python3
"""Compare the 37 public statement declarations to the shipped native C ABI."""
from pathlib import Path
import re
root=Path(__file__).resolve().parents[1]
zig=(root/"src/node_saasm_extra.zig").read_text();sa=(root/"node_extra.sai").read_text()
def signature(arg):
    name,ty=map(str.strip,arg.split(":"));ty=ty.lstrip("?")
    ref=ty.startswith("*") and ty[1:] not in ("anyopaque","const anyopaque")
    scalar=ty.lstrip("*?")
    typ=scalar if scalar in ("i64","u64","f64","u32") else "ptr"
    return ("&" if ref else "")+name+": "+typ
want={n:(", ".join(signature(a) for a in args.split(",")),ret) for n,args,ret in re.findall(
    r"^pub export fn (sa_node_plugin_sqlite_[a-z0-9_]+)\(([^)]*)\)\s*(\w+)\s*\{",zig,re.M)}
have={n:(args,ret) for n,args,ret in re.findall(
    r"^@extern (sa_node_plugin_sqlite_[a-z0-9_]+)\(([^)]*)\) -> (\w+)$",sa,re.M)}
if len(want)!=37 or want!=have:raise SystemExit("public SQLite declarations do not equal shipped C signatures")
for p in (root/"node.sal",root/"node_extra.sal"):
    data=p.read_text()
    for n in ("step_ready","backup_done"):
        if data.count("__sqlite_"+n+"_slot = stack_alloc 4")!=1 or data.count("load __sqlite_"+n+"_slot+0 as u32")!=1:
            raise SystemExit(p.name+": mismatched flag load")
    if data.count("load __sqlite_rowid_slot+0 as i64")!=1:raise SystemExit(p.name+": mismatched rowid load")
print("37/37 public scalar signatures and both actual facade kits agree")
