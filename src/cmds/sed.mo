# motoko LTS coreutil: sed — 流编辑（支持 s/old/new/[g] 与 d 删除，逐行处理）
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
fn main() -> i64 {
    if argc() < 3 { EER("sed: usage: sed SCRIPT FILE\n"); return 1; }
    let script: i64 = argv(1);
    let sc: [4096] byte;
    let sl: i64 = strlen(script);
    let si: i64 = 0;
    while si < sl { store8(&sc + si, load8(script + si)); si = si + 1; }
    store8(&sc + sl, 0);
    let cmd: i64 = load8(&sc);
    # 解析 s/old/new/[g]（分隔符取第 2 字符）
    let old: [1024] byte;
    let new: [1024] byte;
    let global: i64 = 0;
    if cmd == 115 {
        let sep: i64 = load8(&sc + 1);
        let i: i64 = 2;
        let oi: i64 = 0;
        let ni: i64 = 0;
        let phase: i64 = 1;
        while i < sl {
            let c: i64 = load8(&sc + i);
            if c == 92 {
                # \x 转义：保留转义符语义（\n 换行，其余原样）
                i = i + 1;
                let e: i64 = load8(&sc + i);
                if e == 110 {
                    if phase == 1 { store8(&old + oi, 10); oi = oi + 1; }
                    else { store8(&new + ni, 10); ni = ni + 1; }
                } else {
                    if phase == 1 { store8(&old + oi, e); oi = oi + 1; }
                    else { store8(&new + ni, e); ni = ni + 1; }
                }
            } else {
                if c == sep {
                    if phase == 1 { phase = 2; }
                    else {
                        # 第 2 个分隔符后可能是 g 或结束
                        if load8(&sc + i + 1) == 103 { global = 1; }
                        break;
                    }
                } else {
                    if phase == 1 { store8(&old + oi, c); oi = oi + 1; }
                    else { store8(&new + ni, c); ni = ni + 1; }
                }
            }
            i = i + 1;
        }
        store8(&old + oi, 0);
        store8(&new + ni, 0);
    }
    let ol: i64 = strlen(&old);
    let nl: i64 = strlen(&new);
    # 读文件（0 = stdin 不支持，需文件名）
    let fd: i64 = syscall(2, argv(2), 0, 0, 0, 0, 0);
    if fd < 0 { EER("sed: cannot open "); EER(argv(2)); EEC(10); return 1; }
    let buf: [1048576] byte;
    let total: i64 = 0;
    while 1 == 1 {
        let k: i64 = syscall(0, fd, &buf + total, 65536, 0, 0, 0);
        if k <= 0 { break; }
        total = total + k;
    }
    syscall(3, fd, 0, 0, 0, 0, 0);
    store8(&buf + total, 0);
    # 逐行处理
    let pos: i64 = 0;
    let line: [65536] byte;
    while pos < total {
        let ll: i64 = 0;
        while pos + ll < total && load8(&buf + pos + ll) != 10 {
            store8(&line + ll, load8(&buf + pos + ll));
            ll = ll + 1;
        }
        store8(&line + ll, 0);
        if cmd == 100 {
            # d：不输出该行
        } else {
            if cmd == 115 {
                # 替换：扫描 line，找 old
                let lp: i64 = 0;
                let matched: i64 = 0;
                let outp: i64 = 0;
                let obuf: [65536] byte;
                while lp < ll {
                    # 尝试在 lp 匹配 old
                    let m: i64 = 1;
                    let k: i64 = 0;
                    while k < ol {
                        if load8(&line + lp + k) != load8(&old + k) { m = 0; break; }
                        k = k + 1;
                    }
                    if m == 1 && ol > 0 {
                        let j: i64 = 0;
                        while j < nl { store8(&obuf + outp + j, load8(&new + j)); j = j + 1; }
                        outp = outp + nl;
                        lp = lp + ol;
                        matched = 1;
                        if global == 0 {
                            # 只替换第一处：剩余原样拷贝
                            while lp < ll { store8(&obuf + outp, load8(&line + lp)); outp = outp + 1; lp = lp + 1; }
                            break;
                        }
                    } else {
                        store8(&obuf + outp, load8(&line + lp));
                        outp = outp + 1;
                        lp = lp + 1;
                    }
                }
                # ol==0 视为不替换
                if ol == 0 {
                    let j: i64 = 0;
                    while j < ll { store8(&obuf + j, load8(&line + j)); j = j + 1; }
                    outp = ll;
                }
                syscall(1, 1, &obuf, outp, 0, 0, 0);
            } else {
                emit("sed: unsupported command\n");
                return 1;
            }
        }
        if pos + ll < total { emitc(10); }
        pos = pos + ll + 1;
    }
    return 0;
}
