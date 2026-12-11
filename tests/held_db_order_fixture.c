#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
struct info { uint64_t rows, segments, epoch, locked; };
extern uint32_t sa_db_init_schema(const char*,uint64_t,const char*,uint64_t,const char*,uint64_t,struct info*);
extern uint32_t sa_db_tx_begin(const char*,uint64_t,const char*,uint64_t,void**);
extern uint32_t sa_db_tx_insert_row(void*,const void*,uint64_t,struct info*);
extern uint32_t sa_db_tx_commit(void*,struct info*);
extern uint32_t sa_db_open_read_table(const char*,uint64_t,const char*,uint64_t,void**);
extern uint32_t sa_db_close_read_table(void*);
extern uint32_t sa_node_plugin_free_buffer(const void*,uint64_t);
void *owned_db_order_snapshot(void){
    const char*r=":memory:held_consumer_orders", *t="Orders_2026", *p="Orders_2026.sadb-schema";
    const char*sc="#def MAX_ROWS = 8\n#def COL_ID_STRIDE = 8 // u64\n#def COL_CENTS_STRIDE = 8 // i64\n";
    struct {uint64_t id;int64_t cents;} row={62401,-125};struct info info={0};void*tx=NULL,*snap=NULL;
    if(sa_db_init_schema(r,strlen(r),p,strlen(p),sc,strlen(sc),&info) ||
       sa_db_tx_begin(r,strlen(r),t,strlen(t),&tx) || !tx ||
       sa_db_tx_insert_row(tx,&row,sizeof(row),&info) || sa_db_tx_commit(tx,&info) ||
       sa_db_open_read_table(r,strlen(r),t,strlen(t),&snap) || !snap)exit(71);
    return snap;
}
const char*held_order_query(void){return "SELECT ID,CENTS FROM Orders_2026 WHERE CENTS=?1";}
int32_t check_held_order_output(void*owner,uint64_t ready,const char*p,uint64_t n,uint64_t attach_rc,
                               uint64_t prepare_rc,uint64_t bind_rc,uint64_t step_rc,uint64_t busy_rc,
                               uint64_t finalize_rc,uint64_t close_rc){
    const char*want="{\"ID\":62401,\"CENTS\":-125}";
    int row=p && n==strlen(want) && !memcmp(p,want,n);
    int ok=row && ready==1 && attach_rc==0 && prepare_rc==0 && bind_rc==0 && step_rc==0 && busy_rc==4 && finalize_rc==0 && close_rc==0;
    if(p && sa_node_plugin_free_buffer(p,n)!=0)return 72;
    if(sa_db_close_read_table(owner)!=0)return 73;
    printf("row_json_matches=%d ready=%llu attach=%llu prepare=%llu bind=%llu step=%llu busy_close=%llu finalize=%llu close=%llu\n",row,(unsigned long long)ready,(unsigned long long)attach_rc,(unsigned long long)prepare_rc,(unsigned long long)bind_rc,(unsigned long long)step_rc,(unsigned long long)busy_rc,(unsigned long long)finalize_rc,(unsigned long long)close_rc);
    return ok?0:74;
}
