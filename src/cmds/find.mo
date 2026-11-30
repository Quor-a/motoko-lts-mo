# motoko LTS coreutil: find — 目录树搜索（-name / -type / -exec 之外的简单谓词）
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
# 🔴 跨架构：目录判定用 O_DIRECTORY（st_mode 偏移双架构不同）
fn ftype(path: i64) -> i64 {
    let fd: i64 = syscall(2, path, 65536, 0, 0, 0, 0);
    if fd >= 0 { syscall(3, fd, 0, 0, 0, 0, 0); return 2; }
    let fd2: i64 = syscall(2, path, 0, 0, 0, 0, 0);
    if fd2 >= 0 { syscall(3, fd2, 0, 0, 0, 0, 0); return 1; }
    return 0;
}
# shell 通配匹配（* ? [] 不支持 []，仅 * ?）
fn patmatch(name: i64, pat: i64) -> i64 {
    # 经典双指针回溯
    let ni: i64 = 0;
    let pi: i64 = 0;
    let star: i64 = 0 - 1;
    let mark: i64 = 0;
    while load8(name + ni) != 0 {
        let pc: i64 = load8(pat + pi);
        if pc == 63 || (pc != 0 && pc != 42 && pc == load8(name + ni)) {
            ni = ni + 1;
            pi = pi + 1;
        } else {
            if pc == 42 {
                star = pi;
                mark = ni;
                pi = pi + 1;
            } else {
                if star >= 0 {
                    pi = star + 1;
                    mark = mark + 1;
                    ni = mark;
                } else {
                    return 0;
                }
            }
        }
    }
    while load8(pat + pi) == 42 { pi = pi + 1; }
    if load8(pat + pi) == 0 { return 1; }
    return 0;
}
fn walk(path: i64, namepat: i64, tfilter: i64) -> i64 {
    # tfilter: 0 = 全部 / 102? 用字符 'f' 'd'
    let base: i64 = strlen(path);
    # 谓词：名字匹配
    let nm: i64 = &path;
    # basename 提取
    let bi: i64 = base - 1;
    while bi > 0 {
        if load8(path + bi - 1) == 47 { break; }
        bi = bi - 1;
    }
    let ok: i64 = 1;
    if namepat != 0 {
        ok = patmatch(path + bi, namepat);
    }
    if ok == 1 && tfilter != 0 {
        let t: i64 = ftype(path);
        if tfilter == 102 && t != 1 { ok = 0; }        # -type f
        if tfilter == 100 && t != 2 { ok = 0; }        # -type d
    }
    if ok == 1 {
        emit(path);
        emitc(10);
    }
    if ftype(path) != 2 { return 0; }
    # 递归子目录
    let obuf: [32768] byte;
    let fd: i64 = syscall(2, path, 0, 0, 0, 0, 0);
    if fd < 0 { return 0; }
    let sub: [4096] byte;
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
                if base > 0 {
                    if load8(path + base - 1) != 47 {
                        store8(&sub + base, 47);
                        q = base + 1;
                    } else {
                        q = base;
                    }
                }
                let q2: i64 = 0;
                while load8(name + q2) != 0 { store8(&sub + q + q2, load8(name + q2)); q2 = q2 + 1; }
                store8(&sub + q + q2, 0);
                walk(&sub, namepat, tfilter);
            }
            off = off + reclen;
        }
    }
    syscall(3, fd, 0, 0, 0, 0, 0);
    return 0;
}
fn main() -> i64 {
    if argc() < 2 { emit("find: missing path\n"); return 1; }
    let path: i64 = argv(1);
    let namepat: i64 = 0;
    let tfilter: i64 = 0;
    let i: i64 = 2;
    while i < argc() {
        let a: i64 = argv(i);
        if streq(a, "-name") == 1 {
            if i + 1 >= argc() { emit("find: -name needs argument\n"); return 1; }
            namepat = argv(i + 1);
            i = i + 2;
            continue;
        }
        if streq(a, "-type") == 1 {
            if i + 1 >= argc() { emit("find: -type needs argument\n"); return 1; }
            tfilter = load8(argv(i + 1));
            i = i + 2;
            continue;
        }
        emit("find: unsupported predicate\n");
        return 1;
    }
    walk(path, namepat, tfilter);
    return 0;
}
