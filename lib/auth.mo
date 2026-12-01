# auth.mo —— 共享认证库：shadow/passwd 解析、盐生成、hash 校验、shadow 写入
# r13：login/passwd/su 三方共用（此前逻辑分散在两命令内）
# 坑规避（见 CHANGELOG 第十二轮）：无 && 复合 while 条件；strlen 先落全局变量；
# store8(x, load8(y)) 拆两步；sha256_hex 缓冲全局；shadow 写入 syscall 分段直写。
import "io.mo";
import "str.mo";
import "sha256.mo";

var AU_SALT: [64] byte = 0;      # 盐 hex 串（16 字符）
var AU_HASH: [128] byte = 0;     # shadow 里的期望 hash（64 hex）
var AU_CALC: [128] byte = 0;     # 计算出的 hash
var AU_URAND: [8] byte = 0;
var AU_LINE: [4096] byte = 0;
var AU_NAME: [64] byte = 0;
var AU_BUF2: [1024] byte = 0;
var AU_SEG: [80] byte = 0;
var AU_CO: [2] byte = 0;
var AU_NL: [2] byte = 0;
var AU_HOME: [256] byte = 0;
var AU_SHELL: [128] byte = 0;
var AU_UID: i64 = 0;
var AU_GID: i64 = 0;
var AU_I: i64 = 0;
var AU_J: i64 = 0;
var AU_K: i64 = 0;
var AU_N: i64 = 0;
var AU_N2: i64 = 0;
var AU_C: i64 = 0;
var AU_CH: i64 = 0;
var AU_FD: i64 = 0;
var AU_FD2: i64 = 0;
var AU_HAS: i64 = 0;
var AU_DONE: i64 = 0;
var AU_D: i64 = 0;
var AU_B: i64 = 0;

var AU_HEX: [17] byte = 0;

# 读一行（逐字节，LF 结束）；返回行长度，EOF 且无数据返回 0 - 1
var AU_RFD: i64 = 0;
# r13：a64 上 mo2x 产物跨函数调用的逐字节 read 循环第二次调用即假 EOF
# （fd/状态失保，实测 n=31 后 n=0）——改为批量 read 全局缓冲 + 跨调用游标
var AU_RB: [4096] byte = 0;
var AU_ROFF: i64 = 0;
var AU_RLEN: i64 = 0;
var AU_RCH: i64 = 0;
fn au_refill() -> i64 {
    AU_RLEN = syscall(0, AU_RFD, &AU_RB, 4096, 0, 0, 0);
    AU_ROFF = 0;
    return AU_RLEN;
}
fn au_getc() -> i64 {
    if AU_ROFF >= AU_RLEN {
        AU_RCH = au_refill();
        if AU_RCH <= 0 { return 0 - 1; }
    }
    AU_RCH = load8(&AU_RB + AU_ROFF);
    AU_ROFF = AU_ROFF + 1;
    return AU_RCH;
}
# 读一行（逐字节语义保留）；返回行长，EOF 无数据返 0-1
fn au_read_line(fd: i64, buf: i64, maxn: i64) -> i64 {
    if fd != AU_RFD { AU_RFD = fd; AU_ROFF = 0; AU_RLEN = 0; }
    AU_N = 0;
    while AU_N < maxn - 1 {
        AU_C = au_getc();
        if AU_C < 0 { break; }
        if AU_C == 10 { break; }
        if AU_C == 13 { break; }
        store8(buf + AU_N, AU_C);
        AU_N = AU_N + 1;
    }
    store8(buf + AU_N, 0);
    if (AU_N == 0) && (AU_C < 0) { return 0 - 1; }
    return AU_N;
}

fn au_hex1(v: i64, buf: i64) -> i64 {
    AU_B = (v / 16) % 16;
    if AU_B < 10 { store8(buf, 48 + AU_B); } else { store8(buf, 87 + AU_B); }
    AU_B = v % 16;
    if AU_B < 10 { store8(buf + 1, 48 + AU_B); } else { store8(buf + 1, 87 + AU_B); }
    return 0;
}

# 生成盐：urandom 8 字节 -> AU_SALT 16 hex 字符
fn au_salt_gen() -> i64 {
    AU_FD = syscall(2, "/dev/urandom", 0, 0, 0, 0, 0);
    if AU_FD >= 0 {
        syscall(0, AU_FD, &AU_URAND, 8, 0, 0, 0);
        syscall(3, AU_FD, 0, 0, 0, 0, 0);
    } else {
        # 兜底：时间戳当熵（弱熵，如实标注）
        syscall(96, &AU_URAND, 0, 0, 0, 0, 0);
    }
    AU_J = 0;
    while AU_J < 8 { au_hex1(load8(&AU_URAND + AU_J), &AU_SALT + AU_J * 2); AU_J = AU_J + 1; }
    store8(&AU_SALT + 16, 0);
    return 0;
}

# 计算 hash：AU_BUF2 = 盐 8 字节原始值 || pw；结果写 AU_CALC
# pwstr 是调用方缓冲地址；盐 hex 取 AU_SALT
fn au_hash_pw(pwstr: i64) -> i64 {
    AU_I = 0;
    while AU_I < 8 {
        AU_C = load8(&AU_SALT + AU_I * 2);
        AU_B = load8(&AU_SALT + AU_I * 2 + 1);
        if AU_C >= 97 { AU_C = AU_C - 87; } else { AU_C = AU_C - 48; }
        if AU_B >= 97 { AU_B = AU_B - 87; } else { AU_B = AU_B - 48; }
        store8(&AU_URAND + AU_I, AU_C * 16 + AU_B);
        AU_I = AU_I + 1;
    }
    AU_I = 0;
    while AU_I < 8 { store8(&AU_BUF2 + AU_I, load8(&AU_URAND + AU_I)); AU_I = AU_I + 1; }
    AU_N2 = strlen(pwstr);
    AU_I = 0;
    while AU_I < AU_N2 { store8(&AU_BUF2 + 8 + AU_I, load8(pwstr + AU_I)); AU_I = AU_I + 1; }
    AU_N2 = 8 + AU_N2;
    sha256_hex(&AU_BUF2, AU_N2, &AU_CALC);
    return 0;
}

# 读 shadow 找 user：填 AU_SALT/AU_HASH；找到返 0，否则 -1
fn au_shadow_lookup(user: i64) -> i64 {
    AU_FD = syscall(2, "/etc/shadow", 0, 0, 0, 0, 0);
    if AU_FD < 0 { return 0 - 1; }
    AU_HAS = 0 - 1;
    AU_DONE = 0;
    while AU_DONE == 0 {
        AU_N = au_read_line(AU_FD, &AU_LINE, 4096);
        if AU_N < 0 { AU_DONE = 1; }
        AU_HAS = 0 - 1;
        if AU_DONE == 0 {
        # 行首名
        AU_J = 0;
        while 1 == 1 {
            AU_CH = load8(&AU_LINE + AU_J);
            if AU_CH == 58 { break; }
            if AU_CH == 0 { break; }
            AU_J = AU_J + 1;
        }
        AU_K = 0;
        while AU_K < AU_J { store8(&AU_NAME + AU_K, load8(&AU_LINE + AU_K)); AU_K = AU_K + 1; }
        store8(&AU_NAME + AU_K, 0);
        if streq(&AU_NAME, user) == 1 {
        # salt
        AU_J = AU_J + 1;
        AU_K = 0;
        while 1 == 1 {
            AU_CH = load8(&AU_LINE + AU_J);
            if AU_CH == 58 { break; }
            if AU_CH == 0 { break; }
            store8(&AU_SALT + AU_K, AU_CH);
            AU_K = AU_K + 1;
            AU_J = AU_J + 1;
        }
        store8(&AU_SALT + AU_K, 0);
        # hash
        AU_J = AU_J + 1;
        AU_K = 0;
        while 1 == 1 {
            AU_CH = load8(&AU_LINE + AU_J);
            if AU_CH == 0 { break; }
            store8(&AU_HASH + AU_K, AU_CH);
            AU_K = AU_K + 1;
            AU_J = AU_J + 1;
        }
        store8(&AU_HASH + AU_K, 0);
        AU_HAS = 0;
        AU_DONE = 1;
        }
        }
    }
    syscall(3, AU_FD, 0, 0, 0, 0, 0);
    return AU_HAS;
}

# 读 passwd 找 user：填 AU_UID/AU_GID/AU_HOME/AU_SHELL；找到返 0
fn au_passwd_lookup(user: i64) -> i64 {
    AU_FD = syscall(2, "/etc/passwd", 0, 0, 0, 0, 0);
    if AU_FD < 0 { return 0 - 1; }
    AU_HAS = 0 - 1;
    AU_DONE = 0;
    while AU_DONE == 0 {
        AU_N = au_read_line(AU_FD, &AU_LINE, 4096);
        if AU_N < 0 { AU_DONE = 1; }
        if AU_DONE == 0 {
        # 行首名
        AU_J = 0;
        while 1 == 1 {
            AU_CH = load8(&AU_LINE + AU_J);
            if AU_CH == 58 { break; }
            if AU_CH == 0 { break; }
            AU_J = AU_J + 1;
        }
        AU_K = 0;
        while AU_K < AU_J { store8(&AU_NAME + AU_K, load8(&AU_LINE + AU_K)); AU_K = AU_K + 1; }
        store8(&AU_NAME + AU_K, 0);
        if streq(&AU_NAME, user) != 1 { AU_HAS = 0 - 1; }
        if streq(&AU_NAME, user) == 1 {
        # uid（r13：passwd 标准格式 user:x:uid:gid——第二字段是密码占位 'x'，
        # 非数字则跳过该字段；兼容无占位的 user:0:0 老格式）
        AU_J = AU_J + 1;
        AU_CH = load8(&AU_LINE + AU_J);
        AU_HAS = 0;
        if AU_CH < 48 { AU_HAS = 1; }
        if AU_CH > 57 { AU_HAS = 1; }
        if AU_HAS == 1 {
            AU_J = AU_J + 1;
            while 1 == 1 {
                AU_CH = load8(&AU_LINE + AU_J);
                if AU_CH == 58 { break; }
                if AU_CH == 0 { break; }
                AU_J = AU_J + 1;
            }
            AU_J = AU_J + 1;
        }
        AU_UID = 0;
        while 1 == 1 {
            AU_CH = load8(&AU_LINE + AU_J);
            if AU_CH == 58 { break; }
            if AU_CH == 0 { break; }
            AU_UID = AU_UID * 10 + (AU_CH - 48);
            AU_J = AU_J + 1;
        }
        # gid
        AU_J = AU_J + 1;
        AU_GID = 0;
        while 1 == 1 {
            AU_CH = load8(&AU_LINE + AU_J);
            if AU_CH == 58 { break; }
            if AU_CH == 0 { break; }
            AU_GID = AU_GID * 10 + (AU_CH - 48);
            AU_J = AU_J + 1;
        }
        # GECOS（标准 7 字段第 5 段，丢弃）
        AU_J = AU_J + 1;
        while 1 == 1 {
            AU_CH = load8(&AU_LINE + AU_J);
            if AU_CH == 58 { break; }
            if AU_CH == 0 { break; }
            AU_J = AU_J + 1;
        }
        # home
        AU_J = AU_J + 1;
        AU_K = 0;
        while 1 == 1 {
            AU_CH = load8(&AU_LINE + AU_J);
            if AU_CH == 58 { break; }
            if AU_CH == 0 { break; }
            store8(&AU_HOME + AU_K, AU_CH);
            AU_K = AU_K + 1;
            AU_J = AU_J + 1;
        }
        store8(&AU_HOME + AU_K, 0);
        # shell
        if load8(&AU_LINE + AU_J) == 58 {
            AU_J = AU_J + 1;
            AU_K = 0;
            while 1 == 1 {
                AU_CH = load8(&AU_LINE + AU_J);
                if AU_CH == 0 { break; }
                store8(&AU_SHELL + AU_K, AU_CH);
                AU_K = AU_K + 1;
                AU_J = AU_J + 1;
            }
        }
        store8(&AU_SHELL + AU_K, 0);
        AU_HAS = 0;
        AU_DONE = 1;
        }
        }
    }
    syscall(3, AU_FD, 0, 0, 0, 0, 0);
    return AU_HAS;
}

# 验证密码：0=对，-1=错/无此用户
fn au_verify(user: i64, pw: i64) -> i64 {
    if au_shadow_lookup(user) != 0 { return 0 - 1; }
    au_hash_pw(pw);
    if streq(&AU_CALC, &AU_HASH) == 1 { return 0; }
    return 0 - 1;
}

# 写 shadow 行（完整替换语义）：写 /etc/.shadow.new——复制旧行（target 行换新），
# 无旧文件/无 target 行则追加；完成後 rename 覆盖 /etc/shadow
# salt/hash 由调用方传入（salt 取 AU_SALT 风格 hex 串、hash 64 hex）
fn au_shadow_write(user: i64, salt: i64, hash: i64) -> i64 {
    strcpy(&AU_CO, ":");
    strcpy(&AU_NL, "\n");
    AU_FD = syscall(2, "/etc/shadow", 0, 0, 0, 0, 0);
    AU_FD2 = syscall(2, "/etc/.shadow.new", 1089, 438, 0, 0, 0);
    if AU_FD2 < 0 { if AU_FD >= 0 { syscall(3, AU_FD, 0, 0, 0, 0, 0); } return 0 - 1; }
    AU_HAS = 0;
    if AU_FD >= 0 {
        while 1 == 1 {
            AU_N = au_read_line(AU_FD, &AU_LINE, 4096);
            if AU_N < 0 { break; }
            # 行首名
            AU_J = 0;
            while 1 == 1 {
                AU_CH = load8(&AU_LINE + AU_J);
                if AU_CH == 58 { break; }
                if AU_CH == 0 { break; }
                AU_J = AU_J + 1;
            }
            AU_K = 0;
            while AU_K < AU_J { store8(&AU_NAME + AU_K, load8(&AU_LINE + AU_K)); AU_K = AU_K + 1; }
            store8(&AU_NAME + AU_K, 0);
            if streq(&AU_NAME, user) == 1 {
                AU_HAS = 1;
                AU_N = strlen(user);
                syscall(1, AU_FD2, user, AU_N, 0, 0, 0);
                syscall(1, AU_FD2, &AU_CO, 1, 0, 0, 0);
                AU_N = strlen(salt);
                syscall(1, AU_FD2, salt, AU_N, 0, 0, 0);
                syscall(1, AU_FD2, &AU_CO, 1, 0, 0, 0);
                syscall(1, AU_FD2, hash, 64, 0, 0, 0);
                syscall(1, AU_FD2, &AU_NL, 1, 0, 0, 0);
            } else {
                syscall(1, AU_FD2, &AU_LINE, AU_N, 0, 0, 0);
                syscall(1, AU_FD2, &AU_NL, 1, 0, 0, 0);
            }
        }
        syscall(3, AU_FD, 0, 0, 0, 0, 0);
    }
    if AU_HAS != 1 {
        AU_N = strlen(user);
        syscall(1, AU_FD2, user, AU_N, 0, 0, 0);
        syscall(1, AU_FD2, &AU_CO, 1, 0, 0, 0);
        AU_N = strlen(salt);
        syscall(1, AU_FD2, salt, AU_N, 0, 0, 0);
        syscall(1, AU_FD2, &AU_CO, 1, 0, 0, 0);
        syscall(1, AU_FD2, hash, 64, 0, 0, 0);
        syscall(1, AU_FD2, &AU_NL, 1, 0, 0, 0);
    }
    syscall(3, AU_FD2, 0, 0, 0, 0, 0);
    # rename 覆盖（x86=82；a64 经 mo2x renameat 翻译，mv.mo 同款三实参）
    if syscall(82, "/etc/.shadow.new", "/etc/shadow", 0) < 0 { return 0 - 1; }
    return 0;
}

# 设密码：生成盐、算 hash、写 shadow；0=成功
fn au_set_password(user: i64, pw: i64) -> i64 {
    au_salt_gen();
    au_hash_pw(pw);
    return au_shadow_write(user, &AU_SALT, &AU_CALC);
}
