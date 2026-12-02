# mpkg —— motoko LTS 统一包管理器（墨语言原生）
# 支持：.deb（Ubuntu 24.04 LTS 生态）/.apk（Alpine 生态）/.mo（墨语言原生包）三合一
#   mpkg install <file.deb|file.apk|file.mo|NAME|http://...> [--root DIR]
#   mpkg update                        从 /etc/mpkg/sources 拉取并合并源索引
#   mpkg available                     列出源索引中的可用包
#   mpkg list                          列出已装包（dpkg 风格数据库）
#   mpkg remove <name>                 按数据库卸载（按记录删文件）
#   mpkg show <name>                   显示包信息
# .mo 包格式：tar(.gz)，根相对路径文件 + ./control（Package/Version/Architecture）
# 源索引格式：TSV Packages（name\tversion\tsize\tsha256\tfilename），update 时
#   Filename 字段改写为完整 URL，多源合并按包名去重（先到先得）
# 数据库：$ROOT/var/lib/mpkg/status（dpkg 兼容）；索引：$ROOT/var/lib/mpkg/Packages
# 源列表：/etc/mpkg/sources（每行一个 base URL，# 注释）
# 已知限制（如实）：data.tar.xz / data.tar.zst 暂不支持（当前支持 gzip 与未压缩成员）；
#   依赖解析不做（装 .deb 不检查 Depends）；不执行维护脚本；网络仅 HTTP 明文。
import "archive.mo";
import "mpknet.mo";   # 软件源网络能力（纯墨 HTTP GET + DNS）
import "sha256.mo";
import "ed25519.mo";  # r14: mo 包 2.0 签名（RFC 8032，367/368 向量验证）   # 原生源安装校验
import "io.mo";
import "fs.mo";
import "dir.mo";
import "str.mo";

# ---------------------------------------------------------------- 小工具
var ITOA_B: [32] byte;
fn itoa(v: i64) -> ptr { let b: ptr = &ITOA_B; let i: i64 = 0; let v2: i64 = v; if v2 < 0 { store8(b, 45); i = 1; v2 = 0 - v2; } if v2 == 0 { store8(b + i, 48); i = i + 1; } let d: [24] byte; let j: i64 = 0; while v2 > 0 { store8(&d + j, 48 + (v2 - v2 / 10 * 10)); j = j + 1; v2 = v2 / 10; } while j > 0 { j = j - 1; store8(b + i, load8(&d + j)); i = i + 1; } store8(b + i, 0); return b; }
var MOVE_SRC: [64] byte = 0;
fn gzs(t: ptr) -> i64 { syscall(1, 2, t, strlen(t)); return 0; }
fn eputs(s: ptr) -> i64 { syscall(1, 1, s, strlen(s)); return 0; }
fn slen(p: ptr) -> i64 { return strlen(p); }
fn seq(s: ptr, k: ptr) -> i64 {
    let i: i64 = 0;
    while load8(k + i) != 0 {
        if load8(s + i) != load8(k + i) { return 0; }
        i = i + 1;
    }
    return 1;
}
fn seql(s: ptr, k: ptr, n: i64) -> i64 {
    let i: i64 = 0;
    while i < n {
        if load8(s + i) != load8(k + i) { return 0; }
        i = i + 1;
    }
    return 1;
}
fn scpy(d: ptr, s: ptr, n: i64) -> i64 {
    let i: i64 = 0;
    while i < n { store8(d + i, load8(s + i)); i = i + 1; }
    store8(d + n, 0);
    return 0;
}
fn scat(d: ptr, s: ptr) -> i64 {
    let n: i64 = strlen(d);
    scpy(d + n, s, strlen(s));
    return 0;
}

# ---------------------------------------------------------------- 全局
var ROOT: [512] byte = "/tmp/motoko-root";
var PKG: [256] byte;
var VER: [128] byte;
var ARCH: [64] byte;
var FILES: [65536] byte;
var FILES_N: i64 = 0;
var DBB: [262144] byte;
var RAW: [8388608] byte;
var DBN: i64 = 0;
var TMPA: [512] byte;
var DL_PATH: [256] byte;
var TMPB: [512] byte;
var MO_TAR: [512] byte;
var CTRLB: [65536] byte;
var FILES2: [65536] byte;
var IDX: [1048576] byte;
var IDXS: [16384] byte;
var IDX_N: i64 = 0;
var URLB: [1024] byte;
var HEXB: [130] byte;
var F_URL: [512] byte;
var F_SHA: [80] byte;
var F_SIZE: i64 = 0;
var F_VER: [128] byte = 0;   # r15: 索引版本字段（源升级语义）
var SPB: [2] byte = 32;

# ---------------------------------------------------------------- ar 归档
# .deb = "!<arch>\n" + 60 字节头（name[16] ... size[10]）+ 数据（2 字节对齐）
# 成员内容流式写到 dstpath（不经大缓冲）
fn ar_find_member(deb: ptr, name: ptr, dstpath: ptr) -> i64 {
    let fd: i64 = fopen(deb, 0, 0);
    if fd < 0 { eputs("mpkg: cannot open "); eputs(deb); eputs("\n"); return -1; }
    let magic: [8] byte;
    fread(fd, magic, 8);
    if load8(&magic) != 33 { fclose(fd); return -2; }
    let hdr: [64] byte;
    let ofd: i64 = 0 - 1;
    while 1 == 1 {
        let n: i64 = fread(fd, hdr, 60);
        if n < 60 { break; }
        let sz: i64 = dec_read(&hdr + 48, 10);
        let hname: [20] byte;
        scpy(hname, &hdr, 16);
        trim_sp(hname, 16);
        if seql(hname, name, strlen(name)) == 1 {
            let nx: i64 = load8(hname + strlen(name));
            if nx == 47 || nx == 0 {                # "data.tar.gz" 或旧版 "data.tar.gz/x"
                ofd = fopen(dstpath, 577, 420);
                if ofd < 0 { fclose(fd); return -4; }
                let t: i64 = 0;
                let buf: [65536] byte;
                while t < sz {
                    let chunk: i64 = 65536;
                    if sz - t < chunk { chunk = sz - t; }
                    let m: i64 = fread(fd, buf, chunk);
                    if m <= 0 { break; }
                    fwrite(ofd, buf, m);
                    t = t + m;
                }
                fclose(ofd);
                fclose(fd);
                return sz;
            }
        }
        let pad: i64 = sz & 1;
        if pad == 1 { fread(fd, &magic, 1); }
        syscall(8, fd, sz, 1);   # lseek(fd, sz, SEEK_CUR=1)
    }
    fclose(fd);
    return -3;
}
fn dec_read(buf: ptr, w: i64) -> i64 {
    let n: i64 = 0;
    let i: i64 = 0;
    while i < w {
        let c: i64 = load8(buf + i);
        if c == 32 { if n == 0 { i = i + 1; continue; } }
        if c == 0 { break; }
        if c < 48 { break; }
        if c > 57 { break; }
        n = n * 10 + (c - 48);
        i = i + 1;
    }
    return n;
}
fn trim_sp(buf: ptr, n: i64) -> i64 {
    let e: i64 = n;
    while e > 0 {
        let c: i64 = load8(buf + e - 1);
        if c == 32 { e = e - 1; } else { break; }
    }
    store8(buf + e, 0);
    return 0;
}

# ---------------------------------------------------------------- 控制字段
# 从 control 文本中取 "Field: value"
fn ctrl_get(txt: ptr, field: ptr, out: ptr) -> i64 {
    let pos: i64 = 0;
    let line: [256] byte;
    while 1 == 1 {
        pos = line_at(txt, pos, &line);
        if pos < 0 { return 0; }
        if seq(&line, field) == 1 {
            # deb: "Field: value"（58=':'）；apk .PKGINFO: "field = value"（61='='）
            # 字段名后可能先有空格，跳过再判分隔符
            let v: i64 = &line + strlen(field);
            while load8(v) == 32 { v = v + 1; }
            let c: i64 = load8(v);
            if c == 58 || c == 61 {
                v = v + 1;
                while load8(v) == 32 { v = v + 1; }
                scpy(out, v, strlen(v));
                return 1;
            }
        }
    }
    return 0;
}
fn line_at(txt: ptr, pos: i64, line: ptr) -> i64 {
    if load8(txt + pos) == 0 { return -1; }
    let i: i64 = 0;
    while load8(txt + pos + i) != 0 {
        if load8(txt + pos + i) == 10 { break; }
        store8(line + i, load8(txt + pos + i));
        i = i + 1;
    }
    store8(line + i, 0);
    if load8(txt + pos + i) == 0 { return -1; }
    return pos + i + 1;
}

# ---------------------------------------------------------------- 数据库
fn db_path(out: ptr) -> i64 {
    scpy(out, &ROOT, strlen(&ROOT));
    scat(out, "/var/lib/mpkg/status");
    return 0;
}
fn db_load() -> i64 {
    let p: [512] byte;
    db_path(&p);
    return read_file(&p, DBB, 262144);
}
fn db_save() -> i64 {
    let d1: [512] byte;
    db_path(&d1);
    mkdir_p_parent(&d1);
    let fd: i64 = fopen(&d1, 577, 493);
    if fd < 0 { eputs("mpkg: cannot write status\n"); return 1; }
    fwrite(fd, DBB, DBN);
    fclose(fd);
    return 0;
}
fn mkdir_p_dir(path: ptr) -> i64 {
    # 逐级建目录
    let i: i64 = 1;
    while load8(path + i) != 0 {
        if load8(path + i) == 47 {
            store8(path + i, 0);
            syscall(83, path, 493, 0);
            store8(path + i, 47);
        }
        i = i + 1;
    }
    syscall(83, path, 493, 0);
    return 0;
}
fn root_sub(out: ptr, sub: ptr) -> i64 {
    scpy(out, &ROOT, strlen(&ROOT));
    scat(out, sub);
    return 0;
}

# ---------------------------------------------------------------- install
fn install_deb(deb: ptr) -> i64 {
    FILES_N = 0;
    store8(&FILES, 0);
    # 1) 提取 control.tar.gz → 解出 control 字段
    let cn: i64 = ar_find_member(deb, "control.tar.gz", "/tmp/mpkg_ctrl.tgz");
    if cn < 0 { eputs("mpkg: no control.tar.gz\n"); return 1; }
    if gunzip_file("/tmp/mpkg_ctrl.tgz", "/tmp/mpkg_ctrl.tar") != 0 { eputs("mpkg: gunzip control failed\n"); return 1; }
    read_tmp("/tmp/mpkg_ctrl.tar");
    syscall(80, "/tmp/mpkg_ctrl_x", 0);          # chdir
    mkdir_p_dir("/tmp/mpkg_ctrl_x");
    syscall(80, "/tmp/mpkg_ctrl_x", 0);
    tar_unpack("/tmp/mpkg_ctrl.tar");
    syscall(80, "/", 0);
    let ctrl: [65536] byte;
    read_file("/tmp/mpkg_ctrl_x/./control", &ctrl, 65536);
    if load8(&ctrl) == 0 { read_file("/tmp/mpkg_ctrl_x/control", &ctrl, 65536); }
    ctrl_get(&ctrl, "Package", &PKG);
    ctrl_get(&ctrl, "Version", &VER);
    ctrl_get(&ctrl, "Architecture", &ARCH);
    if load8(&PKG) == 0 { eputs("mpkg: no Package field\n"); return 1; }
    eputs("Installing "); eputs(&PKG); eputs(" "); eputs(&VER); eputs(" ("); eputs(&ARCH); eputs(")\n");
    # 2) 提取 data.tar.gz（或未压缩 data.tar）→ 解包到 ROOT
    let dn: i64 = ar_find_member(deb, "data.tar.gz", "/tmp/mpkg_data.tgz");
    let gzipped: i64 = 1;
    if dn < 0 {
        dn = ar_find_member(deb, "data.tar", "/tmp/mpkg_data.tar");
        gzipped = 0;
    }
    if dn < 0 { eputs("mpkg: no data.tar(.gz)\n"); return 1; }
    if gzipped == 1 {
        let gr: i64 = gunzip_file("/tmp/mpkg_data.tgz", "/tmp/mpkg_data.tar");
    if gr != 0 { eputs("mpkg: gunzip data failed rc="); eputs(itoa(gr)); eputs("\n"); return 1; }
    }
    tar_list_files("/tmp/mpkg_data.tar");
    mkdir_p_dir(&ROOT);
    let sub: [512] byte;
    root_sub(&sub, "/tmp/extract");
    syscall(83, "/tmp/mpkg_x", 493, 0);
    syscall(80, "/tmp/mpkg_x", 0);
    tar_unpack("/tmp/mpkg_data.tar");
    syscall(80, "/", 0);
    scpy(&MOVE_SRC, "/tmp/mpkg_x/", 12);
    # 3) /tmp/mpkg_x 内容移动进 ROOT（按 tar 记录的文件名）
    move_into_root();
    # 4) 写数据库
    return db_record();
}
fn write_tmp(path: ptr, buf: ptr, n: i64) -> i64 {
    let fd: i64 = fopen(path, 577, 420);
    if fd < 0 { return -1; }
    fwrite(fd, buf, n);
    fclose(fd);
    return 0;
}
fn read_tmp(path: ptr) -> i64 { return 0; }
fn tar_list_files(tarpath: ptr) -> i64 {
    # 扫 tar 头，把每个条目名登记进 FILES（供 move + 卸载）
    let fd: i64 = fopen(tarpath, 0, 0);
    if fd < 0 { return 0; }
    let hdr: [512] byte;
    let skb: [65536] byte;
    while 1 == 1 {
        let n: i64 = fread(fd, &hdr, 512);
        if n < 512 { break; }
        if load8(&hdr) == 0 { break; }
        let sz: i64 = octv(&hdr + 124, 12);
        let typ: i64 = load8(&hdr + 156);
        let nam: [256] byte;
        scpy(&nam, &hdr, 100);
        trim_sp(&nam, 100);
        if typ == 48 || typ == 0 {
            let l: i64 = strlen(&nam);
            if load8(&nam + 1) == 47 { scpy(&FILES + FILES_N, &nam + 2, l - 2); }
            else { scpy(&FILES + FILES_N, &nam, l); }
            FILES_N = FILES_N + strlen(&FILES + FILES_N) + 1;
            if FILES_N > 60000 { break; }
        }
        let pad: i64 = (512 - (sz & 511)) & 511;
        if pad > 0 { fread(fd, &hdr, pad); }
        let sk: i64 = sz;
        while sk > 0 {
            let chunk: i64 = 65536;
            if sk < chunk { chunk = sk; }
            fread(fd, skb, chunk);
            sk = sk - chunk;
        }
    }
    fclose(fd);
    store8(&FILES + FILES_N, 0);
    return 0;
}
fn octv(buf: ptr, w: i64) -> i64 {
    let n: i64 = 0;
    let i: i64 = 0;
    while i < w {
        let c: i64 = load8(buf + i);
        if c == 0 || c == 32 { break; }
        if c < 48 || c > 55 { break; }
        n = n * 8 + (c - 48);
        i = i + 1;
    }
    return n;
}
fn move_into_root() -> i64 {
    let i: i64 = 0;
    let dst: [1024] byte;
    while i < FILES_N {
        let f: ptr = &FILES + i;
        root_sub(&dst, "/");
        scat(&dst, f);
        let p: [1024] byte;
        scpy(&p, &MOVE_SRC, strlen(&MOVE_SRC));
        scat(&p, f);
        mkdir_p_parent(&dst);
        if rename(&p, &dst) != 0 {
            eputs("mpkg: move failed: "); eputs(&dst); eputs("\n");
        }
        i = i + strlen(f) + 1;
    }
    return 0;
}
fn mkdir_p_parent(path: ptr) -> i64 {
    let i: i64 = strlen(path);
    while i > 0 {
        if load8(path + i) == 47 { break; }
        i = i - 1;
    }
    if i == 0 { return 0; }
    store8(path + i, 0);
    mkdir_p_dir(path);
    store8(path + i, 47);
    return 0;
}
fn db_record() -> i64 {
    DBN = db_load();
    if DBN < 0 { DBN = 0; }
    # 升级/重装：先删同名旧记录，避免数据库出现两条
    db_drop(&PKG);
    scat2("Package: ");
    scat2(&PKG);
    scat2("\nVersion: ");
    scat2(&VER);
    scat2("\nArchitecture: ");
    scat2(&ARCH);
    scat2("\nStatus: install ok installed\nFiles:\n");
    let j: i64 = 0;
    while j < FILES_N {
        scat2(&FILES + j);
        scat2("\n");
        j = j + strlen(&FILES + j) + 1;
    }
    scat2("\n");
    return db_save();
}
fn scat2(s: ptr) -> i64 {
    let l: i64 = strlen(s);
    scpy(DBB + DBN, s, l);
    DBN = DBN + l;
    return 0;
}
# 从数据库删除 name 的旧记录（升级/重装前调用；调用前 DBB/DBN 已 load）
fn db_drop(name: ptr) -> i64 {
    let n: i64 = DBN;
    let found: i64 = db_find_entry(name);
    if found < 0 { return 0; }
    let e: i64 = found;
    while e < n {
        if load8(DBB + e) == 10 {
            if e + 1 < n {
                if load8(DBB + e + 1) == 10 { e = e + 1; break; }
            }
        }
        e = e + 1;
    }
    scpy(FILES2, DBB, found);
    scpy(FILES2 + found, DBB + e + 1, n - e - 1);
    let n2: i64 = found + (n - e - 1);
    scpy(DBB, FILES2, n2);
    DBN = n2;
    return 0;
}

# ---------------------------------------------------------------- install apk
# .apk = 多个 tar.gz 段拼接：signature / control.tar.gz / data.tar.gz
# 本实现取第 2 段为 control（.PKGINFO）、第 3 段为 data
fn install_apk(apk: ptr) -> i64 {
    FILES_N = 0;
    store8(&FILES, 0);
    # 全文读入（≤8MB，数据段预算内）
    let n: i64 = read_all(apk, RAW, 8388608);
    if n < 0 { eputs("mpkg: cannot open\n"); return 1; }
    # 找第 2、3 个 gzip 成员起点（1f 8b 08 扫描，成员头后首字节是 tar 名字段 '0' 或 global header）
    # apk = 3 个 gzip 成员：0=签名 1=control.tar 2=data.tar（按成员号解）
    if load8(RAW) != 31 { eputs("mpkg: not gzip\n"); return 1; }
    write_tmp("/tmp/mpkg_apk_full", RAW, n);
    GZ_ONLY = 1;
    GZ_TGT = 1;
    if gunzip_file("/tmp/mpkg_apk_full", "/tmp/mpkg_apk_ctrl.tar") != 0 { eputs("mpkg: ctrl gunzip failed\n"); return 1; }
    GZ_TGT = 2;
    if gunzip_file("/tmp/mpkg_apk_full", "/tmp/mpkg_apk_data.tar") != 0 { eputs("mpkg: data gunzip failed\n"); return 1; }
    GZ_ONLY = 0;
    GZ_TGT = 1073741822;
    # control：.PKGINFO
    syscall(83, "/tmp/mpkg_ak", 493, 0);
    syscall(80, "/tmp/mpkg_ak", 0);
    tar_unpack("/tmp/mpkg_apk_ctrl.tar");
    syscall(80, "/", 0);
    let ctrl: [65536] byte;
    let r: i64 = read_file("/tmp/mpkg_ak/.PKGINFO", &ctrl, 65536);
    if r <= 0 { read_file("/tmp/mpkg_ak/./.PKGINFO", &ctrl, 65536); }
    ctrl_get(&ctrl, "pkgname", &PKG);
    ctrl_get(&ctrl, "pkgver", &VER);
    ctrl_get(&ctrl, "arch", &ARCH);
    if load8(&PKG) == 0 { eputs("mpkg: no pkgname\n"); return 1; }
    eputs("Installing "); eputs(&PKG); eputs(" "); eputs(&VER); eputs(" (apk)\n");
    tar_list_files("/tmp/mpkg_apk_data.tar");
    mkdir_p_dir(&ROOT);
    syscall(83, "/tmp/mpkg_ax", 493, 0);
    syscall(80, "/tmp/mpkg_ax", 0);
    tar_unpack("/tmp/mpkg_apk_data.tar");
    syscall(80, "/", 0);
    scpy(&MOVE_SRC, "/tmp/mpkg_ax/", 13);
    move_into_root();
    return db_record();
}
fn read_all(path: ptr, buf: ptr, cap: i64) -> i64 {
    let fd: i64 = fopen(path, 0, 0);
    if fd < 0 { return -1; }
    let got: i64 = 0;
    while 1 == 1 {
        let m: i64 = fread(fd, buf + got, 1048576);
        if m <= 0 { break; }
        got = got + m;
        if got > cap - 65536 { break; }
    }
    fclose(fd);
    return got;
}
fn gz_member(buf: ptr, n: i64, want: i64) -> i64 {
    let i: i64 = 0;
    let cnt: i64 = 0;
    while i + 2 < n {
        if load8(buf + i) == 31 {
            if load8(buf + i + 1) == 139 {
                if load8(buf + i + 2) == 8 {   # deflate
                    # tar 成员名首字节是 '0'(0x30) 或 '\0'（global header）
                    let nb: i64 = load8(buf + i + 10);
                    if nb == 48 || nb == 0 {
                        if cnt == want { return i; }
                        cnt = cnt + 1;
                    }
                }
            }
        }
        i = i + 1;
    }
    return -1;
}
fn slice_to(buf: ptr, a: i64, b: i64, path: ptr) -> i64 {
    let fd: i64 = fopen(path, 577, 420);
    if fd < 0 { return -1; }
    fwrite(fd, buf + a, b - a);
    fclose(fd);
    return 0;
}

# ---------------------------------------------------------------- list / remove / show
fn cmd_list() -> i64 {
    let n: i64 = db_load();
    if n <= 0 { eputs("mpkg: no packages installed\n"); return 0; }
    let i: i64 = 0;
    while i < n {
        if seql(DBB + i, "Package: ", 9) == 1 {
            let e: i64 = i + 9;
            while e < n {
                if load8(DBB + e) == 10 { break; }
                e = e + 1;
            }
            syscall(1, 1, DBB + i + 9, e - i - 9);
            eputs("\n");
        }
        i = i + 1;
    }
    return 0;
}
fn cmd_show(name: ptr) -> i64 {
    let n: i64 = db_load();
    if n <= 0 { eputs("mpkg: not installed\n"); return 1; }
    let key: [64] byte;
    scpy(&key, "Package: ", 9);
    scat(&key, name);
    let i: i64 = 0;
    while i < n {
        if seq(DBB + i, &key) == 1 {
            let s: i64 = i;
            let e: i64 = i;
            let nl2: i64 = 0;
            while e < n {
                if load8(DBB + e) == 10 {
                    nl2 = nl2 + 1;
                    if e + 1 < n {
                        if load8(DBB + e + 1) == 10 { e = e + 1; break; }
                    }
                    if e + 1 >= n { break; }
                }
                e = e + 1;
            }
            syscall(1, 1, DBB + s, e - s + 1);
            return 0;
        }
        i = i + 1;
    }
    eputs("mpkg: not installed\n");
    return 1;
}
fn cmd_remove(name: ptr) -> i64 {
    let n: i64 = db_load();
    if n <= 0 { eputs("mpkg: not installed\n"); return 1; }
    let key: [64] byte;
    scpy(&key, "Package: ", 9);
    scat(&key, name);
    let i: i64 = 0;
    let found: i64 = -1;
    while i < n {
        if seq(DBB + i, &key) == 1 { found = i; break; }
        i = i + 1;
    }
    if found < 0 { eputs("mpkg: not installed\n"); return 1; }
    # 从记录里取文件列表删除
    let e: i64 = found;
    let sec: i64 = 0;
    while e < n {
        if load8(DBB + e) == 10 {
            if e > 0 { if load8(DBB + e - 1) == 10 { if load8(DBB + e - 2) == 10 { break; } } }
        }
        e = e + 1;
    }
    # 找 Files:\n 段
    let j: i64 = found;
    let fl: i64 = -1;
    while j < e {
        if seq(DBB + j, "Files:\n") == 1 { fl = j + 7; break; }
        j = j + 1;
    }
    if fl >= 0 {
        while fl < e {
            let s: i64 = fl;
            while fl < e {
                if load8(DBB + fl) == 10 { break; }
                fl = fl + 1;
            }
            if fl > s {
                let dst: [1024] byte;
                let el: i64 = fl - s;
                root_sub(&dst, "/");
                scpy(&dst + strlen(&dst), DBB + s, el);
                store8(&dst + strlen(&ROOT) + 1 + el, 0);
                unlink(&dst);
            }
            fl = fl + 1;
        }
    }
    eputs("removed "); eputs(name); eputs("\n");
    # 从库里删记录
    DBN = 0;
    j = 0;
    while j < n {
        # 找记录边界：包记录到空行结束
        let rs: i64 = j;
        let re: i64 = j;
        while re < n {
            if load8(DBB + re) == 10 {
                if re + 1 < n { if load8(DBB + re + 1) == 10 { re = re + 1; break; } }
                if re == n - 1 { break; }
            }
            re = re + 1;
        }
        if seq(DBB + rs, &key) == 0 {
            scpy(DBB + DBN, DBB + rs, re - rs + 1);
            DBN = DBN + (re - rs + 1);
        }
        j = re + 1;
    }
    return db_save();
}

# ---------------------------------------------------------------- Mo 原生源
fn idx_path(out: ptr) -> i64 { return root_sub(out, "/var/lib/mpkg/Packages"); }
fn idx_load() -> i64 {
    let p: [512] byte;
    idx_path(&p);
    IDX_N = read_file(&p, IDX, 1048576);
    if IDX_N < 0 { IDX_N = 0; }
    store8(IDX + IDX_N, 0);
    return IDX_N;
}
fn idx_save() -> i64 {
    let p: [512] byte;
    idx_path(&p);
    mkdir_p_parent(&p);
    let fd: i64 = fopen(&p, 577, 420);
    if fd < 0 { eputs("mpkg: cannot write index\n"); return 1; }
    fwrite(fd, IDX, IDX_N);
    fclose(fd);
    return 0;
}
fn idx_count() -> i64 {
    let c: i64 = 0;
    let i: i64 = 0;
    while i < IDX_N {
        if load8(IDX + i) == 10 { c = c + 1; }
        i = i + 1;
    }
    return c;
}
fn idx_has(np: ptr, nl: i64) -> i64 {
    let i: i64 = 0;
    while i < IDX_N {
        let t: i64 = i;
        while t < IDX_N {
            if load8(IDX + t) == 9 || load8(IDX + t) == 10 { break; }
            t = t + 1;
        }
        if t - i == nl {
            let same: i64 = 1;
            let k: i64 = 0;
            while k < nl {
                if load8(IDX + i + k) != load8(np + k) { same = 0; }
                k = k + 1;
            }
            if same == 1 { return 1; }
        }
        while i < IDX_N {
            let c: i64 = load8(IDX + i);
            i = i + 1;
            if c == 10 { break; }
        }
    }
    return 0;
}
# 把一个源的 Packages（TSV）合并进 IDX：名字去重（先到先得），Filename 改写为完整 URL
fn idx_merge(buf: ptr, n: i64, base: ptr) -> i64 {
    let i: i64 = 0;
    while i < n {
        let e: i64 = i;
        while e < n {
            if load8(buf + e) == 10 { break; }
            e = e + 1;
        }
        if e > i {
            let t1: i64 = i;
            while t1 < e {
                if load8(buf + t1) == 9 { break; }
                t1 = t1 + 1;
            }
            if t1 < e {
                let j: i64 = i;
                let tabs: i64 = 0;
                let t4: i64 = 0 - 1;
                while j < e {
                    if load8(buf + j) == 9 {
                        tabs = tabs + 1;
                        if tabs == 4 { t4 = j + 1; }
                    }
                    j = j + 1;
                }
                if t4 > 0 {
                    if idx_has(buf + i, t1 - i) == 0 {
                        let k: i64 = i;
                        while k < t4 {
                            store8(IDX + IDX_N, load8(buf + k));
                            IDX_N = IDX_N + 1;
                            k = k + 1;
                        }
                        scpy(IDX + IDX_N, base, strlen(base));
                        IDX_N = IDX_N + strlen(base);
                        store8(IDX + IDX_N, 47);
                        IDX_N = IDX_N + 1;
                        let k2: i64 = t4;
                        while k2 < e {
                            store8(IDX + IDX_N, load8(buf + k2));
                            IDX_N = IDX_N + 1;
                            k2 = k2 + 1;
                        }
                        store8(IDX + IDX_N, 10);
                        IDX_N = IDX_N + 1;
                    }
                }
            }
        }
        i = e + 1;
    }
    store8(IDX + IDX_N, 0);
    return IDX_N;
}
fn cmd_update() -> i64 {
    let sp: [512] byte;
    root_sub(&sp, "/etc/mpkg/sources");
    let n: i64 = read_file(&sp, IDXS, 16384);
    if n <= 0 { eputs("mpkg: no sources configured (ROOT/etc/mpkg/sources)\n"); return 1; }
    IDX_N = 0;
    let i: i64 = 0;
    let got: i64 = 0;
    while i < n {
        let e: i64 = i;
        while e < n {
            if load8(IDXS + e) == 10 { break; }
            e = e + 1;
        }
        if e > i {
            if load8(IDXS + e - 1) == 13 { store8(IDXS + e - 1, 0); }
            store8(IDXS + e, 0);
            let base: ptr = IDXS + i;
            if load8(base) != 35 {
                scpy(&URLB, base, strlen(base));
                scat(&URLB, "/Packages");
                scpy(TMPA, "/tmp/mpkg_idx.tmp", 18);
                let nb: i64 = net_fetch(&URLB, TMPA);
                if nb < 0 {
                    eputs("mpkg: source unreachable: "); eputs(base); eputs("\n");
                } else {
                    eputs("Get:"); eputs(&URLB); eputs("\n");
                    let tn: i64 = read_file(TMPA, RAW, 8388608);
                    if tn > 0 { IDX_N = idx_merge(RAW, tn, base); got = 1; }
                }
            }
        }
        i = e + 1;
    }
    if got == 0 { eputs("mpkg: no usable source\n"); return 1; }
    idx_save();
    eputs("Index: "); eputs(itoa(idx_count())); eputs(" packages\n");
    return 0;
}
fn cmd_available() -> i64 {
    idx_load();
    if IDX_N == 0 { eputs("mpkg: index empty — run 'mpkg update' first\n"); return 1; }
    let i: i64 = 0;
    while i < IDX_N {
        let c: i64 = load8(IDX + i);
        if c == 9 { syscall(1, 1, &SPB, 1, 0, 0, 0); } else { syscall(1, 1, IDX + i, 1, 0, 0, 0); }
        i = i + 1;
    }
    return 0;
}
fn index_find(name: ptr) -> i64 {
    let nl: i64 = strlen(name);
    let i: i64 = 0;
    while i < IDX_N {
        let e: i64 = i;
        while e < IDX_N {
            if load8(IDX + e) == 10 { break; }
            e = e + 1;
        }
        let t: i64 = i;
        while t < e {
            if load8(IDX + t) == 9 { break; }
            t = t + 1;
        }
        if t - i == nl {
            if seql(IDX + i, name, nl) == 1 { return index_parse(i, e, t); }
        }
        i = e + 1;
    }
    return 0;
}
fn index_parse(ls: i64, le: i64, t1: i64) -> i64 {
    # r15 格式：name\tversion\tsize\tsha256\tfilename（5 段 4 tab）
    let t2: i64 = t1 + 1;
    while t2 < le {
        if load8(IDX + t2) == 9 { break; }
        t2 = t2 + 1;
    }
    let t3: i64 = t2 + 1;
    while t3 < le {
        if load8(IDX + t3) == 9 { break; }
        t3 = t3 + 1;
    }
    let t4: i64 = t3 + 1;
    while t4 < le {
        if load8(IDX + t4) == 9 { break; }
        t4 = t4 + 1;
    }
    # 数 tab 判格式：4 tab=5 段新格式（name\tver\tsize\tsha\tfile）
    let tabs: i64 = 0;
    let j: i64 = ls;
    while j < le {
        if load8(IDX + j) == 9 { tabs = tabs + 1; }
        j = j + 1;
    }
    if tabs == 4 {
        # name<t1>ver<t2>size<t3>sha<t4>URL（t1..t4 均停在 tab 处）
        scpy(&F_VER, IDX + t1 + 1, t2 - t1 - 1);
        F_SIZE = dec_read(IDX + t2 + 1, t3 - t2 - 1);
        scpy(&F_SHA, IDX + t3 + 1, t4 - t3 - 1);
        scpy(&F_URL, IDX + t4 + 1, le - t4 - 1);
        return 1;
    }
    # 兼容旧 4 段格式（name\tsize\tsha\tfile，无版本）
    F_SIZE = dec_read(IDX + t2 + 1, t3 - t2 - 1);
    scpy(&F_SHA, IDX + t3 + 1, t4 - t3 - 1);
    scpy(&F_URL, IDX + t4 + 1, le - t4 - 1);
    return 1;
}
fn file_sha256(path: ptr, out: ptr) -> i64 {
    let n: i64 = read_file(path, RAW, 8388608);
    if n < 0 { return 0 - 1; }
    sha256_hex(RAW, n, out);
    return n;
}
fn sha_ok(dl: ptr) -> i64 {
    if load8(&F_SHA) == 0 { return 1; }
    let r: i64 = file_sha256(dl, &HEXB);
    if r < 0 { eputs("mpkg: cannot hash download\n"); return 0; }
    if seql(&HEXB, &F_SHA, 64) == 1 { return 1; }
    eputs("mpkg: SHA256 mismatch (expect "); eputs(&F_SHA); eputs(" got "); eputs(&HEXB); eputs(")\n");
    return 0;
}
fn files_drop(name: ptr) -> i64 {
    let i: i64 = 0;
    let n2: i64 = 0;
    while i < FILES_N {
        let f: ptr = &FILES + i;
        if seq(f, name) == 0 {
            scpy(FILES2 + n2, f, strlen(f));
            n2 = n2 + strlen(f) + 1;
        }
        i = i + strlen(f) + 1;
    }
    scpy(&FILES, FILES2, n2);
    FILES_N = n2;
    return 0;
}

# ================================================================ r14 mo 包 2.0
# 版本策略（ver_cmp）+ Ed25519 签名（keys.pub 多公钥）+ key 管理 + build
var SIGHEX: [160] byte = 0;
var V_MSG: [65536] byte = 0;
var V_SIG: [64] byte = 0;
var V_PK: [32] byte = 0;
var V_SK: [32] byte = 0;
var V_KEYS: [16384] byte = 0;
var V_OLDV: [128] byte = 0;
var V_TMP: [4096] byte = 0;
var V_TMP2: [4096] byte = 0;
var V_ALLOW_UN: i64 = 0;
var V_FORCE: i64 = 0;
var V_FL: [65536] byte = 0;    # build 文件相对路径区（NUL 分隔）
var V_FLN: i64 = 0;
var V_FP: [1024] i64 = 0;      # 指针数组（tar_pack 用）
var V_FM: [1024] i64 = 0;      # r14: 每文件 mode（420/493）
var V_FC: i64 = 0;             # r14: build 文件计数
var V_Q: [16384] byte = 0;     # BFS 目录队列（NUL 分隔，绝对路径）
var V_QL: i64 = 0;
var V_HEX: [128] byte = 0;

fn hex2bin(h: i64, out: i64) -> i64 {
    let n: i64 = strlen(h);
    let i: i64 = 0;
    while i * 2 + 1 < n {
        let c1: i64 = load8(h + i * 2);
        let c2: i64 = load8(h + i * 2 + 1);
        let v1: i64 = 0;
        let v2: i64 = 0;
        if c1 >= 97 { v1 = c1 - 87; }
        if c1 < 97 { v1 = c1 - 48; }
        if c2 >= 97 { v2 = c2 - 87; }
        if c2 < 97 { v2 = c2 - 48; }
        store8(out + i, v1 * 16 + v2);
        i = i + 1;
    }
    return i;
}

fn bin2hex(b: i64, out: i64, n: i64) -> i64 {
    let i: i64 = 0;
    while i < n {
        let v: i64 = load8(b + i) & 255;
        let hi: i64 = v >> 4;
        let lo: i64 = v & 15;
        let c1: i64 = 48;
        let c2: i64 = 48;
        if hi > 9 { c1 = hi + 87; }
        if hi < 10 { c1 = hi + 48; }
        if lo > 9 { c2 = lo + 87; }
        if lo < 10 { c2 = lo + 48; }
        store8(out + i * 2, c1);
        store8(out + i * 2 + 1, c2);
        i = i + 1;
    }
    store8(out + n * 2, 0);
    return 0;
}

# 版本比较：数字段按数值比，字符段按 ASCII 比；-1/0/1
fn ver_cmp(a: i64, b: i64) -> i64 {
    let ia: i64 = 0;
    let ib: i64 = 0;
    while 1 == 1 {
        let na: i64 = 0;
        let nb: i64 = 0;
        let da: i64 = 0;
        let db: i64 = 0;
        while 1 == 1 {
            let c: i64 = load8(a + ia);
            if c < 48 { break; }
            if c > 57 { break; }
            na = na * 10 + c - 48;
            da = 1;
            ia = ia + 1;
        }
        while 1 == 1 {
            let c: i64 = load8(b + ib);
            if c < 48 { break; }
            if c > 57 { break; }
            nb = nb * 10 + c - 48;
            db = 1;
            ib = ib + 1;
        }
        if da == 1 {
            if db == 1 {
                if na != nb {
                    if na < nb { return 0 - 1; }
                    return 1;
                }
            }
        }
        if da == 1 {
            if db == 0 { return 1; }
        }
        if da == 0 {
            if db == 1 { return 0 - 1; }
        }
        if da == 0 {
            if db == 0 {
                let ca: i64 = load8(a + ia);
                let cb: i64 = load8(b + ib);
                if ca == 0 {
                    if cb == 0 { return 0; }
                    return 0 - 1;
                }
                if cb == 0 { return 1; }
                if ca != cb {
                    if ca < cb { return 0 - 1; }
                    return 1;
                }
                ia = ia + 1;
                ib = ib + 1;
            }
        }
        # 数字段后跳分隔符 '.'
        let ca2: i64 = load8(a + ia);
        if ca2 == 46 { ia = ia + 1; }
        let cb2: i64 = load8(b + ib);
        if cb2 == 46 { ib = ib + 1; }
        # 两边都到头且刚跳过/无分隔 → 若都已 NUL 则相等（上面字符分支已处理 0/0）
        let ea: i64 = load8(a + ia);
        let eb: i64 = load8(b + ib);
        if ea == 0 {
            if eb == 0 { return 0; }
        }
    }
    return 0;
}

# 精确条目匹配："Package: <name>\n" 整行匹配（防 foo/foobar 前缀误伤）
fn db_find_entry(name: i64) -> i64 {
    let key: [256] byte;
    scpy(&key, "Package: ", 9);
    scat(&key, name);
    let kl: i64 = strlen(&key);
    let n: i64 = DBN;
    let i: i64 = 0;
    let found: i64 = 0 - 1;
    while i < n {
        if seq(DBB + i, &key) == 1 {
            if load8(DBB + i + kl) == 10 { found = i; break; }
        }
        i = i + 1;
    }
    return found;
}

# 已装版本查询：0=已装(out 填版本串)  -1=未装
fn installed_ver(name: i64, out: i64) -> i64 {
    let n: i64 = db_load();
    DBN = n;
    if n < 0 { return 0 - 1; }
    if n == 0 { return 0 - 1; }
    let found: i64 = db_find_entry(name);
    if found < 0 { return 0 - 1; }
    let j: i64 = found;
    let vl: i64 = 0 - 1;
    while j < n {
        # 条目边界：空行（\n\n）或下一条 Package: 
        if load8(DBB + j) == 10 {
            if j + 1 < n {
                if load8(DBB + j + 1) == 10 { break; }
            }
        }
        if seq(DBB + j, "Package: ") == 1 {
            if j > found { break; }
        }
        if seq(DBB + j, "Version: ") == 1 { vl = j + 9; break; }
        j = j + 1;
    }
    if vl < 0 { return 0 - 1; }
    let k: i64 = 0;
    while 1 == 1 {
        let c: i64 = load8(DBB + vl + k);
        if c == 10 { break; }
        if c == 0 { break; }
        store8(out + k, c);
        k = k + 1;
    }
    store8(out + k, 0);
    return 0;
}

# control 去掉 Signature 行（整个 LF 行），结果进 out，返回长度
fn ctrl_strip_sig(txt: i64, out: i64) -> i64 {
    let i: i64 = 0;
    let o: i64 = 0;
    while 1 == 1 {
        let c: i64 = load8(txt + i);
        if c == 0 { break; }
        if seq(txt + i, "Signature:") == 1 {
            # 跳到行尾
            while 1 == 1 {
                let c2: i64 = load8(txt + i);
                if c2 == 10 { break; }
                if c2 == 0 { break; }
                i = i + 1;
            }
            i = i + 1;
            continue;
        }
        store8(out + o, c);
        o = o + 1;
        i = i + 1;
    }
    store8(out + o, 0);
    return o;
}

fn keys_path(out: i64) -> i64 {
    let rl: i64 = strlen(&ROOT);
    scpy(out, &ROOT, rl);
    scpy(out + rl, "/etc/mpkg/keys.pub", 18);
    return 0;
}

# 逐行读 keys.pub 公钥（64 hex/行），任一验签通过返回 0，全败 -1
fn keys_verify(msg: i64, mlen: i64) -> i64 {
    ed_init();
    let kp: [512] byte;
    keys_path(&kp);
    let kn: i64 = read_file(&kp, &V_KEYS, 16384);
    if kn <= 0 { return 0 - 1; }
    let i: i64 = 0;
    while i < kn {
        # 一行 hex
        let l: i64 = 0;
        while 1 == 1 {
            if i + l >= kn { break; }
            let c: i64 = load8(&V_KEYS + i + l);
            if c == 10 { break; }
            if c == 13 { break; }
            if c == 0 { break; }
            l = l + 1;
        }
        if l == 64 {
            scpy(&V_TMP, &V_KEYS + i, l);
            hex2bin(&V_TMP, &V_PK);
            let vr: i64 = ed_verify(&V_PK, msg, mlen, &V_SIG);
            if vr == 1 { return 0; }
        }
        i = i + l + 1;
    }
    return 0 - 1;
}

# mpkg keygen <sk-file> [pk-file]：urandom 32B 私钥 → ed25519 公钥
fn cmd_keygen() -> i64 {
    if argc() < 3 { eputs("usage: mpkg keygen <sk-file> [pk-file]\n"); return 2; }
    let uf: i64 = fopen("/dev/urandom", 0, 0);
    if uf < 0 { eputs("mpkg: cannot open /dev/urandom\n"); return 1; }
    let rn: i64 = syscall(0, uf, &V_SK, 32);
    syscall(3, uf, 0, 0, 0, 0, 0);
    if rn != 32 { eputs("mpkg: urandom short read\n"); return 1; }
    ed_init();
    let pr: i64 = ed_pubkey(&V_SK, &V_PK);
    if pr != 0 { eputs("mpkg: ed_pubkey failed\n"); return 1; }
    let skf: i64 = fopen(argv(2), 577, 420);
    if skf < 0 { eputs("mpkg: cannot write "); eputs(argv(2)); eputs("\n"); return 1; }
    bin2hex(&V_SK, &V_HEX, 32);
    fwrite(skf, &V_HEX, 64);
    fwrite(skf, "\n", 1);
    fclose(skf);
    let pkp: [544] byte;
    if argc() >= 4 {
        scpy(&pkp, argv(3), strlen(argv(3)));
    } else {
        scpy(&pkp, argv(2), strlen(argv(2)));
        scat(&pkp, ".pub");
    }
    let pf: i64 = fopen(&pkp, 577, 420);
    if pf < 0 { eputs("mpkg: cannot write "); eputs(&pkp); eputs("\n"); return 1; }
    bin2hex(&V_PK, &V_HEX, 32);
    fwrite(pf, &V_HEX, 64);
    fwrite(pf, "\n", 1);
    fclose(pf);
    eputs("keypair written: "); eputs(argv(2)); eputs(" + "); eputs(&pkp); eputs("\n");
    return 0;
}

# mpkg key add <pk-file>：公钥追加进 $ROOT/etc/mpkg/keys.pub
fn cmd_key_add() -> i64 {
    if argc() < 4 { eputs("usage: mpkg key add <pk-file>\n"); return 2; }
    let n: i64 = read_file(argv(3), &V_TMP, 4096);
    if n < 64 { eputs("mpkg: bad pubkey file\n"); return 1; }
    # 第一行（trim）
    let l: i64 = 0;
    while 1 == 1 {
        if l >= n { break; }
        let c: i64 = load8(&V_TMP + l);
        if c == 10 { break; }
        if c == 13 { break; }
        l = l + 1;
    }
    if l != 64 { eputs("mpkg: pubkey must be 64 hex chars (got "); eputs(itoa(l)); eputs(" n="); eputs(itoa(n)); eputs(")\n"); return 1; }
    scpy(&V_HEX, &V_TMP, l);
    store8(&V_HEX + l, 0);
    let kp: [512] byte;
    keys_path(&kp);
    mkdir_p_parent(&kp);
    let fd: i64 = fopen(&kp, 1089, 420);
    if fd < 0 { eputs("mpkg: cannot open keys.pub\n"); return 1; }
    syscall(8, fd, 0, 2, 0, 0, 0);   # lseek(fd, 0, SEEK_END=2) 追加
    fwrite(fd, &V_HEX, 64);
    fwrite(fd, "\n", 1);
    fclose(fd);
    eputs("key added: "); eputs(argv(3)); eputs(" -> "); eputs(&kp); eputs("\n");
    return 0;
}

fn cmd_key_list() -> i64 {
    let kp: [512] byte;
    keys_path(&kp);
    let n: i64 = read_file(&kp, &V_KEYS, 16384);
    if n <= 0 { eputs("no trusted keys in "); eputs(&kp); eputs("\n"); return 0; }
    let i: i64 = 0;
    let idx: i64 = 1;
    while i < n {
        let l: i64 = 0;
        while 1 == 1 {
            if i + l >= n { break; }
            let c: i64 = load8(&V_KEYS + i + l);
            if c == 10 { break; }
            if c == 0 { break; }
            l = l + 1;
        }
        if l > 0 {
            scpy(&V_TMP, &V_KEYS + i, l);
            eputs("key ");
            eputs(itoa(idx));
            eputs(": ");
            eputs(&V_TMP);
            eputs("\n");
        }
        i = i + l + 1;
        idx = idx + 1;
    }
    return 0;
}

# build 文件收集（BFS 队列，避免嵌套目录遍历互踩 d_buf）
fn build_collect(base: i64) -> i64 {
    V_QL = strlen(base);
    scpy(&V_Q, base, V_QL);
    store8(&V_Q + V_QL, 0);
    V_QL = V_QL + 1;
    V_FLN = 0;
    V_FC = 0;
    let qp: i64 = 0;
    while qp < V_QL {
        let cur: [4096] byte;
        let cl: i64 = 0;
        while load8(&V_Q + qp + cl) != 0 {
            store8(&cur + cl, load8(&V_Q + qp + cl));
            cl = cl + 1;
        }
        store8(&cur + cl, 0);
        qp = qp + cl + 1;
        let dr: i64 = dir_open(&cur);
        if dr < 0 { continue; }
        let nm: [512] byte;
        let ty: [1] i64;
        while 1 == 1 {
            let got: i64 = dir_next(&nm, &ty);
            if got == 0 { break; }
            # 相对路径 = cur + "/" + nm（相对 base）
            let rel: [4096] byte;
            # cur 以 base 开头：跳过 base 前缀（含其后的 /）
            let boff: i64 = strlen(base);
            if boff > 0 { boff = boff + 1; }   # 跳过 '/'
            let rl: i64 = cl - boff;
            if rl < 0 { rl = 0; }
            let j: i64 = 0;
            while j < rl {
                store8(&rel + j, load8(&cur + boff + j));
                j = j + 1;
            }
            if rl > 0 {
                store8(&rel + rl, 47);
                rl = rl + 1;
            }
            let nl: i64 = strlen(&nm);
            let k: i64 = 0;
            while k < nl {
                store8(&rel + rl + k, load8(&nm + k));
                k = k + 1;
            }
            store8(&rel + rl + nl, 0);
            if ty[0] == 4 {
                # 子目录入队（绝对路径）
                let ap: i64 = 0;
                let al: i64 = cl;
                scpy(&V_TMP2, &cur, cl);
                store8(&V_TMP2 + cl, 47);
                scpy(&V_TMP2 + cl + 1, &nm, nl);
                al = cl + 1 + nl;
                store8(&V_TMP2 + al, 0);
                scpy(&V_Q + V_QL, &V_TMP2, al + 1);
                V_QL = V_QL + al + 1;
            }
            if ty[0] == 8 {
                # 文件进列表（相对路径）+ r14 mode（可执行位保留）
                let fl: i64 = rl + nl;
                scpy(&V_FL + V_FLN, &rel, fl + 1);
                # 绝对路径算 mode
                scpy(&V_TMP2, &cur, cl);
                store8(&V_TMP2 + cl, 47);
                scpy(&V_TMP2 + cl + 1, &nm, nl);
                store8(&V_TMP2 + cl + 1 + nl, 0);
                let sm: i64 = stat_mode(&V_TMP2);
                let fm: i64 = 420;
                let xb: i64 = sm & 64;
                if xb != 0 { fm = 493; }   # owner 可执行 → 0755
                store64(&V_FM + V_FC * 8, fm);
                V_FC = V_FC + 1;
                V_FLN = V_FLN + fl + 1;
            }
        }
        dir_close();
    }
    # 指针数组
    let n: i64 = 0;
    let i: i64 = 0;
    while i < V_FLN {
        let p: i64 = &V_FL + i;
        store64(&V_FP + n * 8, p);
        n = n + 1;
        i = i + strlen(&V_FL + i) + 1;
    }
    return n;
}

# r14: 带权限的 tar 打包（build 专用；tar_pack 硬编码 0644 会丢可执行位）
fn mo_tar_pack(out: i64, files: i64, modes: i64, n: i64) -> i64 {
    let fd: i64 = fopen(out, 577, 420);
    if fd < 0 { return 0 - 1; }
    let hdr: [512] byte = 0;
    let body: [65536] byte = 0;
    let i: i64 = 0;
    while i < n {
        let path: i64 = load64(files + i * 8);
        let md: i64 = load64(modes + i * 8);
        let sz: i64 = read_file(path, &body, 65536);
        if sz < 0 { fclose(fd); return 0 - 2; }
        let hr: i64 = tar_hdr(&hdr, path, sz, md);
        fwrite(fd, &hdr, 512);
        if sz > 0 { fwrite(fd, &body, sz); }
        let pad: i64 = (512 - (sz & 511)) & 511;
        if pad > 0 { fwrite(fd, &zeros, pad); }
        i = i + 1;
    }
    let z: i64 = 0;
    while z < 512 { store8(&hdr + z, 0); z = z + 1; }
    fwrite(fd, &hdr, 512);
    fwrite(fd, &hdr, 512);
    fclose(fd);
    return 0;
}

# mpkg build <dir> --key <sk-file>：签名 control → tar → gzip → <Pkg>-<Ver>.mo
fn cmd_build() -> i64 {
    # 参数解析：build <dir> --key <sk>
    let dir: ptr = argv(2);
    let skf: ptr = "";
    let i: i64 = 2;
    while i < argc() {
        if seq(argv(i), "--key=") == 1 { skf = argv(i) + 6; }
        i = i + 1;
    }
    # dir 与 --key= 分开
    let di: i64 = 2;
    while di < argc() {
        if seq(argv(di), "--key=") == 0 {
            if di != 2 { dir = argv(di); }
        }
        di = di + 1;
    }
    if load8(skf) == 0 { eputs("mpkg: build needs --key=<sk-hex-file>\n"); return 2; }
    # control 路径
    let cp: [4160] byte;
    scpy(&cp, dir, strlen(dir));
    scat(&cp, "/control");
    let n: i64 = read_file(&cp, CTRLB, 65536);
    if n <= 0 { eputs("mpkg: missing "); eputs(&cp); eputs("\n"); return 1; }
    store8(CTRLB + n, 0);
    ctrl_get(CTRLB, "Package", &PKG);
    ctrl_get(CTRLB, "Version", &VER);
    if load8(&PKG) == 0 { eputs("mpkg: control missing Package\n"); return 1; }
    # 签名（strip 后全文）
    let ml: i64 = ctrl_strip_sig(CTRLB, &V_MSG);
    let sn: i64 = read_file(skf, &V_TMP, 4096);
    if sn < 64 { eputs("mpkg: bad sk file\n"); return 1; }
    let l: i64 = 0;
    while 1 == 1 {
        if l >= sn { break; }
        let c: i64 = load8(&V_TMP + l);
        if c == 10 { break; }
        if c == 13 { break; }
        l = l + 1;
    }
    scpy(&V_HEX, &V_TMP, l);
    store8(&V_HEX + l, 0);
    hex2bin(&V_HEX, &V_SK);
    ed_init();
    let sr: i64 = ed_sign(&V_SK, &V_MSG, ml, &V_SIG);
    if sr != 0 { eputs("mpkg: ed_sign failed\n"); return 1; }
    bin2hex(&V_SIG, &V_HEX, 64);
    # control 重写：原文 + Signature 行（原已有 Signature 行则先去掉）
    let ml2: i64 = ctrl_strip_sig(CTRLB, &V_MSG);
    scpy(&V_TMP2, &V_MSG, ml2);
    let s2: i64 = ml2;
    scpy(&V_TMP2 + s2, "Signature: ", 11);
    s2 = s2 + 11;
    scpy(&V_TMP2 + s2, &V_HEX, 128);
    s2 = s2 + 128;
    store8(&V_TMP2 + s2, 10);
    s2 = s2 + 1;
    store8(&V_TMP2 + s2, 0);
    let cf: i64 = fopen(&cp, 577, 420);
    if cf < 0 { eputs("mpkg: cannot write control\n"); return 1; }
    fwrite(cf, &V_TMP2, s2);
    fclose(cf);
    # 收集 + tar + gzip
    let fn_: i64 = build_collect(dir);
    if fn_ < 2 { eputs("mpkg: build dir too empty\n"); return 1; }
    scpy(&V_TMP, dir, strlen(dir));
    let dlen: i64 = strlen(dir);
    let cr: i64 = syscall(80, dir, 0, 0, 0, 0, 0);   # chdir dir
    if cr != 0 { eputs("mpkg: chdir failed\n"); return 1; }
    let tp: i64 = mo_tar_pack("/tmp/mpkg_build.tar", &V_FP, &V_FM, fn_);
    if tp != 0 { eputs("mpkg: tar_pack failed rc="); eputs(itoa(tp)); eputs(" files="); eputs(itoa(fn_)); eputs("\n"); syscall(80, "/", 0, 0, 0, 0, 0); return 1; }
    syscall(80, "/", 0, 0, 0, 0, 0);
    let gz: i64 = gzip_file("/tmp/mpkg_build.tar", "/tmp/mpkg_build.gz");
    if gz != 0 { eputs("mpkg: gzip failed\n"); return 1; }
    # 输出名
    let out: [4160] byte;
    let on: i64 = strlen(&PKG);
    scpy(&out, &PKG, on);
    store8(&out + on, 45);
    on = on + 1;
    let vl2: i64 = strlen(&VER);
    scpy(&out + on, &VER, vl2);
    on = on + vl2;
    store8(&out + on, 46);
    store8(&out + on + 1, 109);
    store8(&out + on + 2, 111);
    store8(&out + on + 3, 0);
    let full: [4300] byte;
    scpy(&full, "/tmp/", 5);
    let fl: i64 = 5;
    let ol: i64 = strlen(&out);
    scpy(&full + fl, &out, ol);
    fl = fl + ol;
    store8(&full + fl, 0);
    let rr: i64 = syscall(82, "/tmp/mpkg_build.gz", &full, 0, 0, 0, 0);
    if rr != 0 { eputs("mpkg: rename failed rc="); eputs(itoa(rr)); eputs("\n"); }
    eputs("built: "); eputs(&out); eputs(" ("); 
    eputs(itoa(fn_));
    eputs(" files, signed)\n");
    return 0;
}


# .mo 原生包：tar(.gz) = ./control + 根相对文件
fn install_mo(pkg: ptr) -> i64 {
    net_heapinit();   # r14: ed25519 大数运算需扩池
    FILES_N = 0;
    store8(&FILES, 0);
    let fd: i64 = fopen(pkg, 0, 0);
    if fd < 0 { eputs("mpkg: cannot open "); eputs(pkg); eputs("\n"); return 1; }
    let m: [2] byte;
    fread(fd, &m, 2);
    fclose(fd);
    scpy(&MO_TAR, pkg, strlen(pkg));
    if load8(&m) == 31 {
        if gunzip_file(pkg, "/tmp/mpkg_mo.tar") != 0 { eputs("mpkg: gunzip failed\n"); return 1; }
        scpy(&MO_TAR, "/tmp/mpkg_mo.tar", 16);
    }
    syscall(83, "/tmp/mpkg_mx", 493, 0, 0, 0, 0);
    # tar_unpack 不建父目录：先扫 tar 名单，按名单建好目录树再解包
    tar_list_files(&MO_TAR);
    let di: i64 = 0;
    while di < FILES_N {
        let df: ptr = &FILES + di;
        scpy(TMPB, "/tmp/mpkg_mx/", 13);
        scat(TMPB, df);
        mkdir_p_parent(TMPB);
        di = di + strlen(df) + 1;
    }
    syscall(80, "/tmp/mpkg_mx", 0, 0, 0, 0, 0);
    tar_unpack(&MO_TAR);
    syscall(80, "/", 0, 0, 0, 0, 0);
    read_file("/tmp/mpkg_mx/control", CTRLB, 65536);
    if load8(CTRLB) == 0 { read_file("/tmp/mpkg_mx/./control", CTRLB, 65536); }
    ctrl_get(CTRLB, "Package", &PKG);
    ctrl_get(CTRLB, "Version", &VER);
    ctrl_get(CTRLB, "Architecture", &ARCH);
    if load8(&PKG) == 0 { eputs("mpkg: no Package field\n"); return 1; }
    # ---- r14: 签名校验（Ed25519，keys.pub 多公钥）----
    ctrl_get(CTRLB, "Signature", &SIGHEX);
    let sl: i64 = strlen(&SIGHEX);
    if sl != 128 {
        if V_ALLOW_UN == 1 {
            eputs("mpkg: WARNING: unsigned package (--allow-unsigned)\n");
        } else {
            eputs("mpkg: unsigned package rejected (--allow-unsigned to override)\n"); return 1;
        }
    }
    if sl == 128 {
        let ml: i64 = ctrl_strip_sig(CTRLB, &V_MSG);
        hex2bin(&SIGHEX, &V_SIG);
        let vr: i64 = keys_verify(&V_MSG, ml);
        if vr != 0 { eputs("mpkg: signature verification FAILED (no trusted key matches)\n"); return 1; }
        eputs("mpkg: signature OK\n");
    }
    # ---- r14: 版本策略（升级/覆盖/降级）----
    let iv: i64 = installed_ver(&PKG, &V_OLDV);
    if iv == 0 {
        let cv: i64 = ver_cmp(&VER, &V_OLDV);
        if cv > 0 {
            eputs("Upgrading "); eputs(&PKG); eputs(": "); eputs(&V_OLDV); eputs(" -> "); eputs(&VER); eputs("\n");
        }
        if cv == 0 {
            eputs("Reinstalling (overwriting) "); eputs(&PKG); eputs(" "); eputs(&VER); eputs("\n");
        }
        if cv < 0 {
            if V_FORCE == 0 {
                eputs("mpkg: installed version "); eputs(&V_OLDV); eputs(" is newer than "); eputs(&VER); eputs(" (--force to downgrade)\n"); return 1;
            }
            eputs("Downgrading "); eputs(&PKG); eputs(": "); eputs(&V_OLDV); eputs(" -> "); eputs(&VER); eputs("\n");
        }
    }
    if iv < 0 {
        eputs("Installing "); eputs(&PKG); eputs(" "); eputs(&VER); eputs(" ("); eputs(&ARCH); eputs(")\n");
    }
    files_drop("control");
    scpy(&MOVE_SRC, "/tmp/mpkg_mx/", 13);
    move_into_root();
    return db_record();
}

# ---------------------------------------------------------------- main
fn main() -> i64 {
    if argc() < 2 { eputs("mpkg (motoko LTS) — deb/apk/mo package manager (multi-source)\nusage: mpkg install <file.deb|file.apk|file.mo|NAME|http://...>\n       mpkg update | available | list | show NAME | remove NAME\n       mpkg keygen <sk-file> | key add <pk-file> | key list\n       mpkg build <dir> --key=<sk-file>   (.mo 包构建：Ed25519 签名)\n       (install: --allow-unsigned 豁免验签, --force 允许降级/覆盖)\n       (install 支持 --root DIR，默认 /tmp/motoko-root)\n"); return 2; }
    # 全局扫描 --root=（install/list/show/remove/update/available 都支持）
    let ai: i64 = 1;
    while ai < argc() {
        if seq(argv(ai), "--root=") == 1 { scpy(&ROOT, argv(ai) + 7, strlen(argv(ai)) - 7); }
        ai = ai + 1;
    }
    let cmd: ptr = argv(1);
    # r14 flags（install/build 全局）
    let fi: i64 = 1;
    while fi < argc() {
        if seql(argv(fi), "--allow-unsigned", 15) == 1 { V_ALLOW_UN = 1; }
        if seql(argv(fi), "--force", 7) == 1 { V_FORCE = 1; }
        fi = fi + 1;
    }
    if seql(cmd, "keygen", 6) == 1 { return cmd_keygen(); }
    if seql(cmd, "build", 5) == 1 { return cmd_build(); }
    if argc() >= 3 {
        if seql(cmd, "key", 3) == 1 {
            if seql(argv(2), "add", 3) == 1 { return cmd_key_add(); }
            if seql(argv(2), "list", 4) == 1 { return cmd_key_list(); }
            eputs("usage: mpkg key add <pk-file> | mpkg key list\n"); return 2;
        }
    }
    if seq(cmd, "update") == 1 { net_heapinit(); return cmd_update(); }
    if seq(cmd, "available") == 1 { return cmd_available(); }
    if seq(cmd, "install") == 1 {
        if argc() < 3 { eputs("mpkg: install needs a file or package name\n"); return 2; }
        let i: i64 = 2;
        let f: ptr = argv(2);
        while i < argc() {
            let fl2: i64 = seql(argv(i), "--force", 7);
            let al2: i64 = seql(argv(i), "--allow-unsigned", 15);
            if fl2 == 0 { if al2 == 0 {
                if seq(argv(i), "--root=") == 0 { f = argv(i); }
            } }
            i = i + 1;
        }
        # 软件源 URL 直装：mpkg install http://host[:port]/path/to/pkg.(deb|apk|mo)
        if seql(f, "http://", 7) == 1 {
            net_heapinit();
            # 按远端后缀决定本地文件名与分发
            let ul: i64 = strlen(f);
            let ext: i64 = 0;   # 0=deb 1=apk 2=mo
            if ul > 4 {
                if seql(f + ul - 4, ".apk", 4) == 1 { ext = 1; }
                if seql(f + ul - 4, ".mo", 3) == 1 { ext = 2; }
            }
            let dl: i64 = &DL_PATH;
            scpy(dl, "/tmp/mpkg_dl.deb", 17);
            if ext == 1 { scpy(dl, "/tmp/mpkg_dl.apk", 17); }
            if ext == 2 { scpy(dl, "/tmp/mpkg_dl.mo", 16); }
            eputs("Fetching "); eputs(f); eputs("\n");
            let nb: i64 = net_fetch(f, dl);
            if nb < 0 { eputs("mpkg: download failed\n"); return 1; }
            eputs("Downloaded "); eputs(itoa(nb)); eputs(" bytes\n");
            if ext == 1 { return install_apk(dl); }
            if ext == 2 { return install_mo(dl); }
            return install_deb(dl);
        }
        let t: [8] byte;
        scpy(&t, f + strlen(f) - 4, 4);
        let isf: i64 = 0;
        let flen: i64 = strlen(f);
        if seql(&t, ".deb", 4) == 1 { return install_deb(f); }
        if seql(&t, ".apk", 4) == 1 { return install_apk(f); }
        if seql(f + flen - 3, ".mo", 3) == 1 { return install_mo(f); }
        # 原生源按名安装：mpkg install NAME（查索引 → 下载 → 校验 → 安装）
        net_heapinit();
        idx_load();
        if IDX_N == 0 { eputs("mpkg: no index — run 'mpkg update' first\n"); return 1; }
        if index_find(f) != 1 { eputs("mpkg: not found in index: "); eputs(f); eputs("\n"); return 1; }
        # r15: 源升级语义——已装且版本不更新则跳过/拒绝
        let ivs: i64 = installed_ver(f, &V_OLDV);
        if ivs == 0 {
            if load8(&F_VER) != 0 {
                let cvs: i64 = ver_cmp(&F_VER, &V_OLDV);
                if cvs == 0 { eputs("mpkg: "); eputs(f); eputs(" "); eputs(&F_VER); eputs(" already installed\n"); return 0; }
                if cvs < 0 {
                    if V_FORCE == 0 { eputs("mpkg: index version "); eputs(&F_VER); eputs(" is older than installed "); eputs(&V_OLDV); eputs("\n"); return 1; }
                }
            }
        }
        eputs("Fetching "); eputs(&F_URL); eputs("\n");
        scpy(&DL_PATH, "/tmp/mpkg_dl.mo", 16);
        let ul2: i64 = strlen(&F_URL);
        let ext2: i64 = 2;
        if ul2 > 4 {
            if seql(&F_URL + ul2 - 4, ".apk", 4) == 1 { ext2 = 1; scpy(&DL_PATH, "/tmp/mpkg_dl.apk", 17); }
            if seql(&F_URL + ul2 - 4, ".deb", 4) == 1 { ext2 = 0; scpy(&DL_PATH, "/tmp/mpkg_dl.deb", 17); }
        }
        let nb2: i64 = net_fetch(&F_URL, &DL_PATH);
        if nb2 < 0 { eputs("mpkg: download failed\n"); return 1; }
        eputs("Downloaded "); eputs(itoa(nb2)); eputs(" bytes\n");
        if sha_ok(&DL_PATH) != 1 { return 1; }
        if ext2 == 1 { return install_apk(&DL_PATH); }
        if ext2 == 0 { return install_deb(&DL_PATH); }
        return install_mo(&DL_PATH);
    }
    if seq(cmd, "list") == 1 { return cmd_list(); }
    if seq(cmd, "show") == 1 {
        if argc() < 3 { eputs("mpkg: show needs a name\n"); return 2; }
        return cmd_show(argv(2));
    }
    if seq(cmd, "remove") == 1 {
        if argc() < 3 { eputs("mpkg: remove needs a name\n"); return 2; }
        return cmd_remove(argv(2));
    }
    eputs("mpkg: unknown command\n");
    return 2;
}
