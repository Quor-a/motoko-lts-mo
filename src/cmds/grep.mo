# motoko LTS coreutil: grep —— 固定串匹配（-n 行号 / -c 计数 / -i 忽略大小写 / -v 反选 / -q 静默）
# 用法：grep [-n] [-c] [-i] [-v] [-q] STR [file ...]（无文件读 stdin）
# 如实限制：固定子串匹配（非正则）；大缓冲一律 brk 堆（栈数组 codegen 冲突规避）。
import "mpknet.mo";
import "str.mo";

fn match_ci(s: i64, slen: i64, pat: i64, plen: i64, ci: i64) -> i64 {
    if plen == 0 { return 1; }
    let i: i64 = 0;
    while i + plen <= slen {
        let k: i64 = 0;
        let ok: i64 = 1;
        while k < plen {
            let ca: i64 = load8(s + i + k);
            let cb: i64 = load8(pat + k);
            if ci == 1 {
                if ca >= 65 { if ca <= 90 { ca = ca + 32; } }
                if cb >= 65 { if cb <= 90 { cb = cb + 32; } }
            }
            if ca != cb { ok = 0; break; }
            k = k + 1;
        }
        if ok == 1 { return 1; }
        i = i + 1;
    }
    return 0;
}

# 每文件处理：返回匹配行数
fn grep_file(fd: i64, name: i64, pat: i64, opt_n: i64, opt_c: i64, opt_i: i64, opt_v: i64, opt_q: i64, multi: i64) -> i64 {
    let buf: i64 = NET_HEAP + 40960;   # 4MB 行区
    let n: i64 = 0;
    while 1 == 1 {
        let k: i64 = syscall(0, fd, buf + n, 65536, 0, 0, 0);
        if k <= 0 { break; }
        n = n + k;
    }
    if n <= 0 {
        if opt_c == 1 { emitn(0); emitc(10); }
        return 0;
    }
    let cnt: i64 = 0;
    let lineno: i64 = 0;
    let ls: i64 = 0;
    let i: i64 = 0;
    let tail_no_nl: i64 = 0;
    while 1 == 1 {
        # 找行尾
        let e: i64 = ls;
        while e < n {
            if load8(buf + e) == 10 { break; }
            e = e + 1;
        }
        let has_nl: i64 = 1;
        if e >= n { has_nl = 0; }
        let elen: i64 = e - ls;
        lineno = lineno + 1;
        let m: i64 = match_ci(buf + ls, elen, pat, strlen(pat), opt_i);
        if opt_v == 1 { if m == 1 { m = 0; } else { m = 1; } }
        if m == 1 {
            cnt = cnt + 1;
            if opt_c == 0 && opt_q == 0 {
                if multi == 1 { emit(name); emit(":"); }
                if opt_n == 1 { emitn(lineno); emit(":"); }
                syscall(1, 1, buf + ls, elen, 0, 0, 0);
                if has_nl == 1 { emitc(10); } else { emitc(10); tail_no_nl = 0; }
            }
        }
        if has_nl == 0 { break; }
        ls = e + 1;
        if ls >= n { break; }
    }
    if opt_c == 1 {
        if multi == 1 { emit(name); emit(":"); }
        emitn(cnt);
        emitc(10);
    }
    if opt_q == 1 { }
    return cnt;
}

fn emit(s: i64) -> i64 { net_emit(s); return 0; }
var EEB0: [2] byte = 0;
fn EER(s: i64) -> i64 { syscall(1, 2, s, strlen(s)); return 0; }
fn EEC(c: i64) -> i64 { EEB0[0] = c; syscall(1, 2, EEB0, 1); return 0; }
fn emitn(v: i64) -> i64 { net_emitn(v); return 0; }
fn emitc(c: i64) -> i64 { let b: [2] byte; store8(&b, c); syscall(1, 1, &b, 1, 0, 0, 0); return 0; }

fn main() -> i64 {
    net_heapinit();
    # 解析选项（任意位置，GNU 兼容合并短选项如 -in）
    let opt_n: i64 = 0;
    let opt_c: i64 = 0;
    let opt_i: i64 = 0;
    let opt_v: i64 = 0;
    let opt_q: i64 = 0;
    let pat: i64 = 0;
    let first_file: i64 = 0;
    let i: i64 = 1;
    while i < argc() {
        let a: i64 = argv(i);
        if load8(a) == 45 && strlen(a) > 1 && pat == 0 {
            let j: i64 = 1;
            while j < strlen(a) {
                let c: i64 = load8(a + j);
                let ok: i64 = 0;
                if c == 110 { opt_n = 1; ok = 1; }
                if ok == 0 { if c == 99 { opt_c = 1; ok = 1; } }
                if ok == 0 { if c == 105 { opt_i = 1; ok = 1; } }
                if ok == 0 { if c == 118 { opt_v = 1; ok = 1; } }
                if ok == 0 { if c == 113 { opt_q = 1; ok = 1; } }
                if ok == 0 { EER("grep: invalid option\n"); return 2; }
                j = j + 1;
            }
            i = i + 1;
            continue;
        }
        if pat == 0 { pat = a; i = i + 1; continue; }
        if first_file == 0 { first_file = i; }
        break;
    }
    if pat == 0 { EER("usage: grep [-n] [-c] [-i] [-v] [-q] STR [file...]\n"); return 2; }
    let multi: i64 = 0;
    if argc() > first_file + 1 { multi = 1; }
    if first_file == 0 {
        grep_file(0, "", pat, opt_n, opt_c, opt_i, opt_v, opt_q, 0);
        return 0;
    }
    let rc: i64 = 1;
    let total: i64 = 0;
    i = first_file;
    while i < argc() {
        let fd: i64 = syscall(2, argv(i), 0, 0, 0, 0, 0);
        if fd < 0 {
            EER("grep: cannot open "); EER(argv(i)); EEC(10);
            i = i + 1;
            continue;
        }
        let c: i64 = grep_file(fd, argv(i), pat, opt_n, opt_c, opt_i, opt_v, opt_q, multi);
        syscall(3, fd, 0, 0, 0, 0, 0);
        total = total + c;
        i = i + 1;
    }
    if total > 0 { rc = 0; }
    if opt_q == 1 { return rc; }
    return rc;
}
