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
import "sha256.mo";   # 原生源安装校验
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
    let key: [128] byte;
    scpy(&key, "Package: ", 9);
    scat(&key, name);
    let i: i64 = 0;
    let found: i64 = 0 - 1;
    while i < n {
        if seq(DBB + i, &key) == 1 { found = i; break; }
        i = i + 1;
    }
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
# .mo 原生包：tar(.gz) = ./control + 根相对文件
fn install_mo(pkg: ptr) -> i64 {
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
    eputs("Installing "); eputs(&PKG); eputs(" "); eputs(&VER); eputs(" ("); eputs(&ARCH); eputs(")\n");
    files_drop("control");
    scpy(&MOVE_SRC, "/tmp/mpkg_mx/", 13);
    move_into_root();
    return db_record();
}

# ---------------------------------------------------------------- main
fn main() -> i64 {
    if argc() < 2 { eputs("mpkg (motoko LTS) — deb/apk/mo package manager (multi-source)\nusage: mpkg install <file.deb|file.apk|file.mo|NAME|http://...>\n       mpkg update | available | list | show NAME | remove NAME\n       (install 支持 --root DIR，默认 /tmp/motoko-root)\n"); return 2; }
    # 全局扫描 --root=（install/list/show/remove/update/available 都支持）
    let ai: i64 = 1;
    while ai < argc() {
        if seq(argv(ai), "--root=") == 1 { scpy(&ROOT, argv(ai) + 7, strlen(argv(ai)) - 7); }
        ai = ai + 1;
    }
    let cmd: ptr = argv(1);
    if seq(cmd, "update") == 1 { net_heapinit(); return cmd_update(); }
    if seq(cmd, "available") == 1 { return cmd_available(); }
    if seq(cmd, "install") == 1 {
        if argc() < 3 { eputs("mpkg: install needs a file or package name\n"); return 2; }
        let i: i64 = 2;
        let f: ptr = argv(2);
        while i < argc() {
            if seq(argv(i), "--root=") == 0 { f = argv(i); }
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
        if seql(&t, ".deb", 4) == 1 { return install_deb(f); }
        if seql(&t, ".apk", 4) == 1 { return install_apk(f); }
        if seql(f + strlen(f) - 3, ".mo", 3) == 1 { return install_mo(f); }
        # 原生源按名安装：mpkg install NAME（查索引 → 下载 → 校验 → 安装）
        net_heapinit();
        idx_load();
        if IDX_N == 0 { eputs("mpkg: no index — run 'mpkg update' first\n"); return 1; }
        if index_find(f) != 1 { eputs("mpkg: not found in index: "); eputs(f); eputs("\n"); return 1; }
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
