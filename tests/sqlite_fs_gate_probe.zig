// Host-authority fs gate probe for the sqlite path/ATTACH/URI routes.
//
// Build: zig build-exe tests/sqlite_fs_gate_probe.zig -lc
// Run once per policy mode in a scratch directory, with the built
// plugin library path as argv[1]:
//   ./probe <libnode.so>                                  (missing: all deny rc=10)
//   SA_POLICY_JSON='{"permissions":{"fs":{"read":["main.db","uri.db"],"write":["main.db","uri.db","attached.db"]}}}' ./probe <libnode.so>
//   SA_POLICY_ALLOW_ALL=1 ./probe <libnode.so>            (trusted: all allow)
// :memory: must open in every mode. Denied routes must create no file.
const std = @import("std");

const OpenFn = *const fn (?[*]const u8, u64, ?*?*anyopaque) callconv(.c) u32;
const ExecFn = *const fn (?*anyopaque, ?[*]const u8, u64) callconv(.c) u32;
const CloseFn = *const fn (?*anyopaque) callconv(.c) u32;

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
    if (mem == 0) {
        const sql = "ATTACH DATABASE 'attached.db' AS aux";
        attach = exec(db, sql.ptr, sql.len);
        _ = close(db);
        db = null;
    }
    const plain = open("main.db".ptr, 7, &db);
    if (plain == 0) _ = close(db);
    db = null;
    const uri = "file:uri.db?mode=rwc";
    const uri_rc = open(uri.ptr, uri.len, &db);
    if (uri_rc == 0) _ = close(db);

    std.debug.print("memory={d} attach={d} plain={d} uri={d}\n", .{ mem, attach, plain, uri_rc });
}
