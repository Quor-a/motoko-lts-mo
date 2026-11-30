# motoko LTS coreutil: ls — 支持 -l 长格式 / -a 隐藏项 / -d 目录本身 / 多参数
fn load16(p: i64) -> i64 {
    return load8(p) + load8(p + 1) * 256;
}
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
fn emitn(n: i64) -> i64 {
    # 有符号十进制
    let b: [24] byte;
    let i: i64 = 23;
    let neg: i64 = 0;
    if n < 0 { neg = 1; n = 0 - n; }
    if n == 0 { i = i - 1; store8(&b + i, 48); }
    while n > 0 {
        i = i - 1;
        store8(&b + i, 48 + n - (n / 10) * 10);
        n = n / 10;
    }
    if neg == 1 { i = i - 1; store8(&b + i, 45); }
    syscall(1, 1, &b + i, 23 - i, 0, 0, 0);
    return 0;
}
fn emitc(c: i64) -> i64 { let b: [2] byte; store8(&b, c); store8(&b + 1, 0); syscall(1, 1, &b, 1, 0, 0, 0); return 0; }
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
    # UTC 年月日时分（civil_from_days）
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
    emitn(d); emit(" ");
    emitn(y); emit(" ");
    if hh < 10 { emit("0"); }
    emitn(hh); emit(":");
    if mm < 10 { emit("0"); }
    emitn(mm);
    return 0;
}
# 全局选项
# 堆区（brk）：栈上大数组与局部帧有 codegen 冲突，一律用堆
let HEAP0: i64 = 0;
let HBUF: i64 = 0;
let HSB: i64 = 0;
let HFULL: i64 = 0;
fn heapinit() -> i64 {
    let cur: i64 = syscall(12, 0, 0, 0, 0, 0, 0);
    syscall(12, cur + 65536, 0, 0, 0, 0, 0);
    HEAP0 = cur;
    HBUF = cur;
    HSB = cur + 32768;
    HFULL = cur + 33792;
    return 0;
}
let opt_l: i64 = 0;
let opt_a: i64 = 0;
let opt_d: i64 = 0;
let opt_1: i64 = 0;
fn nameprint(np: i64, nname: i64, slash: i64) -> i64 {
    # 名字含 typechar 后缀（/ for dir）
    syscall(1, 1, np, nname, 0, 0, 0);
    if slash == 1 { emitc(47); }
    return 0;
}
fn lsdir(path: i64, header: i64) -> i64 {
    let rc: i64 = 0;
    let fd: i64 = syscall(2, path, 0, 0, 0, 0, 0);
    if fd < 0 {
        emit("ls: cannot access "); emit(path); emitc(10);
        return 2;
    }
    if header == 1 { emit(path); emit(":\n"); }
    let buf: i64 = HBUF;
    let full: i64 = HFULL;
    let sb: i64 = HSB;
    while 1 == 1 {
        let n: i64 = syscall(217, fd, buf, 32768, 0, 0, 0);
        if n <= 0 { break; }
        let off: i64 = 0;
        while off < n {
            let dlen: i64 = load16(buf + off + 16);
            # getdents64 无 name_len 字段：@18 是 d_type；d_name 以 NUL 结尾 → strlen
            let nname: i64 = strlen(buf + off + 19);
            let np: i64 = buf + off + 19;
            let hidden: i64 = 0;
            if load8(np) == 46 { hidden = 1; }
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
                        emit("ls: cannot stat "); emit(full); emitc(10);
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
                        emitn(load64(sb + 48)); emit(" ");
                        emitmtime(mtime); emit(" ");
                        syscall(1, 1, np, nname, 0, 0, 0);
                        if f24 == 4 || (ok24 == 0 && f16 == 4) { emitc(47); }
                        emitc(10);
                    }
                } else {
                    nameprint(np, nname, 0);
                    emitc(10);
                }
            }
            off = off + dlen;
        }
    }
    syscall(3, fd, 0, 0, 0, 0, 0);
    return rc;
}
fn lspath(path: i64, header: i64) -> i64 {
    let sb: i64 = HSB;
    # -d：只列目录本身；目录且非 -d/-l：列内容
    if opt_d == 1 {
        if opt_l == 1 {
            let r: i64 = syscall(6, path, sb);
            if r < 0 { emit("ls: cannot access "); emit(path); emitc(10); return 1; }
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
            if mode / 4096 == 4 { emitc(47); }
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
        emit("ls: cannot access "); emit(path); emitc(10);
        return 2;
    }
    if opt_l == 1 {
        let r: i64 = syscall(6, path, sb);
        if r < 0 { emit("ls: cannot access "); emit(path); emitc(10); return 1; }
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
                                else { bad = 1; }
                            }
                        }
                    }
                    j = j + 1;
                }
                if bad == 1 { emit("ls: invalid option\n"); return 2; }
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
        if lspath(a, 0) == 2 { rc = 2; }
        else { if lspath(a, 0) != 0 { rc = 1; } }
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
        if lspath(a, 1) == 2 { rc = 2; }
        else { if lspath(a, 1) != 0 { rc = 1; } }
        i = i + 1;
    }
    return rc;
}
