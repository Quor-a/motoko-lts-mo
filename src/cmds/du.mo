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
    while v > 0 {
        let d: i64 = v - (v / 10) * 10;
        store8(buf + i, 48 + d);
        i = i + 1;
        v = v / 10;
    }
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
# du [-s] [-a] [path] —— 目录/文件块计数（readdir 递归，stat 取 size）
# stat 结构 st_size 在 +48（x86 与 asm-generic 一致的 field 布局）
# 🔴 跨架构注意：struct stat 的 st_mode 偏移 x86-64(24) 与 aarch64(16) 不同，
# st_size(+48) 两边一致 —— 目录判定不能用 mode 位段，改用 O_DIRECTORY open
# 探测（mo2x 对 aarch64 的 openat 自动把 65536 改写为 16384）。
fn isdir(path: i64) -> i64 {
    let fd: i64 = syscall(2, path, 65536, 0, 0, 0, 0);
    if fd >= 0 { syscall(3, fd, 0, 0, 0, 0, 0); return 1; }
    return 0;
}
fn fsize(path: i64) -> i64 {
    let sb: [144] byte;
    let r: i64 = syscall(4, path, &sb, 0, 0, 0, 0);
    if r != 0 { return 0 - 1; }
    if isdir(path) == 1 { return 0 - 2; }
    return load64(&sb + 48);
}
fn walk(path: i64, all: i64, total: i64) -> i64 {
    let sz: i64 = fsize(path);
    if sz == 0 - 1 { emit("du: cannot stat "); emit(path); emitc(10); return 0; }
    # 4KB 块向上取整（输出单位 = 1024B，1 个 4KB 块 = 4）
    let kb: i64 = (sz + 4095) / 4096 * 4;
    if sz != 0 - 2 {
        # 普通文件 / 符号链接
        if kb == 0 { kb = 0; }
        if all == 1 { ntoa_and_emit(kb, path); }
        return kb;
    }
    # 目录：自身 inode 计 1 块，再累加子项
    let acc: i64 = 0;
    let obuf: [32768] byte;
    let fd: i64 = syscall(2, path, 0, 0);
    if fd < 0 { return acc; }
    let sub: [4096] byte;
    let base: i64 = strlen(path);
    while 1 == 1 {
        let n: i64 = syscall(217, fd, &obuf, 32768, 0, 0, 0);
        if n <= 0 { break; }
        let off: i64 = 0;
        while off < n {
            let reclen: i64 = load64(&obuf + off + 16) - (load64(&obuf + off + 16) / 65536) * 65536;
            if reclen == 0 { break; }
            let dino: i64 = load64(&obuf + off);
            let name: i64 = &obuf + off + 19;
            if dino != 0 && streq(name, ".") == 0 && streq(name, "..") == 0 {
                let q: i64 = 0;
                while q < base { store8(&sub + q, load8(path + q)); q = q + 1; }
                store8(&sub + base, 47);
                let q2: i64 = 0;
                while load8(name + q2) != 0 { store8(&sub + base + 1 + q2, load8(name + q2)); q2 = q2 + 1; }
                store8(&sub + base + 1 + q2, 0);
                acc = acc + walk(&sub, all, 0);
            }
            off = off + reclen;
        }
    }
    syscall(3, fd, 0, 0, 0, 0, 0);
    if all == 0 { ntoa_and_emit(acc, path); }
    return acc;
}
fn ntoa_and_emit(kb: i64, path: i64) -> i64 {
    let nb: [24] byte;
    ntoa(kb, &nb);
    emit(&nb);
    emitc(9);
    emit(path);
    emitc(10);
    return 0;
}
fn main() -> i64 {
    let all: i64 = 0;
    let summarize: i64 = 0;
    let target: i64 = 0;
    let i: i64 = 1;
    while i < argc() {
        let a: i64 = argv(i);
        if streq(a, "-a") == 1 { all = 1; }
        else { if streq(a, "-s") == 1 { summarize = 1; }
        else { target = a; } }
        i = i + 1;
    }
    if target == 0 { target = "."; }
    if summarize == 1 { all = 0; }
    walk(target, all, 0);
    return 0;
}
