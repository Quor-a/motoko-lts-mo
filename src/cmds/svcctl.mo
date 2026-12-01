# svcctl —— motoko LTS 服务管理器（墨语言原生实现，无外部依赖）
#
# 服务声明：/etc/svc/<name>.conf，每行 `key: value`
#   exec: <命令行>        必填，服务主进程（前台运行）
#   after: <名1 名2 ...>  依赖（启动拓扑排序，检测环）
#   respawn: 1            退出自动重启（svcctl daemon 监管）
#   order: <n>            同层启动顺序（默认 100，小者先）
#
# 运行时状态：
#   /run/svc/<name>.pid        pid 文件
#   /run/svc/<name>.respawn    respawn 标记（boot 时按配置创建）
#   /var/log/svc/<name>.log    stdout+stderr 重定向日志
#
# 子命令：
#   boot            拓扑排序启动全部服务（inittab/rcS 调用）
#   start|stop|restart|status <name>
#   list            全部服务与运行状态
#   daemon          常驻监管：收尸 + respawn 重启
import "sh.mo";
import "mem.mo";
import "fs.mo";
import "str.mo";
import "io.mo";

# ---------------- 全局状态（局部游标在深层调用会被破坏 → 一律全局） ----------------
var SV_MAXN: i64 = 32;

var SV_NAME: [2048] byte = 0;        # 服务名池：每个名字 64 字节
var SV_NEXE: [2048] byte = 0;        # exec 命令行池：每服务 64 字节
var SV_NDEP: [2048] byte = 0;        # 依赖串池（空格分隔原始串）：每服务 64 字节
var SV_NRESP: [32] i64 = 0;
var SV_NORD: [32] i64 = 0;
var SV_N: i64 = 0;                   # 服务个数

var SV_LN: [4096] byte = 0;          # 配置文件读入缓冲
var SV_LN2: [4096] byte = 0;         # 行解析缓冲
var SV_BUF: [4096] byte = 0;         # 通用缓冲
var SV_BUF2: [4096] byte = 0;
var SV_PATH: [512] byte = 0;
var SV_TOK: [64] i64 = 0;            # 词表
var SV_TOKN: i64 = 0;
var SV_PIDV: [32] i64 = 0;
var SV_ST: i64 = 0;
var SV_K: i64 = 0;
var SV_I: i64 = 0;
var SV_J: i64 = 0;
var SV_P: i64 = 0;
var SV_RC: i64 = 0;
var SV_DEPA: [32] i64 = 0;           # 依赖名指针（指向 SV_NAME 池）
var SV_DEPN: [32] i64 = 0;           # 每服务依赖数
var SV_DEPI: [4096] i64 = 0;         # 依赖索引表（depi[i*16+k]=第 i 服务第 k 依赖的服务号）
var SV_STATE: [32] i64 = 0;          # 拓扑排序状态 0/1/2
var SV_ORDER: [32] i64 = 0;          # 拓扑序结果
var SV_ORDN: i64 = 0;
var SV_ENV: [2] i64 = 0;             # execve 空环境

var SV_E_NOEXEC: [24] byte = 0;
var SV_TS: [16] byte = 0;
var SV_DEPTH: i64 = 0;
var SV_VI: [40] i64 = 0;
var SV_A: i64 = 0;
var SV_B: i64 = 0;
var SV_LI: i64 = 0;
var SV_A2: i64 = 0;
var SV_DI: i64 = 0;
var SV_DK: i64 = 0;
var SV_DJ: i64 = 0;
var SV_SN: i64 = 0;
var SV_SOCK: [32] i64 = 0;          # 激活端口（0=无）
var SV_MEM: [32] i64 = 0;           # memory.max（MB，0=无）
var SV_PIDSL: [32] i64 = 0;         # pids.max（0=无）
var SV_WPID: [32] i64 = 0;          # watcher pid
var SV_WS: i64 = 0;                 # watcher listen fd
var SV_WC: i64 = 0;                 # watcher conn fd
var SV_WL: [16] byte = 0;           # watcher sockaddr 缓冲
var SV_WL2: [128] byte = 0;         # 通用
var SV_WN: i64 = 0;
var SV_SI: i64 = 0;
var SV_RN: i64 = 0;
var SV_VK: [40] i64 = 0;

# ---------------- 基础设施 ----------------
fn sv_err(s: i64) -> i64 {
    eprint(s);
    eprint_nl();
    return 0 - 1;
}

fn sv_path_run(name: i64) -> i64 {     # → /run/svc/<name>.pid
    strcpy(&SV_PATH, "/run/svc/");
    strcat(&SV_PATH, name);
    strcat(&SV_PATH, ".pid");
    return &SV_PATH;
}

fn sv_path_log(name: i64) -> i64 {     # → /var/log/svc/<name>.log
    strcpy(&SV_PATH, "/var/log/svc/");
    strcat(&SV_PATH, name);
    strcat(&SV_PATH, ".log");
    return &SV_PATH;
}

fn sv_path_conf(name: i64) -> i64 {    # → /etc/svc/<name>.conf
    strcpy(&SV_PATH, "/etc/svc/");
    strcat(&SV_PATH, name);
    strcat(&SV_PATH, ".conf");
    return &SV_PATH;
}

fn sv_name_ptr(i: i64) -> i64 { return &SV_NAME + i * 64; }
fn sv_exe_ptr(i: i64) -> i64 { return &SV_NEXE + i * 64; }
fn sv_dep_ptr(i: i64) -> i64 { return &SV_NDEP + i * 64; }

fn sv_find(name: i64) -> i64 {
    SV_K = 0;
    while SV_K < SV_N {
        if streq(sv_name_ptr(SV_K), name) == 1 { return SV_K; }
        SV_K = SV_K + 1;
    }
    return 0 - 1;
}

# 依赖名 → 服务号（-1 = 未找到）
fn sv_dep_index(i: i64, k: i64) -> i64 {
    return load64(&SV_DEPI + (i * 16 + k) * 8);
}

# ---------------- 配置解析 ----------------
fn sv_mkdir(path: i64) -> i64 { syscall(83, path, 493, 0, 0, 0, 0); return 0; }

fn sv_load_all() -> i64 {
    sv_mkdir("/run/svc");
    sv_mkdir("/var/log/svc");
    sv_mkdir("/etc/svc");
    SV_N = list_dir("/etc/svc", &SV_TOK, SV_MAXN);
    SV_I = 0;
    while SV_I < SV_N {
        SV_P = SV_TOK[SV_I];
        # 只收 *.conf
        SV_J = strlen(SV_P);
        if SV_J > 5 {
            if (load8(SV_P + SV_J - 5) == 46) && (load8(SV_P + SV_J - 4) == 99) && (load8(SV_P + SV_J - 3) == 111) && (load8(SV_P + SV_J - 2) == 110) && (load8(SV_P + SV_J - 1) == 102) {
                # 名字 = 去掉 .conf
                strcpy(sv_name_ptr(SV_I), SV_P);
                store8(sv_name_ptr(SV_I) + SV_J - 5, 0);
                # 读配置
                strcpy(&SV_BUF, "/etc/svc/");
                strcat(&SV_BUF, SV_P);
                if read_file(&SV_BUF, &SV_LN, 4000) < 0 {
                    eprint("svcctl: cannot read ");
                    eprint(&SV_BUF);
                    eprint_nl();
                } else {
                    sv_parse(SV_I);
                }
            }
        }
        SV_I = SV_I + 1;
    }
    if SV_N > SV_MAXN { SV_N = SV_MAXN; }
    return SV_N;
}

# 解析第 i 个服务的配置文本（SV_LN）
fn sv_parse(i: i64) -> i64 {
    strcpy(sv_exe_ptr(i), "");
    strcpy(sv_dep_ptr(i), "");
    SV_NRESP[i] = 0;
    SV_NORD[i] = 100;
    SV_P = &SV_LN;
    while load8(SV_P) != 0 {
        # 取一行
        strcpy(&SV_LN2, "");
        SV_J = 0;
        while (load8(SV_P) != 10) && (load8(SV_P) != 0) {
            store8(&SV_LN2 + SV_J, load8(SV_P));
            SV_J = SV_J + 1;
            SV_P = SV_P + 1;
        }
        store8(&SV_LN2 + SV_J, 0);
        if load8(SV_P) == 10 { SV_P = SV_P + 1; }
        # 跳过注释/空行
        if (load8(&SV_LN2) != 35) && (load8(&SV_LN2) != 0) {
            # key: value
            SV_J = str_find(&SV_LN2, ":");
            if SV_J >= 0 {
                store8(&SV_LN2 + SV_J, 0);
                strcpy(&SV_BUF, str_trim(&SV_LN2));
                strcpy(&SV_BUF2, str_trim(&SV_LN2 + SV_J + 1));
                if streq(&SV_BUF, "exec") == 1 {
                    strcpy(sv_exe_ptr(i), &SV_BUF2);
                } else {
                    if streq(&SV_BUF, "after") == 1 {
                        strcpy(sv_dep_ptr(i), &SV_BUF2);
                    } else {
                        if streq(&SV_BUF, "respawn") == 1 {
                            if load8(&SV_BUF2) == 49 { SV_NRESP[i] = 1; }
                        } else {
                            if streq(&SV_BUF, "order") == 1 {
                                SV_NORD[i] = parse_base(&SV_BUF2, 10);
                            } else {
                                if streq(&SV_BUF, "socket") == 1 {
                                    SV_J = str_find(&SV_BUF2, ":");
                                    if SV_J >= 0 { SV_SOCK[i] = parse_base(&SV_BUF2 + SV_J + 1, 10); }
                                } else {
                                    if streq(&SV_BUF, "mem") == 1 {
                                        SV_MEM[i] = parse_base(&SV_BUF2, 10);
                                    } else {
                                        if streq(&SV_BUF, "pids") == 1 {
                                            SV_PIDSL[i] = parse_base(&SV_BUF2, 10);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    return 0;
}

# ---------------- 依赖索引 + 拓扑排序 ----------------
fn sv_index_deps() -> i64 {
    SV_DI = 0;
    while SV_DI < SV_N {
        SV_DEPN[SV_DI] = 0;
        # 切依赖串
        strcpy(&SV_BUF2, sv_dep_ptr(SV_DI));
        SV_DJ = 0;
        SV_DK = 0;
        while load8(&SV_BUF2 + SV_DJ) != 0 {
            # 跳过空格取一个词
            while load8(&SV_BUF2 + SV_DJ) == 32 { SV_DJ = SV_DJ + 1; }
            if load8(&SV_BUF2 + SV_DJ) == 0 { break; }
            strcpy(&SV_PATH, "");
            while (load8(&SV_BUF2 + SV_DJ) != 32) && (load8(&SV_BUF2 + SV_DJ) != 0) {
                SV_P = strlen(&SV_PATH);
                store8(&SV_PATH + SV_P, load8(&SV_BUF2 + SV_DJ));
                store8(&SV_PATH + SV_P + 1, 0);
                SV_DJ = SV_DJ + 1;
            }
            SV_RC = sv_find(&SV_PATH);
            if SV_RC < 0 {
                eprint("svcctl: unknown dependency '");
                eprint(&SV_PATH);
                eprint("' for ");
                eprint(sv_name_ptr(SV_DI));
                eprint_nl();
                return 0 - 1;
            }
            if SV_DK < 16 {
                store64(&SV_DEPI + (SV_DI * 16 + SV_DK) * 8, SV_RC);
                SV_DK = SV_DK + 1;
            }
        }
        SV_DEPN[SV_DI] = SV_DK;
        SV_DI = SV_DI + 1;
    }
    return 0;
}

# DFS 拓扑排序（i 服务及其依赖先入序）；环检测返回 -1
fn sv_visit(i: i64) -> i64 {
    if SV_STATE[i] == 1 { return 0 - 1; }   # 环
    if SV_STATE[i] == 2 { return 0; }
    SV_STATE[i] = 1;
    SV_DEPTH = SV_DEPTH + 1;
    SV_VI[SV_DEPTH] = i;
    SV_VK[SV_DEPTH] = 0;
    while SV_VK[SV_DEPTH] < SV_DEPN[SV_VI[SV_DEPTH]] {
        SV_RC = sv_dep_index(SV_VI[SV_DEPTH], SV_VK[SV_DEPTH]);
        if sv_visit(SV_RC) < 0 { return 0 - 1; }
        SV_VK[SV_DEPTH] = SV_VK[SV_DEPTH] + 1;
    }
    SV_DEPTH = SV_DEPTH - 1;
    SV_STATE[i] = 2;
    if SV_ORDN < SV_MAXN {
        SV_ORDER[SV_ORDN] = i;
        SV_ORDN = SV_ORDN + 1;
    }
    return 0;
}

fn sv_toposort() -> i64 {
    SV_ORDN = 0;
    SV_I = 0;
    while SV_I < SV_N { SV_STATE[SV_I] = 0; SV_I = SV_I + 1; }
    SV_I = 0;
    while SV_I < SV_N {
        if sv_visit(SV_I) < 0 {
            eprint("svcctl: dependency cycle detected at '");
            eprint(sv_name_ptr(SV_I));
            eprint("'");
            eprint_nl();
            return 0 - 1;
        }
        SV_I = SV_I + 1;
    }
    return SV_ORDN;
}

# ---------------- 进程控制 ----------------
fn sv_is_running(name: i64) -> i64 {
    SV_RN = name;
    SV_RC = sv_read_pid(SV_RN);
    if SV_RC <= 0 { return 0; }
    # kill(pid, 0) 探活
    SV_K = syscall(62, SV_RC, 0, 0, 0, 0, 0);
    if SV_K == 0 { return 1; }
    return 0;
}

fn sv_read_pid(name: i64) -> i64 {
    SV_RN = name;
    strcpy(&SV_BUF2, "");
    strcpy(&SV_BUF, sv_path_run(SV_RN));
    if read_file(&SV_BUF, &SV_BUF2, 200) < 0 { return 0; }
    return parse_base(str_trim(&SV_BUF2), 10);
}

fn sv_write_pid(name: i64, pid: i64) -> i64 {
    SV_RN = name;
    strcpy(&SV_BUF, sv_path_run(SV_RN));
    strcpy(&SV_BUF2, "");
    sv_itoa(pid, &SV_BUF2);
    SV_RC = syscall(2, &SV_BUF, 577, 438, 0, 0, 0);   # O_WRONLY|O_CREAT|O_TRUNC
    if SV_RC < 0 { return 0 - 1; }
    syscall(1, SV_RC, &SV_BUF2, strlen(&SV_BUF2), 0, 0, 0);
    syscall(3, SV_RC, 0, 0, 0, 0, 0);
    return 0;
}

fn sv_itoa(v: i64, buf: i64) -> i64 {
    SV_A = 0;
    if v == 0 { store8(buf, 48); store8(buf + 1, 0); return 0; }
    if v < 0 { store8(buf, 45); sv_itoa(0 - v, buf + 1); return 0; }
    SV_A2 = v;
    while SV_A2 > 0 {
        SV_A2 = SV_A2 / 10;
        SV_A = SV_A + 1;
    }
    SV_B = SV_A;
    SV_A2 = v;
    while SV_B > 0 {
        SV_B = SV_B - 1;
        store8(buf + SV_B, 48 + (SV_A2 % 10));
        SV_A2 = SV_A2 / 10;
    }
    store8(buf + SV_A, 0);
    return 0;
}

# 启动一个服务：fork → setpgid → 日志 dup2 → exec
fn sv_cgroup_setup(i: i64) -> i64 {
    if (SV_MEM[i] == 0) && (SV_PIDSL[i] == 0) { return 0; }
    strcpy(&SV_WL2, "/sys/fs/cgroup/motoko-");
    strcat(&SV_WL2, sv_name_ptr(i));
    sv_mkdir(&SV_WL2);
    if SV_PIDSL[i] > 0 {
        strcat(&SV_WL2, "/pids.max");
        SV_WN = syscall(2, &SV_WL2, 1, 438, 0, 0, 0);
        if SV_WN >= 0 {
            strcpy(&SV_BUF, "+");
            sv_itoa(SV_PIDSL[i], &SV_BUF2);
            strcat(&SV_BUF, &SV_BUF2);
            store8(&SV_BUF + strlen(&SV_BUF), 10);
            store8(&SV_BUF + strlen(&SV_BUF), 0);
            syscall(1, SV_WN, &SV_BUF, strlen(&SV_BUF), 0, 0, 0);
            syscall(3, SV_WN, 0, 0, 0, 0, 0);
        }
        # 路径回退到组根
        strcpy(&SV_WL2, "/sys/fs/cgroup/motoko-");
        strcat(&SV_WL2, sv_name_ptr(i));
    }
    if SV_MEM[i] > 0 {
        # memory.max 常因容器权限写失败：EPERM 如实忽略
        strcat(&SV_WL2, "/memory.max");
        SV_WN = syscall(2, &SV_WL2, 1, 438, 0, 0, 0);
        if SV_WN >= 0 {
            strcpy(&SV_BUF, "+");
            sv_itoa(SV_MEM[i] * 1048576, &SV_BUF2);
            strcat(&SV_BUF, &SV_BUF2);
            store8(&SV_BUF + strlen(&SV_BUF), 10);
            store8(&SV_BUF + strlen(&SV_BUF), 0);
            syscall(1, SV_WN, &SV_BUF, strlen(&SV_BUF), 0, 0, 0);
            syscall(3, SV_WN, 0, 0, 0, 0, 0);
        }
        strcpy(&SV_WL2, "/sys/fs/cgroup/motoko-");
        strcat(&SV_WL2, sv_name_ptr(i));
    }
    return 0;
}

fn sv_cgroup_add_pid(name: i64, pid: i64) -> i64 {
    strcpy(&SV_WL2, "/sys/fs/cgroup/motoko-");
    strcat(&SV_WL2, name);
    strcat(&SV_WL2, "/cgroup.procs");
    SV_WN = syscall(2, &SV_WL2, 577, 438, 0, 0, 0);
    if SV_WN < 0 { return 0; }
    sv_itoa(pid, &SV_BUF);
    store8(&SV_BUF + strlen(&SV_BUF), 10);
    store8(&SV_BUF + strlen(&SV_BUF), 0);
    syscall(1, SV_WN, &SV_BUF, strlen(&SV_BUF), 0, 0, 0);
    syscall(3, SV_WN, 0, 0, 0, 0, 0);
    return 0;
}

fn sv_cgroup_clean(name: i64) -> i64 {
    strcpy(&SV_WL2, "/sys/fs/cgroup/motoko-");
    strcat(&SV_WL2, name);
    syscall(84, &SV_WL2, 512, 0, 0, 0, 0);
    return 0;
}

fn sv_spawn(name: i64, idx: i64) -> i64 {
    SV_SN = name;
    SV_SI = idx;
    if sv_is_running(SV_SN) == 1 {
        eprint("svcctl: ");
        eprint(SV_SN);
        eprint(" already running");
        eprint_nl();
        return 0;
    }
    if load8(sv_exe_ptr(SV_SI)) == 0 {
        eprint("svcctl: ");
        eprint(SV_SN);
        eprint(": no exec line");
        eprint_nl();
        return 0 - 1;
    }
    # 先清 pid 文件（防旧 pid 污染探活）
    strcpy(&SV_BUF, sv_path_run(SV_SN));
    syscall(87, &SV_BUF, 0, 0, 0, 0, 0);
    SV_P = sh_fork();
    if SV_P == 0 {
        # 子：独立进程组
        syscall(109, 0, 0, 0, 0, 0, 0);
        # 日志重定向：stdout+stderr → /var/log/svc/<name>.log（追加）
        SV_RC = syscall(2, sv_path_log(SV_SN), 1089, 438, 0, 0, 0);
        if SV_RC >= 0 {
            sh_dup2(SV_RC, 1);
            sh_dup2(SV_RC, 2);
            if SV_RC > 2 { sh_close(SV_RC); }
        } else {
            # 无日志文件：/dev/null 兜底
            SV_RC = syscall(2, "/dev/null", 577, 438, 0, 0, 0);
            if SV_RC >= 0 { sh_dup2(SV_RC, 1); sh_dup2(SV_RC, 2); sh_close(SV_RC); }
        }
        # 切词 exec
        sv_cgroup_add_pid(SV_SN, syscall(39, 0, 0, 0, 0, 0, 0));
        SV_TOKN = sh_split(sv_exe_ptr(idx), &SV_TOK);
        if SV_TOKN <= 0 { sh_exit(126); }
        store64(&SV_TOK + SV_TOKN * 8, 0);
        sh_execvp(&SV_TOK);
        sh_exit(126);
    }
    if SV_P < 0 { return 0 - 1; }
    sv_cgroup_setup(SV_SI);
    sv_cgroup_add_pid(SV_SN, SV_P);
    sv_write_pid(SV_SN, SV_P);
    return SV_P;
}

fn sv_start(name: i64) -> i64 {
    SV_SN = name;
    SV_RC = sv_find(SV_SN);
    if SV_RC < 0 { return sv_err("svcctl: no such service"); }
    SV_SI = SV_RC;
    # 先启动依赖
    SV_K = 0;
    while SV_K < SV_DEPN[SV_SI] {
        SV_J = sv_dep_index(SV_SI, SV_K);
        if sv_is_running(sv_name_ptr(SV_J)) == 0 {
            sv_spawn(sv_name_ptr(SV_J), SV_J);
        }
        SV_K = SV_K + 1;
    }
    SV_P = sv_spawn(SV_SN, SV_SI);
    if SV_P >= 0 {
        print("started ");
        print(SV_SN);
        print(" pid=");
        sv_itoa(SV_P, &SV_BUF2);
        print(&SV_BUF2);
        print_nl();
    }
    return SV_P;
}

fn sv_stop(name: i64) -> i64 {
    SV_SN = name;
    SV_RC = sv_read_pid(SV_SN);
    if SV_RC <= 0 {
        print(name);
        print(": not running");
        print_nl();
        return 0;
    }
    # kill 进程组（负 pid）再补 kill pid
    syscall(62, 0 - SV_RC, 15, 0, 0, 0, 0);
    syscall(62, SV_RC, 15, 0, 0, 0, 0);
    # 杀 socket watcher（.wpid 文件）
    strcpy(&SV_BUF, sv_path_run(SV_SN));
    strcpy(&SV_BUF2, &SV_BUF);
    strcat(&SV_BUF2, ".wpid");
    SV_WN = syscall(2, &SV_BUF2, 0, 0, 0, 0, 0);
    if SV_WN >= 0 {
        SV_WN = syscall(13, SV_WN, &SV_WL2, 16, 0, 0, 0);
        if SV_WN > 0 {
            store8(&SV_WL2 + SV_WN, 0);
            SV_WN = parse_base(&SV_WL2, 10);
            if SV_WN > 0 { syscall(62, SV_WN, 15, 0, 0, 0, 0); syscall(62, 0 - SV_WN, 15, 0, 0, 0, 0); }
        }
        strcpy(&SV_BUF, sv_path_run(SV_SN));
        strcpy(&SV_BUF2, &SV_BUF);
        strcat(&SV_BUF2, ".wpid");
        syscall(87, &SV_BUF2, 0, 0, 0, 0, 0);
    }
    # cgroup 组清理
    sv_cgroup_clean(SV_SN);
    # 删 pid 文件
    strcpy(&SV_BUF, sv_path_run(SV_SN));
    syscall(87, &SV_BUF, 0, 0, 0, 0, 0);
    print("stopped ");
    print(SV_SN);
    print_nl();
    return 0;
}

fn sv_status_one(i: i64) -> i64 {
    if SV_SOCK[i] > 0 {
        print(" socket=TCP:");
        sv_itoa(SV_SOCK[i], &SV_BUF2);
        print(&SV_BUF2);
    }
    print(sv_name_ptr(i));
    if sv_is_running(sv_name_ptr(i)) == 1 {
        print(" running pid=");
        sv_itoa(sv_read_pid(sv_name_ptr(i)), &SV_BUF2);
        print(&SV_BUF2);
    } else {
        print(" stopped");
    }
    if SV_NRESP[i] == 1 { print(" respawn"); }
    print_nl();
    return 0;
}

# ---------------- daemon：收尸 + respawn ----------------
fn sv_watch(i: i64) -> i64 {
    # watcher：监听 SV_SOCK[i]，连接到达 fork 服务（fd3=conn，inetd 风格）
    SV_WS = syscall(41, 2, 1, 0, 0, 0, 0);   # AF_INET SOCK_STREAM
    if SV_WS < 0 { eprint("watcher: socket failed"); eprint_nl(); sh_exit(1); }
    # SO_REUSEADDR
    store64(&SV_WL2 + 112, 1);
    syscall(54, SV_WS, 1, 2, &SV_WL2 + 112, 4, 0);
    # sockaddr: family=2 port 大端 sin_port @2, addr 0.0.0.0 @4
    store8(&SV_WL, 2); store8(&SV_WL + 1, 0);
    store8(&SV_WL + 2, SV_SOCK[i] / 256); store8(&SV_WL + 3, SV_SOCK[i] % 256);
    store8(&SV_WL + 4, 0); store8(&SV_WL + 5, 0); store8(&SV_WL + 6, 0); store8(&SV_WL + 7, 0);
    store8(&SV_WL + 8, 0); store8(&SV_WL + 9, 0); store8(&SV_WL + 10, 0); store8(&SV_WL + 11, 0);
    store8(&SV_WL + 12, 0); store8(&SV_WL + 13, 0); store8(&SV_WL + 14, 0); store8(&SV_WL + 15, 0);
    if syscall(49, SV_WS, &SV_WL, 16, 0, 0, 0) != 0 { eprint("watcher: bind failed"); eprint_nl(); sh_exit(2); }
    SV_WN = syscall(50, SV_WS, 16, 0, 0, 0, 0);
    if SV_WN != 0 { eprint("watcher: listen failed rc="); sv_itoa(SV_WN, &SV_BUF); eprint(&SV_BUF); eprint_nl(); sh_exit(3); }
    eprint("watcher: listening on ");
    sv_itoa(SV_SOCK[i], &SV_BUF);
    eprint(&SV_BUF);
    eprint(" listenfd="); eprint_i64(SV_WS); eprint_nl();
    while 1 {
        store64(&SV_WL2 + 120, 128);
        SV_WC = syscall(43, SV_WS, &SV_WL2, &SV_WL2 + 120, 0, 0, 0);
        if SV_WC < 0 { syscall(35, &SV_TS, 0, 0, 0, 0, 0); continue; }
        SV_P = sh_fork();
        if SV_P == 0 {
            # conn 直接以 fork 继承的 fd 号（SV_WC，实测=4）传给服务；只关 listen fd
            sh_close(SV_WS);
            sv_cgroup_add_pid(sv_name_ptr(i), syscall(39, 0, 0, 0, 0, 0, 0));
            SV_TOKN = sh_split(sv_exe_ptr(i), &SV_TOK);
            if SV_TOKN <= 0 { sh_exit(126); }
            store64(&SV_TOK + SV_TOKN * 8, 0);
            sh_execvp(&SV_TOK);
            sh_exit(126);
        }
        sh_close(SV_WC);
    }
    return 0;
}

fn sv_daemon() -> i64 {
    # daemon 自己 fork 全部服务，wait4 才能收尸 respawn
    SV_RC = sv_toposort();
    if SV_RC < 0 { return 1; }
    SV_LI = 0;
    while SV_LI < SV_ORDN {
        SV_J = SV_ORDER[SV_LI];
        sv_spawn(sv_name_ptr(SV_J), SV_J);
        SV_LI = SV_LI + 1;
    }
    eprint("svcctl daemon: watching ");
    sv_itoa(SV_N, &SV_BUF2);
    eprint(&SV_BUF2);
    eprint(" services");
    eprint_nl();
    SV_LI = 0;
    while SV_LI < SV_N {
        if SV_SOCK[SV_LI] > 0 {
            sv_cgroup_setup(SV_LI);
            SV_P = sh_fork();
            if SV_P == 0 { sv_watch(SV_LI); sh_exit(0); }
            SV_WPID[SV_LI] = SV_P;
            strcpy(&SV_BUF, sv_path_run(sv_name_ptr(SV_LI)));
            strcpy(&SV_BUF2, &SV_BUF);
            strcat(&SV_BUF2, ".wpid");
            SV_WN = syscall(2, &SV_BUF2, 577, 438, 0, 0, 0);
            if SV_WN >= 0 {
                sv_itoa(SV_P, &SV_BUF);
                syscall(1, SV_WN, &SV_BUF, strlen(&SV_BUF), 0, 0, 0);
                syscall(3, SV_WN, 0, 0, 0, 0, 0);
            }
        }
        SV_LI = SV_LI + 1;
    }
    while 1 {
        # wait4(-1) 收任意子进程
        SV_P = syscall(61, 0 - 1, &SV_ST, 0, 0, 0, 0);
        if SV_P < 0 {
            # 没有子进程可收：短暂休眠（nanosleep 500ms）
            syscall(35, &SV_TS, 0, 0, 0, 0, 0);
            continue;
        }
        # 找到对应服务
        SV_LI = 0;
        while SV_LI < SV_N {
            if sv_read_pid(sv_name_ptr(SV_LI)) == SV_P {
                # respawn？
                if SV_NRESP[SV_LI] == 1 {
                    eprint("svcctl daemon: respawn ");
                    eprint(sv_name_ptr(SV_LI));
                    eprint_nl();
                    syscall(35, &SV_TS, 0, 0, 0, 0, 0);
                    sv_spawn(sv_name_ptr(SV_LI), SV_LI);
                } else {
                    strcpy(&SV_BUF, sv_path_run(sv_name_ptr(SV_LI)));
                    syscall(87, &SV_BUF, 0, 0, 0, 0, 0);
                }
                break;
            }
            SV_LI = SV_LI + 1;
        }
    }
    return 0;
}


fn sv_set_ts() -> i64 {
    # timespec: sec(8) nsec(8) = 0.5s
    store64(&SV_TS, 0);
    store64(&SV_TS + 8, 500000000);
    return 0;
}

# ---------------- main ----------------
fn main() -> i64 {
    heap_init();
    sv_set_ts();
    sv_load_all();
    sv_index_deps();
    if SV_N == 0 {
        eprint("svcctl: no services in /etc/svc");
        eprint_nl();
        return 0;
    }
    # argv
    SV_K = argc();
    if SV_K < 2 {
        eprint("usage: svcctl boot|start|stop|restart|status|list|daemon [name]");
        eprint_nl();
        return 1;
    }
    SV_P = argv(1);
    if streq(SV_P, "boot") == 1 {
        SV_RC = sv_toposort();
        if SV_RC < 0 { return 1; }
        SV_LI = 0;
        while SV_LI < SV_ORDN {
            SV_J = SV_ORDER[SV_LI];
            sv_spawn(sv_name_ptr(SV_J), SV_J);
            SV_LI = SV_LI + 1;
        }
        print("booted ");
        sv_itoa(SV_ORDN, &SV_BUF2);
        print(&SV_BUF2);
        print(" services");
        print_nl();
        return 0;
    }
    if streq(SV_P, "list") == 1 {
        SV_LI = 0;
        while SV_LI < SV_N { sv_status_one(SV_LI); SV_LI = SV_LI + 1; }
        return 0;
    }
    if streq(SV_P, "status") == 1 {
        if SV_K >= 3 {
            SV_RC = sv_find(argv(2));
            if SV_RC < 0 { return sv_err("svcctl: no such service"); }
            return sv_status_one(SV_RC);
        }
        SV_LI = 0;
        while SV_LI < SV_N { sv_status_one(SV_LI); SV_LI = SV_LI + 1; }
        return 0;
    }
    if (streq(SV_P, "start") == 1) || (streq(SV_P, "stop") == 1) || (streq(SV_P, "restart") == 1) {
        if SV_K < 3 { return sv_err("svcctl: missing service name"); }
        if streq(SV_P, "start") == 1 { return sv_start(argv(2)); }
        if streq(SV_P, "stop") == 1 { return sv_stop(argv(2)); }
        sv_stop(argv(2));
        return sv_start(argv(2));
    }
    if streq(SV_P, "daemon") == 1 {
        return sv_daemon();
    }
    return sv_err("svcctl: unknown command");
}
