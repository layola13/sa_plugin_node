"""Owned Linux orders only; exercise real installed Node and SA DB libraries. No migration."""
import argparse
import ctypes as C
import json
import os
from pathlib import Path
import sys
import tempfile

def main():
    parser=argparse.ArgumentParser()
    for n in ('db_checkout','node_so','host','plugins_home','work_disk'):parser.add_argument(n,type=Path)
    a=parser.parse_args()
    d,node_so,host,home,work=[getattr(a,k).resolve(strict=True) for k in ('db_checkout','node_so','host','plugins_home','work_disk')]
    if not __debug__ or sys.platform!='linux' or 'SA_DB_UNSAFE_NO_SYNC' in os.environ:raise SystemExit('requires Linux, normal sync, enabled assertions')
    sys.path.insert(0,str(d/'verification'))
    from check_shipped_statement_abi import Node,P,U,N,I,ref,sha,sqlite_dsos,check_managed
    from check_retained_statement_abi import common,run_current
    from check_managed_successor_order import run
    from check_cross_process_order_snapshots import Native,Snapshot
    from check_current_native_overlay import objects
    db_so=home/'installed/db/current/libdb.so'
    assert not sqlite_dsos()
    node=Node(node_so)
    mappings={Path(x.split(maxsplit=5)[5]).resolve(strict=True) for x in Path("/proc/self/maps").read_text().splitlines()
              if len(x.split(maxsplit=5))==6 and Path(x.split(maxsplit=5)[5]).name=='libdb.so'}
    assert mappings=={db_so.resolve(strict=True)}, "must use the exact chosen installed DB, not a different system provider"
    attach=node.lib.sa_node_plugin_db_attach_held_reader; attach.argtypes=[P,C.POINTER(P)];attach.restype=U
    status=node.lib.sa_node_plugin_sqlite_status_json;status.argtypes=[C.POINTER(P),C.POINTER(N)];status.restype=U
    p,n=P(),N();assert status(ref(p),ref(n))==0 and node.owned(p,n)['supported'] is False
    with tempfile.TemporaryDirectory(prefix='held-provider-owned-',dir=work) as z:
        root=Path(z)
        assert check_managed(host,home,root,common)==common
        native=Native(db_so,root)
        def snapshot():
            o=P();assert native.open(*native.addr,ref(o))==0 and o.value
            return o
        def attach_to(o):
            h=P();assert attach(o,ref(h))==0 and h.value
            return h
        def shape(o):
            meta=Snapshot();assert native.meta(o,ref(meta))==0
            return [meta.rows,meta.epoch]
        held=snapshot();assert shape(held)==[3,3]
        first=attach_to(held);second=attach_to(held);assert first.value!=second.value
        old=objects(root)
        assert native.close(held)==4
        # Paths cannot silently open SQLite or another provider; an ordinary unsupported API clears outputs.
        would=root/'order-reference.db';b=os.fsencode(would);empty=P()
        assert node.rc('open',b,len(b),ref(empty))==2 and not empty.value and not would.exists()
        changes=N(77);assert node.rc('changes',first,ref(changes))==2 and changes.value==0
        assert objects(root)==old
        sql='SELECT ID,CENTS FROM Orders_2026 WHERE CENTS=?1'
        with node.statement(first,sql) as s, node.statement(second,sql) as s2:
            assert node.rc('close',first)==4 and node.rc('close',second)==4
            node.ok('bind_int',s,1,-495);node.ok('bind_int',s2,1,725)
            assert node.step(s)==('row',common[0])
            assert node.all(s2)==[common[2]]
            node.ok('clear_bindings',s)
            assert node.step(s)==('row',common[1]);node.done(s);node.done(s)
            assert 'publication: confirmed' in run(host,home,root,[(62941,-440)])
            current=run_current(host,home,root,62941)
            assert current['rows']==[[62941,-440]] and current['epoch']==4 and current['view']=='current-locked'
            node.ok('reset',s);node.ok('bind_int',s,1,-440);assert node.all(s)==[]
            assert shape(held)==[3,3]
            node.ok('reset',s2);node.ok('bind_null',s2,1);assert node.all(s2)==[]
        assert node.rc('close',first)==0 and native.close(held)==4
        assert node.rc('close',second)==0 and native.close(held)==0
        fresh=snapshot();third=attach_to(fresh)
        with node.statement(third,sql) as s:
            node.ok('bind_int',s,1,-440);assert node.all(s)==[{'ID':62941,'CENTS':-440}]
        assert shape(fresh)==[4,4] and node.rc('close',third)==0 and native.close(fresh)==0
    assert not sqlite_dsos()
    print(json.dumps({'profile':'held native; no default switch','old_snapshot':[3,3],'new_snapshot':[4,4],
                      'two_connections_and_interleaved_statements':True,'new_order':[62941,-440],
                      'default_lookup':False,'native_process_libsqlite_count':0,'owned_result_buffers_released':node.freed,
                      'node_sha256':sha(node_so),'db_sha256':sha(db_so),'host_sha256':sha(host),
                      'legacy_writes_sessions_backup_covered':False,'physical_power_loss':False},sort_keys=True))
if __name__=='__main__':main()
