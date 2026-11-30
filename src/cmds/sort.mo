# motoko LTS coreutil (Mo 语言原生实现)
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
var EEB0: [2] byte = 0;
fn EER(s: i64) -> i64 { syscall(1, 2, s, strlen(s)); return 0; }
fn EEC(c: i64) -> i64 { EEB0[0] = c; syscall(1, 2, EEB0, 1); return 0; }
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
fn ntoa(n: i64, buf: i64) -> i64 {
    let i: i64 = 0;
    if n == 0 { store8(buf, 48); store8(buf + 1, 0); return 0; }
    let v: i64 = n;
    let neg: i64 = 0;
    if v < 0 { neg = 1; v = 0 - v; }
    while v > 0 {
        let d: i64 = v - (v / 10) * 10;
        store8(buf + i, 48 + d);
        i = i + 1;
        v = v / 10;
    }
    if neg == 1 { store8(buf + i, 45); i = i + 1; }
    let j: i64 = 0;
    while j < i / 2 {
        let t: i64 = load8(buf + j);
        store8(buf + j, load8(buf + i - 1 - j));
        store8(buf + i - 1 - j, t);
        j = j + 1;
    }
    store8(buf + i, 0);
    return 0;
}
fn stoi(s: i64) -> i64 {
    let n: i64 = 0;
    let i: i64 = 0;
    let neg: i64 = 0;
    if load8(s) == 45 { neg = 1; i = 1; }
    while i < 64 {
        let c: i64 = load8(s + i);
        if c < 48 || c > 57 { if neg == 1 { return 0 - n; } return n; }
        n = n * 10 + (c - 48);
        i = i + 1;
    }
    if neg == 1 { return 0 - n; }
    return n;
}
# 读整个文件到堆缓冲（path 0 = stdin）
fn slurp(path: i64, buf: i64, cap: i64) -> i64 {
    let fd: i64 = 0;
    if path != 0 { fd = syscall(2, path, 0, 0); if fd < 0 { return 0 - 1; } }
    let off: i64 = 0;
    while off < cap {
        let n: i64 = syscall(0, fd, buf + off, 32768, 0, 0, 0);
        if n <= 0 { break; }
        off = off + n;
    }
    if path != 0 { syscall(3, fd, 0, 0, 0, 0, 0); }
    store8(buf + off, 0);
    return off;
}
# sort [-r] [-n] [-u] [file...] —— 全内存排序，逐行输出
# 行指针表 + 选择排序（数据规模 rootfs 场景够用；如实限制见 CHANGELOG）
fn main() -> i64 {
    let rev: i64 = 0;
    let num: i64 = 0;
    let uniq: i64 = 0;
    let first: i64 = 1;
    while first < argc() && load8(argv(first)) == 45 && strlen(argv(first)) > 1 {
        let a: i64 = argv(first);
        let j: i64 = 1;
        while j < strlen(a) {
            let c: i64 = load8(a + j);
            if c == 114 { rev = 1; }
            if c == 110 { num = 1; }
            if c == 117 { uniq = 1; }
            j = j + 1;
        }
        first = first + 1;
    }
    let buf: [1048576] byte;
    let n: i64 = 0;
    let fi: i64 = first;
    if fi >= argc() {
        n = slurp(0, &buf, 1048570);
    } else {
        while fi < argc() {
            let k: i64 = slurp(argv(fi), &buf + n, 1048570 - n);
            if k < 0 { EER("sort: cannot open\n"); return 1; }
            n = n + k;
            fi = fi + 1;
        }
    }
    # 数行
    let lines: [131072] i64;
    let nl: i64 = 0;
    let i: i64 = 0;
    let ls: i64 = 0;
    while i <= n {
        if i == n || load8(&buf + i) == 10 {
            if i > ls || i < n {
                store64(&lines + nl * 8, ls);
                nl = nl + 1;
            }
            ls = i + 1;
            if i == n { break; }
        }
        i = i + 1;
    }
    # 选择排序
    let a: i64 = 0;
    while a < nl {
        let mn: i64 = a;
        let b: i64 = a + 1;
        while b < nl {
            if linecmp(&buf, load64(&lines + b * 8), load64(&lines + mn * 8), num) < 0 { mn = b; }
            b = b + 1;
        }
        if mn != a {
            let t: i64 = load64(&lines + a * 8);
            store64(&lines + a * 8, load64(&lines + mn * 8));
            store64(&lines + mn * 8, t);
        }
        a = a + 1;
    }
    # 输出（-u 折叠相邻重复；-r 反向遍历）
    let ob: [1048576] byte;
    let w: i64 = 0;
    let prev: i64 = 0 - 1;
    let idx: i64 = 0;
    while idx < nl {
        let k: i64 = idx;
        if rev == 1 { k = nl - 1 - idx; }
        let s: i64 = load64(&lines + k * 8);
        let e: i64 = s;
        while e < n && load8(&buf + e) != 10 { e = e + 1; }
        if uniq == 1 && prev >= 0 && lineeq(&buf, prev, s) == 1 {
            idx = idx + 1;
            continue;
        }
        let q: i64 = s;
        while q < e {
            store8(&ob + w, load8(&buf + q));
            w = w + 1;
            q = q + 1;
        }
        store8(&ob + w, 10);
        w = w + 1;
        prev = s;
        idx = idx + 1;
    }
    syscall(1, 1, &ob, w, 0, 0, 0);
    return 0;
}
fn linecmp(b: i64, s1: i64, s2: i64, num: i64) -> i64 {
    if num == 1 {
        let v1: i64 = 0;
        let v2: i64 = 0;
        # GNU -n：跳过前导空白再取数字
        let q: i64 = s1;
        while load8(b + q) == 32 || load8(b + q) == 9 { q = q + 1; }
        if load8(b + q) == 45 { q = q + 1; }
        while load8(b + q) >= 48 && load8(b + q) <= 57 { v1 = v1 * 10 + (load8(b + q) - 48); q = q + 1; }
        q = s2;
        while load8(b + q) == 32 || load8(b + q) == 9 { q = q + 1; }
        if load8(b + q) == 45 { q = q + 1; }
        while load8(b + q) >= 48 && load8(b + q) <= 57 { v2 = v2 * 10 + (load8(b + q) - 48); q = q + 1; }
        if v1 < v2 { return 0 - 1; }
        if v1 > v2 { return 1; }
        return 0;
    }
    let q1: i64 = s1;
    let q2: i64 = s2;
    while 1 == 1 {
        let c1: i64 = load8(b + q1);
        let c2: i64 = load8(b + q2);
        if c1 == 10 || c2 == 10 {
            if c1 == 10 && c2 == 10 { return 0; }
            if c1 == 10 { return 0 - 1; }
            return 1;
        }
        if c1 != c2 {
            if c1 < c2 { return 0 - 1; }
            return 1;
        }
        q1 = q1 + 1;
        q2 = q2 + 1;
    }
    return 0;
}
fn lineeq(b: i64, s1: i64, s2: i64) -> i64 {
    let q1: i64 = s1;
    let q2: i64 = s2;
    while 1 == 1 {
        let c1: i64 = load8(b + q1);
        let c2: i64 = load8(b + q2);
        if c1 != c2 { return 0; }
        if c1 == 10 { return 1; }
        q1 = q1 + 1;
        q2 = q2 + 1;
    }
    return 0;
}
