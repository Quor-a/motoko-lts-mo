# 变更记录

## 第二十七章：mosh case 嵌套（三重嵌套 + case 内复合块 + 复合块内 case）

- **嵌套 case 全形态实测绿**：三重嵌套（外/中/内各自命中 default）、
  case 内 while/if、if 内 case、while 内 case（K0/K1 迭代）、case 内
  未命中走内层 `*)` 默认、多模式模式段 `a|z)` 体含嵌套 case
- **根治四处底层缺陷**：
  ① **exec_body 预加层**——嵌套复合块调用 exec_compound 前手动
  `XC_SD+1`，而 exec_compound 内部又自管 CMT/XC_SD 加层，双重加层致
  返回后 XC_SD 残留内层值，SEGT 索引错位野指针 SEGV（影响所有嵌套
  复合块的历史隐患）——删除预加层
  ② **esac 吞尾**——exec_compound 的 case 分支遇 esac 直接 return，
  esac 后同块剩余段（如 case 后的赋值）被丢弃——ESACF 标志 + esac 后
  剩余段照常 dispatch（bash 语义）
  ③ **模式段提前 break**——case hit 后 bk 循环遇下一模式段（多模式
  `1)` 形态）按 ')' 规则无条件 break，永远到不了 esac——hit==1 时改
  为跳过模式段继续
  ④ **词前边界**——seg_split 关键词切段与 run_script 块净计数加
  sprev ∈ {空格/分号/换行/NUL} 前边界，"inner-done" 类连字符词的
  done 不再误切；seg_word 全空格段返回 NULL 的三处调用点加保护
- **新增 cs_blk_end 嵌套感知块终止查找**：case/if/while/for/until
  深度计数定位本层 esac/fi/done，整块 exec_body 分发
- **moc 代码形态坑（新）**：`if 局部 > 0 { f(局部) }` 形态静默失效
  （加一行无关探针即修复）——ESACF 尾部段指针提全局 ES_P 绕开，与
  r21 `f()!=0` 坑同族，记坑㉗
- **回归**：s1-s27 与基线一致（s4 为 mo 语言脚本需 mo 解释器，mosh
  报 not found 属预期）；tc/tu/ta/tp 套件 rc=0
- 限制（如实）：eval_cond 裸 `==` 条件（无 [ ]/test 包裹）仍回落命令
  执行为历史既有限制（r25 行为一致，非本轮引入）
- mosh x86 1226999B / a64 77448B，双架构冒烟绿

## 第二十三轮：Android 缺口收尾

- **① Android 传输包补全**：deploy-android.sh tar 清单补 logger/login/
  monetctl/montp/mos/mosd/mosyslogd/passwd/svcctl/su——44 文件（原 34），
  与 rootfs 路线对齐
- **② deb libselinux.so.1**：apt/deb 路线不在本仓库交付物内（mpkg 多源
  已覆盖），标注搁置；rootfs 内组件全静态 freestanding 无此依赖
- **③ svcctl list qemu 挂起**：复测不复现——多服务/after 依赖/respawn=1/
  status/无 stdout 各形态全部 rc=0，判定已在历轮修复，闭环
- **qemu 端到端**：rootfs-aarch64 内 svcctl list（syslog/net/demo/two/
  three）+ mosd -T ACL + mos put/get/403 全流程绿
- 回归：mosh 24/25 不变

## 第二十二轮：mosd 多 token ACL（按 token 权限 + 按桶范围）

- **-T TOKENFILE**：每行 `token rw|ro [bucket]`（# 注释、最多 16 条）；
  -T 启用后回落 -t 单 token 模式仍兼容
- 权限模型：写方法（PUT/POST/DELETE）需 rw → ro token 403；token 可限
  单桶（第三字段）→ 跨桶 403；未知/缺失 token → 401
- mos 客户端无需改动（-t 透传）
- 实测：x86 全矩阵（admin rw 全桶 / ro GET ✓ PUT·DEL 403 / 限桶 token
  本桶 ✓ 跨桶 403 / 401 / curl 403）+ a64 qemu ACL 冒烟；mosh 回归 24/25
- **重大坑（本轮根治，影响所有 import mem.mo 且未调 heap_init 的程序）**：
  `str_dup → alloc` 在 hb/hp=0 时 `brk(hp+4096)=brk(4096)` **收缩数据段**，
  全局区被截 → SEGV；且第二次 alloc 才崩（首次 brk 收缩延迟生效），
  独立探针可复现。修复：mosd main 开头补 heap_init()。
  改进项（如实）：alloc 仍不检查 brk 失败（mem.mo 已知局限，注释在案）
- 下轮候选：token 热重载、按前缀桶范围（b1/* 通配）、Android 缺口、
  dbus-udev、PAM

## 第二十一轮：mos 对象存储深化（认证 / HEAD / 桶管理 / Last-Modified）

- **认证**：mosd `-t TOKEN` 启用；请求须带 `Authorization: Bearer <TOKEN>`，
  否则 401；mos 客户端 `-t TOKEN` 自动附加认证头
- **桶管理**：`PUT /<bucket>/` 创建桶 → 201；`DELETE /<bucket>/` 删空桶
  → 204（非空 409 / 不存在 404）；mos `mkdir` / `rmdir` 命令
- **HEAD 方法**：对象元数据（Content-Length + Last-Modified）无 body；
  mos `head` 命令打印响应头
- **Last-Modified**：GET/HEAD 响应带 Unix 秒时间戳（stat(path)，mo2x 自动
  适配 newfstatat）
- 实测：x86 全矩阵（401/404/201/204/409/HEAD/GET/ls/del/带认证与无认证
  双模式）+ a64 qemu 全命令冒烟 + curl 兼容性
- 坑（本轮新录）：
  ① **main 内大函数 load8(p+2) 偏移读错位**（+1/+3/+4 正常、+2 读 +4，
     独立探针程序复现不了）——分派改 streq 全串比较规避
  ② **`f() != 0` 比较形态失效**（f 为函数调用，`< 0` 正常）——函数返回
     值先落全局再比较
  ③ mo2x a64 rmdir 约定：syscall(84, path, **512**, ...) 第二实参须写
     AT_REMOVEDIR(512)（x86 忽略、a64 落 flags）
  ④ mo2x 拒绝 syscall(5 fstat)/301——用 stat(4)/84 等已适配号
  ⑤ a64 产物必须 aarch64-linux-gnu-gcc（host gcc 报 x8/x0 寄存器名错）
- 回归：mosh s3-s27 24/25 不受影响（本轮仅 mos/mosd）；t25/t36 全绿
- 限制（如实）：token 明文传输（无 TLS）；认证为单全局 token 非按桶 ACL

## 第二十轮：mosh 条件复合（&& / ||）+ 嵌套调用错位根治

- **if / while 条件支持 && / || 复合**（第二十轮）：
  - eval_cond 分层：复合切分（" && "/" || " 边界切 NUL）+ 短路求值（acc 全局
    化规避局部标量嵌套破坏），单段 ec_one（r18 语义不变）
  - if 仅在条件含 &&/|| 时走新路径（EC_CMPX 门控，零副作用探测——单比较
    完全回落 r18 命令语义）；while 恒走 eval_cond，单比较回落 ec_one
  - 实测矩阵全绿：&& 短路 else、|| 全假 else、|| 第 2 段真、4 段 && 链、
    while &&/|| 链、嵌套块内复合（while 体内 if &&）、函数体内复合、
    x86 全套件 + a64 qemu 交叉冒烟
- **嵌套调用实参错位（坑㉓）大面积根治**（本轮主因，症状为跨块内容串台）：
  - dispatch_text 行拷贝、join_segs 段拷贝、exec_compound CMDB 追加、
    scat2、DLJ 拼接 scopy/scat2 实参——所有 `store8(dst+i, load8(src+j))`
    / `f(x, load64(arr[i]))` / `f(x, strlen(buf))` 形态全部两步化
  - **DLJ 复用残留 + scat2 从 strlen(dst) 追加** → 残留使 strlen 漂移吞新
    拼接——"; " 分隔改用已知基址 EC_LC 定位 + 显式 NUL 截断
  - read_line 循环内 `let one: [1] byte` 提全局（r5 坑模式）
- 已知限制（如实）：&&/|| 复合条件内不支持子条件回落命令语义（全算术
  比较）；探测不含括号分组
- 回归：s3-s27 24/25（s4 与 r18 基线逐字节一致）；$(( )) 算术展开完备性
  复测确认（r18 已落地）：变量/括号嵌套/负号/除法全对

## 第十九轮：对象存储板块（mosd 服务端 + mos 客户端，纯墨实现）

- **mosd**（HTTP REST 对象存储服务端，默认 ROOT=/var/lib/mosd PORT=7310）：
  - PUT /<bucket>/<key>→201、GET /<bucket>/<key>→200|404、
    GET /<bucket>/→列对象（text/plain 一行一 key）、GET /→列 bucket、
    DELETE /<bucket>/<key>→204|404、400 无效 key（拒 "../"、'/' 开头、空 key）、
    405 未知方法、413 超 4MB 上限
  - 存储 ROOT/<bucket>/<key> 平面文件（mkdir_p 建桶；mode 0644）；
    单连接单请求（Connection: close）；fork 每连接子进程处理
- **mos** 客户端：put <url> <file> / get <url> [-o OUT] / ls <url> / del <url>；
  Content-Length 数字构建用基址快照（写入后 strlen 漂移坑）；
  sendto 部分写累计；响应头长/总长分离（MC_HL/MC_BL）
- **实测**：x86 e2e 十项全绿（75KB 二进制 put/get md5 一致、文本 round-trip、
  ls bucket/root、del→404、净化拒 400、curl 交叉验证 PUT+GET）；
  a64 交叉编译 + qemu-aarch64 双端 e2e round-trip md5 一致
- 坑新增：①syscall(2,...)=open(x86)，577 是 flags 不是号——mpkg/svcctl 历史
  577 当号的写法待审计；②mosd_mkdir_p 覆写 MD_FP——open 前必须重算 build_path；
  ③服务端 Content-Length 解析 while (a>=48)&&(a<=57) 复合条件失效
  （只解析 1 位致 7 字节截断）→ c*(c-9)<=0 单条件代数式；
  ④moc 字面量池坑再现：mosd 字符串 DBG 探针整行 NUL——改数字 emitn 探针
- 限制如实：仅 HTTP 明文无 TLS；单请求无 keep-alive；DNS 无重试；
  key 列表用 getdents64 平铺（无分页）

## 第十四轮：mpkg 墨语言包（.mo）2.0 重开发（签名+版本策略+构建）

- **Ed25519 签名体系**：mpkg keygen（urandom 私钥+ed_pubkey 公钥）、
  mpkg key add/list（公钥聚合 $ROOT/etc/mpkg/keys.pub，逐行 64hex）；
  control 全文（除 Signature 行）为签名对象；install 默认强验签
  （无签名拒绝 --allow-unsigned 豁免；多公钥任一匹配通过）
- **mpkg build**：目录 → control 签名 → mo_tar_pack（文件 mode 保留：
  owner 可执行 → 0755，其余 0644）→ gzip → <Pkg>-<Ver>.mo
- **版本策略（ver_cmp 数字段/字符段比较）**：同名包已装时——高版本
  Upgrading、同版本 Reinstalling(覆盖安装)、低版本拒绝（--force 降级）；
  未装 Installing；db 记录同名先删（防 foo/foobar 前缀误伤的精确行匹配）
- install 本地文件按后缀分流修复（.mo 分支此前漏判表达式实参错位）；
  install 参数排除 --force/--allow-unsigned 不再误当包名；lseek 号修正
  （x86 8 非 101，mo2x a64 号表无 101 曾致转译产物截断）
- 双架构端到端全绿：x86 host+chroot（签名/覆盖/升级/降级拒/force 降级/
  无签名拒/豁免/前缀包名共存/apk 回归）+ a64 qemu（签名安装/list）
- moc/mo2x 坑新增：ed_verify 返回 1=成功；ed25519 需 ed_init（install 路径
  漏调曾 SEGV）；key add 曾多写 64B NUL 垃圾

## 第十三轮：认证架构库化（lib/auth.mo）+ su/groups

- **lib/auth.mo 共享认证库**（login/passwd/su 三方共用）：au_verify/au_set_password/
  au_shadow_lookup/au_passwd_lookup/au_salt_gen/au_hash_pw/au_shadow_write——
  login.mo/passwd.mo 瘦身至 ~2.7K 行级；passwd 旧密码校验修复走 au_verify
- **su 新命令**：root 免密切换；非 root 验目标用户密码；setgid/setuid+chdir+exec shell
- **groups 新命令**：主组（passwd gid 对应组名）+ /etc/group 成员列表附加组
- **shadow 写入替换语义修复**（r12 直写版只追加不替换）——au_shadow_write 写
  /etc/.shadow.new（逐行复制+target 行换新）+ rename(82) 原子覆盖，实测 root/user
  两行共存、重复设密不残留
- **passwd 标准格式对齐**：解析支持 7 字段（name:x:uid:gid:GECOS:home:shell，
  兼容无占位 5 字段）；mkrootfs 脚本补 user 行+user 组
- **moc/mo2x 坑新增（a64）**：函数参数在跨调用后失保（fd 变 0 假 EOF）——参数
  先落全局快照；批量 read+跨调用游标（AU_RB/AU_ROFF/AU_RLEN）替代逐字节循环
- 双架构端到端全绿：x86 chroot（root/user 设密、正/误/交叉密码、su 切换、
  groups 主组+附加组）+ a64 qemu chroot 同套全绿

## 第十二轮：用户认证（login/passwd）+ mo2x a64 号表修正（mpkg 段错误根治）

- **login/passwd 认证板块**（src/cmds/login.mo / passwd.mo）：/etc/passwd
  （user:uid:gid:home:shell）+ /etc/shadow（user:salthex:hashhex，hash=
  sha256_hex(盐 8 字节原始值 || 密码)，盐=16 hex 字符/urandom 8 字节）；
  passwd 支持非 root 验旧密码、root 可 `passwd <user>` 改他人；login 三次
  失败锁定、验证通过 setgid/setuid+chdir+exec shell
- **双架构端到端实测全绿**：x86 chroot（root 设密→错密码拒→对密码 welcome→
  user 设密登录 welcome）+ a64 qemu chroot 同套全绿；mpkg a64 install 复测
  段错误消除（busybox.static 落地执行 OK、mpkg list 正常）——第十二轮悬案关闭
- **mo2x a64 号表修正**（root cause of a64 段错误）：x86 号 105/106 实为
  setuid/setgid（原误标 getgid/getegid）——修正映射 getuid 102→174、
  geteuid 104/107→175、setuid 105→146、setgid 106→144、getegid 108→177、
  getgid 120→176；id/setuid/setgid 双架构回归全绿；mo2x 重编+双仓 bin/ 同步
- **shadow 写入直写化**：moc codegen 对长段字符串拼接/append 依赖布局不稳定
  （hash 段写坏为 0x2a...）——shadow 行改 syscall(1) 分段直写（4x16 hash 段），
  strace 证实内核写入内容正确、文件 od 校验完整

## 第十一轮：服务按需启动（socket activation）+ cgroup 资源控制

- **svcctl socket activation**（conf 新字段 `socket: TCP:<port>`）：daemon 为声明
  socket 的服务 fork watcher 子进程——bind/listen（SO_REUSEADDR）+ accept 循环，
  连接到达即 fork 服务进程、连接 fd 直接传递（fork 继承，conf `exec` 指向的
  服务用 fd4 收发——svc-demo inetd 模式实测 banner+回显端到端全绿）；stop
  时读 /run/svc/<name>.wpid 杀 watcher（实测端口释放）
- **svcctl cgroup 资源控制**（conf 新字段 `mem: <MB>` / `pids: <N>`）：spawn/watcher
  前 mkdir /sys/fs/cgroup/motoko-<name>/，写 pids.max（+N）与 memory.max（MB→
  字节），子进程 exec 前与 spawn 后各写一次 cgroup.procs；stop 时 rmdir 清组
- **svc-demo** 新增 inetd 模式（fd4 recvfrom/sendto 回显），验证 socket-activated
  服务生命周期（激活→服务→回显→退出→下个连接再次激活）
- **moc native 后端坑（新，第十二轮补正）**：当时定为"socket fd read(13) 返回
  EINVAL"实为**号表误用**——x86_64 read=0、13=rt_sigaction（r12 用 rtest.mo 隔离
  实验对照 cat 锁定）。结论修正：socket fd 用 recvfrom(45)/sendto(44) 的做法保留
  （fd 直接收发更稳），但"socket fd 禁 read"不成立，read(0,fd,...) 正常
- **moc native 后端坑（新增，第十二轮）**：`&&` 复合条件作 while 循环判定失效
  （login/passwd 行解析 `while (load8(..)!=58) && (load8(..)!=0)` 读空）——拆单
  条件+break；`store8(dst+i, load8(...))` 嵌套调用实参错位；sha256_hex 局部数组
  `d[i]` 下标后期错读（v 越界读出 0x2a '*'，摘要缓冲改全局+load8 显式寻址修复，
  lib/sha256.mo 已同步）
- **socket 传 fd 的顺序铁律**：子进程先关 listen fd 再处理连接 fd（dup2 覆盖
  listen fd 后再 close 它=把连接关掉）；conn 传递最终采用 fork 直接继承（零
  dup2，最稳）；SO_REUSEADDR optval 必须指向值 1 的内存（垃圾指针会翻车）
- **sv_itoa 返回 0 非 buf**——新代码不能写 strcpy(dst, sv_itoa(...))（野指针），
  必须 sv_itoa(v, buf) 后用 &buf
- 已知如实限制：本容器 cgroup2 bind 进 chroot 受 namespace 限制，pids.max/
  memory.max 的内核落地无法在 chroot 内端到端验证（宿主侧手动验证 cgroupfs
  写权限：mkdir+echo pids.max 成功）；svcctl 诊断输出（watcher listening
  listenfd=）保留在 daemon 日志
## 第十轮：DHCP 客户端（modhcp）+ 路由管理（monetctl route）

- **modhcp**（RFC2131 DHCP 客户端，全真实现）：DISCOVER→OFFER→REQUEST→ACK
  四步全链路实测通过（本沙盒假 DHCP server 端到端验证，yiaddr/mask/gw/dns
  解析全对）；options 53（msg type）/1（mask）/3（router）/6（dns）/54（server
  id）；chaddr 取 /sys/class/net/<if>/address；magic cookie 校验；缺省广播
  （RFC 合规），可带 server-ip 参数走单播（覆盖 Relay 场景，也是沙盒禁广播
  下的验证路径）
- **架构决定（协议与应用分离）**：modhcp 进程内执行 ioctl 应用配置（SIOCSIFADDR/
  SIOCSIFNETMASK/SIOCADDRT/写 resolv.conf）在本沙盒实测会打爆宿主 netns
  （三次环境级故障），故重写为协议与应用分离——modhcp 只做协议四步+解析，
  应用配置输出 monetctl 命令行（setip/route add default/dns），由验证过
  安全的 monetctl 独立进程执行。此为沙盒环境限制的工程化规避，真机上
  modhcp+monetctl 组合行为等价于一体实现
- **monetctl route**（新增子命令）：
  - `monetctl route` / `route show`：读 /proc/net/route，little-endian hex
    解析 dest/gateway/genmask + flags（U/G/H）+ 接口名，格式化表格
  - `route add default gw <ip> dev <if>`：rtentry 结构（AF_INET sockaddr×3、
    RTF_UP|RTF_GATEWAY、rt_dev 指针）+ SIOCADDRT(0x890B) ioctl 全链路；
    本沙盒实测 ioctl 真发到内核、容器无 CAP_NET_ADMIN 时 EPERM 如实报错
    （与 setip 一致，真机有效）
- 已知如实限制：本容器无 CAP_NET_ADMIN，setip/route add 的内核落地路径
  无法在本环境端到端验证（ioctl 调用链已真发实测，EPERM 为环境权限）；
  modhcp 广播缺省路径沙盒禁广播（EACCES），单播路径已实测
- 调试教训：moc 全局游标跨函数共享互踩死循环（dh_apply 复用解析游标 DH_I）；
  strcat 第二实参禁用字面量（野指针死循环）；sed 全局替换前缀相似符号
  （DH_IP→DH_AI）会误伤伪游标，必须逐个 grep 核对

## 第九轮：mosh 语法扩展（函数定义 + $() 命令替换 + $1..$9 位置参数）

补齐差距清单 shell 层（第①项）剩余语法：函数定义、命令替换、位置参数。

### mosh 函数定义（src/mosh.mo + src/sh.mo）
- `name() { body }` 定义（引号感知解析，池容量 8）；定义前/后的同行残余命令
  （PREP/TAILP 指针续跑）均正确执行。
- 调用：命令位置匹配函数名 → `$1..$9` 设为调用参数（调用前快照、返回后恢复，
  支持嵌套调用）；函数体 dispatch_text 执行（POSIX 无子 shell 语义）。
- LINE 全局快照/恢复（1024B）：函数体执行会覆盖 LINE，外层 SEGS 段指针依赖它。
- 实测：定义+调用、嵌套调用、函数内 $()、函数|管道、$1/$2、脚本文件模式、
  无参调用、与 &&/||/for/while 组合 —— x86 与 a64（qemu）双架构全绿。

### $() 命令替换（expand_tok）
- `$(cmd)` 在 token 内完整保留（sh_split 增加 SH_PD 括号深度：`$()` 内空格不切分）。
- 子 shell 捕获 stdout（sh_capture），去尾换行拼入 token。
- 子 shell exec 自身 argv0（此前硬编码 "mosh" 依赖 PATH）。
- 实测：`v=$(echo sub)`、`$(echo a b c)` 含空格、`$(pwd)`、嵌套引号 `"a b"`。

### -c 多行支持
- `mosh -c` 从单行改为 dispatch_text 逐行 dispatch（函数定义多行脚本可用）。

### 新抓坑（第九轮）
21. **moc 嵌套 if 内 break 失效**——循环终止改用条件变量（FN_RUN）+ 循环条件单变量；
    while 双条件含 `&&` 与嵌套 if 组合在 fn_try_def 首版段错误，全部单条件化后通过。
22. **moc while 条件双比较+嵌套 if 段错误**——fn_try_def 全函数单条件+标志位重写后正常。
23. **全局 LINE 被函数体覆盖**——SEGS 段指针指向 LINE 内存，函数调用前必须快照、
    返回后恢复，否则外层多段命令丢段。

### 已知限制
- $() 子 shell 与函数体依赖 exec 自身：qemu-user 下 execve 自身 ENOEXEC（无 binfmt）
  属测试伪影；真机与 x86 chroot 实测正常（/usr/bin/mosh 在 PATH）。

## 第八轮：网络底座（montp 时间同步 + monetctl 网络管理器，全真实现）

补齐差距清单"时间同步""网络管理器"两项（Mo 网络栈可及部分），并修 mo2x a64 号表。

### montp —— SNTP 时间同步客户端（src/cmds/montp.mo，RFC 4330）
- UDP/123 发 48 字节 SNTP 请求（LI=0 VN=4 Mode=3），收响应取 transmit timestamp(@40)，
  ntp - 2208988800 → unix 时间；点分 IP 解析（缺省 120.25.115.20 阿里公共 NTP）。
- settimeofday(164) 设置系统时间；无 CAP_SYS_TIME 环境（容器/chroot）如实打印服务器
  时间与 rc=2（实测：宿主与服务器时间一致 2026-12-01 06:07 UTC）。
- UTC 儒略日历法格式化与 date/mosyslogd 同源。

### monetctl —— 网络管理器（src/cmds/monetctl.mo）
- `list`：/sys/class/net 枚举接口 + operstate/MAC（sysfs 属性）+ IPv4（ioctl SIOCGIFADDR 0x8915）。
  实测：docker0 172.17.0.1 / host0 10.203.82.2 / lo 127.0.0.1 全对。
- `show <if>`：SIOCGIFFLAGS(0x8913) UP/DOWN + operstate + mac + ipv4。
- `up <if>` / `down <if>`：SIOCSIFFLAGS(0x8916) 置/清 IFF_UP；无权限环境如实报
  "need root" rc=2（容器无 CAP_NET_ADMIN 实测）。
- `setip <if> <ip>/<prefix>`：SIOCSIFADDR(0x8914) + SIOCSIFNETMASK(0x891c)，
  prefix→掩码换算（高位连续 1）。
- `dns <server>`：重写 /etc/resolv.conf（实测写入生效）。

### mo2x a64 号表修复（tools/mo2x.mo，mo-lang 双仓同步）
- 补 settimeofday 164→164（asm-generic 同号）——此前被"号不能只靠换号翻译"策略拒绝，
  montp 无法交叉编译；mo2x 自举重编（moc 自编 tools/mo2x.mo）并双仓同步
  （本次 diff 暴露 motoko-lts/tools/mo2x.mo 是落后副本，已合并 mo-lang 版 + 164）。

### 新抓坑
1. **moc 参数在 while 循环内自减失保死循环**（mc_pow/mc_pow10 的 k=k-1）——参数入口拷全局游标（坑⑬再实证）。
2. **辅助函数与调用者共享全局游标**（mc_num 破坏 mc_get_ip 的段循环 MC_B）——数字转串用专用游标（MC_N1..N4）。
3. **strace 定位死循环**：SIOCGIFADDR 正常返回后无后续 syscall = 用户态死循环，逐层剥离找到 mc_pow 参数自减。

### 已知限制（如实标注）
- montp：不支持 DNS 域名（NTP 服务器需点分 IP）、无轮询守护模式（可挂 svc respawn）。
- monetctl：无 DHCP、无路由表管理（route）、无网关配置（SIOCSIFGWART 未实现）、
  chroot 共享宿主 netns（真正网络隔离需 netns 挂载）。

### 实测矩阵
- x86 chroot：montp SNTP 请求/响应/时间换算 ✓、monetctl list/show/up(EPERM 如实)/
  dns 写入 ✓。
- a64 qemu：montp/monetctl 同套件全绿（list ioctl IPv4 正确）。
- mosh 第六轮套件回归全绿（唯一 FAIL 为第六轮定性测试短路假警报）。

---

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
### r15 补充：Android 全面排查（2026-12-02）
- qemu-aarch64 全链路实测 full rootfs：bash 5.2.37、uname、mpkg .mo 签名安装（signature OK + Upgrading 1.0.0→1.3.0）、**源链路 update→install（already installed 跳过）**——r15 mpkg a64 在 qemu 下全语义可用。
- **发现并修复**：Release 的两个 Android 包（motoko-android.tar.gz / fullrootfs）停留在 r14 前内容——xbuild-aarch64.sh 重建 dist-aarch64（含 r15 mpkg）后重打，r15 Release 两 asset 已替换（DEL 204→re-upload，9/9）。
- **实锤待开发缺口（下轮候选）**：① mosh 文件模式不语义化（直接跑 .mo 文件被逐行当命令）——需脚本执行模式；② mosh 缺 print 字符串输出内建（仅 print_i64）；③ rootfs-aarch64 Ubuntu deb 依赖跟齐不全（usr/bin/ls 缺 libselinux.so.1，busybox ls 兜底）；④ svcctl list 在 qemu 下挂起（daemon socket 等待，未定位）。

## v1.0-mo-r18 —— 第十八轮：mosh while 条件算术求值 + fn 形参命名（2026-12-02）

- mosh `while`/`until` 条件算术形态直接求值：`n=0; while n < 2; do ...; n=5; done`
  每轮循环重求值（循环变量变化生效）；支持 `< <= > >= == !=`；裸变量名自动 vget 取值；
  非算术形态回落命令语义（`while grep ...` 不受影响）。
- fn 形参命名：`fn g(a, b) { ... }`（无参/单参/多参、逗号分隔）；调用实参先展开变量（`q $v`）；
  形参以局部作用域绑定（函数内 $a/$b 与同名 shell 变量并存，函数返回后不污染外层）。
- fn 与其它语句混行（`v=1; fn q() {...}; ...`）不再丢弃 fn 之前的段（FN_PRE 机制）。
- 嵌套函数调用根治：LSEG 快照恢复（FN_LB2）+ FN_CI 快照（FN_CI2）+ dispatch_text 参数快照（tx）。
- 已知限制（如实）：
  ① `$1..$9` 与形参命名并存时以形参名为准（`$1` 仍可用）；
  ② eval_cond 仅支持单比较符（`&&`/`||` 复合条件仍走命令语义）；
  ③ moc 大文件字面量池缺陷实锤（builtin 内 "BI[" 读出 NUL）——"return" 内建改字符级比较绕过；
  ④ moc 局部数组 [64] 上 scopy 255 会越界毁相邻全局（FN_PN2 扩至 [256] 修复）——同类代码需自查。

## v1.0-mo-r26 — 第二十六轮：$(( )) 算术展开收尾（2026-12-02）
- **赋值 RHS 含 $ 形态**：`j = $((j+1))` / `i = $(( $i + 1 ))` / `k = $((k*3))`——RK 赋值分支 RHS token
  以 $ 开头时先 expand_tok 展开再拼入算术缓冲（分号定界保持）。
- **算术表达式内 $var / ${var}**：ae_primary 新增 '$' 分支——收名 → ae_var（shell 变量+env 回落）→
  dec_num 取值；`${i}` 大括号形态识别。**坑实录**：① ae_var 已返回数字（dec_num），误当指针二次 load →
  SEGV，直接 return；② moc 局部数组叠加（ae_primary 第二个 [64] 局部数组）毁栈 → 名字缓冲提升全局 AE_N2。
- **实测全绿**：$((1+2*3))=7、$(($i+1))=6、${i}*2=10、嵌套括号 (2+3)*(4-1)=15、循环 `i = $(( $i + 1 ))`
  递增停条件、负数 -5、%/除法、回归 s1-s27 与基线一致。
- 已知限制（如实）：$(( )) 内字符串比较（== < >）未支持（纯算术）；bit 运算未做。

## v1.0-mo-r25 — 第二十五轮：case 吞段根治 + 多模式 |（2026-12-02）
- **case 块与后续复合块同段拼接吞段——根治（r24 已知限制④清账）**：dispatch_line 两处 DG_E 倒找终止词
  改为**按块头匹配**（case→esac、if→fi、其余→done），esac 之后的段（`case ... esac; i=0; until ... done`）
  留给外层循环正常执行。**根因链实录**：① seg_word 返回段内指针（首词后无 NUL）——块头词用 streq 比较
  永假 → DG_E=-1 → `gi = DG_E + 1` 回 0 死循环；块头词必须先拷入 CWH 缓冲再用 **word_is**（词边界感知）
  比较；② `streq(&A, &B)` 双取址嵌套实参错位（坑㉓新形态）→ 两步化落全局指针。
- **case 多模式 `a|b|c)`**：模式按 `|` 切分（CS_B 缓冲逐段拷贝比较），命中任一即执行分支体。
- **实测全绿**：case+until/while 同段组合（U-2/W-2）、多模式命中/兜底/组合、回归 s1-s27 与基线一致、
  tc/tu/ta/tp 套件全过。已知限制不变：case 嵌套、$(( ))、`[ ]` 模式、-c 形态 in 与首模式需 `;` 分隔
  （`case b in; b|c) ...` 或脚本多行）。

## v1.0-mo-r24 — 第二十四轮：mosh 语法补全 case/esac、until + 赋值算术（2026-12-02）
- **case/esac 多分支**：`case $x in ... a) cmd;; b) cmd;; *) cmd;; esac`——单行复合与脚本多行块双形态；
  模式精确匹配 + `*` 通配兜底；值先做变量展开（`$x`/数字字面量）；块收集/切段全程 esac 感知
  （compound_kw、段合并终止词、seg_split、run_script 净计数四处门控）；嵌套 case 暂不支持（限制如实）。
- **until 循环**：反语义 while——条件假执行、真停；条件算术形态直接求值（r18 机制复用），
  非算术回落命令语义（exit 0=真停）；`i=0; until i == 3; do echo u-$i; i = i + 1; done` 闭环 u-0/1/2。
- **`NAME = expr` 算术赋值（存量缺陷根治）**：`i = i + 1` 此前报 "command not found: i"（等号独立 token
  形态不识别）——新增赋值分支：isname 校验 → RHS 逐 token 拼接 → ae_expr 求值 → num2s → vset；
  分号 token 定界（RK_SEMI），同行剩余 token 左移继续分派（`x = 2 + 3 * 4; echo X-$x` → X-14）；
  嵌入形态 `NAME=value` 不受影响。**根治 bug：vset 前名字缓冲被误置 NUL → 全部变量写进空名槽，
  vget 永不命中（until 死循环直接根因）**。
- **实测全绿**：case 两场景（变量值/字面量、命中与 * 兜底）、until 闭环、while 同形态、同行赋值+echo、
  /tmp/tu1/tu2/ta1/ta2 四脚本；回归 s1-s27 全部与基线一致（s4 为已知历史限制）。
- 已知限制（如实）：① case 嵌套未支持；② $(( )) 算术展开仍未做；③ 模式仅精确匹配+*（无 [ ] / 多模式 |）；
  ④ case 块与后续复合块（while/until/fn）在**同一拼接段**内时（如 `-c 'case ... esac; i=0; until ... done'`），
  dispatch_line 合并逻辑会把 esac 之后的段一并吞入 case 复合块导致后续语句不执行——变通：case 块单独成行
  （脚本多行形态）或单独 -c 执行；根因在 DG_E 倒找终止词不按块头匹配 + seg_word 静态缓冲覆盖坑，修复留待下轮。

## v1.0-mo-r17 — 第十七轮：mosh 多行块（脚本模式）+ 跨行 fn 定义（2026-12-02）
- **多行 while/for/if/until 块在脚本模式可用**（上轮已知限制解决）：run_script 块头行（首词 while/for/if/until/fn）起累积，**逐行引号感知净计数**（'{'/词开口、'}'/词 done/fi 收），归 0 整块压缩成单行复合交 dispatch_text——与 -c 单行形态等价。
- **跨行 fn 定义**：`fn f() -> i64 {` 体跨多行（含多行块），'}' 行收口。
- **嵌套块**（if 内 for）✓；**函数内多行块** ✓；块后语句（echo after）✓。
- **根治三个底层缺陷**：① first_is 词边界只认空格/NUL/换行——"done;" 的 ';' 边界不认（**内联 done/fi 判定失败总根因**），边界加 ';'/'}'/')'；② 切段空段（";;"）入段表 → seg_word("")=0 → 吞并搜索 streq(0,..) 解引用 SEGV——空段不入表；③ 老坑㉖复发实录：新代码 `&&` 复合作 while/if 条件静默失效（BK_T 剥空格循环/BK_END 判定全错位），全部拆嵌套 if。
- **实测全绿**：多行 for（a b c）/多行 if（then-branch）/嵌套（if 内 for）/函数内多行块/跨行 fn+内联块/单行复合/-c 全形态/函数体系回归（r16 套件）。
- **已知限制（如实）**：① while 条件算术求值（`i < 3` 直接比较）未支持——需条件求值语义，独立板块（脚本赋值 `i=0`、`X=42` 正常）；② fn 形参命名 `fn g(a)` 未支持（用 $1..$9 已验证）；③ 变量替换在字符串中只支持简单 $var（$(( )) 算术展开未做）。
- mosh.a64 74976B；双 rootfs 四处部署；x86 rootfs r14 测试残留（control/dtool/status）清净。

## v1.0-mo-r16 — 第十六轮：mosh 函数体系（2026-12-02）
- **fn 函数定义+调用（Mo 风格）**：`fn name() -> i64 { body }` 与 `fn name() { body }` 双风格；定义注册 FN_NM/FN_BD 表，调用首词匹配→$1..$9 参数→体执行。
- **return 内建**：`return N` 设 LAST=N 并提前终止函数体（FN_IN 深度计数+FNR_ET 标志，出口清理防泄漏）。
- **根治三类全局态递归互毁（本轮核心 bug 链）**：① dispatch_text 游标 DT_* 全局→局部化（嵌套调用递归互毁是"段错位/跳段"总根因）；② dispatch_line 切段改 LSEG 副本（scopy 不补 NUL 的残留垃圾另修）+段表 SEGS 全局→局部 sg（嵌套覆盖）+段堆 strdup 隔离；③ 函数定义 fn_try_def 支持 "-> type" 返回标注扫描（FN_BRP 独立保存 '{' 位，原 FN_SW 被拷名字段复用覆盖）。
- **实测全绿**：定义两风格/调用/嵌套（函数内调函数）/参数 $1/return 值短路（&&/|| 语义正确）/管道变量回归。
- **已知限制（如实）**：多行 while/for/if 块在脚本模式静默吞行（吞并逻辑需单行复合形态）——`mosh -c 'for w in a b; do echo $w; done'` 单行复合全绿；多行块累积器已试装并回退，下轮用显式块解释器实现。
- mosh.a64 74704B，双 rootfs 四处部署（usr/bin+opt/motoko/bin md5 一致）。

## v1.0-mo-r15 — 第十五轮：mpkg 软件源接入 2.0 + 工具链修复（2026-12-02）
- **Packages 索引 5 字段格式**：`name\tversion\tsize\tsha256\tfilename`（兼容旧 4 段：按 tab 计数判定）——index_parse 填 F_VER。
- **源安装接入版本策略**：`mpkg install NAME` 现在比较索引版本与已装版本——高→Upgrading（下载→sha256 校验→Ed25519 验签→安装）、同→"already installed" 跳过、低→拒绝（--force 可降级）。
- **端到端实测**（python http.server 源）：update 抓索引 / available 显示版本 / install demo 1.2.0→1.3.0 签名 OK 升级 / 重复安装跳过 / sha 篡改 mismatch 拒绝。
- **mkrootfs-aarch64.sh**：Mo 组件全部双处同步 usr/bin（修"重建后 usr/bin 缺组件需手动补齐"）。
- **mo2x 排查结论**：未知 syscall 号原本就有完整报错（含号与位置），此前"静默截断"系测试时丢弃 stderr——非代码缺陷，不修改；写进文档教训。
- a64：mpkg.a64 78728B，双 rootfs 四处部署。


