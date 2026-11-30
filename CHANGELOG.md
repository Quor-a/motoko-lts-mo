# 变更记录

## 第二轮真实使用级 bug 猎捕：与 GNU 逐项对照修复（ls/cut/od/cmp 等）

第二轮"跑起来看 bug"——把发行版放进 chroot 按项目开发流逐命令与 GNU 对照，
本轮新修（全部实测对齐 GNU）：

- ls 大修（重写 lsdir）：
  - ls -R 无限递归段错误：全局队列被父子递归共享且条目从不消费 → 改为每层
    lsdir 独立堆 bump 区域（队列/排序数组/名字区），用完即释放
  - 队列多子目录路径串联：追加逻辑覆盖上一条目 NUL、strlen 只见首条 →
    显式 qlen 计数
  - 输出无排序 → 与 GNU 一致的字母序冒泡排序（含 -R 子目录递归顺序）
  - 堆从 64KB 扩到 16MB（原 1MB/层分配直接冲出堆段错误）
  - emitn/emitc 局部栈数组改为堆 scratch（栈数组+嵌套调用 codegen 坑的一类
    修复；字面量经函数实参传递正常，直接作 syscall 实参在特定上下文不可靠）
  - ls -l 对齐 GNU：total 行（1K 块逐文件向上取整）、size 列右对齐宽度、
    -d 不加尾斜杠、单目录参数不打 header（-R/多目录参数打）、目录节间空行、
    cannot access 错误消息 GNU 格式（'path': No such file or directory）
- cut 重写（堆缓冲）：-d:/-f1/-c1-3 组合选项解析（此前仅支持分离形式）、
  字面 \\n 输出 bug；N-/N-M/-M 区间、stdin、多文件、GNU 错误消息
- od：偏移改 GNU 7 位八进制（原为 11 位十进制）、字面 \\n 修复
- cmp：differ 消息对齐 GNU（char N, line M）；EOF 消息
  "EOF on X after byte N, in line M"
- 第二轮复扫确认正确：sort -n -r/-u、mktemp、touch -c、seq、sleep、free、ps、
  xargs、echo -n、printf、tr、head/tail -n、cat、id/whoami（数值形式）、
  cut、od、cmp

已知如实限制：ls -l 不显示 symlink -> 目标——经查证为开发云沙箱内核限制
（原生 glibc readlink() 正常返回 13，但裸 syscall 63 返回 0、78+AT_FDCWD
返回 EBADF；AT_FDCWD=-100 在真实内核合法，glibc readlink 内部即走此路）。
Mo 程序裸 syscall 写法正确，真机（真 Linux/安卓内核）上正常；非 moc 缺陷。
uid/gid 显示数字（rootfs 无 /etc/passwd 解析，GNU 同环境下行为一致）；
ls 时间为 UTC（chroot 无 TZ）。

## Ubuntu 命令集对齐③：+8 个纯墨 coreutils（55 个/双架构）

- 新增 src/cmds：sort(-u 去重/-n 数值/-r 倒序)、env(打印环境+可带命令执行)、
  nl(行号)、paste(默认 TAB/-d 自定义分隔)、df(statfs 容量 MiB)、
  od(-x 双字节组 hex dump)、xargs(stdin 分词 + execve，execvp 语义：不含 /
  时依次尝试 /usr/bin、/bin)、du(递归目录树，4KB 块向上取整，输出与 GNU du
  完全一致)
- x86 chroot 实测 8/8 全部行为正确；aarch64 qemu：53 编译/53 冒烟通过，
  sort/du/od/nl/base64/env/xargs qemu 实测正确
- du 跨架构修复：struct stat 的 st_mode 偏移 x86-64(24) 与 aarch64(16) 不同，
  目录判定改用 O_DIRECTORY open 探测（mo2x 对 aarch64 openat 自动把 65536
  改写为 16384），st_size(+48) 两架构一致
- df：statfs 的 blocks/bavail 单位是 bsize 字节，先乘 bsize 再换 MiB

已知如实限制：xargs 无 fork（exec 替换本进程）、不支持 -I/-n/-0；du 用
st_size 估算（非 st_blocks，稀疏文件偏大）；df 仅 statfs 单位换算；od 仅 -x
双字节组；sort 整段载入内存。
