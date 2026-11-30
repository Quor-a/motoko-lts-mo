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
# 读整个文件到堆缓冲（0 fd = stdin）
fn slurp(path: i64, buf: i64, cap: i64) -> i64 {
    let fd: i64 = 0;
    if path != 0 { fd = syscall(2, path, 0, 0); if fd < 0 { return 0 - 1; } }
    let off: i64 = 0;
    loop0();
    while off < cap {
        let n: i64 = syscall(0, fd, buf + off, 32768, 0, 0, 0);
        if n <= 0 { break; }
        off = off + n;
    }
    if path != 0 { syscall(3, fd, 0, 0, 0, 0, 0); }
    store8(buf + off, 0);
    return off;
}
fn loop0() -> i64 { return 0; }
# realpath path —— 相对路径转绝对（cwd 拼接），逐级解析 symlink（最深 32 层）
fn main() -> i64 {
    if argc() < 2 { emit("realpath: missing operand\n"); return 1; }
    let p: i64 = argv(1);
    let depth: i64 = 0;
    let out: [8192] byte;
    if load8(p) != 47 {
        let cw: [4096] byte;
        syscall(79, &cw, 4090, 0, 0, 0, 0);
        copy(&cw, &out);
        append(&out, "/");
        append(&out, p);
    } else {
        copy(p, &out);
    }
    while depth < 32 {
        # out 必须是规范路径才能 readlink：先简化
        simplify(&out);
        let buf: [4096] byte;
        let n: i64 = syscall(89, &out, &buf, 4090, 0, 0, 0);
        if n < 0 { break; }
        # 替换最后一段为链接目标
        let cut: i64 = lastslash(&out);
        store8(&out + cut, 0);
        if load8(&buf) != 47 { append(&out, "/"); }
        strapp(&out, &buf, n);
        depth = depth + 1;
    }
    simplify(&out);
    emit(&out); emitc(10);
    return 0;
}
fn copy(s: i64, d: i64) -> i64 {
    let i: i64 = 0;
    while load8(s + i) != 0 { store8(d + i, load8(s + i)); i = i + 1; }
    store8(d + i, 0);
    return 0;
}
fn append(d: i64, s: i64) -> i64 {
    let n: i64 = strlen(d);
    let i: i64 = 0;
    while load8(s + i) != 0 { store8(d + n + i, load8(s + i)); i = i + 1; }
    store8(d + n + i, 0);
    return 0;
}
fn strapp(d: i64, s: i64, n: i64) -> i64 {
    let base: i64 = strlen(d);
    let i: i64 = 0;
    while i < n { store8(d + base + i, load8(s + i)); i = i + 1; }
    store8(d + base + n, 0);
    return 0;
}
fn lastslash(p: i64) -> i64 {
    let n: i64 = strlen(p);
    let i: i64 = n - 1;
    while i >= 0 {
        if load8(p + i) == 47 { return i; }
        i = i - 1;
    }
    return 0;
}
# 折叠 // 与 /./，处理 /../（退一级）
fn simplify(p: i64) -> i64 {
    let w: i64 = 0;
    let i: i64 = 0;
    let n: i64 = strlen(p);
    while i < n {
        let c: i64 = load8(p + i);
        if c == 47 {
            if w == 0 || load8(p + w - 1) != 47 { store8(p + w, 47); w = w + 1; }
            i = i + 1;
            # /./ 跳过
            if load8(p + i) == 46 && (load8(p + i + 1) == 47 || load8(p + i + 1) == 0) { i = i + 1; continue; }
            # /../ 退一级
            if load8(p + i) == 46 && load8(p + i + 1) == 46 && (load8(p + i + 2) == 47 || load8(p + i + 2) == 0) {
                i = i + 2;
                if w > 1 {
                    w = w - 1;
                    while w > 1 && load8(p + w - 1) != 47 { w = w - 1; }
                }
                continue;
            }
            continue;
        }
        store8(p + w, c);
        w = w + 1;
        i = i + 1;
    }
    if w == 0 { store8(p, 47); w = 1; }
    if w > 1 && load8(p + w - 1) == 47 { w = w - 1; }
    store8(p + w, 0);
    return 0;
}
