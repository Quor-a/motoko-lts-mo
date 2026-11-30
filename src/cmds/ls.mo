# motoko LTS coreutil: ls — 支持 -l 长格式 / -a 隐藏项 / -d 目录本身 / 多参数
# emitn/emitc 堆 scratch（栈数组有 codegen 坑，一律不用）
let HSCR: i64 = 0;
fn load16(p: i64) -> i64 {
    return load8(p) + load8(p + 1) * 256;
}
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
fn EER(s: i64) -> i64 { syscall(1, 2, s, strlen(s)); return 0; }
fn EEC(c: i64) -> i64 { store8(HSCR + 24, c); store8(HSCR + 25, 0); syscall(1, 2, HSCR + 24, 1); return 0; }
fn emitn(n: i64) -> i64 {
    # 有符号十进制（堆 scratch）
    let b: i64 = HSCR;
    let i: i64 = 23;
    let neg: i64 = 0;
    if n < 0 { neg = 1; n = 0 - n; }
    if n == 0 { i = i - 1; store8(b + i, 48); }
    while n > 0 {
        i = i - 1;
        store8(b + i, 48 + n - (n / 10) * 10);
        n = n / 10;
    }
    if neg == 1 { i = i - 1; store8(b + i, 45); }
    syscall(1, 1, b + i, 23 - i, 0, 0, 0);
    return 0;
}
fn emitc(c: i64) -> i64 { store8(HSCR + 24, c); store8(HSCR + 25, 0); syscall(1, 1, HSCR + 24, 1, 0, 0, 0); return 0; }
fn streq(a: i64, b: i64) -> i64 {
    let i: i64 = 0;
    while i < 100000 {
        let ca: i64 = load8(a + i);
        let cb: i64 = load8(b + i);
        if ca != cb { return 0; }
        if ca == 0 { return 1; }
        i = i + 1;
    }
    return 0;
}
# 目录判定：O_DIRECTORY open 探测（跨架构安全，不读 st_mode 位段）
fn isdir(p: i64) -> i64 {
    let fd: i64 = syscall(2, p, 65536, 0, 0, 0, 0);
    if fd >= 0 { syscall(3, fd, 0, 0, 0, 0, 0); return 1; }
    return 0;
}
# stat 布局（消歧见 stat.mo）：x86-64 mode@24 uid@28 gid@32 / aarch64 mode@16 uid@24 gid@28；size@48；mtime@88（@72=atime 秒、@80=atime 纳秒）
fn fmtchar(mode: i64, isdirv: i64) -> i64 {
    let m: i64 = mode / 4096;
    if m == 4 { return 100; }         # d
    if m == 8 { return 45; }          # -
    if m == 10 { return 108; }        # l
    if m == 6 { return 98; }          # b
    if m == 2 { return 99; }          # c
    if m == 1 { return 112; }         # p
    if m == 12 { return 115; }        # s
    if isdirv == 1 { return 100; }
    return 45;
}
fn rwx(mode: i64, off: i64) -> i64 {
    # 输出 rwx 字符串 9 字符（mode/4096 消歧后的低 9 位）
    let bits: [10] byte;
    bits[0] = 'r'; bits[1] = 'w'; bits[2] = 'x';
    bits[3] = 'r'; bits[4] = 'w'; bits[5] = 'x';
    bits[6] = 'r'; bits[7] = 'w'; bits[8] = 'x';
    let b: [10] byte;
    let i: i64 = 0;
    while i < 9 {
        let sh: i64 = 8 - i;
        let bit: i64 = (mode >> sh) - ((mode >> sh) / 2) * 2;
        if bit == 1 { b[i] = bits[i]; } else { b[i] = '-'; }
        i = i + 1;
    }
    b[9] = 0;
    emit(&b);
    return 0;
}
fn monthname(m: i64) -> i64 {
    if m == 0 { emit("Jan"); return 0; }
    if m == 1 { emit("Feb"); return 0; }
    if m == 2 { emit("Mar"); return 0; }
    if m == 3 { emit("Apr"); return 0; }
    if m == 4 { emit("May"); return 0; }
    if m == 5 { emit("Jun"); return 0; }
    if m == 6 { emit("Jul"); return 0; }
    if m == 7 { emit("Aug"); return 0; }
    if m == 8 { emit("Sep"); return 0; }
    if m == 9 { emit("Oct"); return 0; }
    if m == 10 { emit("Nov"); return 0; }
    emit("Dec");
    return 0;
}
fn emitmtime(epoch: i64) -> i64 {
    # GNU 规则：mtime 在 now-6mo..now 之间（+未来1h）→ "Mon DD HH:MM"；否则 "Mon DD  YYYY"
    let tv: [16] byte;
    syscall(96, tv, 0, 0, 0, 0, 0);
    let now: i64 = load64(tv);
    let delta: i64 = now - epoch;
    let recent: i64 = 0;
    if delta >= 0 {
        if delta < 15778476 { recent = 1; }   # 6 个月 ≈ 182.6 天
    } else {
        if delta > 3600 { recent = 1; }
    }
    let days: i64 = epoch / 86400;
    let rem: i64 = epoch - days * 86400;
    if rem < 0 { rem = rem + 86400; days = days - 1; }
    let hh: i64 = rem / 3600;
    let mm: i64 = (rem - hh * 3600) / 60;
    # days 自 1970-01-01
    let z: i64 = days + 719468;
    let era: i64 = z / 146097;
    let doe: i64 = z - era * 146097;
    let yoe: i64 = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y: i64 = yoe + era * 400;
    let doy: i64 = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp: i64 = (5 * doy + 2) / 153;
    let d: i64 = doy - (153 * mp + 2) / 5 + 1;
    let mth: i64 = mp + 3;
    if mp >= 10 { mth = mp - 9; }
    if mth <= 2 { y = y + 1; }   # 1/2 月属上一年（civil_from_days 惯例）
    # GNU 顺序: "Nov 30 13:55"
    monthname(mth - 1); emit(" ");
    if d < 10 { emitc(32); }
    emitn(d); emit(" ");
    if recent == 1 {
        if hh < 10 { emit("0"); }
        emitn(hh); emit(":");
        if mm < 10 { emit("0"); }
        emitn(mm);
    } else {
        emit(" ");
        emitn(y);
    }
    return 0;
}
# 全局选项
# 堆区（brk）：栈上大数组与局部帧有 codegen 冲突，一律用堆
var HQUEUE: i64 = 0;
var HBUMP: i64 = 0;
var FIRST: i64 = 1;   # 是否还没有输出过任何内容（GNU 节间空行规则）
var MAXW: i64 = 0;     # ls -l size 列最大宽度
var TOTB: i64 = 0;     # total 块数
let HEAP0: i64 = 0;
let HBUF: i64 = 0;
let HSB: i64 = 0;
let HFULL: i64 = 0;
let HLNK: i64 = 0;
fn heapinit() -> i64 {
    let cur: i64 = syscall(12, 0, 0, 0, 0, 0, 0);
    syscall(12, cur + 16777216, 0, 0, 0, 0, 0);
    HEAP0 = cur;
    HBUF = cur;
    HSB = cur + 32768;
    HFULL = cur + 33792;
    HBUMP = cur + 65536;
    HLNK = cur + 36864;   # readlink 缓冲
    HSCR = cur + 37888;   # emitn 24B @0 / emitc 2B @24    # bump 分配区（16MB），每层 lsdir 用独立区域
    return 0;
}
let opt_l: i64 = 0;
let opt_a: i64 = 0;
let opt_d: i64 = 0;
let opt_R: i64 = 0;
let opt_1: i64 = 0;
fn nameprint(np: i64, nname: i64, slash: i64) -> i64 {
    # 名字含 typechar 后缀（/ for dir）
    syscall(1, 1, np, nname, 0, 0, 0);
    if slash == 1 { emitc(47); }
    return 0;
}
fn strcmp(a: i64, b: i64) -> i64 {
    let i: i64 = 0;
    while 1 == 1 {
        let x: i64 = load8(a + i);
        let y: i64 = load8(b + i);
        if x != y {
            if x < 0 { x = x + 256; }
            if y < 0 { y = y + 256; }
            if x < y { return -1; }
            return 1;
        }
        if x == 0 { return 0; }
        i = i + 1;
    }
    return 0;
}
fn lsdir(path: i64, header: i64) -> i64 {
    let rc: i64 = 0;
    # 本层独立区域（堆 bump）：Q 4KB 队列 / ARR 1024 个指针 / DTA 1024 字节 d_type / NBASE 名字区
    let Q: i64 = HBUMP;
    let qlen: i64 = 0;   # 队列显式长度（条目 NUL 分隔；strlen 只能看到第一条，不能用）
    let ARR: i64 = Q + 4096;
    let DTA: i64 = ARR + 8192;
    let NBASE: i64 = DTA + 1024;
    HBUMP = NBASE + 65536;
    store8(Q, 0);
    let nent: i64 = 0;
    let no: i64 = 0;
    let fd: i64 = syscall(2, path, 0, 0, 0, 0, 0);
    if fd < 0 {
        EER("ls: cannot access '"); EER(path); EER("': No such file or directory\n");
        HBUMP = Q;
        return 2;
    }
    if header == 1 { emit(path); emit(":\n"); }
    let buf: i64 = HBUF;
    while 1 == 1 {
        let n: i64 = syscall(217, fd, buf, 32768, 0, 0, 0);
        if n <= 0 { break; }
        let off: i64 = 0;
        while off < n {
            let dlen: i64 = load16(buf + off + 16);
            # getdents64 无 name_len 字段：@18 是 d_type；d_name 以 NUL 结尾 → strlen
            let nname: i64 = strlen(buf + off + 19);
            let np: i64 = buf + off + 19;
            # 收集本层全部条目（跳过前排序）
            if nent < 1024 {
                let dst: i64 = NBASE + no;
                let k: i64 = 0;
                while k < nname { store8(dst + k, load8(np + k)); k = k + 1; }
                store8(dst + k, 0);
                store64(ARR + nent * 8, dst);
                store8(DTA + nent, d_type_at(buf, off));
                nent = nent + 1;
                no = no + nname + 1;
            }
            off = off + dlen;
        }
    }
    syscall(3, fd, 0, 0, 0, 0, 0);
    # 按名字冒泡排序（GNU 字母序）
    let si: i64 = 0;
    while si < nent {
        let sj: i64 = si + 1;
        while sj < nent {
            if strcmp(load64(ARR + sj * 8), load64(ARR + si * 8)) < 0 {
                let t: i64 = load64(ARR + si * 8);
                store64(ARR + si * 8, load64(ARR + sj * 8));
                store64(ARR + sj * 8, t);
                let t2: i64 = load8(DTA + si);
                store8(DTA + si, load8(DTA + sj));
                store8(DTA + sj, t2);
            }
            sj = sj + 1;
        }
        si = si + 1;
    }
    # 打印 + 收集子目录
    let full: i64 = HFULL;
    let sb: i64 = HSB;
    # ls -l 预扫：total（1K 块，逐文件向上取整）+ size 列最大宽度
    if opt_l == 1 {
        TOTB = 0; MAXW = 0;
        let pi: i64 = 0;
        while pi < nent {
            let pnp: i64 = load64(ARR + pi * 8);
            let ph: i64 = 0;
            if load8(pnp) == 46 { ph = 1; }
            if opt_a == 1 || ph == 0 {
                let plen2: i64 = strlen(path);
                let j3: i64 = 0;
                while j3 < plen2 { store8(full + j3, load8(path + j3)); j3 = j3 + 1; }
                if plen2 > 0 { if load8(path + plen2 - 1) != 47 { store8(full + j3, 47); j3 = j3 + 1; } }
                let k3: i64 = 0;
                let nname3: i64 = strlen(pnp);
                while k3 < nname3 { store8(full + j3 + k3, load8(pnp + k3)); k3 = k3 + 1; }
                store8(full + j3 + k3, 0);
                if syscall(6, full, sb) == 0 {
                    TOTB = TOTB + (load64(sb + 64) + 1) / 2;
                    let sz: i64 = load64(sb + 48);
                    let dg: i64 = 1;
                    while sz >= 10 { sz = sz / 10; dg = dg + 1; }
                    if dg > MAXW { MAXW = dg; }
                }
            }
            pi = pi + 1;
        }
        emit("total "); emitn(TOTB); emitc(10);
    }
    let ei: i64 = 0;
    while ei < nent {
        let np: i64 = load64(ARR + ei * 8);
        let nname: i64 = strlen(np);
        let hidden: i64 = 0;
        if load8(np) == 46 { hidden = 1; }
        # -R：收集子目录（跳过隐藏目录）到本层队列（已排序，GNU 顺序）
        if opt_R == 1 {
            if load8(np) != 46 {
                if load8(DTA + ei) == 4 {
                    let ql: i64 = qlen;
                    let pl: i64 = strlen(path);
                    let j2: i64 = 0;
                    while j2 < pl { store8(Q + ql + j2, load8(path + j2)); j2 = j2 + 1; }
                    store8(Q + ql + j2, 47); j2 = j2 + 1;
                    let k2: i64 = 0;
                    while k2 < nname { store8(Q + ql + j2 + k2, load8(np + k2)); k2 = k2 + 1; }
                    store8(Q + ql + j2 + k2, 0);
                    qlen = ql + j2 + k2 + 1;
                }
            }
        }
        if opt_a == 1 || hidden == 0 {
            if opt_l == 1 {
                # 拼 path/name（堆缓冲）
                let plen: i64 = strlen(path);
                let j: i64 = 0;
                while j < plen { store8(full + j, load8(path + j)); j = j + 1; }
                if plen > 0 { if load8(path + plen - 1) != 47 { store8(full + j, 47); j = j + 1; } }
                let k: i64 = 0;
                while k < nname { store8(full + j + k, load8(np + k)); k = k + 1; }
                store8(full + j + k, 0);
                # lstat
                let r: i64 = syscall(6, full, sb);
                if r < 0 {
                    EER("ls: cannot stat "); EER(full); EEC(10);
                    rc = 1;
                } else {
                    let m24: i64 = load64(sb + 24) - (load64(sb + 24) / 65536) * 65536;
                    let m16: i64 = load64(sb + 16) - (load64(sb + 16) / 65536) * 65536;
                    let mode: i64 = m24;
                    let f24: i64 = m24 / 4096;
                    let f16: i64 = m16 / 4096;
                    let ok24: i64 = 0;
                    if f24 == 4 { ok24 = 1; }
                    if f24 == 8 { ok24 = 1; }
                    if f24 == 10 { ok24 = 1; }
                    let ok16: i64 = 0;
                    if f16 == 4 { ok16 = 1; }
                    if f16 == 8 { ok16 = 1; }
                    if f16 == 10 { ok16 = 1; }
                    if ok24 == 0 && ok16 == 1 { mode = m16; }
                    let uid: i64 = load64(sb + 28);
                    let gid: i64 = load64(sb + 32);
                    let nlk: i64 = load64(sb + 16);
                    if ok24 == 0 && ok16 == 1 {
                        uid = load64(sb + 24); gid = load64(sb + 28);
                        # aarch64: nlink u32@20（@16 是 mode u32）
                        nlk = load64(sb + 20) - (load64(sb + 20) / 65536) * 65536;
                    }
                    let mtime: i64 = load64(sb + 88);
                    emitc(fmtchar(mode, 0)); rwx(mode, 0); emit(" ");
                    emitn(nlk); emit(" ");
                    emitn(uid); emit(" "); emitn(gid); emit(" ");
                    let szv: i64 = load64(sb + 48);
                    let dg2: i64 = 1;
                    let sz2: i64 = szv;
                    while sz2 >= 10 { sz2 = sz2 / 10; dg2 = dg2 + 1; }
                    let pad: i64 = MAXW - dg2;
                    while pad > 0 { emitc(32); pad = pad - 1; }
                    emitn(szv); emit(" ");
                    emitmtime(mtime); emit(" ");
                    syscall(1, 1, np, nname, 0, 0, 0);
                    # symlink：显示 -> 目标
                    let issym: i64 = 0;
                    if f24 == 10 { issym = 1; }
                    if ok24 == 0 && f16 == 10 { issym = 1; }
                    if issym == 1 {
                        let rl: i64 = syscall(63, full, HLNK, 255, 0, 0, 0);
                        if rl > 0 { emit(" -> "); syscall(1, 1, HLNK, rl, 0, 0, 0); }
                    }
                    emitc(10);
                }
            } else {
                nameprint(np, nname, 0);
                emitc(10);
            }
        }
        ei = ei + 1;
    }
    # -R 递归：空行 + 每个子目录递归（GNU 顺序：子目录在当前目录内容后）
    if opt_R == 1 {
        let qi: i64 = 0;
        while qi < qlen {
            let qe: i64 = qi;
            while load8(Q + qe) != 0 { qe = qe + 1; }
            if FIRST == 1 { FIRST = 0; } else { emitc(10); }
            emit(Q + qi); emit(":\n");
            let lr: i64 = lsdir(Q + qi, 0);
            if lr == 2 { rc = 2; }
            qi = qe + 1;
        }
        store8(Q, 0);
    }
    HBUMP = Q;   # 释放本层区域
    return rc;
}

fn d_type_at(buf: i64, off: i64) -> i64 {
    let t: i64 = load8(buf + off + 18);
    if t < 0 { t = t + 256; }
    return t;
}
fn lspath(path: i64, header: i64) -> i64 {
    let sb: i64 = HSB;
    # -d：只列目录本身；目录且非 -d/-l：列内容
    if opt_d == 1 {
        if opt_l == 1 {
            let r: i64 = syscall(6, path, sb);
            if r < 0 { EER("ls: cannot access '"); EER(path); EER("': No such file or directory\n"); return 1; }
            let m24: i64 = load64(sb + 24) - (load64(sb + 24) / 65536) * 65536;
            let m16: i64 = load64(sb + 16) - (load64(sb + 16) / 65536) * 65536;
            let mode: i64 = m24;
            let f24: i64 = m24 / 4096;
            let f16: i64 = m16 / 4096;
            let ok24: i64 = 0;
            if f24 == 4 { ok24 = 1; }
            if f24 == 8 { ok24 = 1; }
            if f24 == 10 { ok24 = 1; }
            let ok16: i64 = 0;
            if f16 == 4 { ok16 = 1; }
            if f16 == 8 { ok16 = 1; }
            if f16 == 10 { ok16 = 1; }
            if ok24 == 0 && ok16 == 1 { mode = m16; }
            emitc(fmtchar(mode, 0)); rwx(mode, 0); emit(" ");
            emitn(load64(sb + 16)); emit(" ");
            emitn(load64(sb + 28)); emit(" "); emitn(load64(sb + 32)); emit(" ");
            emitn(load64(sb + 48)); emit(" ");
            emitmtime(load64(sb + 88)); emit(" ");
            emit(path);
            emitc(10);
            return 0;
        }
        emit(path); emitc(10);
        return 0;
    }
    let d: i64 = isdir(path);
    if d == 1 { return lsdir(path, header); }
    # 普通文件：先确认存在（GNU 对不存在文件报错）
    let probe: i64 = syscall(6, path, HSB);
    if probe < 0 {
        EER("ls: cannot access '"); EER(path); EER("': No such file or directory\n");
        return 2;
    }
    if opt_l == 1 {
        let r: i64 = syscall(6, path, sb);
        if r < 0 { EER("ls: cannot access "); EER(path); EEC(10); return 1; }
        let m24: i64 = load64(sb + 24) - (load64(sb + 24) / 65536) * 65536;
        let m16: i64 = load64(sb + 16) - (load64(sb + 16) / 65536) * 65536;
        let mode: i64 = m24;
        let f24: i64 = m24 / 4096;
        let f16: i64 = m16 / 4096;
        let ok24: i64 = 0;
        if f24 == 4 { ok24 = 1; }
        if f24 == 8 { ok24 = 1; }
        if f24 == 10 { ok24 = 1; }
        let ok16: i64 = 0;
        if f16 == 4 { ok16 = 1; }
        if f16 == 8 { ok16 = 1; }
        if f16 == 10 { ok16 = 1; }
        if ok24 == 0 && ok16 == 1 { mode = m16; }
        emitc(fmtchar(mode, 0)); rwx(mode, 0); emit(" ");
        emitn(load64(sb + 16)); emit(" ");
        emitn(load64(sb + 28)); emit(" "); emitn(load64(sb + 32)); emit(" ");
        emitn(load64(sb + 48)); emit(" ");
        emitmtime(load64(sb + 88)); emit(" ");
        emit(path); emitc(10);
        return 0;
    }
    emit(path); emitc(10);
    return 0;
}
fn main() -> i64 {
    heapinit();
    FIRST = 1;
    let i: i64 = 1;
    let npath: i64 = 0;
    let firstpath: i64 = 0;
    let rc: i64 = 0;
    # 先扫选项
    while i < argc() {
        let a: i64 = argv(i);
        if strlen(a) > 1 {
            if load8(a) == 45 {
                let j: i64 = 1;
                let bad: i64 = 0;
                while j < strlen(a) {
                    let c: i64 = load8(a + j);
                    if c == 108 { opt_l = 1; }
                    else {
                        if c == 97 { opt_a = 1; }
                        else {
                            if c == 100 { opt_d = 1; }
                            else {
                                if c == 49 { opt_1 = 1; }
                                else {
                                    if c == 82 { opt_R = 1; }
                                    else { bad = 1; }
                                }
                            }
                        }
                    }
                    j = j + 1;
                }
                if bad == 1 { EER("ls: invalid option\n"); return 2; }
                i = i + 1;
                continue;
            }
        }
        break;
    }
    if i >= argc() {
        if opt_d == 1 { return lspath(".", 0); }
        return lsdir(".", 0);
    }
    # 目录计数（>1 时带 header）
    let nd: i64 = 0;
    let k: i64 = i;
    while k < argc() {
        let a: i64 = argv(k);
        if opt_d == 1 || isdir(a) == 1 { nd = nd + 1; }
        k = k + 1;
    }
    # 先列文件（GNU 顺序），再列目录
    while i < argc() {
        let a: i64 = argv(i);
        if opt_d == 1 { i = i + 1; continue; }
        if isdir(a) == 1 { i = i + 1; continue; }
        if nd > 1 { emit(a); emit(":\n"); }
        let lr: i64 = lspath(a, 0);
        if lr == 2 { rc = 2; } else { if lr != 0 { rc = 1; } }
        i = i + 1;
    }
    i = 1;
    # 重扫：跳过选项
    while i < argc() {
        let a: i64 = argv(i);
        if strlen(a) > 1 {
            if load8(a) == 45 { i = i + 1; continue; }
        }
        break;
    }
    while i < argc() {
        let a: i64 = argv(i);
        if opt_d == 0 && isdir(a) == 0 { i = i + 1; continue; }
        if FIRST == 1 { FIRST = 0; } else { emitc(10); }
        let hdr: i64 = 0;
        if nd > 1 { hdr = 1; }
        if opt_R == 1 { hdr = 1; }
        let lr2: i64 = lspath(a, hdr);
        if lr2 == 2 { rc = 2; } else { if lr2 != 0 { rc = 1; } }
        i = i + 1;
    }
    return rc;
}
