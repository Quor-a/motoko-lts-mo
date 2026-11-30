# motoko LTS coreutil: mkdir — 建目录（支持 -p 多级与 -m 权限）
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
fn stoi(s: i64) -> i64 {
    # 八进制权限串
    let n: i64 = 0;
    let i: i64 = 0;
    while i < 16 {
        let c: i64 = load8(s + i);
        if c == 0 { return n; }
        if c < 48 || c > 55 { return n; }
        n = n * 8 + (c - 48);
        i = i + 1;
    }
    return n;
}
# mkdir(path, mode, parents)：parents=1 时逐级创建
fn mkdirp(path: i64, mode: i64, parents: i64) -> i64 {
    let r: i64 = syscall(83, path, mode, 0, 0, 0, 0);
    if r == 0 { return 0; }
    if parents == 0 { return 0 - 1; }
    # EEXIST 检查：路径已存在且是目录 → 成功
    let fd: i64 = syscall(2, path, 65536, 0, 0, 0, 0);
    if fd >= 0 { syscall(3, fd, 0, 0, 0, 0, 0); return 0; }
    # 逐级创建：找每个 '/'，前缀 mkdir
    let len: i64 = strlen(path);
    let i: i64 = 1;
    while i < len {
        if load8(path + i) == 47 {
            # 临时截断
            store8(path + i, 0);
            let fd2: i64 = syscall(2, path, 65536, 0, 0, 0, 0);
            if fd2 < 0 {
                let r2: i64 = syscall(83, path, mode, 0, 0, 0, 0);
                if r2 < 0 { store8(path + i, 47); return 0 - 1; }
            } else {
                syscall(3, fd2, 0, 0, 0, 0, 0);
            }
            store8(path + i, 47);
        }
        i = i + 1;
    }
    let r3: i64 = syscall(83, path, mode, 0, 0, 0, 0);
    if r3 < 0 { return 0 - 1; }
    return 0;
}
fn main() -> i64 {
    if argc() < 2 { EER("usage: mkdir [-p] [-m mode] dir...\n"); return 1; }
    let i: i64 = 1;
    let parents: i64 = 0;
    let mode: i64 = 493;   # 0755
    let rc: i64 = 0;
    let started: i64 = 0;
    while i < argc() {
        let a: i64 = argv(i);
        if started == 0 && load8(a) == 45 {
            if streq(a, "-p") == 1 { parents = 1; i = i + 1; continue; }
            if streq(a, "-m") == 1 {
                if i + 1 >= argc() { emit("mkdir: -m needs mode\n"); return 1; }
                mode = stoi(argv(i + 1));
                i = i + 2;
                continue;
            }
            if streq(a, "--") == 1 { started = 1; i = i + 1; continue; }
            EER("mkdir: unknown option\n");
            return 1;
        }
        started = 1;
        if mkdirp(a, mode, parents) < 0 {
            EER("mkdir: cannot create "); EER(a); EEC(10);
            rc = 1;
        }
        i = i + 1;
    }
    return rc;
}
