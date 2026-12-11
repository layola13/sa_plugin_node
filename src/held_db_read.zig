//! Opt-in Linux x86-64 adapter for an ALREADY HELD native snapshot. No path,
//! instantiation of the DB, Host Context reuse, SQLite or fallback provider.
//! Opaque IDs are local references for cooperative native code, not a sandbox.
const std = @import("std");
const sio = @import("sio");
const ok: u32 = 0;
const bad: u32 = 1;
const unavailable: u32 = 2;
const busy: u32 = 4;
const limit: u32 = 5;
const alloc = std.heap.page_allocator;
const Lease = extern struct { generation: u64 = 0, proof: [16]u8 = @splat(0) };
const Row = extern struct { ready: u32 = 0, columns: u32 = 0, epoch: u64 = 0, values: [8]i64 = @splat(0) };
const Name = extern struct { len: u64 = 0, bytes: [128]u8 = @splat(0) };
extern fn sa_db_read_owner_lease_acquire(owner: ?*anyopaque, token: *Lease) u32;
extern fn sa_db_read_owner_lease_release(owner: ?*anyopaque, token: *Lease) u32;
extern fn sa_db_read_stmt_prepare(owner: ?*anyopaque, sql: ?[*]const u8, len: u64, id: *u64) u32;
extern fn sa_db_read_stmt_bind_i64(owner: ?*anyopaque, id: u64, index: u64, value: i64) u32;
extern fn sa_db_read_stmt_bind_null(owner: ?*anyopaque, id: u64, index: u64) u32;
extern fn sa_db_read_stmt_reset(owner: ?*anyopaque, id: u64) u32;
extern fn sa_db_read_stmt_clear_bindings(owner: ?*anyopaque, id: u64) u32;
extern fn sa_db_read_stmt_step_i64(owner: ?*anyopaque, id: u64, row: *Row) u32;
extern fn sa_db_read_stmt_column_name(owner: ?*anyopaque, id: u64, index: u64, name: *Name) u32;
extern fn sa_db_read_stmt_finalize(owner: ?*anyopaque, id: u64) u32;

const Conn = struct { handle: usize = 0, owner: ?*anyopaque = null, lease: Lease = .{}, children: usize = 0 };
const Stmt = struct { handle: usize = 0, conn: usize = 0, id: u64 = 0, pending: ?Row = null };
var conns: [64]Conn = @splat(.{});
var stmts: [128]Stmt = @splat(.{});
var mutex: std.atomic.Mutex = .unlocked;
// Never dereference opaque API tokens. Starting with a per-process secure
// seed avoids broadcasting predictable initial values. Generation never wraps
// (if exhausted no new handles are issued); tokens never recycle after close.
// The registry is not an authority boundary against arbitrary in-process code.
var seed: usize = 0;
var sequence: usize = 0;
fn token() ?usize {
    const mask: usize = (@as(usize, 1) << 46) - 1;
    if (seed == 0) {
        var bytes: [8]u8 = undefined;
        sio.io().randomSecure(&bytes) catch return null;
        seed = (std.mem.readInt(u64, &bytes, .little) & mask) | 1;
    }
    if (sequence >= mask) return null;
    sequence += 1;
    return ((sequence ^ seed) << 1) | 1;
}
fn connIndex(h: ?*anyopaque) ?usize {
    const id = @intFromPtr(h orelse return null);
    for (&conns, 0..) |c, i| if (c.handle == id) return i;
    return null;
}
fn statement(h: ?*anyopaque) ?*Stmt {
    const id = @intFromPtr(h orelse return null);
    for (&stmts) |*s| if (s.handle == id) return s;
    return null;
}
pub fn attach(owner: ?*anyopaque, out: ?*?*anyopaque) u32 {
    const dest = out orelse return bad;
    dest.* = null;
    const actual = owner orelse return bad;
    if (!mutex.tryLock()) return busy;
    defer mutex.unlock();
    for (&conns) |*c| if (c.handle == 0) {
        const ident = token() orelse return limit;
        var lease = Lease{};
        const rc = sa_db_read_owner_lease_acquire(actual, &lease);
        if (rc != ok) return rc;
        c.* = .{ .handle = ident, .owner = actual, .lease = lease };
        std.crypto.secureZero(u8, &lease.proof);
        dest.* = @ptrFromInt(ident);
        return ok;
    };
    return limit;
}
pub fn close(h: ?*anyopaque) u32 {
    if (h == null) return ok;
    if (!mutex.tryLock()) return busy;
    defer mutex.unlock();
    const c = &conns[connIndex(h) orelse return bad];
    if (c.children != 0) return busy;
    const rc = sa_db_read_owner_lease_release(c.owner, &c.lease);
    if (rc != ok) return rc; // don't consume a connection on failed release
    c.* = .{};
    return ok;
}
pub fn prepare(h: ?*anyopaque, q: ?[*]const u8, n: u64, out: ?*?*anyopaque) u32 {
    const dest = out orelse return bad;
    dest.* = null;
    if (!mutex.tryLock()) return busy;
    defer mutex.unlock();
    const ci = connIndex(h) orelse return bad;
    for (&stmts) |*s| if (s.handle == 0) {
        const ident = token() orelse return limit;
        var db_id: u64 = 0;
        const rc = sa_db_read_stmt_prepare(conns[ci].owner, q, n, &db_id);
        if (rc != ok) return rc;
        s.* = .{ .handle = ident, .conn = ci, .id = db_id };
        conns[ci].children += 1;
        dest.* = @ptrFromInt(ident);
        return ok;
    };
    return limit;
}
pub const Change = enum { integer, sql_null, reset, clear, final };
pub fn change(h: ?*anyopaque, op: Change, pos: u64, value: i64) u32 {
    if (h == null and op == .final) return ok;
    if (!mutex.tryLock()) return busy;
    defer mutex.unlock();
    const s = statement(h) orelse return bad;
    const c = &conns[s.conn];
    const rc = switch (op) {
        .integer => sa_db_read_stmt_bind_i64(c.owner, s.id, pos, value),
        .sql_null => sa_db_read_stmt_bind_null(c.owner, s.id, pos),
        .reset => sa_db_read_stmt_reset(c.owner, s.id),
        .clear => sa_db_read_stmt_clear_bindings(c.owner, s.id),
        .final => sa_db_read_stmt_finalize(c.owner, s.id),
    };
    if (rc == ok) switch (op) {
        .final => {
            c.children -= 1;
            s.* = .{};
        },
        .reset => s.pending = null,
        else => {},
    };
    return rc;
}
pub fn step(h: ?*anyopaque, out_ready: ?*u32, out_ptr: ?*?[*]const u8, out_len: ?*u64) u32 {
    if (out_ready) |v| v.* = 0;
    if (out_ptr) |v| v.* = null;
    if (out_len) |v| v.* = 0;
    const ready = out_ready orelse return bad;
    const dest = out_ptr orelse return bad;
    const size = out_len orelse return bad;
    if (!mutex.tryLock()) return busy;
    defer mutex.unlock();
    const s = statement(h) orelse return bad;
    const c = &conns[s.conn];
    if (s.pending == null) {
        var row: Row = .{};
        const rc = sa_db_read_stmt_step_i64(c.owner, s.id, &row);
        if (rc != ok) return rc;
        if (row.ready == 0) return ok;
        s.pending = row; // a retry after an encoding/allocation error resumes the same row
    }
    const row = s.pending.?;
    if (row.ready != 1 or row.columns == 0 or row.columns > row.values.len) return unavailable;
    // Worst case eight 128-byte names with every byte escaped plus eight signed i64s.
    var bytes: [8192]u8 = undefined;
    var w: std.Io.Writer = .fixed(&bytes);
    w.writeByte('{') catch return limit;
    for (0..row.columns) |i| {
        var name: Name = .{};
        const rc = sa_db_read_stmt_column_name(c.owner, s.id, i, &name);
        if (rc != ok) return rc;
        if (name.len > name.bytes.len) return limit;
        if (i != 0) w.writeByte(',') catch return limit;
        std.json.Stringify.value(name.bytes[0..@intCast(name.len)], .{}, &w) catch return limit;
        w.print(":{d}", .{row.values[i]}) catch return limit;
    }
    w.writeByte('}') catch return limit;
    const owned = alloc.dupe(u8, w.buffered()) catch return 7;
    dest.* = owned.ptr;
    size.* = owned.len;
    ready.* = 1;
    s.pending = null;
    return ok;
}
comptime {
    if (@sizeOf(usize) != 8 or @sizeOf(Lease) != 24 or @alignOf(Lease) != 8 or @sizeOf(Row) != 80 or @sizeOf(Name) != 136)
        @compileError("held-native adapter requires the documented 64-bit reader ABI");
}
