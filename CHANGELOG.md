# 变更记录

## 第七轮：服务管理 + 系统底座（svcctl + mosyslogd，全真实现）

本轮补齐"系统底座"差距清单中的**服务依赖管理**与**日志系统**两项（此前 /init、inittab、rcS 仅骨架，服务管理与日志空白）。

### svcctl —— 服务管理器（墨语言原生，src/cmds/svcctl.mo）
- 服务声明 `/etc/svc/<name>.conf`（`exec:` 必填；`after:` 依赖；`respawn: 1` 退出自动重启；`order:` 同层顺序）。
- **boot**：DFS 拓扑排序启动全部服务（依赖先于被依赖，环检测报错拒绝启动）。
- **start / stop / restart / status / list**：start 递归先拉起依赖链；stop kill 进程组+pid；status 按 /run/svc/<name>.pid 探活（kill(pid,0)）。
- **daemon**：常驻监管，wait4(-1) 收尸；respawn 服务退出后自动重启（实测 respawn 循环正常）。
- 进程管理 syscall 直用：fork(57)/wait4(61)/kill(62)/setpgid(109)；服务 stdout+stderr 重定向 /var/log/svc/<name>.log（1089 追加）。
- 全局游标纪律实证：递归拓扑排序（SV_DEPTH 分层游标 SV_VI）、依赖索引、sv_itoa 独立游标——**moc 全局游标被深层调用污染的三个新实例**。

### mosyslogd —— 日志守护（RFC3164 over UDP 514，src/cmds/mosyslogd.mo）
- bind 0.0.0.0:514，recvfrom 收 `<PRI>MSG`，解析 PRI。
- 写 /var/log/messages（全量）+ /var/log/errors（PRI<=4 分档），行格式 `YYYY-MM-DD HH:MM:SS <IP> <PRI> msg`（UTC 儒略日历法，与 date 同源）。
- 配套 **logger** 客户端（src/cmds/logger.mo，`logger [-p PRI] "msg"`，UDP sendto 127.0.0.1:514）。
- 双架构实测：x86 chroot 与 a64（qemu）各验证 info/err 分档落盘正确。

### init/服务接线
- mkrootfs.sh（x86，新增）：etc/inittab（sysinit/respawn/ctrlaltdel）、etc/init.d/rcS、etc/svc/{syslog,net}.conf（rcS 内 `svcctl boot` + `svcctl daemon &`）。
- mkrootfs-aarch64.sh：rcS 同样接线（路径 /opt/motoko/bin，Mo 组件 opt-in 语义）；mosh 双处同步铁律写入脚本（opt/motoko/bin 与 /usr/bin md5 一致）。
- a64 rootfs mkdir 补 var/log/svc、run/svc。

### 新抓坑（第八条教训续）
1. **fork 子进程必须显式 heap_init()**：moc 静态 ELF 的 mem.mo bump 分配器 hb/hp 全局在 fork 后若无初始化实例，sh_which→str_dup→alloc 会拿 hp=垃圾值（strace 铁证 brk(0x1020)）——子进程 SEGV si_addr=0x10/0x20。修法：main 入口 heap_init()，fork 继承。
2. **heap_init() 类初始化调用放 main 入口而非 fork 子分支**：fork 返回值全局（SV_P）在子分支内函数调用后失保（坑⑬变体），子分支修堆会把父分支返回值也搞坏（"started pid=0" 假象）。
3. **实参含 load64(...) 直接传给函数**：mosyslogd 时间戳为空——`ms_fmt_ts(load64(&tv), out)` 实参求值错位；先存全局标量再传。
4. **辅助函数 strcpy(out,...) 语义污染**：ms_num_out 用 strcpy 覆盖累计缓冲开头（时间戳丢失）；追加场景必须 strcat。
5. **数字转串游标复用**：lg_num 用数值变量兼当结尾下标写 NUL（PRI 全变 0）；位数与数值游标必须分离。
6. **调试利器**：strace -f 铁证定位（brk(0x1020) 一行锁死 hp=0x20）；apt strace 宿主可用。

### 已知限制（如实标注）
- svcctl：无 socket activation、无 cgroup 治理、无 dbus/udev 热插拔（下轮板块）；respawn 服务被 stop 后 daemon 仍会再拉起（无 disable 标记）。
- mosyslogd：仅 UDP 514（无 unix socket /dev/log）、无按 facility 分文件、无轮转（rotation）。
- a64 冒烟 FAIL-2tight 仍为第六轮定性的 qemu-user execve fd2 伪影，非代码 bug（真机不受影响）。

### 实测矩阵（双架构全绿项）
- x86 chroot：boot 拓扑（syslog order1 → net after syslog）/status/list/stop/start/restart、respawn 循环、依赖未知报错、环检测、服务日志落盘、logger→UDP→messages+errors 分档。
- a64（qemu）：同套件 + mosh 回归全绿（FAIL-2tight=已知伪影）、mosh 双处 md5 一致（06c3f875a4b55140be2662e40905e0bf）。

---

## 第四轮真实使用级测试：stderr 重定向 + 管道右侧复合子 shell + read/break/continue
