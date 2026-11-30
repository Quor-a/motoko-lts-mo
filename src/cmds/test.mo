# motoko LTS coreutil: test / [ — 条件判断，退出码表达真假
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
fn isnum(s: i64) -> i64 {
    let i: i64 = 0;
    if load8(s) == 45 { i = 1; }
    if load8(s + i) == 0 { return 0; }
    while i < 32 {
        let c: i64 = load8(s + i);
        if c == 0 { return 1; }
        if c < 48 || c > 57 { return 0; }
        i = i + 1;
    }
    return 0;
}
# 🔴 跨架构：目录判定用 O_DIRECTORY（st_mode 偏移双架构不同）
fn ftype(path: i64) -> i64 {
    # 0 = 不存在 / 1 = 常规 / 2 = 目录 / 3 = 其他
    let fd: i64 = syscall(2, path, 65536, 0, 0, 0, 0);
    if fd >= 0 { syscall(3, fd, 0, 0, 0, 0, 0); return 2; }
    let fd2: i64 = syscall(2, path, 0, 0, 0, 0, 0);
    if fd2 >= 0 { syscall(3, fd2, 0, 0, 0, 0, 0); return 1; }
    return 0;
}
fn main() -> i64 {
    let n: i64 = argc();
    # 支持 [ ... ]：末尾 ] 忽略
    let last: i64 = n - 1;
    if last >= 1 {
        if streq(argv(last), "]") == 1 { last = last - 1; }
    }
    if last < 1 { emit("test: missing argument\n"); return 2; }
    # 单目
    if last == 2 {
        let op: i64 = argv(1);
        let a: i64 = argv(2);
        if streq(op, "-f") == 1 { if ftype(a) == 1 { return 0; } return 1; }
        if streq(op, "-d") == 1 { if ftype(a) == 2 { return 0; } return 1; }
        if streq(op, "-e") == 1 { if ftype(a) != 0 { return 0; } return 1; }
        if streq(op, "-s") == 1 {
            let sb: [144] byte;
            if syscall(4, a, &sb, 0, 0, 0, 0) == 0 {
                if load64(&sb + 48) > 0 { return 0; }
            }
            return 1;
        }
        if streq(op, "-r") == 1 { let fd: i64 = syscall(2, a, 0, 0); if fd >= 0 { syscall(3, fd, 0, 0, 0, 0, 0); return 0; } return 1; }
        if streq(op, "-w") == 1 { let fd: i64 = syscall(2, a, 1025, 0); if fd >= 0 { syscall(3, fd, 0, 0, 0, 0, 0); return 0; } return 1; }
        if streq(op, "-x") == 1 {
            # 简化：存在即可执行探测（open O_RDONLY 不够 → 直接尝试 access 语义略）
            if ftype(a) != 0 { return 0; }
            return 1;
        }
        if streq(op, "-n") == 1 { if strlen(a) > 0 { return 0; } return 1; }
        if streq(op, "-z") == 1 { if strlen(a) == 0 { return 0; } return 1; }
        EER("test: unknown operator\n");
        return 2;
    }
    # 三目：a OP b
    if last == 3 {
        let a: i64 = argv(1);
        let op: i64 = argv(2);
        let b: i64 = argv(3);
        if streq(op, "=") == 1 || streq(op, "==") == 1 { if streq(a, b) == 1 { return 0; } return 1; }
        if streq(op, "!=") == 1 { if streq(a, b) == 0 { return 0; } return 1; }
        if streq(op, "-eq") == 1 || streq(op, "-ne") == 1 || streq(op, "-gt") == 1 || streq(op, "-ge") == 1 || streq(op, "-lt") == 1 || streq(op, "-le") == 1 {
            if isnum(a) == 0 || isnum(b) == 0 { emit("test: integer expected\n"); return 2; }
            let x: i64 = stoi(a);
            let y: i64 = stoi(b);
            if streq(op, "-eq") == 1 { if x == y { return 0; } return 1; }
            if streq(op, "-ne") == 1 { if x != y { return 0; } return 1; }
            if streq(op, "-gt") == 1 { if x > y { return 0; } return 1; }
            if streq(op, "-ge") == 1 { if x >= y { return 0; } return 1; }
            if streq(op, "-lt") == 1 { if x < y { return 0; } return 1; }
            if streq(op, "-le") == 1 { if x <= y { return 0; } return 1; }
        }
        EER("test: unknown operator\n");
        return 2;
    }
    EER("test: too many arguments\n");
    return 2;
}
