// Host-authority fs gate probe for the sqlite path/ATTACH/URI routes.
//
// Build: zig build-exe tests/sqlite_fs_gate_probe.zig -lc
// Run once per policy mode in a scratch directory, with the built
// plugin library path as argv[1]:
//   ./probe <libnode.so>                                  (missing: file routes deny rc=10)
//   SA_POLICY_JSON='{"permissions":{"fs":{"read":["main.db","uri.db"],"write":["main.db","uri.db","attached.db","vacuum.db","pct.db","substr.db","substrro.db"]}}}' ./probe <libnode.so>
//   SA_POLICY_ALLOW_ALL=1 ./probe <libnode.so>            (trusted: all allow)
// :memory: and a true mode=memory URI must open in every mode; a path
// with an embedded NUL must deny (rc=10) in every mode. Denied routes
// must create no file. The substr cases put mode=memory / mode=ro in
// another parameter's value: sqlite treats them as plain file opens,
// so they must follow the file policy, not the memory/read shortcut.
// The pct case opens file:%70ct.db, which sqlite decodes to pct.db:
// the policy decision must be made on the decoded name.
const std = @import("std");

const OpenFn = *const fn (?[*]const u8, u64, ?*?*anyopaque) callconv(.c) u32;
const ExecFn = *const fn (?*anyopaque, ?[*]const u8, u64) callconv(.c) u32;
const CloseFn = *const fn (?*anyopaque) callconv(.c) u32;

fn openCase(open: OpenFn, close: CloseFn, path: []const u8) u32 {
    var db: ?*anyopaque = null;
    const rc = open(path.ptr, path.len, &db);
    if (rc == 0) _ = close(db);
    return rc;
}

pub fn main(init: std.process.Init) !void {
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, std.heap.page_allocator);
    _ = args.next();
    const lib_path = args.next() orelse return error.MissingLibPath;
    var lib = try std.DynLib.open(lib_path);
    const open = lib.lookup(OpenFn, "sa_node_plugin_sqlite_open") orelse return error.NoOpen;
    const exec = lib.lookup(ExecFn, "sa_node_plugin_sqlite_exec") orelse return error.NoExec;
    const close = lib.lookup(CloseFn, "sa_node_plugin_sqlite_close") orelse return error.NoClose;

    var db: ?*anyopaque = null;
    const mem = open(":memory:".ptr, 8, &db);
    var attach: u32 = 99;
    var vacuum: u32 = 99;
    if (mem == 0) {
        const sql = "ATTACH DATABASE 'attached.db' AS aux";
        attach = exec(db, sql.ptr, sql.len);
        const vsql = "VACUUM INTO 'vacuum.db'";
        vacuum = exec(db, vsql.ptr, vsql.len);
        _ = close(db);
        db = null;
    }
    const plain = openCase(open, close, "main.db");
    const uri = openCase(open, close, "file:uri.db?mode=rwc");
    const uri_memory = openCase(open, close, "file:memnamed?mode=memory");
    const substr_memory = openCase(open, close, "file:substr.db?x=mode=memory");
    const substr_ro = openCase(open, close, "file:substrro.db?foo=mode=ro");
    const pct = openCase(open, close, "file:%70ct.db?mode=rwc");
    const nul = openCase(open, close, "main.db\x00junk");

    std.debug.print("memory={d} attach={d} vacuum={d} plain={d} uri={d} uri_memory={d} substr_memory={d} substr_ro={d} pct={d} nul={d}\n", .{ mem, attach, vacuum, plain, uri, uri_memory, substr_memory, substr_ro, pct, nul });
}
