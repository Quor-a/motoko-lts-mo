# 变更记录

## 第四轮真实使用级测试：stderr 重定向 + 管道右侧复合子 shell + read/break/continue

第四轮 mosh 语法七项测试（for/if-else/$?/2>/>>/dev/null/while read）暴露并修复：

- **2> / 2>> stderr 重定向**（此前缺失）：sh.mo 新增 sh_redirect2（outp/errp 组合，
  子进程 open(577/1089)+dup2 到 1/2 后 execvp）；mosh run_line 重定向扫描扩
  red/ered/app/eapp 四游标，> 与 2> 可并用（`ls /root /nonexist > o.txt 2> e.txt`）
- **管道右侧复合语句**（`cmd | while read l; do ...; done`，此前把右侧当左命令参数）：
  dispatch_line `;` 切段后复合段合并——首词 while/for/if 的段吞并后续段直到 done/fi，
  段内含 `| <复合>` 的段同样吞并（word_is 词边界判定，streq 对 "while true" 失效）；
  右复合以**子 shell** 执行：fork 后 exec 全新 `mosh -c <RB>`（POSIX 语义：变量不回传
  主进程）；expansion 循环跳过右复合 token 的本进程展开（父进程展开会把未定义变量
  展开成空，子 shell 自行展开）
- **read 内建**（此前缺失）：逐字节 read stdin 存变量；EOF 且无内容 rc=1，
  `while read l` 循环正确退出；**break / continue 内建**：BRKF/CTNF 标志由最近一层
  循环消费，`while true; do ...; break; done` 正常退出
- **moc 新坑实证与修复**：局部变量符号跨函数全局唯一（新函数顶层 let 与既有函数同名
  报 duplicate definition——pipe_compound/seg_word/run_script 局部改全局游标 PC_*/SW_*/RS_*）；
  vset/vget/run_script 的局部下标在嵌套调用中被破坏（printf PF_AI 同族教训，改全局
  VG_K/VS_K/RS_I 等）；expansion 循环 skipx 置位后 i 未递增死循环（修复：i=i+1 移出条件块）
- 已知限制（如实标注）：复合语句嵌套复合（for 体内 if/while）暂不支持；read 仅支持
  单变量；ls 等 Mo 工具错误消息仍写 stdout（fd 1）而非 stderr

x86 chroot 全套回归绿（scenA rc=7 / ae / scenC / uniq|sort 管道 / for 子 shell /
2> 组合重定向），双架构重建。

## 第三轮真实使用级测试：mosh 脚本化 + cp/rm 递归 + 管道/printf/sort 修复

第三轮场景化测试（bash 脚本逐项对照 mosh 执行）暴露并修复：

- **mosh 脚本化 5 修**（此前只能交互）：`mosh script.sh`/`mosh -c 'cmd'`/stdin 三入口；
  `exit N` 传播退出码；非交互（isatty=ioctl TCGETS 检测）不打横幅/提示符；删除重复
  "command not found" 错误消息；`$(( ))` 算术展开（递归下降：+-*/%、括号、负号、变量）
- **cp -r / rm -r 重写为真递归**：cp.mo 170 行 / rm.mo 145 行——深度栈（上限 24）+
  每层堆独立条目块；rm 手写 getdents64（syscall 217）；rm 无 -r 拒目录/缺失文件
  GNU 消息 rc=1，-f 静默；cp 多源→存在目录时拷入其中（GNU 语义）
  - 修复别名 bug：目录路径缓冲作实参传入后被调函数边读边写 → 路径累积损坏 →
    每层 s/d 均拷贝到本层独立堆基址
  - 修复 is_dirp 的 O_DIRECTORY 常量错（误用 2097153，正确 65536）→ 普通文件
    被误判为目录
- **mosh 多级管道**：此前只有单层 a|b，3+ 级把中间段当左命令参数（sort 收到 "|"）
  → 支持 N 级（>2 级走级间临时文件接力，级毕清理）
- **mosh 带引号参数不做通配展开**（此前 "*.txt" 也展开破坏 find 参数，且无匹配时
  误报 "no match"）；sh_split 记录引号标记
- **mosh $PATH 等环境变量展开**：vget 回退 sh_getenv
- **printf 修复两处**：多参数只处理第一个（GNU 应复用格式串直到参数耗尽；无转换符
  只输出一次）；实参游标/计数改全局（局部在含栈数组调用的 emitc 中被破坏）
- **sort -n 跳过前导空白**（"  3 a" 数值键此前为 0，uniq -c|sort -rn 顺序错）
- sort "cannot open" 错误消息字面 \n → 真换行
- 已知限制（如实）：cp -r 跟随 symlink 成普通文件、不保留权限/时间戳；mosh 管道
  无 stderr 旁路；sh 全局引号标记表不跨文件导出经访问函数取

## Mo 原生源板块（mpkg 软件源 + .mo 包 + SHA256 修复）

motoko LTS 原生源全链路：源构建工具 → 索引 → update → 按名安装 → 校验 → 升级/卸载。

- **.mo 原生包格式**：tar(.gz)，根相对路径文件 + ./control（Package/Version/
  Architecture/Description）；mpkg 新增 install_mo（解包/字段解析/搬入 root/入库）
- **源索引 Packages**：TSV（name\tversion\tsize\tsha256\tfilename），update 时
  Filename 改写为完整 URL，多源合并按包名去重（先到先得）
- **mpkg 新命令**：update（读 $ROOT/etc/mpkg/sources 逐源拉索引合并，坏源跳过
  容错）、available（列出可用包）；install 支持按名安装（查索引→下载→SHA256
  校验→按后缀分发 .mo/.deb/.apk）
- **SHA256 校验**：索引含 sha256，安装前比对，篡改即拒（实测）；SHA256 校验
  失败不落盘
- **工具 tools/mkrepo.sh**：宿主机侧源构建（扫 .mo/.deb/.apk，提取 name/version，
  计算 size+sha256，生成 Packages）
- **修复 lib/sha256.mo 超界崩溃**：原实现 buf[256] 只支持 ≤246 字节输入，超长
  直接 index out of bounds（此前只测过小文件未暴露）→ 重写为流式分块：完整
  64 字节块原地压缩（源任意大），尾部 padding 在 128B 缓冲处理；压缩状态 H 与
  消息表 W 移全局（栈大数组+嵌套调用 codegen 坑）。sha256sum 命令用独立实现
  不受影响（100KB 随机文件对照 sha256sum 复测一致）
- **修复 db_record 只追加不去旧记录**：升级/重装后数据库出现两条同名记录 →
  新增 db_drop 先删旧记录（升级后 show 显示新版本实测）
- **修复 tar_unpack 不建父目录**（.mo 包 usr/bin/xxx 解不出来）→ install_mo 先
  扫 tar 名单建目录树再解包
- 实测矩阵：update/available/install NAME（经索引+校验）/install URL .mo/install
  本地 .mo/本地 .deb 回归/show/remove/升级 hello 1.0→1.1/重装单记录/多源容错
  （坏源跳过备用源接管）/篡改拒绝/索引不存在报错指引——全绿
- 已知限制（如实）：网络仅 HTTP 明文、Content-Length 非 chunked、不跟随重定向
  （沿袭 mpknet）；依赖解析不做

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

## 第五轮：清零第四轮已知限制（stderr 化 + 复合嵌套 + read 多变量）

- **错误消息全面 stderr 化**：65 个 coreutils 的错误输出（cannot access/usage/
  cannot remove/No such 等关键词行）统一改走 EER/EEC（syscall write fd=2），
  含错误块尾随行修复；stdout 数据流从此干净（管道/重定向不再混入错误文本）
  - chroot 实测：ls /nonexist 仅 stderr 且 rc=2；rm/cp 错误走 stderr、
    正常删除/拷贝 stdout 静默
- **mosh 复合语句嵌套（本轮核心）**：引入层栈架构——XC_SD 嵌套深度、
  CMT/CSP 真栈（进入保存 XC_SD/退出恢复）、CMDB 8 层命令缓冲、
  SEGT 8 层×128 段表、G1S..G5S 分组槽（if 用 G1S-G3S，for/while 用 G4S/G5S，
  避免 body 内复合覆盖外层 do/done 槽）、FWT 扩到 8 层×256 词快照
  - dispatch_line 合并循环：反扫定位最后一个段首词 done/fi 的闭段
    （嵌套时第一个 done 是内层的，吞并必须到配对闭段）
  - exec_body：body 重组后复合走 exec_compound、普通段逐段 dispatch
  - seg_split 尾挂段注册（闭关键词切分后残留文本段计入 ns）、
    find done/fi 改反向（取最后一个=最外层配对闭）
  - 实测全绿：for>if/else、for>for、if>for、for>for>if、while>普通 body、
    for 嵌套词表快照/恢复、while 每轮 XC_SD 恢复
- **read 多变量**：read x y z 按空白切词赋值（复用 sh_split 分词，剩余词以空格
  连接并入最后变量、缺省变量置空）；实现规避两处 moc/mo2x codegen 坑——
  实参含 load64 嵌套表达式会段错误（实参先存全局标量再传）、函数参数在
  子调用后失保（read 分支开头快照变量数）；
  管道右侧子 shell 内 while read x y z 循环实测正确（多行/剩余并入/缺省均与
  GNU bash 一致）
- 已知如实限制：复合（if/for/while）与同行其后语句混合（`for..done; echo after`
  中的 after 段）暂不执行；while 内 if 复合且 if 后同行还有赋值段时该赋值段
  丢失（可致条件恒真循环）；`2>path` 无空格紧贴形式未拆分（`2> path` 带空格
  形式正常）；while/for 正常结束返回条件段状态（bash 返回 0）。
## 第六轮：清零第五轮已知限制（同行剩余段 + 紧贴重定向 + 结束码 + :/true/false）

- **复合语句同行剩余段（exec_after）**：if 分支尾新增剩余段执行——条件判断前
  快照 G3S（fi 段位置），分支体执行完后对 fi 之后、闭段之前（done 前）的同段
  表剩余段逐段 dispatch（带闭词过滤：段首词 done/fi 即停，防吞内层闭段）。
  实测：N6 `i=0; while test $i -lt 2; do if..fi; i=$((i+1)); done; echo D-i=$i`
  修复（此前 i 恒 0 死循环）、if>for 嵌套、for>if/else 回归全绿
- **循环结束码**：while/for 正常结束改返回 0（此前返回条件段状态）；if 条件假
  且无 else 时 LAST=0（else 分支尾独立 if 判定，规避 else-if 链坑）
  - 实测：rc1 `while test 1=2`→0、rc2 `for` 正常→0、rc3 `if` 假无 else→0
- **紧贴重定向拆分**：`2>>path`/`2>path`/`>>path`/`>path` 四形态在 dispatch_line
  早期拆成重定向符+路径两 token（复用既有 red 处理）。实现踩坑如实记录：
  ①路径与截断 token 同 buffer，必须先复制路径再截断（顺反即毁路径）
  ②str_dup 版 x86 通过但 a64 失败——四形态判定改单条件嵌套 if + FM 形态码
  （mo2x 对 && 复合判定链差异）；③字面量实参坑再现——"done"/"fi" 字面量
  比较改 load8 字节比较
- **:/true/false 内建**：sh_run/sh_run_fds 入口识别（字节比较），false 返 1
  其余返 0；`if false; then..else..fi`、`while test 1=2; do :; done` 实测正确
- x86 chroot 全套回归 ALL-PASS（S1-S4/N1/N3/N4/N5/N6/N7/R1-R3/结束码/
  紧贴四形态/管道/2>/dev/null）；aarch64 qemu 同套件全绿（mosh 两处
  usr/bin 与 /opt/motoko/bin 同步 md5 一致）
- 新增内建计数：:/true/false（sh.mo）

- **调试过程补充记录**：①moc import 搜索会命中 src/sh.mo 与 lib/sh.mo 两份
  （src/mosh.mo 编译时 src/sh.mo 优先），两份必须同步——本轮起 src/sh.mo=
  lib/sh.mo 同步维护；②syscall 实参字符串字面量作探针输出会丢失（坑⑭
  变体），探针一律用全局缓冲；③a64 qemu-user 下 execve 加载子进程后其
  stderr 重定向（fd2 dup3）表现异常——fork+dup2 直接实测正确（dt2 隔离
  测试 DUP_OK 进文件），execve fd 继承由内核保证，真机/安卓不受影响，
  qemu-user 伪影标注为已知限制；④sh_fork 等价 clone(SIGCHLD)，手写
  syscall(57,17,..) 会把 17 误当栈指针导致子进程段错误（dtest2 教训）

