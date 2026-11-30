# motoko LTS coreutil (Mo 语言原生实现)
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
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
# cut -d DELIM -f LIST | -c LIST [file...]
fn inlist(list: i64, v: i64) -> i64 {
    let i: i64 = 0;
    let m: i64 = strlen(list);
    while i < m {
        let a: i64 = 0;
        while i < m && load8(list + i) >= 48 && load8(list + i) <= 57 {
            a = a * 10 + (load8(list + i) - 48);
            i = i + 1;
        }
        let b: i64 = a;
        if load8(list + i) == 45 {
            i = i + 1;
            b = 0;
            while i < m && load8(list + i) >= 48 && load8(list + i) <= 57 {
                b = b * 10 + (load8(list + i) - 48);
                i = i + 1;
            }
        }
        if v >= a && v <= b { return 1; }
        i = i + 1;
    }
    return 0;
}
fn main() -> i64 {
    let delim: i64 = 9;
    let list: i64 = 0;
    let chars: i64 = 0;
    let first: i64 = 1;
    while first < argc() {
        let a: i64 = argv(first);
        if streq(a, "-d") == 1 { first = first + 1; delim = load8(argv(first)); }
        else {
            if streq(a, "-f") == 1 { first = first + 1; list = argv(first); }
            else {
                if streq(a, "-c") == 1 { first = first + 1; list = argv(first); chars = 1; }
            }
        }
        first = first + 1;
    }
    if list == 0 { emit("cut: need -f or -c\\n"); return 1; }
    let buf: [262144] byte;
    let outb: [262144] byte;
    let fi: i64 = first;
    while 1 == 1 {
        let path: i64 = 0;
        if fi < argc() { path = argv(fi); }
        let n: i64 = slurp(path, &buf, 262100);
        if n < 0 { emit("cut: cannot open\\n"); if fi < argc() { fi = fi + 1; continue; } return 1; }
        let w: i64 = 0;
        let i: i64 = 0;
        let ls: i64 = 0;   # 行起点
        while i <= n {
            if i == n || load8(&buf + i) == 10 {
                if chars == 1 {
                    let c0: i64 = ls;
                    let col: i64 = 1;
                    while c0 < i {
                        if inlist(list, col) == 1 { store8(&outb + w, load8(&buf + c0)); w = w + 1; }
                        c0 = c0 + 1;
                        col = col + 1;
                    }
                } else {
                    let fs: i64 = ls;      # 字段起点
                    let q: i64 = ls;
                    let fld: i64 = 1;
                    let emitted: i64 = 0;
                    while q <= i {
                        if q == i || load8(&buf + q) == delim {
                            if inlist(list, fld) == 1 {
                                if emitted == 1 { store8(&outb + w, delim); w = w + 1; }
                                let k: i64 = fs;
                                while k < q { store8(&outb + w, load8(&buf + k)); w = w + 1; k = k + 1; }
                                emitted = 1;
                            }
                            fld = fld + 1;
                            fs = q + 1;
                        }
                        q = q + 1;
                    }
                }
                if i == n && ls >= n { break; }
                store8(&outb + w, 10);
                w = w + 1;
                ls = i + 1;
                if i == n { break; }
            }
            i = i + 1;
        }
        syscall(1, 1, &outb, w, 0, 0, 0);
        if fi >= argc() { break; }
        fi = fi + 1;
    }
    return 0;
}
