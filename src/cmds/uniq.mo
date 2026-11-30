# motoko LTS coreutil: uniq — 合并相邻重复行（-c 计数 / -d 只重复 / -u 只唯一）
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
var EEB0: [2] byte = 0;
fn EER(s: i64) -> i64 { syscall(1, 2, s, strlen(s)); return 0; }
fn EEC(c: i64) -> i64 { EEB0[0] = c; syscall(1, 2, EEB0, 1); return 0; }
fn emitn(n: i64) -> i64 {
    let b: [24] byte;
    let i: i64 = 24;
    if n == 0 { i = i - 1; store8(&b + i, 48); }
    while n > 0 { i = i - 1; store8(&b + i, 48 + n - (n / 10) * 10); n = n / 10; }
    syscall(1, 1, &b + i, 24 - i, 0, 0, 0);
    return 0;
}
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
fn stoi(s: i64) -> i64 {
    let n: i64 = 0;
    let i: i64 = 0;
    let neg: i64 = 0;
    if load8(s) == 45 { neg = 1; i = 1; }
    while i < 64 {
        let c: i64 = load8(s + i);
        if c < 48 { if c != 0 { if neg == 1 { return 0 - n; } return n; } if neg == 1 { return 0 - n; } return n; }
        if c > 57 { if neg == 1 { return 0 - n; } return n; }
        n = n * 10 + (c - 48);
        i = i + 1;
    }
    if neg == 1 { return 0 - n; } return n;
}
# 输入源：文件或 stdin；读到堆缓冲（栈大数组有 codegen 冲突）
let INBUF: i64 = 0;
fn readall(argc_n: i64, patharg: i64) -> i64 {
    let cur: i64 = syscall(12, 0, 0, 0, 0, 0, 0);
    syscall(12, cur + 4194304, 0, 0, 0, 0, 0);
    INBUF = cur;
    let fd: i64 = 0;
    if patharg != 0 {
        fd = syscall(2, patharg, 0, 0, 0, 0, 0);
        if fd < 0 { EER("uniq: cannot open\n"); return 0 - 1; }
    } else {
        fd = 0;
    }
    let total: i64 = 0;
    while 1 == 1 {
        let k: i64 = syscall(0, fd, INBUF + total, 65536, 0, 0, 0);
        if k <= 0 { break; }
        total = total + k;
    }
    if patharg != 0 { syscall(3, fd, 0, 0, 0, 0, 0); }
    return total;
}
fn main() -> i64 {
    let opt_c: i64 = 0;
    let opt_d: i64 = 0;
    let opt_u: i64 = 0;
    let patharg: i64 = 0;
    let i: i64 = 1;
    # 选项扫描
    while i < argc() {
        let a: i64 = argv(i);
        if load8(a) == 45 {
            if load8(a + 1) == 99 { opt_c = 1; }
            else {
                if load8(a + 1) == 100 { opt_d = 1; }
                else {
                    if load8(a + 1) == 117 { opt_u = 1; }
                    else {
                        if load8(a + 1) == 45 { i = i + 1; continue; }  # --
                        EER("uniq: invalid option\n");
                        return 2;
                    }
                }
            }
            i = i + 1;
            continue;
        }
        break;
    }
    if i < argc() { patharg = argv(i); }
    let n: i64 = readall(argc(), patharg);
    if n < 0 { return 1; }
    let ls: i64 = 0;
    let prev: i64 = 0 - 1;
    let cnt: i64 = 0;
    let j: i64 = 0;
    while j <= n {
        let isend: i64 = 0;
        if j == n { isend = 1; }
        else {
            if load8(INBUF + j) == 10 { isend = 1; }
        }
        if isend == 1 {
            if j < n { store8(INBUF + j, 0); }
            if j == n && ls >= n { break; }   # 无末行内容（换行收尾）→ 不再 flush
            if prev < 0 {
                cnt = 1;
                prev = ls;
            } else {
                if streq(INBUF + ls, INBUF + prev) == 0 {
                    flush1(opt_c, opt_d, opt_u, cnt, prev);
                    cnt = 1;
                    prev = ls;
                } else {
                    cnt = cnt + 1;
                }
            }
            ls = j + 1;
        }
        j = j + 1;
    }
    if prev >= 0 {
        flush1(opt_c, opt_d, opt_u, cnt, prev);
    }
    return 0;
}
fn flush1(opt_c: i64, opt_d: i64, opt_u: i64, cnt: i64, prev: i64) -> i64 {
    if opt_d == 1 {
        if cnt < 2 { return 0; }
    }
    if opt_u == 1 {
        if cnt > 1 { return 0; }
    }
    if opt_c == 1 {
        # GNU: %7ld 前缀
        # GNU %7ld 右对齐
        let tmp: i64 = cnt;
        let w: i64 = 1;
        while tmp >= 10 { tmp = tmp / 10; w = w + 1; }
        let pad: i64 = 7 - w;
        while pad > 0 { emit(" "); pad = pad - 1; }
        emitn(cnt);
        emit(" ");
    }
    emit(INBUF + prev);
    emit("\n");
    return 0;
}
