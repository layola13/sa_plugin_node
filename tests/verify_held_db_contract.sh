#!/bin/sh
# Linux x86-64; fresh private work directory. No real application data.
set -eu
: "${SA:?compiler with official LLVM object backend}" "${SA_STD:?official runtime archive}" "${ZIG_RT:?Zig compiler runtime archive}" "${HOST:?installed CLI}"
: "${DB_SRC:?compatible DB checkout}" "${DB_HOME:?private installed DB home}" "${NODE_SO:?held-native libnode.so}" "${WORK:?new directory on work disk}"
mkdir -p "$WORK"; db_dir="$DB_HOME/installed/db/current"; db_so="$db_dir/libdb.so"
readelf -d "$NODE_SO" > "$WORK/elf-dynamic.txt"
grep -F 'Shared library: [libdb.so]' "$WORK/elf-dynamic.txt" >/dev/null
nm -D --defined-only "$NODE_SO" > "$WORK/node-exports.txt"
test "$(grep -c ' T sa_node_plugin_sqlite_' "$WORK/node-exports.txt")" = 37
grep -F ' T sa_node_plugin_db_attach_held_reader' "$WORK/node-exports.txt" >/dev/null
if grep -E 'RUNPATH|RPATH|Shared library: \[libsqlite' "$WORK/elf-dynamic.txt"; then exit 1; fi
"$SA" check tests/held_db_order_caller.sa
"$SA" build-obj tests/held_db_order_caller.sa -o "$WORK/held.o" --no-incremental
nm -u "$WORK/held.o" > "$WORK/externs.txt"
for s in db_attach_held_reader sqlite_prepare sqlite_bind_int sqlite_step_json sqlite_finalize sqlite_close; do grep -E " U sa_node_plugin_${s}$" "$WORK/externs.txt" >/dev/null; done
cc -no-pie -Wl,--gc-sections "$WORK/held.o" tests/held_db_order_fixture.c "$NODE_SO" "$db_so" "$SA_STD" "$ZIG_RT" -Wl,-rpath,"$(dirname "$NODE_SO")" -Wl,-rpath,"$db_dir" -lm -ldl -lpthread -o "$WORK/client"
# Explicit fixture library path only; successful operation is not authority for a real launcher.
LD_LIBRARY_PATH="$db_dir" "$WORK/client"
PYTHONDONTWRITEBYTECODE=1 LD_LIBRARY_PATH="$db_dir" python3 tests/check_held_db_orders.py "$DB_SRC" "$NODE_SO" "$HOST" "$DB_HOME" "$WORK"
