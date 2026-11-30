# cut -d DELIM -f LIST | -c LIST [file...] —— 堆缓冲（栈大数组有 codegen 坑）
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
var EEB0: [2] byte = 0;
fn EER(s: i64) -> i64 { syscall(1, 2, s, strlen(s)); return 0; }
fn EEC(c: i64) -> i64 { EEB0[0] = c; syscall(1, 2, EEB0, 1); return 0; }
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
# 列表匹配：支持 N / N- / N-M / -M
fn inlist(list: i64, v: i64) -> i64 {
    let i: i64 = 0;
    let m: i64 = strlen(list);
    while i < m {
        let a: i64 = 0;
        let b: i64 = 0;
        while i < m && load8(list + i) >= 48 && load8(list + i) <= 57 {
            a = a * 10 + (load8(list + i) - 48);
            i = i + 1;
        }
        b = a;
        if i < m {
            if load8(list + i) == 45 {
                i = i + 1;
                b = 2147483647;
                if i < m {
                    if load8(list + i) >= 48 && load8(list + i) <= 57 {
                        b = 0;
                        while i < m && load8(list + i) >= 48 && load8(list + i) <= 57 {
                            b = b * 10 + (load8(list + i) - 48);
                            i = i + 1;
                        }
                    }
                }
            }
        }
        if v >= a && v <= b { return 1; }
        i = i + 1;
    }
    return 0;
}
var HBUF: i64 = 0;
var HOUT: i64 = 0;
fn slurp(path: i64, buf: i64, cap: i64) -> i64 {
    let fd: i64 = 0;
    if path != 0 {
        fd = syscall(2, path, 0, 0, 0, 0, 0);
        if fd < 0 { return 0 - 1; }
    }
    let off: i64 = 0;
    while off < cap {
        let n: i64 = syscall(0, fd, buf + off, 32768, 0, 0, 0);
        if n <= 0 { break; }
        off = off + n;
    }
    if path != 0 { syscall(3, fd, 0, 0, 0, 0, 0); }
    return off;
}
fn main() -> i64 {
    let cur: i64 = syscall(12, 0, 0, 0, 0, 0, 0);
    syscall(12, cur + 8388608, 0, 0, 0, 0, 0);
    HBUF = cur;
    HOUT = cur + 4194304;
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
                else {
                    # 组合形式 -d: / -f1 / -c1-3
                    if load8(a) == 45 {
                        if strlen(a) > 2 {
                            let c0: i64 = load8(a + 1);
                            if c0 == 100 { delim = load8(a + 2); }
                            else {
                                if c0 == 102 { list = a + 2; }
                                else {
                                    if c0 == 99 { list = a + 2; chars = 1; }
                                }
                            }
                        }
                    }
                }
            }
        }
        first = first + 1;
    }
    if list == 0 { emit("cut: you must specify a list of bytes, characters, or fields\n"); return 1; }
    let fi: i64 = 1;
    while fi < argc() {
        let a: i64 = argv(fi);
        if load8(a) == 45 { fi = fi + 1; continue; }
        if strlen(a) == 1 {
            if load8(a) == 45 {
                # 占位：stdin 由下方处理（此处跳过选项）
            }
        }
        # 选项（已消费）；这里把非选项当文件
        fi = fi + 1;
    }
    # 重新扫：选项跳过，其余为文件；无文件用 stdin
    let anyfile: i64 = 0;
    fi = 1;
    while fi < argc() {
        let a: i64 = argv(fi);
        if load8(a) == 45 {
            if strlen(a) == 2 { fi = fi + 2; continue; }
            if strlen(a) > 2 {
                let c0: i64 = load8(a + 1);
                if c0 == 100 || c0 == 102 || c0 == 99 { fi = fi + 1; continue; }
            }
            fi = fi + 1;
            continue;
        }
        anyfile = 1;
        fi = fi + 1;
    }
    let rc: i64 = 0;
    fi = 1;
    while 1 == 1 {
        let path: i64 = 0;
        if anyfile == 0 {
            if fi > 1 { break; }
        } else {
            while fi < argc() {
                let a: i64 = argv(fi);
                if load8(a) == 45 {
                    if strlen(a) == 2 { fi = fi + 2; continue; }
                    if strlen(a) > 2 {
                        let c1: i64 = load8(a + 1);
                        if c1 == 100 || c1 == 102 || c1 == 99 { fi = fi + 1; continue; }
                    }
                    fi = fi + 1;
                    continue;
                }
                break;
            }
            if fi >= argc() { break; }
            path = argv(fi);
        }
        let n: i64 = slurp(path, HBUF, 4194000);
        if n < 0 {
            EER("cut: "); EER(path); EER(": No such file or directory\n");
            rc = 1;
            fi = fi + 1;
            if anyfile == 0 { break; }
            continue;
        }
        let w: i64 = 0;
        let i: i64 = 0;
        let ls: i64 = 0;
        while i <= n {
            if i == n || load8(HBUF + i) == 10 {
                if chars == 1 {
                    let c0: i64 = ls;
                    let col: i64 = 1;
                    while c0 < i {
                        if inlist(list, col) == 1 { store8(HOUT + w, load8(HBUF + c0)); w = w + 1; }
                        c0 = c0 + 1;
                        col = col + 1;
                    }
                } else {
                    let fs: i64 = ls;
                    let q: i64 = ls;
                    let fld: i64 = 1;
                    let emitted: i64 = 0;
                    while q <= i {
                        if q == i || load8(HBUF + q) == delim {
                            if inlist(list, fld) == 1 {
                                if emitted == 1 { store8(HOUT + w, delim); w = w + 1; }
                                let k: i64 = fs;
                                while k < q { store8(HOUT + w, load8(HBUF + k)); w = w + 1; k = k + 1; }
                                emitted = 1;
                            }
                            fld = fld + 1;
                            fs = q + 1;
                        }
                        q = q + 1;
                    }
                }
                if i == n && ls >= n { break; }
                store8(HOUT + w, 10);
                w = w + 1;
                ls = i + 1;
            }
            i = i + 1;
        }
        syscall(1, 1, HOUT, w, 0, 0, 0);
        if anyfile == 0 { break; }
        fi = fi + 1;
    }
    return rc;
}
