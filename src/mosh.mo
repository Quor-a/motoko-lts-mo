# mosh.mo —— 用墨语言写的 shell
#
#   ./bin/moc examples/mosh.mo /tmp/mosh.elf && /tmp/mosh.elf
#
# 支持：外部命令、管道 a|b、重定向 > >>、内建 cd/pwd/echo/help/exit/env/which、
#       $? 上一条退出码、引号与转义、* 与 ? 通配符。
#
# 它证明墨语言能写"系统软件"而不只是"应用程序"：
# 全部能力来自 fork/execve/wait/pipe/dup2 五个系统调用，没有 libc。
import "sh.mo";
import "io.mo";
import "fs.mo";
import "str.mo";
import "dir.mo";

var LAST: i64 = 0;
var PP: [16] i64 = 0;      # 管道符 token 下标（多级管道）
var RB: [4096] byte = 0;   # 管道右侧复合段拼接文本
var CSA: [8] i64 = 0;      # 子 shell argv
var AV0: [256] byte = 0;    # 自身 argv[0]（子 shell exec 用，第九轮）
var PC_I: i64 = 0; var PC_J: i64 = 0; var PC_C: i64 = 0; var PC_Q: i64 = 0;  # pipe_compound 游标
var PX_C: i64 = 0; var PX_R: i64 = 0; var PX_T: i64 = 0; var PX_L: i64 = 0; var PX_P: i64 = 0;  # 管道右复合
var PF_FDS: [2] i64 = 0;   # 管道右复合 fd
var SW_I: i64 = 0;         # seg_word 游标
var RS_N: i64 = 0;         # run_script 读入长度
var RS_I: i64 = 0; var RS_E: i64 = 0; var RK_K: i64 = 0;  # run_script 游标
var DLJ: [8192] byte = 0;  # dispatch 复合段合并缓冲
var SEGS: [32] i64 = 0;    # ; 切段指针表
var VG_K: i64 = 0;   # vget 下标（局部被破坏 → 全局）
var VS_K: i64 = 0;   # vset 下标
var VK2: i64 = 0;    # debug 遍历下标
var RD_J: i64 = 0;
var EF_K: i64 = 0;
var EF_W: i64 = 0;
var IF_TL: i64 = 0;
var R6_TP: i64 = 0;
var R6_C0: i64 = 0;
var R6_C1: i64 = 0;
var R6_C2: i64 = 0;
var R6_C3: i64 = 0;
var R6_PP: i64 = 0;
var R6_CUT: i64 = 0;
var R6_MM: i64 = 0;
var R6_FM: i64 = 0;
var R6_J: i64 = 0;
var R6_PN: i64 = 0;
var R6_PB: [2048] byte = 0;
var R6_SN: [2] byte = 10; var R6_SP: [2] byte = 32;   # read 内建游标（局部被破坏 → 全局）   # read 内建游标（局部被破坏 → 全局）
var RD_G: i64 = 0;   # read 是否读到字节
var RD_C: i64 = 0;
var RMI_K: i64 = 0;
var RMI_W: i64 = 0;
var RMI_P: i64 = 0;
var RMI_N: i64 = 0;
var RMI_V: i64 = 0;
var RMI_N2: i64 = 0;
var RMI_J: i64 = 0;
var RMI_T: i64 = 0;
var RMI_N3: i64 = 0;
var RVT: [64] i64 = 0;
var RMB: [4096] byte = 0;
var REMPTY: [1] byte = 0;   # read 单字节 syscall 返回
var BRKF: i64 = 0;   # break 内建 → 最近一层循环消费
var CTNF: i64 = 0;   # continue 内建

fn scopy(dst: i64, src: i64, n: i64) -> i64 {
    let i: i64 = 0;
    while i < n { store8(dst + i, load8(src + i)); i = i + 1; }
    return 0;
}

var SC2_C: i64 = 0;
var EC_T2P2: i64 = 0;   # scat2 两步化暂存（坑㉓：store8+load8 嵌套实参错位）
fn scat2(dst: i64, src: i64) -> i64 {
    let d: i64 = strlen(dst);
    let s: i64 = 0;
    while load8(src + s) != 0 {
        SC2_C = load8(src + s);
        store8(dst + d + s, SC2_C);
        s = s + 1;
    }
    store8(dst + d + s, 0);
    return 0;
}
var RB2: [4096] byte = 0;  # read 内建行缓冲
var TFN: [8] i64 = 0;      # 级间临时文件路径（堆）
var LINE: [1024] byte = 0;
var FN_LB: [1024] byte = 0;
var FN_LB2: [8192] byte = 0;   # 第十八轮：LSEG 保存（嵌套 dispatch_line 覆写 LSEG 毁外层段表）    # 函数调用前 LINE 快照（函数体执行覆盖 LINE）
var FN_LK: i64 = 0;
var TOKS: [64] i64 = 0;
var OUT: [262144] byte = 0;

# 打印上一条命令的退出码
fn show_status() -> i64 {
    print("exit=");
    print_i64(LAST);
    print_nl();
    return 0;
}

# 内建命令：返回 1 表示已处理，0 表示交给外部程序
# 词边界比较：t 与 w 前缀相等且 t 的下一字符是分隔符
fn word_is(t: i64, w: i64) -> i64 {
    let i: i64 = 0;
    while load8(w + i) != 0 {
        if load8(t + i) != load8(w + i) { return 0; }
        i = i + 1;
    }
    let c: i64 = load8(t + i);
    if (c == 0) || (c == 32) || (c == 59) || (c == 10) || (c == 124) { return 1; }
    return 0;
}

# 复合语句关键字判定（词边界安全）
fn compound_kw(t: i64) -> i64 {
    if t == 0 { return 0; }
    if word_is(t, "while") == 1 { return 1; }
    if word_is(t, "for") == 1 { return 1; }
    if word_is(t, "if") == 1 { return 1; }
    if word_is(t, "until") == 1 { return 1; }
    if word_is(t, "case") == 1 { return 1; }
    return 0;
}

var LSEG: [2048] byte = 0;   # 第十六轮：切段副本缓冲（LINE 保持完整）
var BLK: [131072] byte = 0;   # 第十六轮：多行复合块累积缓冲
var BLK_N: i64 = 0;
var BLK_D: i64 = 0;   # 第十七轮：块深度（嵌套复合）
var BK_T: i64 = 0;
var BK_K: i64 = 0;
var BK_J: i64 = 0;
var BK_C: i64 = 0;
var BK_Q: i64 = 0;
var BK_END: i64 = 0;
var BK_ISDO: i64 = 0;
var ECN_V: i64 = 0;
var ECN_K: i64 = 0;
var ECN_NEG: i64 = 0;
var ECN_ISV: i64 = 0;
var ECN_VP: i64 = 0;
var ECN_C: i64 = 0;
var BK_RUN: i64 = 0;
var BLK_K: i64 = 0;
var FN_PS: [256] byte = 0;   # 第十八轮：形参列表缓冲
var FN_PM: [8] i64 = 0;      # 形参名表（每函数）
var FN_PT: [16] i64 = 0;     # 形参名 token
var FN_PN: i64 = 0;
var FN_PN2: [256] byte = 0;  # 255 拷贝需 256 槽（64 槽越界写毁相邻全局——D0/K1 实锤）
var BK_M: i64 = 0;
var FP_I: i64 = 0;   # 第十八轮：形参列表扫描游标（独立于 FN_SW）
var FN_CI: i64 = 0;    # 函数下标（vget 形参优先查表用）
var FN_CI2: i64 = 0;  # 第十八轮：函数下标快照（匹配块内嵌套调用会毁 FN_CI）
var FN_PRE: i64 = 0; # 第十八轮：fn 定义前混行段起点
var FN_ER: i64 = 0;  # expand_tok 返回暂存
var FN_IN: i64 = 0;    # 第十六轮：函数体执行中标志
var FNR_ET: i64 = 0;   # return 触发的提前退出标志
fn builtin(n: i64) -> i64 {
    let a0: i64 = TOKS[0];
    if streq(a0, "break") == 1 { BRKF = BRKF + 1; LAST = 0; return 1; }
    if streq(a0, "continue") == 1 { CTNF = CTNF + 1; LAST = 0; return 1; }
    # 第十八轮："return" 字面量池损坏（BI 探针实锤 NUL）→ 字符级比较绕过
    BK_M = 0;
    if load8(a0) != 114 { BK_M = 1; }
    if load8(a0 + 1) != 101 { BK_M = 1; }
    if load8(a0 + 2) != 116 { BK_M = 1; }
    if load8(a0 + 3) != 117 { BK_M = 1; }
    if load8(a0 + 4) != 114 { BK_M = 1; }
    if load8(a0 + 5) != 110 { BK_M = 1; }
    if (BK_M == 0) && (load8(a0 + 6) == 0) {
        if n > 1 { LAST = atoi(TOKS[1]); } else { LAST = 0; }
        if FN_IN > 0 { FNR_ET = 1; }
        return 1;
    }
    if streq(a0, "read") == 1 {
        if n > 1 {
            RD_J = 0;
            RD_G = 0;
            while RD_J < 4095 {
                RD_C = syscall(0, 0, &RB2 + RD_J, 1, 0, 0, 0);
                if RD_C <= 0 { break; }
                RD_G = 1;
                if load8(&RB2 + RD_J) == 10 { break; }
                RD_J = RD_J + 1;
            }
            store8(&RB2 + RD_J, 0);
            RMI_V = n;
            RMI_N2 = 0;
            while RMI_N2 < RMI_V {
                store64(&RVT + RMI_N2 * 8, load64(&TOKS + RMI_N2 * 8));
                RMI_N2 = RMI_N2 + 1;
            }
            RMI_N = sh_split(&RB2, &TOKS);
            RMI_W = 0;
            while RMI_W < RMI_V - 1 {
                if RMI_W > RMI_N - 1 {
                    RMI_N3 = load64(&RVT + RMI_W * 8 + 8);
                    vset(RMI_N3, &REMPTY);
                    RMI_W = RMI_W + 1;
                    continue;
                }
                RMI_T = load64(&TOKS + RMI_W * 8);
                RMI_N3 = load64(&RVT + RMI_W * 8 + 8);
                vset(RMI_N3, RMI_T);
                RMI_W = RMI_W + 1;
            }
            if RMI_V > 1 {
                RMI_P = 0;
                RMI_J = RMI_V - 2;
                    while RMI_J < RMI_N {
                        if RMI_J > RMI_V - 2 { store8(&RMB + RMI_P, 32); RMI_P = RMI_P + 1; }
                        RMI_T = load64(&TOKS + RMI_J * 8);
                        RMI_K = 0;
                        while load8(RMI_T + RMI_K) != 0 {
                            store8(&RMB + RMI_P, load8(RMI_T + RMI_K));
                            RMI_P = RMI_P + 1;
                            RMI_K = RMI_K + 1;
                        }
                        RMI_J = RMI_J + 1;
                    }
                    store8(&RMB + RMI_P, 0);
                    RMI_N3 = load64(&RVT + RMI_V * 8 - 8);
                    vset(RMI_N3, &RMB);
            }
            if (RD_G == 0) && (RD_J == 0) { LAST = 1; return 1; }
        }
        LAST = 0;
        return 1;
    }
    if streq(a0, "exit") == 1 {
        if n > 1 {
            let code: i64 = dec_num(TOKS[1]);
            print("bye\n");
            sh_exit(code);
        }
        sh_exit(LAST);
        return 1;
    }
    if streq(a0, "help") == 1 {
        print("mosh -- a shell written in the Mo language\n");
        print("  builtins: help exit cd pwd echo env which status\n");
        print("  syntax  : cmd args | cmd > file >> file\n");
        print("  glob    : * and ? are expanded\n");
        return 1;
    }
    if streq(a0, "cd") == 1 {
        if n > 1 {
            if sh_chdir(TOKS[1]) < 0 { print("cd: failed\n"); LAST = 1; return 1; }
        } else {
            sh_chdir("/");
        }
        LAST = 0;
        return 1;
    }
    if streq(a0, "pwd") == 1 {
        let c: i64 = sh_getcwd();
        print(c);
        print_nl();
        LAST = 0;
        return 1;
    }
    if streq(a0, "echo") == 1 {
        let i: i64 = 1;
        while i < n {
            print(TOKS[i]);
            if i + 1 < n { print(" "); }
            i = i + 1;
        }
        print_nl();
        LAST = 0;
        return 1;
    }
    if streq(a0, "env") == 1 {
        let i: i64 = 0;
        while i < SH_NENV {
            print(SH_ENV[i]);
            print_nl();
            i = i + 1;
        }
        LAST = 0;
        return 1;
    }
    if streq(a0, "which") == 1 {
        if n > 1 {
            let w: i64 = sh_which(TOKS[1]);
            if w == 0 { print("not found: "); print(TOKS[1]); print_nl(); LAST = 1; }
            else { print(w); print_nl(); LAST = 0; }
        }
        return 1;
    }
    if streq(a0, "status") == 1 { show_status(); return 1; }
    return 0;
}

# 按 * / ? 展开**最后一个**参数（够演示 glob 的实际用法）
fn try_glob(n: i64) -> i64 {
    let pat: i64 = TOKS[n - 1];
    if n < 1 { return n; }
    # 带引号的参数不做通配展开（GNU 语义）
    if sh_quot(n - 1) == 1 { return n; }
    let has: i64 = 0;
    let i: i64 = 0;
    while load8(pat + i) != 0 {
        if load8(pat + i) == 42 { has = 1; }
        if load8(pat + i) == 63 { has = 1; }
        i = i + 1;
    }
    if has == 0 { return n; }
    # dir.mo 是迭代式 API：dir_open → dir_next(name, ty) → dir_close，
    # 状态在库内部，没有句柄概念。
    let r0: i64 = dir_open(".");
    if r0 < 0 { return n; }
    let nm: [256] byte = 0;
    let tyv: [1] i64 = 0;
    let cnt: i64 = 0;
    while dir_next(&nm, &tyv) == 1 {
        if fnmatch(pat, &nm) == 1 {
            if cnt == 0 { store64(&TOKS + (n - 1) * 8, str_dup(&nm)); }
            else {
                if n < 63 {
                    store64(&TOKS + n * 8, str_dup(&nm));
                    n = n + 1;
                }
            }
            cnt = cnt + 1;
        }
    }
    dir_close();
    if cnt == 0 { print("no match: "); print(pat); print_nl(); }
    return n;
}

# 执行一段命令（分号切分后的一段）：原主循环处理体


# ===== shell 语言核心：变量 / 参数展开 / if for while 复合语句 =====
var VN: [2048] byte = 0;    # 32 槽 x 64B 变量名
var VV: [8192] byte = 0;    # 32 槽 x 256B 变量值
var SEG: [128] i64 = 0;
var FW: [32] i64 = 0;
var GI1: i64 = 0;
var GI2: i64 = 0;
var GI3: i64 = 0;     # 复合语句切段
var CMDBUF: [16384] byte = 0;
var CBUF: [4096] byte = 0;
# 复合嵌套栈：层缓冲/段表/游标/for 快照（第五轮）
var XC_SD: i64 = 0;
var CMT: [16] i64 = 0;
var CMYD: i64 = 0;
var CSP: i64 = 0;
var DG_DP: i64 = 0;
var DG_E: i64 = 0;
var G4S: [8] i64 = 0;
var G5S: [8] i64 = 0;
var DG_K: i64 = 0;
var DG_W: i64 = 0;
var PSEG: i64 = 0;
var EB_K: i64 = 0;
var EB_A: i64 = 0;
var EB_B: i64 = 0;
var XB1: i64 = 69;
var XB2: i64 = 70;
var XB3: i64 = 71;

var CMDB: [65536] byte = 0;
var SEGT: [1024] i64 = 0;
var G1S: [8] i64 = 0;
var G2S: [8] i64 = 0;
var G3S: [8] i64 = 0;
var FWT: [2048] i64 = 0;
var CTMP: [4096] byte = 0;

fn isname(c: i64) -> i64 {
    if (c >= 65) && (c <= 90) { return 1; }
    if (c >= 97) && (c <= 122) { return 1; }
    if (c >= 48) && (c <= 57) { return 1; }
    if c == 95 { return 1; }
    return 0;
}

fn vset(name: i64, val: i64) -> i64 {
    VS_K = 0;
    while VS_K < 32 {
        let k: i64 = VS_K;
        let nm: i64 = &VN + k * 64;
        if streq(nm, name) == 1 {
            let v2: i64 = &VV + k * 256;
            let j2: i64 = 0;
            while load8(val + j2) != 0 { store8(v2 + j2, load8(val + j2)); j2 = j2 + 1; }
            store8(v2 + j2, 0);
            return 0;
        }
        if load8(nm) == 0 {
        let i2: i64 = 0;
        while load8(name + i2) != 0 { store8(nm + i2, load8(name + i2)); i2 = i2 + 1; }
        store8(nm + i2, 0);
            let v2: i64 = &VV + k * 256;
            let j2: i64 = 0;
            while load8(val + j2) != 0 { store8(v2 + j2, load8(val + j2)); j2 = j2 + 1; }
            store8(v2 + j2, 0);
            return 0;
        }
        VS_K = VS_K + 1;
    }
    return 0 - 1;
}

# 第十八轮：while 条件算术求值——"var OP num"（OP: < <= > >= == !=）直接求值，
# 否则回落命令语义（run_segs）。数字/变量均可，变量经 expand_tok 展开。
var EC_T: [8] i64 = 0;      # 条件 token 指针快照
var EC_N: i64 = 0;
var EC_V1: [256] byte = 0;
var EC_V2: [256] byte = 0;
var EC_L: i64 = 0;
var EC_R: i64 = 0;
# 第二十轮：eval_cond = && / || 复合切分 + 短路求值；单段走 ec_one

var EC_LC: i64 = 0;
var UDUMP: i64 = 0;
var RK_T2P: i64 = 0;
var RK_T2P2: i64 = 0;
var RK_RI: i64 = 0;
var RK_RJ: i64 = 0;
var RK_RK: i64 = 0;
var RK_AV: i64 = 0;
var RK_NP: i64 = 0;
var RK_VP: i64 = 0;
var RK_SEMI: i64 = 0;
var CS_V: [256] byte = 0;
var CS_P: [256] byte = 0;
var CS_B: [1024] byte = 0;
var CS_K: i64 = 0;
var CS_FW: i64 = 0;
var CS_L: i64 = 0;
var CS_VP: i64 = 0;
var CWH: [64] byte = 0;
var CWH_J: i64 = 0;
var CS_MJ: i64 = 0;
var CS_MP: i64 = 0;
var CS_MN: i64 = 0;
var CS_MR: i64 = 0;
var CS_TB: i64 = 0;
var CS_TV: i64 = 0;
var CS_TP: i64 = 0;
var RK_EP: i64 = 0;
var AE_VP: i64 = 0;
var AE_N2: [64] byte = 0;
var BE_K: i64 = 0;
var BE_D: i64 = 0;
var BE_W: i64 = 0;
var CS_BE: i64 = 0;
var ESACF: i64 = 0;
var ES_P: i64 = 0;
var BK_PB: i64 = 32;
var BK_OK: i64 = 0;
var EN_B: [24] byte = 0;   # 通用 load8/store8 两步化暂存
var EC_T2P: i64 = 0;   # 段指针暂存
var EC_C2: [2048] byte = 0;
var EC_T2: [16] i64 = 0;
var EC_SN: i64 = 0;
var EC_AND: [16] i64 = 0;   # 段 i 与前段的连接符：1=&& 0=||
var EC_I2: i64 = 0;
var EC_K2: i64 = 0;
var EC_D2: i64 = 0;
var EC_ACC: i64 = 0;
var EC_CMPX: i64 = 0;   # 本条条件含 &&/|| 复合
var EC_R3: i64 = 0;
fn eval_cond(cond: i64) -> i64 {
    # 拷贝条件文本（精确）
    EC_K2 = 0;
    while load8(cond + EC_K2) != 0 {
        if EC_K2 >= 2040 { break; }
        EC_LC = load8(cond + EC_K2);
        store8(&EC_C2 + EC_K2, EC_LC);
        EC_K2 = EC_K2 + 1;
    }
    store8(&EC_C2 + EC_K2, 0);
    # 扫描 " && " / " || " 切分
    EC_SN = 0;
    EC_T2[0] = &EC_C2;
    EC_I2 = 0;
    while EC_I2 < EC_K2 - 3 {
        EC_D2 = load8(&EC_C2 + EC_I2);
        if EC_D2 == 38 {
            EC_LC = load8(&EC_C2 + EC_I2 + 1);
            EC_D2 = load8(&EC_C2 + EC_I2 - 1);
            if (EC_LC == 38) && (EC_D2 == 32) {
                EC_D2 = load8(&EC_C2 + EC_I2 + 2);
                if EC_D2 == 32 {
                    if EC_SN < 15 {
                        store8(&EC_C2 + EC_I2 - 1, 0);
                        EC_AND[EC_SN + 1] = 1;
                        EC_SN = EC_SN + 1;
                        EC_T2[EC_SN] = &EC_C2 + EC_I2 + 3;
                    }
                    EC_I2 = EC_I2 + 3;
                    continue;
                }
            }
        }
        if EC_D2 == 124 {
            EC_LC = load8(&EC_C2 + EC_I2 + 1);
            EC_D2 = load8(&EC_C2 + EC_I2 - 1);
            if (EC_LC == 124) && (EC_D2 == 32) {
                EC_D2 = load8(&EC_C2 + EC_I2 + 2);
                if EC_D2 == 32 {
                    if EC_SN < 15 {
                        store8(&EC_C2 + EC_I2 - 1, 0);
                        EC_AND[EC_SN + 1] = 0;
                        EC_SN = EC_SN + 1;
                        EC_T2[EC_SN] = &EC_C2 + EC_I2 + 3;
                    }
                    EC_I2 = EC_I2 + 3;
                    continue;
                }
            }
        }
        EC_I2 = EC_I2 + 1;
    }
    if EC_SN == 0 { EC_CMPX = 0; return ec_one(&EC_C2); }
    EC_CMPX = 1;
    # 短路求值（acc 走全局，规避局部标量嵌套破坏）
    EC_ACC = ec_one(EC_T2[0]);
    if EC_ACC == 2 { return 2; }
    EC_I2 = 1;
    while EC_I2 <= EC_SN {
        if EC_AND[EC_I2] == 1 {
            if EC_ACC == 1 { return 1; }              # && 左假短路
        } else {
            if EC_ACC == 0 { return 0; }              # || 左真短路
        }
        EC_R3 = ec_one(EC_T2[EC_I2]);
        if EC_R3 == 2 { return 2; }
        if EC_AND[EC_I2] == 1 {
            if EC_R3 == 1 { return 1; }
            EC_ACC = 0;
        } else {
            if EC_R3 == 0 { return 0; }
            EC_ACC = 1;
        }
        EC_I2 = EC_I2 + 1;
    }
    return EC_ACC;
}

fn ec_one(cond: i64) -> i64 {
    # tokenize
    EC_N = sh_split(cond, &EC_T);
    if EC_N != 3 { return 2; }   # 非 "a OP b" 形态 → 命令语义
    # 展开两端（嵌套调用先落全局——mo2x/moc 实参快照坑）
    scopy(&EC_V1, expand_tok(EC_T[0]), 255);
    store8(&EC_V1 + strlen(&EC_V1), 0);
    scopy(&EC_V2, expand_tok(EC_T[2]), 255);
    store8(&EC_V2 + strlen(&EC_V2), 0);
    # 第十八轮：操作数取数（纯数字或裸变量名经 vget）
    EC_L = ec_num(&EC_V1);
    if EC_L == 0 - 99999 { return 2; }
    EC_R = ec_num(&EC_V2);
    if EC_R == 0 - 99999 { return 2; }
    # 比较符（EC_T[1]）
    let op: i64 = EC_T[1];
    if load8(op) == 60 {
        if load8(op + 1) == 61 { if EC_L <= EC_R { return 0; } return 1; }   # <=
        if EC_L < EC_R { return 0; } return 1;                                # <
    }
    if load8(op) == 62 {
        if load8(op + 1) == 61 { if EC_L >= EC_R { return 0; } return 1; }   # >=
        if EC_L > EC_R { return 0; } return 1;                                # >
    }
    if (load8(op) == 61) && (load8(op + 1) == 61) {
        if load8(op + 2) == 61 { return 2; }   # "===" 不是比较符
        if EC_L == EC_R { return 0; } return 1;                                # ==
    }
    if (load8(op) == 33) && (load8(op + 1) == 61) {                            # !=
        if EC_L != EC_R { return 0; } return 1;
    }
    return 2;   # 非比较符 → 命令语义
}
# 第十八轮：条件操作数取数——纯数字直接解析；裸变量名 vget 取值；失败 -99999
fn ec_num(p: i64) -> i64 {
    ECN_V = 0;
    ECN_K = 0;
    ECN_NEG = 1;
    ECN_ISV = 0;
    if load8(p) == 45 { ECN_NEG = 0 - 1; ECN_K = 1; }
    if load8(p + ECN_K) == 0 { return 0 - 99999; }
    while load8(p + ECN_K) != 0 {
        ECN_C = load8(p + ECN_K);
        if ECN_C < 48 { ECN_ISV = 1; }
        if ECN_C > 57 { ECN_ISV = 1; }
        if ECN_ISV == 1 { break; }
        ECN_K = ECN_K + 1;
    }
    if ECN_ISV == 1 {
        ECN_VP = vget(p);
        if ECN_VP == 0 { return 0 - 99999; }
        return atoi(ECN_VP);
    }
    ECN_K = 0;
    if load8(p) == 45 { ECN_K = 1; }
    ECN_V = 0;
    while load8(p + ECN_K) != 0 {
        ECN_V = ECN_V * 10 + (load8(p + ECN_K) - 48);
        ECN_K = ECN_K + 1;
    }
    return ECN_V * ECN_NEG;
}

fn vget(name: i64) -> i64 {
    VG_K = 0;
    while VG_K < 32 {
        if streq(&VN + VG_K * 64, name) == 1 { return &VV + VG_K * 256; }
        VG_K = VG_K + 1;
    }
    # shell 变量表没有 → 回退环境变量（PATH 等继承自 sh_setenv 表）
    return sh_getenv(name);
}

fn num2s(v: i64, dst: i64) -> i64 {
    if v == 0 { store8(dst, 48); store8(dst + 1, 0); return 1; }
    let neg: i64 = 0;
    if v < 0 { neg = 1; v = 0 - v; }
    let d: [24] byte = 0;
    let n: i64 = 0;
    while v > 0 {
        store8(&d + n, 48 + (v % 10));
        n = n + 1;
        v = v / 10;
    }
    let j: i64 = 0;
    if neg == 1 { store8(dst, 45); j = 1; }
    let q: i64 = 0;
    while q < n { store8(dst + j + q, load8(&d + (n - 1 - q))); q = q + 1; }
    store8(dst + j + n, 0);
    return j + n;
}

# ---- $(( )) 算术展开（递归下降：expr=+- term=*/% primary=数字/变量/括号/负号）----
var AE_S: [512] byte = 0;
var AE_P: i64 = 0;
var INTER: i64 = 0;
var SBUF: [262144] byte = 0;

fn ae_number() -> i64 {
    let n: i64 = 0;
    while load8(&AE_S + AE_P) >= 48 {
        if load8(&AE_S + AE_P) > 57 { break; }
        n = n * 10 + load8(&AE_S + AE_P) - 48;
        AE_P = AE_P + 1;
    }
    return n;
}
fn ae_var(name: ptr) -> i64 {
    let vp: i64 = vget(name);
    if vp == 0 { vp = sh_getenv(name); }
    if vp == 0 { return 0; }
    return dec_num(vp);
}
fn dec_num(p: i64) -> i64 {
    let n: i64 = 0;
    let neg: i64 = 1;
    let i: i64 = 0;
    while load8(p + i) == 32 { i = i + 1; }
    if load8(p + i) == 45 { neg = 0 - 1; i = i + 1; }
    while load8(p + i) >= 48 {
        if load8(p + i) > 57 { break; }
        n = n * 10 + load8(p + i) - 48;
        i = i + 1;
    }
    return n * neg;
}
fn ae_skipsp() -> i64 {
    while load8(&AE_S + AE_P) == 32 { AE_P = AE_P + 1; }
    return 0;
}
fn ae_primary() -> i64 {
    ae_skipsp();
    let c: i64 = load8(&AE_S + AE_P);
    if c == 40 {
        AE_P = AE_P + 1;
        let v: i64 = ae_expr();
        ae_skipsp();
        if load8(&AE_S + AE_P) == 41 { AE_P = AE_P + 1; }
        return v;
    }
    if c == 45 { AE_P = AE_P + 1; return 0 - ae_primary(); }
    if c >= 48 {
        if c <= 57 { return ae_number(); }
    }
    if c == 36 {
        # r26: $var / ${var} 形态——展开后取值（展开结果须为纯数字）
        AE_P = AE_P + 1;
        let k2: i64 = 0;
        if load8(&AE_S + AE_P) == 123 { AE_P = AE_P + 1; }
        while isname(load8(&AE_S + AE_P)) == 1 {
            store8(&AE_N2 + k2, load8(&AE_S + AE_P));
            k2 = k2 + 1;
            AE_P = AE_P + 1;
        }
        store8(&AE_N2 + k2, 0);
        if (k2 > 0) && (load8(&AE_S + AE_P) == 125) { AE_P = AE_P + 1; }
        if k2 == 0 { return 0; }
        return ae_var(&AE_N2);
    }
    let name: [64] byte = 0;
    let k: i64 = 0;
    while isname(load8(&AE_S + AE_P)) == 1 {
        store8(&name + k, load8(&AE_S + AE_P));
        k = k + 1;
        AE_P = AE_P + 1;
    }
    store8(&name + k, 0);
    if k == 0 { return 0; }
    return ae_var(&name);
}
fn ae_term() -> i64 {
    let v: i64 = ae_primary();
    while 1 {
        ae_skipsp();
        let c: i64 = load8(&AE_S + AE_P);
        if c == 42 { AE_P = AE_P + 1; v = v * ae_primary(); continue; }
        if c == 47 { AE_P = AE_P + 1; let d: i64 = ae_primary(); if d != 0 { v = v / d; } continue; }
        if c == 37 { AE_P = AE_P + 1; let d: i64 = ae_primary(); if d != 0 { v = v - v / d * d; } continue; }
        break;
    }
    return v;
}
fn ae_expr() -> i64 {
    let v: i64 = ae_term();
    while 1 {
        ae_skipsp();
        let c: i64 = load8(&AE_S + AE_P);
        if c == 43 { AE_P = AE_P + 1; v = v + ae_term(); continue; }
        if c == 45 { AE_P = AE_P + 1; v = v - ae_term(); continue; }
        break;
    }
    return v;
}

# ---- 函数定义 + 位置参数（第九轮）----
var FN_BRP: i64 = 0;   # 第十六轮：fn 体 '{' 位置（FN_SW 被拷名字段复用，不可跨段依赖）
var FN_NM: [8] i64 = 0;
var FN_BD: [8] i64 = 0;
var FN_N: i64 = 0;
var FNARGS: [10] i64 = 0;
var FN_SAVE: [10] i64 = 0;
var FN_NB: [128] byte = 0;
var FN_CS: [4096] byte = 0;
var FN_CP: i64 = 0;
var FN_MJ: i64 = 0;
var FN_SW: i64 = 0;
var FN_SI2: i64 = 0;
var FN_ST: i64 = 0;
var FN_DI: i64 = 0;
var FN_DQ: i64 = 0;
var FN_DP: i64 = 0;
var FN_VP: i64 = 0;
var FN_TAILP: i64 = 0;
var FN_PREP: i64 = 0;
var FN_RUN: i64 = 0;
var FN_MK: [16] byte = 0;
var FN_Q2: i64 = 0;

# 识别 "name() { body }" 并存池；是定义返回 1
fn expand_tok(t: i64) -> i64 {
    let o: i64 = &CTMP;
    let i: i64 = 0;
    let j: i64 = 0;
    while load8(t + i) != 0 {
        let c: i64 = load8(t + i);
        if c == 36 {
            i = i + 1;
            let c2: i64 = load8(t + i);
            if c2 == 63 {
                j = j + num2s(LAST, o + j);
                i = i + 1;
            } else {
                if (c2 >= 49) && (c2 <= 57) {
                    FN_VP = load64(&FNARGS + ((c2 - 48) * 8));
                    if FN_VP != 0 {
                        FN_Q2 = 0;
                        while load8(FN_VP + FN_Q2) != 0 {
                            store8(o + j, load8(FN_VP + FN_Q2));
                            j = j + 1;
                            FN_Q2 = FN_Q2 + 1;
                        }
                    }
                    i = i + 1;
                } else {
                if c2 == 40 {
                    # $(()) 算术展开
                    if load8(t + i + 1) == 40 {
                        i = i + 2;
                        let k: i64 = 0;
                        while load8(t + i) != 0 {
                            if load8(t + i) == 41 {
                                if load8(t + i + 1) == 41 { break; }
                            }
                            store8(&AE_S + k, load8(t + i));
                            k = k + 1;
                            i = i + 1;
                        }
                        store8(&AE_S + k, 0);
                        if load8(t + i) == 41 { i = i + 2; }
                        AE_P = 0;
                        let v: i64 = ae_expr();
                        j = j + num2s(v, o + j);
                    } else {
                        i = i + 1;
                        FN_CP = 1;
                        FN_MJ = 0;
                        FN_SW = 0;
                        while (load8(t + i) != 0) && (FN_CP > 0) {
                            FN_ST = load8(t + i);
                            if FN_ST == 40 { FN_CP = FN_CP + 1; }
                            if FN_ST == 41 {
                                FN_CP = FN_CP - 1;
                                if FN_CP == 0 { FN_SW = 1; }
                            }
                            if FN_SW == 0 {
                                if FN_MJ < 3000 {
                                    store8(&FN_CS + FN_MJ, FN_ST);
                                    FN_MJ = FN_MJ + 1;
                                }
                                i = i + 1;
                            }
                        }
                        if FN_SW == 1 { i = i + 1; }
                        store8(&FN_CS + FN_MJ, 0);
                        CSA[0] = str_dup(&AV0);
                        CSA[1] = str_dup("-c");
                        CSA[2] = str_dup(&FN_CS);
                        CSA[3] = 0;
                        sh_capture(&CSA);
                        FN_SI2 = 0;
                        while load8(SH_OUT + FN_SI2) != 0 { FN_SI2 = FN_SI2 + 1; }
                        while (FN_SI2 > 0) && (load8(SH_OUT + FN_SI2 - 1) == 10) {
                            FN_SI2 = FN_SI2 - 1;
                            store8(SH_OUT + FN_SI2, 0);
                        }
                        FN_MJ = 0;
                        while FN_MJ < FN_SI2 {
                            store8(o + j, load8(SH_OUT + FN_MJ));
                            j = j + 1;
                            FN_MJ = FN_MJ + 1;
                        }
                    }
                } else {
                if c2 == 123 { i = i + 1; }   # ${VAR}
                let ni: i64 = 0;
                while isname(load8(t + i)) == 1 {
                    store8(&CBUF + ni, load8(t + i));
                    ni = ni + 1;
                    i = i + 1;
                }
                store8(&CBUF + ni, 0);
                if load8(t + i) == 125 { i = i + 1; }   # }
                let vp: i64 = vget(&CBUF);
                if vp != 0 {
                    let q: i64 = 0;
                    while load8(vp + q) != 0 { store8(o + j, load8(vp + q)); j = j + 1; q = q + 1; }
                }
                }
                }
            }
        } else {
            store8(o + j, c);
            j = j + 1;
            i = i + 1;
        }
    }
    store8(o + j, 0);
    return str_dup(o);
}

fn first_is(buf: i64, w: i64) -> i64 {
    let i: i64 = 0;
    while load8(buf + i) == 32 { i = i + 1; }
    let j: i64 = 0;
    while 1 == 1 {
        let wc: i64 = load8(w + j);
        if wc == 0 {
            let nc: i64 = load8(buf + i + j);
            # 第十七轮：边界加 ';'/'}'/')'——词后紧跟分隔符（如 "done;"）此前不认，
            # 是脚本内联 done/fi 判定失败的根因
            if nc == 0 { return 1; }
            if nc == 32 { return 1; }
            if nc == 10 { return 1; }
            if nc == 59 { return 1; }
            if nc == 125 { return 1; }
            if nc == 41 { return 1; }
            return 0;
        }
        if load8(buf + i + j) != wc { return 0; }
        j = j + 1;
    }
    return 0;
}

fn word_at(buf: i64, i: i64, w: i64) -> i64 {
    let j: i64 = 0;
    while 1 == 1 {
        let wc: i64 = load8(w + j);
        if wc == 0 {
            let nc: i64 = load8(buf + i + j);
            if (nc == 0) || (nc == 32) || (nc == 59) || (nc == 10) { return 1; }
            return 0;
        }
        if load8(buf + i + j) != wc { return 0; }
        j = j + 1;
    }
    return 0;
}

fn find_seg_last(a: i64, b: i64, w: i64) -> i64 {
    let k: i64 = b - 1;
    while k >= a {
        if streq(SEGT[XC_SD * 128 - 128 + k], w) == 1 { return k; }
        k = k - 1;
    }
    return 0 - 1;
}
fn find_seg(a: i64, b: i64, w: i64) -> i64 {
    let k: i64 = a;
    while k < b {
        if streq(SEGT[XC_SD * 128 - 128 + k], w) == 1 { return k; }
        k = k + 1;
    }
    return 0 - 1;
}
fn has_word(buf: i64, w: i64) -> i64 {
    let inq: i64 = 0;
    let i: i64 = 0;
    let prev: i64 = 32;
    while 1 == 1 {
        let ch: i64 = load8(buf + i);
        if ch == 34 { if inq == 0 { inq = 1; } else { inq = 0; } }
        if ch == 39 { if inq == 0 { inq = 2; } else { inq = 0; } }
        if inq == 0 {
            if (prev == 32) || (prev == 59) || (prev == 10) || (prev == 0) {
                if word_at(buf, i, w) == 1 { return 1; }
            }
        }
        if ch == 0 { break; }
        prev = ch;
        i = i + 1;
    }
    return 0;
}

fn skipsp(p: i64) -> i64 {
    while load8(p) == 32 { p = p + 1; }
    return p;
}

# 把 buf 按 ; 换行切段（引号感知），段首关键词 then/else/fi/do/done 独立成段
fn seg_split(buf: i64) -> i64 {
    let n: i64 = 0;
    let inq: i64 = 0;
    let sprev: i64 = 10;
    let seg: i64 = skipsp(buf);
    SEGT[XC_SD * 128 - 128 + 0] = seg;
    let i: i64 = 0;
    while 1 == 1 {
        let ch: i64 = load8(buf + i);
        if ch == 34 { if inq == 0 { inq = 1; } else { inq = 0; } }
        if ch == 39 { if inq == 0 { inq = 2; } else { inq = 0; } }
        if inq == 0 {

            if 1 == 1 {
                # r27: 词首前边界检查（"inner-done" 的 done 前是 '-'，不得误切）
                if (sprev == 32) || (sprev == 59) || (sprev == 10) || (sprev == 0) {
                let kl: i64 = 0 - 1;
                if word_at(buf, i, "then") == 1 { kl = 4; }
                if word_at(buf, i, "else") == 1 { kl = 4; }
                if word_at(buf, i, "done") == 1 { kl = 4; }
                if word_at(buf, i, "do") == 1 { kl = 2; }
                if word_at(buf, i, "fi") == 1 { kl = 2; }
                if kl > 0 {
                    store8(buf + i + kl, 0);
                    n = n + 1;
                    if n < 128 { SEGT[XC_SD * 128 - 128 + n] = skipsp(buf + i + kl + 1); }
                    seg = skipsp(buf + i + kl + 1);
                    i = i + kl;
                }
                }
            }
        }
        if (inq == 0) && ((ch == 59) || (ch == 10)) {
            store8(buf + i, 0);
            n = n + 1;
            if n < 128 { SEGT[XC_SD * 128 - 128 + n] = skipsp(buf + i + 1); }
            seg = SEGT[XC_SD * 128 - 128 + n];
        }
        if ch == 0 { break; }
        sprev = ch;
        i = i + 1;
    }
    if n < 128 {
        if load8(SEGT[XC_SD * 128 - 128 + n]) != 0 { n = n + 1; }
    }
    return n;
}

# r27: 嵌套感知块终止查找——从 start 段（复合头）起，case→esac / if→fi / while|for|until→done
fn cs_blk_end(start: i64, ns: i64) -> i64 {
    BE_K = start;
    BE_D = 0;
    while BE_K < ns {
        BE_W = seg_word(SEGT[XC_SD * 128 - 128 + BE_K]);
        if BE_W != 0 {
            if word_is(BE_W, "case") == 1 { BE_D = BE_D + 1; }
            if word_is(BE_W, "esac") == 1 { BE_D = BE_D - 1; if BE_D == 0 { return BE_K; } }
            if word_is(BE_W, "if") == 1 { BE_D = BE_D + 1; }
            if word_is(BE_W, "fi") == 1 { BE_D = BE_D - 1; if BE_D == 0 { return BE_K; } }
            if (word_is(BE_W, "while") == 1) || (word_is(BE_W, "for") == 1) || (word_is(BE_W, "until") == 1) { BE_D = BE_D + 1; }
            if word_is(BE_W, "done") == 1 { BE_D = BE_D - 1; if BE_D == 0 { return BE_K; } }
        }
        BE_K = BE_K + 1;
    }
    return 0 - 1;
}

fn exec_after(a: i64, b: i64) -> i64 {
    EF_K = a + 1;
    while EF_K < b {
        EF_W = seg_word(SEGT[XC_SD * 128 - 128 + EF_K]);
        if EF_W == 0 { EF_K = EF_K + 1; continue; }
        if (load8(EF_W) == 102) && (load8(EF_W + 1) == 105) && (load8(EF_W + 2) == 0) { break; }
        if (load8(EF_W) == 100) && (load8(EF_W + 1) == 111) && (load8(EF_W + 2) == 110) && (load8(EF_W + 3) == 101) { break; }
        dispatch_line(SEGT[XC_SD * 128 - 128 + EF_K]);
        EF_K = EF_K + 1;
    }
    return 0;
}

fn exec_body(a: i64, b: i64) -> i64 {
    EB_A = a;
    EB_B = b;
    join_segs(EB_A, EB_B);
    if (first_is(&DLJ, "if") == 1) || (first_is(&DLJ, "for") == 1) || (first_is(&DLJ, "while") == 1) || (first_is(&DLJ, "until") == 1) || (first_is(&DLJ, "case") == 1) {
        # r27: 删预加层——exec_compound 内部自管 CMT/XC_SD（预加导致返回后 XC_SD 残留错层）
        exec_compound(&DLJ);
    } else {
        EB_K = EB_A + 1;
        while EB_K < EB_B {
            dispatch_line(SEGT[XC_SD * 128 - 128 + EB_K]);
            EB_K = EB_K + 1;
        }
    }
    return LAST;
}

fn join_segs(a: i64, b: i64) -> i64 {
    let k: i64 = a + 1;
    let pos: i64 = 0;
    while k < b {
        if k > a + 1 {
            store8(&DLJ + pos, 59);
            store8(&DLJ + pos + 1, 32);
            pos = pos + 2;
        }
        EC_T2P = SEGT[XC_SD * 128 - 128 + k];   # 数组读落全局
        let q2: i64 = 0;
        while load8(EC_T2P + q2) != 0 {
            EC_LC = load8(EC_T2P + q2);
            store8(&DLJ + pos, EC_LC);
            pos = pos + 1;
            q2 = q2 + 1;
        }
        store8(&DLJ + pos, 0);
        k = k + 1;
    }
    store8(&DLJ + pos, 0);
    return 0;
}

fn run_segs(a: i64, b: i64) -> i64 {
    let k: i64 = a;
    while k < b {
        if load8(SEGT[XC_SD * 128 - 128 + k]) != 0 { dispatch_line(SEGT[XC_SD * 128 - 128 + k]); }
        k = k + 1;
    }
    return LAST;
}

var RL_ONE: [1] byte = 0;   # 循环内局部数组提全局（r5 坑）
var RL_C: i64 = 0;
var RL_R: i64 = 0;
fn read_line(dst: i64) -> i64 {
    let i: i64 = 0;
    while 1 == 1 {
        RL_R = syscall(0, 0, &RL_ONE, 1, 0, 0, 0);
        if RL_R <= 0 { return 0 - 1; }
        RL_C = load8(&RL_ONE);
        if RL_C == 10 { break; }
        if i < 16000 { store8(dst + i, RL_C); i = i + 1; }
    }
    store8(dst + i, 0);
    return i;
}

fn exec_compound(buf: i64) -> i64 {
    let w0: i64 = &CBUF + 3000;
    let i: i64 = 0;
    while load8(buf + i) == 32 { i = i + 1; }
    let j: i64 = 0;
    while (load8(buf + i) != 0) && (load8(buf + i) != 32) {
        store8(w0 + j, load8(buf + i));
        j = j + 1;
        i = i + 1;
    }
    store8(w0 + j, 0);
    # 多行：if -> fi / for while -> done
    if (streq(w0, "fi") == 1) || (streq(w0, "done") == 1) { return 0; }   # 已是完整块
    # 嵌套层分配（第五轮栈化）
    CSP = CSP + 1;
    CMYD = CSP;
    if CMYD > 7 { return LAST; }
    store64(&CMT + CSP * 8 - 8, XC_SD);
    XC_SD = XC_SD + 1;
    # 终止行：if -> "fi"；for/while -> "done"
    if streq(w0, "if") == 1 {
        store8(w0 + 0, 102);
        store8(w0 + 1, 105);
        store8(w0 + 2, 0);
    } else {
        if streq(w0, "case") == 1 {
            store8(w0 + 0, 101);
            store8(w0 + 1, 115);
            store8(w0 + 2, 97);
            store8(w0 + 3, 99);
            store8(w0 + 4, 0);
        } else {
            store8(w0 + 0, 100);
            store8(w0 + 1, 111);
            store8(w0 + 2, 110);
            store8(w0 + 3, 101);
            store8(w0 + 4, 0);
        }
    }
    # 累积到终止行；若首行已内联闭合则不读
    let pos: i64 = 0;
    let XB: i64 = &CMDB + XC_SD * 8192 - 8192;
    while load8(buf + pos) != 0 { store8(XB + pos, load8(buf + pos)); pos = pos + 1; }
    store8(XB + pos, 10);
    pos = pos + 1;
    store64(&G3S + XC_SD * 8 - 8, 0);
    if has_word(XB, w0) == 1 { store64(&G3S + XC_SD * 8 - 8, 1); }
    while load64(&G3S + XC_SD * 8 - 8) == 0 {
        let ln: i64 = &CTMP + 2048;
        let r: i64 = read_line(ln);
        if r < 0 { break; }
        let k: i64 = 0;
        while load8(ln + k) == 32 { k = k + 1; }
        let fin: i64 = streq(ln + k, w0);
        # 追加
        let q: i64 = 0;
        while load8(ln + q) != 0 { store8(XB + pos, load8(ln + q)); pos = pos + 1; q = q + 1; }
        store8(XB + pos, 10);
        pos = pos + 1;
        store8(XB + pos, 0);
        if fin == 1 { break; }
    }
    store8(XB + pos, 0);
    # 切段 + 分发（XC_SD 已=本层+1；seg_split/find_seg 用 XC_SD-1 层）
    let ns: i64 = seg_split(XB);
    # 剥掉首段行首关键词（if/for/while），条件段从 SEGT[XC_SD * 128 - 128 + 0] 开始
    let p0: i64 = SEGT[XC_SD * 128 - 128 + 0];
    let sw: i64 = 0;
    if first_is(p0, "if") == 1 { sw = 2; }
    if first_is(p0, "for") == 1 { sw = 3; }
    if first_is(p0, "while") == 1 { sw = 5; }
    if first_is(p0, "until") == 1 { sw = 6; }
    if first_is(p0, "case") == 1 { sw = 4; }
    if sw > 0 { SEGT[XC_SD * 128 - 128 + 0] = skipsp(p0 + sw); }
    if first_is(XB, "if") == 1 {
        store64(&G1S + XC_SD * 8 - 8, find_seg(0, ns, "then"));
        store64(&G2S + XC_SD * 8 - 8, find_seg(0, ns, "else"));
        store64(&G3S + XC_SD * 8 - 8, find_seg_last(0, ns, "fi"));
        if (load64(&G1S + XC_SD * 8 - 8) > 0) && (load64(&G3S + XC_SD * 8 - 8) > load64(&G1S + XC_SD * 8 - 8)) {
            IF_TL = load64(&G3S + XC_SD * 8 - 8);
            # 第二十轮：仅条件含 &&/|| 才走 eval_cond 新路径（零副作用探测，单比较完全回落 r18）
            XC_SD = load64(&CMT + CSP * 8 - 8) + 1;
            EC_D2 = 0;
            EC_I2 = 0;
            EC_K2 = strlen(SEGT[XC_SD * 128 - 128 + 0]);
            while EC_I2 < EC_K2 - 2 {
                EC_D2 = load8(SEGT[XC_SD * 128 - 128 + 0] + EC_I2);
                if EC_D2 != 38 {
                    if EC_D2 != 124 { EC_I2 = EC_I2 + 1; continue; }
                }
                EC_LC = load8(SEGT[XC_SD * 128 - 128 + 0] + EC_I2 + 1);
                if EC_LC == EC_D2 { EC_CMPX = 1; EC_I2 = EC_K2; continue; }
                EC_I2 = EC_I2 + 1;
            }
            if EC_CMPX == 1 {
            let icres: i64 = eval_cond(SEGT[XC_SD * 128 - 128 + 0]);
            XC_SD = load64(&CMT + CSP * 8 - 8) + 1;
            if (icres != 2) && (EC_CMPX == 1) {
                LAST = 0;
                if icres == 0 {
                    if load64(&G2S + XC_SD * 8 - 8) > load64(&G1S + XC_SD * 8 - 8) { store64(&G3S + XC_SD * 8 - 8, load64(&G2S + XC_SD * 8 - 8)); }
                    exec_body(load64(&G1S + XC_SD * 8 - 8), load64(&G3S + XC_SD * 8 - 8));
                } else {
                    if load64(&G2S + XC_SD * 8 - 8) > load64(&G1S + XC_SD * 8 - 8) {
                        exec_body(load64(&G2S + XC_SD * 8 - 8), load64(&G3S + XC_SD * 8 - 8));
                    }
                }
                if IF_TL + 1 < ns { exec_after(IF_TL, ns); }
                XC_SD = load64(&CMT + CSP * 8 - 8);
                CSP = CSP - 1;
                return LAST;
            }
            EC_CMPX = 0;
            }
            XC_SD = load64(&CMT + CSP * 8 - 8) + 1;
            run_segs(0, load64(&G1S + XC_SD * 8 - 8));
            if LAST == 0 {
                if load64(&G2S + XC_SD * 8 - 8) > load64(&G1S + XC_SD * 8 - 8) { store64(&G3S + XC_SD * 8 - 8, load64(&G2S + XC_SD * 8 - 8)); }
                XC_SD = load64(&CMT + CSP * 8 - 8) + 1;
                exec_body(load64(&G1S + XC_SD * 8 - 8), load64(&G3S + XC_SD * 8 - 8));
            } else {
                if load64(&G2S + XC_SD * 8 - 8) > load64(&G1S + XC_SD * 8 - 8) { XC_SD = load64(&CMT + CSP * 8 - 8) + 1; exec_body(load64(&G2S + XC_SD * 8 - 8), load64(&G3S + XC_SD * 8 - 8)); }
                if load64(&G2S + XC_SD * 8 - 8) <= load64(&G1S + XC_SD * 8 - 8) { LAST = 0; }
            }
        }
        if IF_TL + 1 < ns { exec_after(IF_TL, ns); }
        XC_SD = load64(&CMT + CSP * 8 - 8);
        CSP = CSP - 1;
        return LAST;
    }
    if first_is(XB, "for") == 1 {
        store64(&G4S + XC_SD * 8 - 8, find_seg(0, ns, "do"));
        store64(&G5S + XC_SD * 8 - 8, find_seg_last(0, ns, "done"));
        if (load64(&G4S + XC_SD * 8 - 8) > 0) && (load64(&G5S + XC_SD * 8 - 8) > load64(&G4S + XC_SD * 8 - 8)) {
            let nw: i64 = sh_split(SEGT[XC_SD * 128 - 128 + 0], &TOKS);
            # 快照：body 执行会复用 TOKS
            let fwi: i64 = 0;
            while fwi < nw { store64(&FWT + XC_SD * 256 - 256 + fwi * 8, load64(&TOKS + fwi * 8)); fwi = fwi + 1; }
            let w: i64 = 2;
            while w < nw {
                XC_SD = load64(&CMT + CSP * 8 - 8) + 1;
                vset(load64(&FWT + XC_SD * 256 - 256), load64(&FWT + XC_SD * 256 - 256 + w * 8));
                XC_SD = load64(&CMT + CSP * 8 - 8) + 1;
                exec_body(load64(&G4S + XC_SD * 8 - 8), load64(&G5S + XC_SD * 8 - 8));
                if BRKF > 0 { BRKF = BRKF - 1; break; }
                if CTNF > 0 { CTNF = CTNF - 1; w = w + 1; continue; }
                w = w + 1;
            }
        }
        LAST = 0;
        XC_SD = load64(&CMT + CSP * 8 - 8);
        CSP = CSP - 1;
        return LAST;
    }
    if first_is(XB, "while") == 1 {
        store64(&G4S + XC_SD * 8 - 8, find_seg(0, ns, "do"));
        store64(&G5S + XC_SD * 8 - 8, find_seg_last(0, ns, "done"));
        if (load64(&G4S + XC_SD * 8 - 8) > 0) && (load64(&G5S + XC_SD * 8 - 8) > load64(&G4S + XC_SD * 8 - 8)) {
            let guard: i64 = 0;
            while guard < 100000 {
                XC_SD = load64(&CMT + CSP * 8 - 8) + 1;
                let cres: i64 = eval_cond(SEGT[XC_SD * 128 - 128 + 0]);
                if cres == 2 { cres = ec_one(SEGT[XC_SD * 128 - 128 + 0]); }
                if cres != 2 {
                    if cres == 1 { LAST = 1; break; }
                    LAST = 0;
                } else {
                    run_segs(0, load64(&G4S + XC_SD * 8 - 8));
                    if LAST != 0 { break; }
                }
                XC_SD = load64(&CMT + CSP * 8 - 8) + 1;
                exec_body(load64(&G4S + XC_SD * 8 - 8), load64(&G5S + XC_SD * 8 - 8));
                if BRKF > 0 { BRKF = BRKF - 1; break; }
                if CTNF > 0 { CTNF = CTNF - 1; guard = guard + 1; continue; }
                guard = guard + 1;
            }
        }
        LAST = 0;
        XC_SD = load64(&CMT + CSP * 8 - 8);
        CSP = CSP - 1;
        return LAST;
    }
    if first_is(XB, "until") == 1 {
        # 第二十四轮：until = 反语义 while（条件假执行、真停）
                store64(&G4S + XC_SD * 8 - 8, find_seg(0, ns, "do"));
        store64(&G5S + XC_SD * 8 - 8, find_seg_last(0, ns, "done"));
        if (load64(&G4S + XC_SD * 8 - 8) > 0) && (load64(&G5S + XC_SD * 8 - 8) > load64(&G4S + XC_SD * 8 - 8)) {
            let guard: i64 = 0;
            while guard < 100000 {
                XC_SD = load64(&CMT + CSP * 8 - 8) + 1;
                let ures: i64 = eval_cond(SEGT[XC_SD * 128 - 128 + 0]);
                if ures != 2 {
                    if ures == 0 { LAST = 0; break; }   # 0=真 → until 条件成立即停
                } else {
                    # 命令语义回落：执行条件段命令；exit 0（真）→ until 停
                    run_segs(0, load64(&G4S + XC_SD * 8 - 8));
                    if LAST == 0 { break; }
                }

                XC_SD = load64(&CMT + CSP * 8 - 8) + 1;
                exec_body(load64(&G4S + XC_SD * 8 - 8), load64(&G5S + XC_SD * 8 - 8));
                if BRKF > 0 { BRKF = BRKF - 1; break; }
                if CTNF > 0 { CTNF = CTNF - 1; guard = guard + 1; continue; }
                guard = guard + 1;
            }
        }
        LAST = 0;
        XC_SD = load64(&CMT + CSP * 8 - 8);
        CSP = CSP - 1;
        return LAST;
    }
    if first_is(XB, "case") == 1 {
        # 第二十四轮：case/esac——段0 = "值 in"（剥尾 in）→ 展开；模式段 = "PAT) body"
        let vp: i64 = SEGT[XC_SD * 128 - 128 + 0];
        let ci: i64 = 0;
        let cprev: i64 = 32;
        while 1 == 1 {
            let ch: i64 = load8(vp + ci);
            if (cprev == 32) && (ch == 105) && (load8(vp + ci + 1) == 110) && ((load8(vp + ci + 2) == 0) || (load8(vp + ci + 2) == 32)) {
                store8(vp + ci, 0);
                break;
            }
            if ch == 0 { break; }
            cprev = ch;
            ci = ci + 1;
        }
        CS_VP = expand_tok(vp);
        CS_K = 0;
        while load8(CS_VP + CS_K) != 0 { store8(&CS_V + CS_K, load8(CS_VP + CS_K)); CS_K = CS_K + 1; }
        while (CS_K > 0) && (load8(&CS_V + CS_K - 1) == 32) { CS_K = CS_K - 1; }
        store8(&CS_V + CS_K, 0);
        let hit: i64 = 0;
        let ck: i64 = 1;
        while (ck < ns) && (hit == 0) {
            let sp: i64 = SEGT[XC_SD * 128 - 128 + ck];
            if load8(sp) != 0 {
                CS_FW = seg_word(sp);
                CS_L = 0;
                while (load8(CS_FW + CS_L) != 0) && (load8(CS_FW + CS_L) != 32) { CS_L = CS_L + 1; }
                if (CS_L > 1) && (load8(CS_FW + CS_L - 1) == 41) {
                    store8(&CS_P + 0, 0);
                    let pj: i64 = 0;
                    while pj < CS_L - 1 { store8(&CS_P + pj, load8(CS_FW + pj)); pj = pj + 1; }
                    store8(&CS_P + pj, 0);
                    let m: i64 = 0;
                    if streq(&CS_P, "*") == 1 { m = 1; }
                    CS_TP = &CS_P; CS_TV = &CS_V; if streq(CS_TP, CS_TV) == 1 { m = 1; }
                    # r25: 多模式 "a|b|c)"——按 '|' 切分逐个比较
                    if m == 0 {
                        CS_MJ = 0;
                        CS_MP = 0;
                        while CS_MJ < CS_L - 1 {
                            if load8(&CS_P + CS_MJ) == 124 {
                                CS_MN = CS_MJ - CS_MP;
                                CS_MR = 0;
                                while CS_MR < CS_MN { store8(&CS_B + CS_MR, load8(&CS_P + CS_MP + CS_MR)); CS_MR = CS_MR + 1; }
                                store8(&CS_B + CS_MN, 0);
                                CS_TB = &CS_B; CS_TV = &CS_V; if streq(CS_TB, CS_TV) == 1 { m = 1; }
                                CS_MP = CS_MJ + 1;
                            }
                            if m == 1 { CS_MJ = CS_L; } else { CS_MJ = CS_MJ + 1; }
                        }
                        if m == 0 {
                            CS_MN = CS_L - 1 - CS_MP;
                            CS_MR = 0;
                            while CS_MR < CS_MN { store8(&CS_B + CS_MR, load8(&CS_P + CS_MP + CS_MR)); CS_MR = CS_MR + 1; }
                            store8(&CS_B + CS_MN, 0);
                            CS_TB = &CS_B; CS_TV = &CS_V; if streq(CS_TB, CS_TV) == 1 { m = 1; }
                        }
                    }
                    if m == 1 {
                        hit = 1;
                        ESACF = 0;
                        let bp: i64 = skipsp(CS_FW + CS_L);
                        if load8(bp) != 0 { dispatch_line(bp); }
                        let bk: i64 = ck + 1;
                        while bk < ns {
                            let bsp: i64 = SEGT[XC_SD * 128 - 128 + bk];
                            if bsp <= 0 { bk = bk + 1; continue; }   # r27: 野/空段防御
                            if load8(bsp) != 0 {
                                let bw: i64 = seg_word(bsp);
                                if (load8(bw) == 101) && (load8(bw + 1) == 115) && (load8(bw + 2) == 97) && (load8(bw + 3) == 99) && (load8(bw + 4) == 0) { ESACF = 1; break; }
                                # r27: 复合头段（嵌套 case/if/while/for/until）→ 嵌套感知整块 exec_body
                                if (word_is(bw, "case") == 1) || (word_is(bw, "if") == 1) || (word_is(bw, "while") == 1) || (word_is(bw, "for") == 1) || (word_is(bw, "until") == 1) {
                                    let cbel: i64 = cs_blk_end(bk, ns);
                                    if cbel > 0 {
                                        exec_body(bk - 1, cbel + 1);
                                        bk = cbel + 1;
                                        continue;
                                    }
                                }
                                let bl: i64 = 0;
                                while (load8(bw + bl) != 0) && (load8(bw + bl) != 32) { bl = bl + 1; }
                                if (bl > 1) && (load8(bw + bl - 1) == 41) { if hit == 0 { bk = ns; break; } bk = bk + 1; continue; }
                                dispatch_line(bsp);
                            }
                            bk = bk + 1;
                        }
                        # r27: bash 语义——esac 后同块剩余段照常 dispatch
                        if ESACF == 1 {
                            ESACF = 0;
                            bk = bk + 1;
                            while bk < ns {
                                ES_P = SEGT[XC_SD * 128 - 128 + bk];
                                if ES_P > 0 { dispatch_line(ES_P); }
                                bk = bk + 1;
                            }
                        }
                    }
                } else {
                    if (load8(CS_FW) == 101) && (load8(CS_FW + 1) == 115) && (load8(CS_FW + 2) == 97) && (load8(CS_FW + 3) == 99) && (load8(CS_FW + 4) == 0) { ck = ns; break; }
                }
            }
            ck = ck + 1;
        }
        LAST = 0;
        XC_SD = load64(&CMT + CSP * 8 - 8);
        CSP = CSP - 1;
        return LAST;
    }
    XC_SD = load64(&CMT + CSP * 8 - 8);
    CSP = CSP - 1;
    return 0;
}

fn fn_try_def(seg: i64) -> i64 {
    # 找 "()"（引号感知，单条件+标志）
    FN_DI = 0;
    FN_DQ = 0;
    FN_DP = 0 - 1;
    FN_RUN = 1;
    while FN_RUN == 1 {
        FN_ST = load8(seg + FN_DI);
        if FN_ST == 0 {
            FN_RUN = 0;
        } else {
            if FN_ST == 34 { if FN_DQ == 0 { FN_DQ = 1; } else { FN_DQ = 0; } }
            if FN_ST == 39 { if FN_DQ == 0 { FN_DQ = 2; } else { FN_DQ = 0; } }
            if FN_DQ == 0 {
                if FN_ST == 40 {
                    # 第十八轮：'(' 即定位（形参列表可非空：fn g(a, b)）
                    FN_DP = FN_DI;
                    FN_RUN = 0;
                }
            }
            FN_DI = FN_DI + 1;
        }
    }
    if FN_DP < 1 { return 0; }
    # 第十八轮：名字前含 ';'（fn 与其它语句混行 v=x; fn q() {...}）→
    # fn 体含 ';' 不能回落切段；拆出 fn 之前的段存 FN_PRE，定义后先行派发
    FN_PRE = 0;
    FN_MJ = 0;
    while FN_MJ < FN_DP {
        if load8(seg + FN_MJ) == 59 { FN_PRE = FN_MJ + 1; }
        FN_MJ = FN_MJ + 1;
    }
    # "(" 后跳空格与 "-> type" 返回标注，必须遇 '{'（第十六轮：Mo 风格 fn name() -> i64 {）
    FN_SW = FN_DP + 2;
    while load8(seg + FN_SW) == 32 { FN_SW = FN_SW + 1; }
    FN_RUN = 1;
    FN_DQ = 0;
    while FN_RUN == 1 {
        FN_ST = load8(seg + FN_SW);
        if FN_ST == 0 { FN_RUN = 0; }
        else {
            if FN_ST == 34 { if FN_DQ == 0 { FN_DQ = 1; } else { FN_DQ = 0; } }
            if FN_ST == 39 { if FN_DQ == 0 { FN_DQ = 2; } else { FN_DQ = 0; } }
            if FN_DQ == 0 {
                if FN_ST == 123 { FN_RUN = 0; }
                else {
                    if FN_ST == 32 { FN_SW = FN_SW + 1; }
                    else { FN_SW = FN_SW + 1; }
                }
            }
            else { FN_SW = FN_SW + 1; }
        }
    }
    if load8(seg + FN_SW) != 123 { return 0; }
    FN_BRP = FN_SW;
    # 名字 = [FN_SI2+1, FN_DP)
    FN_SI2 = FN_DP - 1;
    FN_RUN = 1;
    while FN_RUN == 1 {
        if FN_SI2 < 0 {
            FN_RUN = 0;
        } else {
            if isname(load8(seg + FN_SI2)) == 0 {
                FN_RUN = 0;
            } else {
                FN_SI2 = FN_SI2 - 1;
            }
        }
    }
    if FN_DP - FN_SI2 - 1 < 1 { return 0; }
    # 拷名字
    FN_MJ = 0;
    FN_SW = FN_SI2 + 1;
    while FN_SW < FN_DP {
        store8(&FN_NB + FN_MJ, load8(seg + FN_SW));
        FN_MJ = FN_MJ + 1;
        FN_SW = FN_SW + 1;
    }
    store8(&FN_NB + FN_MJ, 0);
    # 第十八轮：形参列表（FN_DP+1 到 ')'）→ FN_PS（供调用绑定）
    # 独立游标 FP_I——FN_SW 被 FN_PREP/TAILP 逻辑依赖，复用会截断整行
    FN_MJ = 0;
    FP_I = FN_DP + 1;
    while (load8(seg + FP_I) != 0) && (load8(seg + FP_I) != 41) {
        # 逗号转空格（形参分隔符）——sh_split 按空格分词
        if load8(seg + FP_I) == 44 {
            store8(&FN_PS + FN_MJ, 32);
        } else {
            store8(&FN_PS + FN_MJ, load8(seg + FP_I));
        }
        FN_MJ = FN_MJ + 1;
        FP_I = FP_I + 1;
    }
    store8(&FN_PS + FN_MJ, 0);
    # body 收集：从 '{'（FN_BRP）后到配对 '}'
    FN_SI2 = FN_BRP + 1;
    FN_DQ = 0;
    FN_CP = 1;
    FN_MJ = 0;
    FN_RUN = 1;
    while FN_RUN == 1 {
        FN_ST = load8(seg + FN_SI2);
        if FN_ST == 0 {
            FN_RUN = 0;
        } else {
            if FN_ST == 34 { if FN_DQ == 0 { FN_DQ = 1; } else { FN_DQ = 0; } }
            if FN_ST == 39 { if FN_DQ == 0 { FN_DQ = 2; } else { FN_DQ = 0; } }
            FN_SW = 0;
            if FN_DQ == 0 {
                if FN_ST == 123 { FN_CP = FN_CP + 1; }
                if FN_ST == 125 {
                    FN_CP = FN_CP - 1;
                    if FN_CP == 0 {
                        FN_SW = 1;
                        FN_RUN = 0;
                    }
                }
            }
            if FN_SW == 0 {
                if FN_MJ < 3000 {
                    store8(&FN_CS + FN_MJ, FN_ST);
                    FN_MJ = FN_MJ + 1;
                }
                FN_SI2 = FN_SI2 + 1;
            }
        }
    }
    # 尾空格剥离
    while (FN_MJ > 0) && (load8(&FN_CS + FN_MJ - 1) == 32) {
        FN_MJ = FN_MJ - 1;
    }
    store8(&FN_CS + FN_MJ, 0);
    # } 之后残余
    FN_TAILP = 0;
    if load8(seg + FN_SI2) == 125 {
        FN_SW = FN_SI2 + 1;
        while load8(seg + FN_SW) == 32 { FN_SW = FN_SW + 1; }
        if load8(seg + FN_SW) != 0 { FN_TAILP = seg + FN_SW; }
    }
    # 名字前残余
    FN_PREP = 0;
    FN_SW = 0;
    FN_RUN = 1;
    while FN_RUN == 1 {
        if FN_SW > FN_SI2 {
            FN_RUN = 0;
        } else {
            if load8(seg + FN_SW) == 32 {
                FN_SW = FN_SW + 1;
            } else {
                FN_RUN = 0;
            }
        }
    }
    FN_RUN = 1;
    if FN_SW > 0 {
        if FN_SW <= FN_SI2 {
            FN_RUN = 0;
        }
    }
    if FN_RUN == 0 {
        FN_PREP = seg + FN_SW;
        store8(seg + FN_SW, 0);
    }
    if FN_N >= 8 { return 1; }
    FN_NM[FN_N] = str_dup(&FN_NB);
    FN_BD[FN_N] = str_dup(&FN_CS);
    FN_PM[FN_N] = str_dup(&FN_PS);   # 第十八轮：形参名表
    FN_N = FN_N + 1;
    if FN_PRE > 0 { store8(seg + FN_PRE - 1, 0); }   # 截断 fn 前缀段
    return 1;
}

# && / || 连接（引号感知，短路语义）：在 ; 切段后、run_line 前做操作符级切分
var AO_P: [64] i64 = 0;
var AO_O: [64] i64 = 0;   # 0=&& 1=||
fn run_andor(seg: i64) -> i64 {
    let np: i64 = 0;
    let op: i64 = 0;
    let inq: i64 = 0;
    let p: i64 = seg;
    let i: i64 = 0;
    AO_P[0] = seg;
    while 1 == 1 {
        let c: i64 = load8(p + i);
        if c == 34 { if inq == 0 { inq = 1; } else { inq = 0; } }
        if c == 39 { if inq == 0 { inq = 2; } else { inq = 0; } }
        if (inq == 0) && (c == 38) && (load8(p + i + 1) == 38) {
            store8(p + i, 0);
            store8(p + i + 1, 0);
            np = np + 1;
            if np < 64 { AO_P[np] = p + i + 2; AO_O[np] = 0; }
            i = i + 1;
        } else {
            if (inq == 0) && (c == 124) && (load8(p + i + 1) == 124) {
                store8(p + i, 0);
                store8(p + i + 1, 0);
                np = np + 1;
                if np < 64 { AO_P[np] = p + i + 2; AO_O[np] = 1; }
                i = i + 1;
            }
        }
        if c == 0 { break; }
        i = i + 1;
    }
    # 执行：&& 需上一步成功；|| 需上一步失败；否则短路
    let k: i64 = 0;
    while k <= np {
        if k > 0 {
            if AO_O[k] == 0 {
                if LAST != 0 { k = k + 1; while k <= np { if AO_O[k] == 1 { break; } k = k + 1; } continue; }
            } else {
                if LAST == 0 { k = k + 1; while k <= np { if AO_O[k] == 1 { break; } k = k + 1; } continue; }
            }
        }
        if load8(AO_P[k]) != 0 { run_line(AO_P[k]); }
        k = k + 1;
    }
    return LAST;
}

fn run_line(seg: i64) -> i64 {
    let n: i64 = sh_split(seg, &TOKS);
    if n == 0 { return 0; }
    let i: i64 = 0;
    # 赋值：NAME=value（无外部命令时）
    let t0: i64 = TOKS[0];
    if t0 != 0 {
        let ei: i64 = 0;
        let has_eq: i64 = 0;
        while load8(t0 + ei) != 0 {
            if load8(t0 + ei) == 61 { has_eq = 1; break; }
            if isname(load8(t0 + ei)) == 0 { break; }
            ei = ei + 1;
        }
        if (has_eq == 1) && (ei > 0) {
            store8(&CBUF + 2048 + ei, 0);
            let q: i64 = 0;
            while q < ei { store8(&CBUF + 2048 + q, load8(t0 + q)); q = q + 1; }
            vset(&CBUF + 2048, expand_tok(t0 + ei + 1));
            if n == 1 { LAST = 0; return 0; }
            let m: i64 = 0;
            while m < n - 1 { store64(&TOKS + m * 8, load64(&TOKS + (m + 1) * 8)); m = m + 1; }
            n = n - 1;
        }
        else {
            # 第二十四轮：NAME = expr（等号独立 token）→ 算术求值
            if n >= 3 {
                RK_T2P = TOKS[1];
                let e1: i64 = load8(RK_T2P);
                if (e1 == 61) && (load8(RK_T2P + 1) == 0) && (isname(load8(t0)) == 1) {
                    store8(&CBUF + 2048 + ei, 0);
                    let q: i64 = 0;
                    while q < ei { store8(&CBUF + 2048 + q, load8(t0 + q)); q = q + 1; }
                    RK_RJ = 0;
                    RK_SEMI = 0 - 1;
                    RK_RI = 2;
                    while RK_RI < n {
                        RK_T2P2 = TOKS[RK_RI];
                        if load8(RK_T2P2) == 36 {
                            # r26: RHS token 含 $ 形态（$((..))/$var）先展开再拼
                            RK_EP = expand_tok(RK_T2P2);
                            RK_RK = 0;
                            while (load8(RK_EP + RK_RK) != 0) && (load8(RK_EP + RK_RK) != 59) {
                                store8(&AE_S + RK_RJ, load8(RK_EP + RK_RK));
                                RK_RJ = RK_RJ + 1;
                                RK_RK = RK_RK + 1;
                            }
                            if load8(RK_EP + RK_RK) == 59 { RK_SEMI = RK_RI; break; }
                        } else {
                        RK_RK = 0;
                        while load8(RK_T2P2 + RK_RK) != 0 {
                            if load8(RK_T2P2 + RK_RK) == 59 { RK_SEMI = RK_RI; break; }
                            store8(&AE_S + RK_RJ, load8(RK_T2P2 + RK_RK));
                            RK_RJ = RK_RJ + 1;
                            RK_RK = RK_RK + 1;
                        }
                        }
                        if RK_SEMI >= 0 { break; }
                        store8(&AE_S + RK_RJ, 32);
                        RK_RJ = RK_RJ + 1;
                        RK_RI = RK_RI + 1;
                    }
                    store8(&AE_S + RK_RJ, 0);
                    AE_P = 0;
                    RK_AV = ae_expr();
                    RK_NP = &CBUF + 2048;
                    RK_VP = &CBUF + 2100;
                    RK_RJ = num2s(RK_AV, RK_VP);
                    store8(RK_VP + RK_RJ, 0);
                    vset(RK_NP, RK_VP);
                    if RK_SEMI >= 0 {
                        # 分号 token 后还有命令：删掉已消费的 tokens[0..RK_SEMI]
                        RK_RI = RK_SEMI + 1;
                        while RK_RI < n {
                            store64(&TOKS + (RK_RI - RK_SEMI - 1) * 8, load64(&TOKS + RK_RI * 8));
                            RK_RI = RK_RI + 1;
                        }
                        n = n - RK_SEMI - 1;
                        if n == 0 { LAST = 0; return 0; }
                    } else { LAST = 0; return 0; }
                }
            }
        }
    }
    # 参数展开：$VAR ${VAR} $?
    # 管道右侧复合 = 子 shell：该段 token 不在本进程展开（父进程展开会把未定义变量展开成空）
    i = 0;
    let skipx: i64 = 0;
    while i < n {
        let tp: i64 = TOKS[i];
        if (tp != 0) && (load8(tp) == 124) {
            if i + 1 < n {
                if compound_kw(TOKS[i + 1]) == 1 { skipx = 1; }
            }
        }
        if skipx == 0 {
        if tp != 0 {
            let q: i64 = 0;
            let dollar: i64 = 0;
            while load8(tp + q) != 0 {
                if load8(tp + q) == 36 { dollar = 1; break; }
                q = q + 1;
            }
            if dollar == 1 {
                # 第十八轮：$1..$9 是函数形参位符，由函数调用分支（在展开后）处理——此处跳过
                if (load8(tp + 1) >= 49) && (load8(tp + 1) <= 57) && (load8(tp + 2) == 0) {
                    skipx = 1;
                } else {
                    store64(&TOKS + i * 8, expand_tok(tp));
                }
            }
        }
        }
        i = i + 1;
        }

    # 函数调用：TOKS[0] 匹配已定义函数 → 设置 $1..$9 并执行函数体
    if n >= 1 {
        FN_CI = 0;
        while FN_CI < FN_N {
            if streq(TOKS[0], load64(&FN_NM + FN_CI * 8)) == 1 {
                FN_CI2 = FN_CI;   # 第十八轮：CI 快照（匹配块内嵌套调用互毁 CI）
                FN_MJ = 0;
                while FN_MJ < 10 {
                    FN_SAVE[FN_MJ] = FNARGS[FN_MJ];
                    FNARGS[FN_MJ] = 0;
                    FN_MJ = FN_MJ + 1;
                }
                let fa_j: i64 = 1;   # 局部游标：expand_tok 会覆写全局 FN_MJ
                while (fa_j < n) && (fa_j < 10) {
                    # 第十八轮：实参先展开变量（$p 等）
                    FN_ER = expand_tok(TOKS[fa_j]);   # 先落全局（实参快照坑）
                    scopy(&FN_PN2, FN_ER, 255);
                    store8(&FN_PN2 + strlen(&FN_PN2), 0);
                    FNARGS[fa_j] = str_dup(&FN_PN2);
                    fa_j = fa_j + 1;
                }
                # 第十八轮：形参名绑定——FN_PM[CI] 形参名逐个 vset(实参)
                FN_PN = 0;
                if load64(&FN_PM + FN_CI2 * 8) != 0 {
                    FN_PN = sh_split(load64(&FN_PM + FN_CI2 * 8), &FN_PT);

                }
                let pb_j: i64 = 0;   # 局部游标
                while pb_j < FN_PN {
                    if (pb_j + 1) < n {
                        scopy(&FN_PN2, load64(&FN_PT + pb_j * 8), 63);
                        store8(&FN_PN2 + strlen(&FN_PN2), 0);
                        vset(&FN_PN2, TOKS[pb_j + 1]);   # TOKS 已在 $VAR 展开后
                    }
                    pb_j = pb_j + 1;
                }
                # 保存 LINE/LSEG：函数体 dispatch_line 会覆盖两者（外层段表指针指向 LSEG）
                FN_LK = 0;
                while FN_LK < 1024 {
                    FN_LB[FN_LK] = load8(&LINE + FN_LK);
                    FN_LK = FN_LK + 1;
                }
                FN_LK = 0;
                while FN_LK < 8192 {
                    FN_LB2[FN_LK] = load8(&LSEG + FN_LK);
                    FN_LK = FN_LK + 1;
                }
                            FN_IN = FN_IN + 1;   # 第十六轮：深度计数（嵌套函数各自持有执行态）
                dispatch_text(load64(&FN_BD + FN_CI2 * 8));
                FN_IN = FN_IN - 1;
                FN_LK = 0;
                while FN_LK < 1024 {
                    store8(&LINE + FN_LK, FN_LB[FN_LK]);
                    FN_LK = FN_LK + 1;
                }
                FN_LK = 0;
                while FN_LK < 8192 {
                    store8(&LSEG + FN_LK, FN_LB2[FN_LK]);
                    FN_LK = FN_LK + 1;
                }
                FN_MJ = 0;
                while FN_MJ < 10 {
                    FNARGS[FN_MJ] = FN_SAVE[FN_MJ];
                    FN_MJ = FN_MJ + 1;
                }
                return LAST;
            }
            FN_CI = FN_CI + 1;
        }
    }
        # 管道：支持任意级（两级走 pipe，多级走级间临时文件）
        let np: i64 = 0;
        let p: i64 = 0 - 1;
        i = 0;
        while i < n {
            if streq(TOKS[i], "|") == 1 {
                if np < 8 { PP[np] = i; }
                np = np + 1;
                p = i;
            }
            i = i + 1;
        }
        if p > 0 {
            if np == 1 {
                store64(&TOKS + p * 8, 0);
                # 右侧是复合语句（while/for/if）：左命令 stdout→管道，子进程 stdin←管道执行复合
                if compound_kw(TOKS[p + 1]) == 1 {
                    # 管道右侧复合 = 子 shell：fork 后 exec 新 mosh -c 执行复合文本
                    # （变量本就不回传主进程，POSIX 语义一致）
                    # 局部游标在深层调用中被破坏（printf 同族坑）→ 全局 PX_*
                    PX_C = p + 1;
                    PX_R = 0;
                    while PX_C < n {
                        PX_T = TOKS[PX_C];
                        PX_L = strlen(PX_T);
                        memcpy(&RB + PX_R, PX_T, PX_L);
                        PX_R = PX_R + PX_L;
                        store8(&RB + PX_R, 32);
                        PX_R = PX_R + 1;
                        PX_C = PX_C + 1;
                    }
                    if PX_R > 0 { store8(&RB + PX_R - 1, 0); } else { store8(&RB, 0); }
                    PF_FDS[0] = 0;
                    PF_FDS[1] = 0;
                    sh_pipe(&PF_FDS);
                    # 子 shell：exec 全新 mosh -c <RB>
                    PX_P = sh_fork();
                    if PX_P == 0 {
                        sh_close(PF_FDS[1]);
                        sh_dup2(PF_FDS[0], 0);
                        sh_close(PF_FDS[0]);
                        CSA[0] = str_dup(&AV0);
                        CSA[1] = str_dup("-c");
                        CSA[2] = str_dup(&RB);
                        CSA[3] = 0;
                        sh_execvp(&CSA);
                        sh_exit(127);
                    }
                    sh_close(PF_FDS[0]);
                    sh_run_fds(&TOKS, 0 - 1, PF_FDS[1]);
                    sh_close(PF_FDS[1]);
                    LAST = sh_wait(PX_P);
                    return 0;
                }
                let b: i64 = &TOKS;
                let a2: i64 = &TOKS + (p + 1) * 8;
                LAST = sh_pipe_exec(b, a2);
                print(SH_OUT);
                return 0;
            }
            # 多级管道：级间用 /tmp/.mp<pid>_<k> 临时文件接力
            let m: i64 = np + 1;
            let pid: i64 = syscall(39, 0, 0, 0, 0, 0, 0);
            let k2: i64 = 0;
            while k2 < m {
                let nb: [32] byte = 0;
                store8(&nb, 47); store8(&nb + 1, 116); store8(&nb + 2, 109); store8(&nb + 3, 112);
                store8(&nb + 4, 47); store8(&nb + 5, 46); store8(&nb + 6, 109); store8(&nb + 7, 112);   # /tmp/.mp
                num2s(pid, &nb + 8);
                let nl: i64 = strlen(&nb);
                store8(&nb + nl, 95); store8(&nb + nl + 1, 48 + k2); store8(&nb + nl + 2, 0);          # _k
                TFN[k2] = str_dup(&nb);
                k2 = k2 + 1;
            }
            k2 = 0;
            while k2 < m {
                let start: i64 = 0;
                if k2 > 0 { start = PP[k2 - 1] + 1; }
                let end: i64 = n;
                if k2 < m - 1 { end = PP[k2]; }
                store64(&TOKS + end * 8, 0);
                let infd: i64 = 0 - 1;
                let outfd: i64 = 0 - 1;
                if k2 > 0 { infd = syscall(2, TFN[k2 - 1], 0, 0, 0, 0, 0); }
                if k2 < m - 1 { outfd = syscall(2, TFN[k2], 577, 438, 0, 0, 0); }
                LAST = sh_run_fds(&TOKS + start * 8, infd, outfd);
                if infd >= 0 { syscall(3, infd, 0, 0, 0, 0, 0); }
                if outfd >= 0 { syscall(3, outfd, 0, 0, 0, 0, 0); }
                k2 = k2 + 1;
            }
            k2 = 0;
            while k2 < m - 1 { syscall(87, TFN[k2], 0, 0, 0, 0, 0); k2 = k2 + 1; }
            return 0;
        }

        # 紧贴重定向拆分：2>>path / 2>path / >>path / >path（bash 也接受）
        i = 0;
        while i < n {
            R6_TP = load64(&TOKS + i * 8);
            R6_C0 = load8(R6_TP);
            R6_C1 = load8(R6_TP + 1);
            R6_C2 = load8(R6_TP + 2);
            R6_C3 = load8(R6_TP + 3);
            R6_PP = 0 - 1;
            R6_CUT = 0;
            R6_FM = 0;
            if R6_C0 == 50 { if R6_C1 == 62 {
                if R6_C2 == 62 { if R6_C3 != 0 { R6_FM = 3; } }
                else { if (R6_C2 != 0) && (R6_C2 != 62) { R6_FM = 2; } }
            } }
            if R6_C0 == 62 { if R6_C1 == 62 { if (R6_C2 != 0) && (R6_C2 != 62) { R6_FM = 2; } }
            else { if (R6_C1 != 62) && (R6_C1 != 0) { R6_FM = 1; } } }
            if R6_FM == 3 { R6_PP = R6_TP + 3; R6_CUT = 3; }
            if R6_FM == 2 { R6_PP = R6_TP + 2; R6_CUT = 2; }
            if R6_FM == 1 { R6_PP = R6_TP + 1; R6_CUT = 1; }
            if R6_PP >= 0 {
                if n < 60 {
                    R6_J = 0;
                    while load8(R6_PP + R6_J) != 0 { store8(&R6_PB + R6_PN * 1024 + R6_J, load8(R6_PP + R6_J)); R6_J = R6_J + 1; }
                    store8(&R6_PB + R6_PN * 1024 + R6_J, 0);
                    store8(R6_TP + R6_CUT, 0);
                    R6_MM = n;
                    while R6_MM > i + 1 { store64(&TOKS + R6_MM * 8, load64(&TOKS + (R6_MM - 1) * 8)); R6_MM = R6_MM - 1; }
                    store64(&TOKS + (i + 1) * 8, &R6_PB + R6_PN * 1024);
                    R6_PN = 1 - R6_PN;
                    n = n + 1;
                }
            }
            i = i + 1;
        }
# 重定向：> >> 2> 2>>（可并用）
        let red: i64 = 0 - 1;
        let ered: i64 = 0 - 1;
        let app: i64 = 0;
        let eapp: i64 = 0;
        i = 0;
        while i < n {
            if streq(TOKS[i], ">") == 1 { red = i; app = 0; }
            if streq(TOKS[i], ">>") == 1 { red = i; app = 1; }
            if streq(TOKS[i], "2>") == 1 { ered = i; eapp = 0; }
            if streq(TOKS[i], "2>>") == 1 { ered = i; eapp = 1; }
            i = i + 1;
        }
        if red >= 0 {
            let path: i64 = TOKS[red + 1];
            store64(&TOKS + red * 8, 0);
            if ered >= 0 {
                # red 与 ered 都有：取两者中靠前的截断 argv（重定向符之后的 token 不属于命令）
                let first: i64 = red;
                if ered < first { first = ered; }
                let opath: i64 = TOKS[red + 1];
                let epath: i64 = TOKS[ered + 1];
                store64(&TOKS + first * 8, 0);
                LAST = sh_redirect2(&TOKS, opath, app, epath, eapp);
            } else {
                LAST = sh_redirect_out(&TOKS, path, app);
            }
            return 0;
        }
        if ered >= 0 {
            let epath: i64 = TOKS[ered + 1];
            store64(&TOKS + ered * 8, 0);
            LAST = sh_redirect2(&TOKS, 0, 0, epath, eapp);
            return 0;
        }

        if builtin(n) == 1 { return 0; }

        n = try_glob(n);
        LAST = sh_run(&TOKS);
    return 0;
}

# 单行分发：复合语句（if/for/while）优先；否则 ; 切段逐段执行
# 段内含 " | <复合关键词>"：管道右侧是复合语句
fn pipe_compound(s: i64) -> i64 {
    PC_I = 0;
    PC_Q = 0;
    while load8(s + PC_I) != 0 {
        PC_C = load8(s + PC_I);
        if PC_C == 34 { if PC_Q == 0 { PC_Q = 1; } else { PC_Q = 0; } }
        if PC_C == 39 { if PC_Q == 0 { PC_Q = 2; } else { PC_Q = 0; } }
        if (PC_Q == 0) && (PC_C == 124) {
            PC_J = PC_I + 1;
            while load8(s + PC_J) == 32 { PC_J = PC_J + 1; }
            if compound_kw(s + PC_J) == 1 { return 1; }
        }
        PC_I = PC_I + 1;
    }
    return 0;
}

# 段首词（跳过空格）指针；空段返回 0
fn seg_word(s: i64) -> i64 {
    SW_I = 0;
    while load8(s + SW_I) == 32 { SW_I = SW_I + 1; }
    if load8(s + SW_I) == 0 { return 0; }
    return s + SW_I;
}

fn dispatch_line(lp: i64) -> i64 {
    # 拷入 LINE（TOKS/exec_compound 等全局机制以 &LINE 为工作区）
    let k: i64 = 0;
    while load8(lp + k) != 0 {
        store8(&LINE + k, load8(lp + k));
        k = k + 1;
    }
    store8(&LINE + k, 0);
    # 函数定义检测（切段前整行判断：name() { body }，第九轮）
    if fn_try_def(&LINE) == 1 {
        LAST = 0;
        if FN_PRE > 0 { dispatch_line(&LINE); }   # 第十八轮：fn 之前的段（LINE 已截断）
        if FN_PREP > 0 { dispatch_line(FN_PREP); }
        if FN_TAILP > 0 { dispatch_line(FN_TAILP); }
        return LAST;
    }
    # ; 切段（引号感知）→ 复合段合并：管道右侧的 while/for/if 与其 do...done/fi 段
    # 属同一复合语句，不能被 ; 拆开执行（GNU 语义）
    # 第十六轮：切段工作在 LSEG 副本上——LINE 保持完整；函数调用（run_line 内
    # dispatch_text）覆盖 LINE 时不再毁掉外层段指针（嵌套函数调用根治）
    scopy(&LSEG, &LINE, strlen(&LINE));
    store8(&LSEG + strlen(&LINE), 0);   # scopy 不补 NUL——残留垃圾会污染切段
    let seg: i64 = &LSEG;
    let sg: [32] i64 = 0;   # 第十六轮：段表局部化——嵌套 dispatch_line（函数调用）互不覆盖 SEGS
    let si: i64 = 0;
    let inq: i64 = 0;
    let sn: i64 = 0;
    while 1 == 1 {
        let ch: i64 = load8(&LSEG + si);
        if ch == 34 { if inq == 0 { inq = 1; } else { inq = 0; } }
        if ch == 39 { if inq == 0 { inq = 2; } else { inq = 0; } }
        if (ch == 59) && (inq == 0) {
            store8(&LSEG + si, 0);
            # 第十七轮：空段不入表——seg_word("") 返回 0，吞并搜索 streq(0,..) 解引用崩溃
            if (sn < 32) && (load8(seg) != 0) { sg[sn] = str_dup(seg); sn = sn + 1; }
            seg = &LSEG + si + 1;
        }
        if ch == 0 {
            if (load8(seg) != 0) { if sn < 32 { sg[sn] = str_dup(seg); sn = sn + 1; } }
            break;
        }
        si = si + 1;
    }
    # 合并执行
    let gi: i64 = 0;
    while gi < sn {
        let w0: i64 = seg_word(sg[gi]);
        if compound_kw(w0) == 1 {
            # 复合头段：吞并后续段直到首词为 done/fi（含）
            let gj: i64 = gi + 1;
            let joined: i64 = 0;
            DG_DP = 1;
            DG_E = 0 - 1;
            CWH_J = 0;
            while (load8(w0 + CWH_J) != 0) && (CWH_J < 63) { store8(&CWH + CWH_J, load8(w0 + CWH_J)); CWH_J = CWH_J + 1; }
            store8(&CWH + CWH_J, 0);
            DG_K = sn - 1;
            while DG_K > gi {
                DG_W = seg_word(sg[DG_K]);
                if DG_W != 0 {
                # r25: 终止词按块头匹配（word_is 词边界感知；seg_word 返回整段指针不可 streq）
                if (word_is(&CWH, "case") == 1) && (word_is(DG_W, "esac") == 1) { DG_E = DG_K; DG_K = 0 - 1; break; }
                if (word_is(&CWH, "if") == 1) && (word_is(DG_W, "fi") == 1) { DG_E = DG_K; DG_K = 0 - 1; break; }
                if (word_is(&CWH, "case") != 1) && (word_is(&CWH, "if") != 1) && (word_is(DG_W, "done") == 1) { DG_E = DG_K; DG_K = 0 - 1; break; }
                }
                DG_K = DG_K - 1;
            }
            while gj <= DG_E {
                let w2: i64 = seg_word(sg[gj]);
                if w2 == 0 { gj = gj + 1; continue; }
                if (streq(w2, "for") == 1) || (streq(w2, "while") == 1) || (streq(w2, "if") == 1) || (streq(w2, "until") == 1) { DG_DP = DG_DP + 1; }
                # 用 DLJ 拼接：段间补 "; "
                if joined == 0 {
                    EC_T2P = sg[gi]; EC_LC = strlen(EC_T2P); scopy(&DLJ, EC_T2P, EC_LC); store8(&DLJ + EC_LC, 0); joined = 1;
                }
                store8(&DLJ + EC_LC, 59);          # strlen(&DLJ) 会因残留漂移——用已知基址
                store8(&DLJ + EC_LC + 1, 32);
                store8(&DLJ + EC_LC + 2, 0);
                EC_T2P = sg[gj];   # 数组读落全局（scat2 实参嵌套错位坑）
                scat2(&DLJ, EC_T2P);
                EC_LC = strlen(&DLJ);

                gj = gj + 1;
            }
            if joined == 1 {
                exec_compound(&DLJ);
            }
            if DG_E < 0 { gi = gi + 1; } else { gi = DG_E + 1; }   # r27: 找不到终止词不回环死循环
        } else {
            if load8(sg[gi]) != 0 {
                if pipe_compound(sg[gi]) == 1 {
                    # 管道右侧复合：吞并后续段直到 done/fi（含），整段交给 run_andor
                    let gj2: i64 = gi + 1;
                    EC_T2P = sg[gi];
                    EC_LC = strlen(EC_T2P);
                    scopy(&DLJ, EC_T2P, EC_LC);
                    store8(&DLJ + EC_LC, 0);
                    DG_DP = 1;
                    DG_E = 0 - 1;
                    DG_K = sn - 1;
                    while DG_K > gi {
                        DG_W = seg_word(sg[DG_K]);
                        if (streq(DG_W, "done") == 1) || (streq(DG_W, "fi") == 1) || (streq(DG_W, "esac") == 1) { DG_E = DG_K; DG_K = 0 - 1; break; }
                        DG_K = DG_K - 1;
                    }
                    while gj2 <= DG_E {
                        let w3: i64 = seg_word(sg[gj2]);
                        if (streq(w3, "for") == 1) || (streq(w3, "while") == 1) || (streq(w3, "if") == 1) || (streq(w3, "until") == 1) { DG_DP = DG_DP + 1; }
                        EC_T2P = strlen(&DLJ);
                        store8(&DLJ + EC_T2P, 59);
                        store8(&DLJ + EC_T2P + 1, 32);
                        EC_T2P2 = sg[gj2];
                        scat2(&DLJ, EC_T2P2);

                        gj2 = gj2 + 1;
                    }
                    run_andor(&DLJ);
                    if DG_E < 0 { gi = gi + 1; } else { gi = gj2; }   # r27: 同上保护
                } else {
                    run_andor(sg[gi]);
                    gi = gi + 1;
                }
            } else { gi = gi + 1; }
        }
    }
    return LAST;
}

# 脚本模式：逐行执行文件，退出码 = 最后一条命令状态
fn dispatch_text(text: i64) -> i64 {
    let tx: i64 = text;   # 参数跨嵌套调用可能失保——立即快照局部
    # 第十六轮：游标全局部化——函数嵌套调用递归进入本函数时互不毁
    let dn: i64 = strlen(text);
    let di: i64 = 0;
    let de: i64 = 0;
    let dk: i64 = 0;
    while di < dn {
        de = di;
        while de < dn {
            if load8(tx + de) == 10 { break; }
            de = de + 1;
        }
        if de > di {
            dk = 0;
            while dk < de - di {
                EC_LC = load8(tx + di + dk);   # 坑㉓：store8+load8 嵌套实参错位——先落全局标量
                store8(&LINE + dk, EC_LC);
                dk = dk + 1;
            }
            store8(&LINE + (de - di), 0);
            dispatch_line(&LINE);
        }
        di = de + 1;
        if (FN_IN > 0) && (FNR_ET == 1) { break; }
    }
    FNR_ET = 0;
    return LAST;
}

fn run_script(path: i64) -> i64 {
    RS_N = read_file(path, SBUF, 262144);
    if RS_N < 0 {
        print("mosh: cannot open ");
        print(path);
        print_nl();
        sh_exit(127);
        return 127;
    }
    RS_I = 0;
    # 第十七轮：多行块统一净计数——每行引号感知扫描：'{'/词(while,for,if,until) 开，
    # '}'/词(done,fi) 收；BLK_D 从 0 变正开始累积，归 0 整块 dispatch_text（压缩成单行复合形态）
    BLK_N = 0;
    BLK_D = 0;
    while RS_I < RS_N {
        RS_E = RS_I;
        while RS_E < RS_N {
            if load8(SBUF + RS_E) == 10 { break; }
            RS_E = RS_E + 1;
        }
        if RS_E > RS_I {
            RK_K = 0;
            while RK_K < RS_E - RS_I {
                store8(&LINE + RK_K, load8(SBUF + RS_I + RK_K));
                RK_K = RK_K + 1;
            }
            store8(&LINE + (RS_E - RS_I), 0);
            if BLK_D > 0 {
                # 拼接：尾是 do/then 则续空格，否则 "; "
                BK_T = BLK_N;
                BK_RUN = 1;
                while BK_RUN == 1 {
                    if BK_T > 0 {
                        if load8(&BLK + BK_T - 1) == 32 { BK_T = BK_T - 1; } else { BK_RUN = 0; }
                    } else { BK_RUN = 0; }
                }
                BK_ISDO = 0;
                if BK_T >= 2 {
                    if load8(&BLK + BK_T - 2) == 100 {
                        if load8(&BLK + BK_T - 1) == 111 { BK_ISDO = 1; }
                    }
                }
                if BK_ISDO == 0 {
                    if BK_T >= 4 {
                        if load8(&BLK + BK_T - 4) == 116 {
                            if load8(&BLK + BK_T - 3) == 104 {
                                if load8(&BLK + BK_T - 2) == 101 {
                                    if load8(&BLK + BK_T - 1) == 110 { BK_ISDO = 1; }
                                }
                            }
                        }
                    }
                }
                if BK_ISDO == 1 {
                    store8(&BLK + BLK_N, 32);
                    BLK_N = BLK_N + 1;
                } else {
                    store8(&BLK + BLK_N, 59);
                    store8(&BLK + BLK_N + 1, 32);
                    BLK_N = BLK_N + 2;
                }
            } else {
                # 潜在块头：首词 while/for/if/until/fn 才开始累积
                BK_ISDO = 0;
                if first_is(&LINE, "while") == 1 { BK_ISDO = 1; }
                if first_is(&LINE, "for") == 1 { BK_ISDO = 1; }
                if first_is(&LINE, "if") == 1 { BK_ISDO = 1; }
                if first_is(&LINE, "until") == 1 { BK_ISDO = 1; }
                if first_is(&LINE, "case") == 1 { BK_ISDO = 1; }
                if first_is(&LINE, "fn") == 1 { BK_ISDO = 1; }
                if BK_ISDO == 0 { dispatch_line(&LINE); }
            }
            # 拼接当前行（BLK_D>0 或刚判为块头）
            if (BLK_D > 0) || (BK_ISDO == 1) {
                BK_K = 0;
                while BK_K < RS_E - RS_I {
                    store8(&BLK + BLK_N, load8(&LINE + BK_K));
                    BLK_N = BLK_N + 1;
                    BK_K = BK_K + 1;
                }
                # 行间分隔（下轮拼接时使用；此处记录行尾）
                # 引号感知净计数：'{'++ '}'-- 词(while,for,if,until)++ 词(done,fi)--
                BK_J = 0;
                BK_Q = 0;
                while BK_J < RS_E - RS_I {
                    BK_C = load8(&LINE + BK_J);
                    if BK_C == 34 { if BK_Q == 0 { BK_Q = 1; } else { BK_Q = 0; } }
                    if BK_C == 39 { if BK_Q == 0 { BK_Q = 2; } else { BK_Q = 0; } }
                    if BK_Q == 0 {
                        # r27: 词首前边界——前字符须为分隔符且非 '-'（"inner-done" 不误扣 done）
                        BK_PB = 32;
                        if BK_J > 0 { BK_PB = load8(&LINE + BK_J - 1); }
                        BK_OK = 0;
                        if (BK_PB == 32) || (BK_PB == 59) || (BK_PB == 123) || (BK_PB == 125) || (BK_PB == 41) || (BK_PB == 10) || (BK_PB == 38) { BK_OK = 1; }
                        if (BK_C == 123) { BLK_D = BLK_D + 1; }
                        if (BK_C == 125) { BLK_D = BLK_D - 1; }
                        if (BK_OK == 1) && (BK_C == 119) && (first_is(&LINE + BK_J, "while") == 1) { BLK_D = BLK_D + 1; }
                        if (BK_OK == 1) && (BK_C == 102) {
                            if first_is(&LINE + BK_J, "for") == 1 {
                                BLK_D = BLK_D + 1;
                            }
                        }
                        if (BK_OK == 1) && (BK_C == 105) && (first_is(&LINE + BK_J, "if") == 1) { BLK_D = BLK_D + 1; }
                        if (BK_OK == 1) && (BK_C == 117) && (first_is(&LINE + BK_J, "until") == 1) { BLK_D = BLK_D + 1; }
                        if (BK_OK == 1) && (BK_C == 99) && (first_is(&LINE + BK_J, "case") == 1) { BLK_D = BLK_D + 1; }
                        if (BK_OK == 1) && (BK_C == 101) && (first_is(&LINE + BK_J, "esac") == 1) { BLK_D = BLK_D - 1; }
                        if (BK_OK == 1) && (BK_C == 100) {
                            if first_is(&LINE + BK_J, "done") == 1 {
                                BLK_D = BLK_D - 1;
                            }
                        }
                        if (BK_C == 102) && (first_is(&LINE + BK_J, "fi") == 1) { BLK_D = BLK_D - 1; }
                    }
                    BK_J = BK_J + 1;
                }
                store8(&BLK + BLK_N, 0);
                if BLK_D == 0 {
                    dispatch_text(&BLK);
                    BLK_N = 0;
                }
                if BLK_N > 130000 { BLK_N = 0; BLK_D = 0; }
            }
        }
        RS_I = RS_E + 1;
    }
    return LAST;
}
fn main() -> i64 {
    # 必须先 heap_init()：str_dup / dir_list 走的都是 mem.mo 的 bump 分配器，
    # 而 hp 初值是 0 —— 不初始化就 alloc 会返回地址 0，一写就段错误。
    # 这类"忘了初始化"的错误在墨语言里没有运行时提示，只能靠记住。
    heap_init();
    strcpy(&AV0, argv(0));
    SH_OUT = &OUT;
    sh_setenv("PATH=/usr/local/bin:/usr/bin:/bin");
    sh_setenv("HOME=/root");
    sh_setenv("SHELL=mosh");

    # 脚本模式：mosh script.sh —— 逐行执行，退出码 = 最后一条命令状态
    if argc() > 1 {
        if streq(argv(1), "-c") == 1 {
            if argc() > 2 { dispatch_text(argv(2)); }
            sh_exit(LAST);
        }
        run_script(argv(1));
        sh_exit(LAST);
    }

    # 交互检测：stdin 是 tty（ioctl TCGETS=0x5401 成功）才打横幅/提示符
    let tt: [64] byte = 0;
    let tio: i64 = syscall(16, 0, 5401, &tt, 0, 0, 0);
    if tio == 0 { INTER = 1; }
    if INTER == 1 { print("mosh -- Mo shell. 'help' for commands, 'exit' to quit.\n"); }

    while 1 {
        if INTER == 1 { print("mo$ "); }
        # 读一行
        let i: i64 = 0;
        while 1 {
            let one: [1] byte = 0;
            let r: i64 = syscall(0, 0, &one, 1, 0, 0, 0);
            if r <= 0 {
                if INTER == 1 { print("\n"); }
                sh_exit(LAST);
            }
            let c: i64 = load8(&one);
            if c == 10 { break; }
            if i < 1020 {
                store8(&LINE + i, c);
                i = i + 1;
            }
        }
        store8(&LINE + i, 0);
        dispatch_line(&LINE);
    }
    return 0;
}

# ---- 第二十轮新全局（放文件尾，避免移位既有 BSS 布局暴露越界写）----
