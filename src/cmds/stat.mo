# motoko LTS coreutil: stat — 文件状态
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
fn ntooct(n: i64, buf: i64) -> i64 {
    # 无符号 16 进制宽度内按 8 进制打印（mode 用，最多 6 位）
    let digits: i64 = "01234567";
    let tmp: [16] byte;
    let i: i64 = 0;
    if n == 0 { store8(buf, 48); store8(buf + 1, 0); return 0; }
    let v: i64 = n;
    while v > 0 {
        let d: i64 = v - (v / 8) * 8;
        store8(&tmp + i, load8(digits + d));
        i = i + 1;
        v = v / 8;
    }
    let j: i64 = 0;
    while j < i {
        store8(buf + j, load8(&tmp + i - 1 - j));
        j = j + 1;
    }
    store8(buf + i, 0);
    return 0;
}
fn emithex(n: i64) -> i64 {
    emit("0x");
    let digits: i64 = "0123456789abcdef";
    let started: i64 = 0;
    let sh: i64 = 60;
    while sh >= 0 {
        let d: i64 = (n >> sh) - ((n >> sh) / 16) * 16;
        if d != 0 || started == 1 || sh == 0 {
            emitc(load8(digits + d));
            started = 1;
        }
        sh = sh - 4;
    }
    return 0;
}
# 🔴 跨架构：st_mode 偏移 x86@24 / aarch64@16 不同；isdir 用 O_DIRECTORY 探测
fn isdir(path: i64) -> i64 {
    let fd: i64 = syscall(2, path, 65536, 0, 0, 0, 0);
    if fd >= 0 { syscall(3, fd, 0, 0, 0, 0, 0); return 1; }
    return 0;
}
fn main() -> i64 {
    if argc() < 2 { emit("stat: missing operand\n"); return 1; }
    let nb: [24] byte;
    let i: i64 = 1;
    let fmt: i64 = 0;
    while i < argc() {
        let a: i64 = argv(i);
        if load8(a) == 45 {
            if load8(a + 1) == 99 {   # -c fmt
                if i + 1 >= argc() { emit("stat: -c needs format\n"); return 2; }
                fmt = argv(i + 1);
                i = i + 2;
                continue;
            }
            EER("stat: invalid option\n"); return 2;
        }
        break;
    }
    while i < argc() {
        let p: i64 = argv(i);
        let sb: [144] byte;
        let r: i64 = syscall(4, p, &sb, 0, 0, 0, 0);
        if r != 0 { EER("stat: cannot stat "); EER(p); EEC(10); i = i + 1; continue; }
        let d: i64 = isdir(p);
        # mode：x86-64 @24 / aarch64 @16（u32），按 isdir 消歧
        let m24: i64 = load64(&sb + 24) - (load64(&sb + 24) / 65536) * 65536;
        let m16: i64 = load64(&sb + 16) - (load64(&sb + 16) / 65536) * 65536;
        let mode: i64 = m24;
        # 合法 S_IFMT 段：4=dir 8=reg 10=symlink；m24 不合法而 m16 合法 → aarch64 布局
        let f24: i64 = m24 / 4096;
        let f16: i64 = m16 / 4096;
        let ok24: i64 = 0;
        if f24 == 4 { ok24 = 1; }
        if f24 == 8 { ok24 = 1; }
        if f24 == 10 { ok24 = 1; }
        let ok16: i64 = 0;
        if f16 == 4 { ok16 = 1; }
        if f16 == 8 { ok16 = 1; }
        if f16 == 10 { ok16 = 1; }
        if ok24 == 0 && ok16 == 1 { mode = m16; }
        if d == 1 {
            if mode / 4096 != 4 { mode = m16; }
        }
        let sfmt: i64 = mode / 4096;
        let perms: i64 = mode - (mode / 4096) * 4096;
        if fmt != 0 {
            # stat -c 输出：%a 八进制权限 %A rwx %s 字节 %n 名 %F 类型 %i inode %h links %b 512B 块
            let fl: i64 = strlen(fmt);
            let k: i64 = 0;
            while k < fl {
                let c: i64 = load8(fmt + k);
                if c == 37 {   # %
                    if k + 1 < fl {
                        let cc: i64 = load8(fmt + k + 1);
                        if cc == 110 { emit(p); }
                        if cc == 97 { ntooct(perms, &nb); emit(&nb); }
                        if cc == 115 { ntoa(load64(&sb + 48), &nb); emit(&nb); }
                        if cc == 105 { ntoa(load64(&sb + 8), &nb); emit(&nb); }
                        if cc == 104 { ntoa(load64(&sb + 16), &nb); emit(&nb); }
                        if cc == 98 { ntoa(load64(&sb + 48) / 512, &nb); emit(&nb); }
                        if cc == 70 {
                            if sfmt == 4 { emit("directory"); }
                            else { if sfmt == 8 { emit("regular file"); } else { if sfmt == 10 { emit("symbolic link"); } else { emit("other"); } } }
                        }
                        k = k + 1;
                    }
                } else { emitc(c); }
                k = k + 1;
            }
            emitc(10);
            i = i + 1;
            continue;
        }
        emit("  File: "); emit(p); emitc(10);
        emit("  Size: "); ntoa(load64(&sb + 48), &nb); emit(&nb);
        emit("  Blocks: "); ntoa(load64(&sb + 48) / 512, &nb); emit(&nb);
        emit("  IO Block: 4096  ");
        if fmt == 4 { emit("directory"); }
        else { if fmt == 8 { emit("regular file"); } else { if fmt == 10 { emit("symbolic link"); } else { emit("other"); } } }
        emitc(10);
        emit("Device: "); emithex(load64(&sb));
        emit("  Inode: "); ntoa(load64(&sb + 8), &nb); emit(&nb);
        emit("  Links: "); ntoa(load64(&sb + 16), &nb); emit(&nb);
        emitc(10);
        emit("Access: (");
        ntooct(perms, &nb); emit(&nb);
        # uid/gid 偏移跟随布局：x86-64 uid@28 gid@32；aarch64 uid@24 gid@28
        let uid: i64 = load64(&sb + 28) - (load64(&sb + 28) / 65536) * 65536;
        let gid: i64 = load64(&sb + 32) - (load64(&sb + 32) / 65536) * 65536;
        if mode == m16 {
            uid = load64(&sb + 24) - (load64(&sb + 24) / 65536) * 65536;
            gid = load64(&sb + 28) - (load64(&sb + 28) / 65536) * 65536;
        }
        emit(")  Uid: "); ntoa(uid, &nb); emit(&nb);
        emit("  Gid: "); ntoa(gid, &nb); emit(&nb);
        emitc(10);
        i = i + 1;
    }
    return 0;
}
