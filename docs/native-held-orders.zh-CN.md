# 本地候选：Node 门面的原生持有读者，不切换 SQLite 默认

范围：Linux x86-64；仅可信的同进程宿主已经获得一个打开的原生 DB 不可变读快照时，才将它交给调用方。不是从文件名打开数据库，不折用默认的 SQLite，不继承可过期的插件 Context，更不授予写权限。Node 基于 public ffe3fec1 后的标量 ABI 修正；配套 SA DB 3af3d7f2、SCI b0c1c79f。这里只核对正常自有订单，没有接触现有业务库或迁移数据。公开产品尚不能去掉 SQLite。

构建时明确选择 `-Ddb-provider=held-native -Dheld-db-lib-dir="$SDK"`。SDK 用来链接，不能成为安装包的运行时搜索目录；最终候选必须没有 RPATH/RUNPATH。测试负责通过私有受控目录解析精确的已选 libdb.so，检查该进程的实际映射；部署前仍需要可信安装器/启动者验证版本、对象和权限，不要把用户可更改的库搜索路径当作生产边界。默认构建不传这些选项，维持既有 SQLite 路线。

* 比较原有的 37 个 SQLite 名称：一个状态查询会明确报告不能提供完整 SQLite；另外八个操作是 close、prepare、step_json、bind_int、bind_null、reset、clear_bindings、finalize。其余 28 个明确不可用，并清空适用的输出；不能把状态查询算作完整 SQL 能力。新构造器 `NODE_DB_ATTACH_HELD_READER` 接受的是已打开的 owner，不是路径。只认底层已经支持的整数等值、参数化 SELECT，不伪造 SQLite 版本、写回执或连接行号。
* 每个连接持一份真实的 24 字节 DB 租约；每条语句还持有底层语句引用。活跃语句使该连接的 close 返回忙，最后一条语句完成后才能 close；DB 本身直到最后一份连接租约归还后才可关闭。重设不会换到“当前”状态。一个对照进程正常确认新订单时，已经持有的读者继续观察旧版本，新开读者才能核对新订单。
* 这个候选限 64 连接和 128 语句，用一个非阻塞的本地登记锁；不论是否同一连接，并发操作都可能立即返回忙。普通原生代码处于同一信任域，句柄不是对任意本地代码的隔离机制。没有交付多线程并行吞吐指标、跨进程/跨 fork 传递、一般写事务、备份与会话变更集、跨表 SQL 或掉电恢复的验收。
* 行 JSON 按实际物理列名及有符号值生成；只在拥有输出缓冲区后设置 ready。已经取出的行暂存在相应语句里，格式化或分配失败不会默默跳到下一行；reset 或有效 finalize 会丢弃这个暂存。本次只实跑正常输入，没有模拟内存故障。

## 重跑

准备上述两个固定仓库和 Zig 0.17，`DB_HOME` 是在私有目录经真实 SCI 安装的原生 DB 插件；`SDK=$DB_HOME/installed/db/current`。工作盘建独立输出目录，不用 /tmp：

```sh
zig build -j2 -Doptimize=ReleaseSafe -Ddb-provider=held-native -Dheld-db-lib-dir="$SDK" --prefix "$WORK_BASE/native"
zig build -j2 -Doptimize=ReleaseSafe --prefix "$WORK_BASE/default"
NODE_SO="$WORK_BASE/native/lib/libnode.so" WORK="$WORK_BASE/native-proof" tests/verify_held_db_contract.sh
python3 "$DB_SRC/verification/check_shipped_statement_abi.py" "$WORK_BASE/default/lib/libnode.so" "$HOST" "$DB_HOME" "$WORK_BASE/default-proof"
```

第三步另需导出 `SA`（能生成实际对象的正式 SCI）、`SA_STD`（libsa_std.a）、`ZIG_RT`（同工具链的 libcompiler_rt.a）、`HOST`（真实 hosted CLI）、`DB_SRC`、`DB_HOME`。调用程序走 node.sal 并验证 ELF 确实引用六个 Node 入口；SA 测试没有使用空实现或 C 后端替代。第四步的目录先创建；默认与候选应分开进程，以免对照 SQLite 自己污染候选的进程映射。完整产品最终切换仍须覆盖既有业务和恢复/迁移要求。
