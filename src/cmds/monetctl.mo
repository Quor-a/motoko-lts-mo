# monetctl —— motoko LTS 网络管理器（墨语言原生）
# 子命令：
#   list                    枚举接口：名称/状态/MAC/IPv4
#   up <if> | down <if>     SIOCSIFFLAGS 置/清 IFF_UP
#   setip <if> <a.b.c.d>/<prefix>  SIOCSIFADDR + SIOCSIFNETMASK
#   dns <server>            重写 /etc/resolv.conf
#   show <if>               单接口详情
# 说明：chroot/容器内共享宿主网络栈，改地址需 root；显示类命令任何环境可用。
import "io.mo";
import "str.mo";
import "fs.mo";

var MC_IFS: [64] i64 = 0;
var MC_NIFS: i64 = 0;
var MC_NAME: [2048] byte = 0;      # 接口名池 64B/个
var MC_BUF: [512] byte = 0;
var MC_PATH: [512] byte = 0;
var MC_IFR: [64] byte = 0;         # ifreq: name[16] + sockaddr[16] + pad
var MC_FD: i64 = 0;
var MC_RC: i64 = 0;
var MC_A: i64 = 0;
var MC_B: i64 = 0;
var MC_C: i64 = 0;
var MC_P: i64 = 0;
var MC_I: i64 = 0;
var MC_J: i64 = 0;
var MC_K: i64 = 0;
var MC_DK: i64 = 0;
var MC_S1: i64 = 0;
var MC_N1: i64 = 0;
var MC_N2: i64 = 0;
var MC_N3: i64 = 0;
var MC_N4: i64 = 0;

fn mc_ifname_ptr(i: i64) -> i64 { return &MC_NAME + i * 64; }

fn mc_scanty() -> i64 {            # 填充 ifreq 的 16 字节接口名
    MC_P = &MC_IFR;
    MC_J = 0;
    while MC_J < 16 {
        store8(MC_P + MC_J, 0);
        MC_J = MC_J + 1;
    }
    MC_J = 0;
    while (load8(&MC_BUF + MC_J) != 0) && (MC_J < 15) {
        store8(&MC_IFR + MC_J, load8(&MC_BUF + MC_J));
        MC_J = MC_J + 1;
    }
    return 0;
}

# 读 /sys/class/net/<if>/<attr> 去尾换行
fn mc_sysattr(ifp: i64, attr: i64, out: i64) -> i64 {
    strcpy(&MC_PATH, "/sys/class/net/");
    strcat(&MC_PATH, ifp);
    strcat(&MC_PATH, "/");
    strcat(&MC_PATH, attr);
    strcpy(out, "");
    if read_file(&MC_PATH, out, 400) < 0 { return 0 - 1; }
    MC_K = strlen(out);
    while MC_K > 0 {
        MC_K = MC_K - 1;
        MC_C = load8(out + MC_K);
        if (MC_C == 10) || (MC_C == 32) {
            store8(out + MC_K, 0);
        } else {
            break;
        }
    }
    return 0;
}

# ioctl SIOCGIFADDR → 点分 IP 写 out；失败返回 -1
fn mc_get_ip(ifp: i64, out: i64) -> i64 {
    strcpy(&MC_BUF, ifp);
    mc_scanty();
    MC_RC = syscall(16, MC_FD, 0x8915, &MC_IFR, 0, 0, 0);   # SIOCGIFADDR
    if MC_RC < 0 {
        strcpy(out, "-");
        return 0 - 1;
    }
    strcpy(out, "");
    MC_A = load8(&MC_IFR + 20);
    MC_A = MC_A * 256 + load8(&MC_IFR + 21);
    MC_A = MC_A * 256 + load8(&MC_IFR + 22);
    MC_A = MC_A * 256 + load8(&MC_IFR + 23);
    # 4 段拼接
    MC_S1 = 0;
    while MC_S1 < 4 {
        MC_DK = 3 - MC_S1;
        MC_K = mc_pow(MC_DK);
        MC_C = (MC_A / MC_K) % 256;
        mc_num(out, MC_C);
        if MC_S1 < 3 {
            strcat(out, ".");
        }
        MC_S1 = MC_S1 + 1;
    }
    return 0;
}

fn mc_pow(k: i64) -> i64 {
    MC_DK = k;
    MC_K = 1;
    while MC_DK > 0 {
        MC_K = MC_K * 256;
        MC_DK = MC_DK - 1;
    }
    return MC_K;
}

# 非 0 数字追加（0 输出 "0"）
fn mc_num(out: i64, v: i64) -> i64 {
    MC_N1 = v;
    if MC_N1 == 0 {
        strcat(out, "0");
        return 0;
    }
    MC_N2 = 0;
    MC_N3 = MC_N1;
    while MC_N3 > 0 {
        MC_N2 = MC_N2 + 1;
        MC_N3 = MC_N3 / 10;
    }
    MC_N3 = MC_N1;
    while MC_N2 > 0 {
        MC_N2 = MC_N2 - 1;
        MC_N4 = MC_N2;
        MC_K = mc_pow10(MC_N4);
        MC_C = MC_N3 / MC_K;
        store8(&MC_PATH, 48 + MC_C % 10);
        store8(&MC_PATH + 1, 0);
        strcat(out, &MC_PATH);
        MC_N3 = MC_N3 - MC_C * MC_K;
    }
    return 0;
}

fn mc_pow10(k: i64) -> i64 {
    MC_DK = k;
    MC_K = 1;
    while MC_DK > 0 {
        MC_K = MC_K * 10;
        MC_DK = MC_DK - 1;
    }
    return MC_K;
}

fn mc_list() -> i64 {
    MC_FD = syscall(41, 2, 2, 0, 0, 0, 0);              # AF_INET SOCK_DGRAM
    MC_NIFS = list_dir("/sys/class/net", &MC_IFS, 32);
    MC_I = 0;
    while MC_I < MC_NIFS {
        strcpy(mc_ifname_ptr(MC_I), MC_IFS[MC_I]);
        MC_I = MC_I + 1;
    }
    MC_I = 0;
    while MC_I < MC_NIFS {
        MC_P = mc_ifname_ptr(MC_I);
        print(MC_P);
        print(" ");
        if mc_sysattr(MC_P, "operstate", &MC_BUF) == 0 {
            print(&MC_BUF);
        } else {
            print("unknown");
        }
        print(" hw=");
        if mc_sysattr(MC_P, "address", &MC_BUF) == 0 {
            print(&MC_BUF);
        } else {
            print("-");
        }
        print(" ip=");
        mc_get_ip(MC_P, &MC_BUF);
        print(&MC_BUF);
        print_nl();
        MC_I = MC_I + 1;
    }
    syscall(3, MC_FD, 0, 0, 0, 0, 0);
    return 0;
}

fn mc_show(name: i64) -> i64 {
    MC_FD = syscall(41, 2, 2, 0, 0, 0, 0);
    strcpy(&MC_BUF, name);
    mc_scanty();
    MC_RC = syscall(16, MC_FD, 0x8913, &MC_IFR, 0, 0, 0);   # SIOCGIFFLAGS
    if MC_RC < 0 {
        eprint("monetctl: no such interface ");
        eprint(name);
        eprint_nl();
        return 1;
    }
    MC_A = (load8(&MC_IFR + 16) & 255) + ((load8(&MC_IFR + 17) & 255) * 256);
    print(name);
    if (MC_A & 1) == 1 {
        print(" UP");
    } else {
        print(" DOWN");
    }
    print_nl();
    mc_sysattr(name, "operstate", &MC_BUF);
    print("  operstate: ");
    print(&MC_BUF);
    print_nl();
    mc_sysattr(name, "address", &MC_BUF);
    print("  mac: ");
    print(&MC_BUF);
    print_nl();
    mc_get_ip(name, &MC_BUF);
    print("  ipv4: ");
    print(&MC_BUF);
    print_nl();
    syscall(3, MC_FD, 0, 0, 0, 0, 0);
    return 0;
}

fn mc_flags(name: i64, up: i64) -> i64 {
    MC_FD = syscall(41, 2, 2, 0, 0, 0, 0);
    strcpy(&MC_BUF, name);
    mc_scanty();
    MC_RC = syscall(16, MC_FD, 0x8913, &MC_IFR, 0, 0, 0);   # SIOCGIFFLAGS
    if MC_RC < 0 {
        eprint("monetctl: no such interface");
        eprint_nl();
        return 1;
    }
    MC_A = (load8(&MC_IFR + 16) & 255) + ((load8(&MC_IFR + 17) & 255) * 256);
    if up == 1 {
        MC_A = MC_A | 1;
    } else {
        MC_A = MC_A & 0xfffe;
    }
    store8(&MC_IFR + 16, MC_A % 256);
    store8(&MC_IFR + 17, MC_A / 256);
    MC_RC = syscall(16, MC_FD, 0x8916, &MC_IFR, 0, 0, 0);   # SIOCSIFFLAGS
    if MC_RC < 0 {
        eprint("monetctl: SIOCSIFFLAGS failed (need root)");
        eprint_nl();
        syscall(3, MC_FD, 0, 0, 0, 0, 0);
        return 2;
    }
    syscall(3, MC_FD, 0, 0, 0, 0, 0);
    if up == 1 {
        print(name);
        print(": up");
    } else {
        print(name);
        print(": down");
    }
    print_nl();
    return 0;
}

# 解析 a.b.c.d → u32（网络序写入 sockaddr）
fn mc_parse_ip(s: i64, out: i64) -> i64 {
    MC_A = 0;
    MC_B = 0;
    MC_I = 0;
    MC_J = 0;
    while MC_I < 16 {
        MC_C = load8(s + MC_I);
        if MC_C == 0 { break; }
        if MC_C == 46 {
            MC_A = MC_A * 256 + MC_B;
            MC_B = 0;
            MC_J = MC_J + 1;
        } else {
            MC_B = MC_B * 10 + (MC_C - 48);
        }
        MC_I = MC_I + 1;
    }
    MC_A = MC_A * 256 + MC_B;
    # 大端 4 字节写 sockaddr @offset
    store8(out, (MC_A / 16777216) % 256);
    store8(out + 1, (MC_A / 65536) % 256);
    store8(out + 2, (MC_A / 256) % 256);
    store8(out + 3, MC_A % 256);
    return 0;
}

fn mc_setip(name: i64, cidr: i64) -> i64 {
    # 切 "a.b.c.d/<prefix>"
    strcpy(&MC_BUF, cidr);
    MC_I = str_find(&MC_BUF, "/");
    if MC_I < 0 {
        eprint("monetctl: expected <ip>/<prefix>");
        eprint_nl();
        return 1;
    }
    store8(&MC_BUF + MC_I, 0);
    MC_P = &MC_BUF + MC_I + 1;
    MC_J = parse_base(MC_P, 10);          # prefix
    if (MC_J < 1) || (MC_J > 32) {
        eprint("monetctl: bad prefix");
        eprint_nl();
        return 1;
    }
    MC_FD = syscall(41, 2, 2, 0, 0, 0, 0);
    strcpy(&MC_BUF, name);
    mc_scanty();
    # sockaddr_in: family=2, port=0, ip
    store8(&MC_IFR + 16, 2);
    store8(&MC_IFR + 17, 0);
    store8(&MC_IFR + 18, 0);
    store8(&MC_IFR + 19, 0);
    mc_parse_ip(&MC_BUF, &MC_IFR + 20);
    MC_RC = syscall(16, MC_FD, 0x8915, &MC_IFR, 0, 0, 0);   # SIOCGIFADDR 先验证接口
    if MC_RC < 0 {
        eprint("monetctl: no such interface");
        eprint_nl();
        syscall(3, MC_FD, 0, 0, 0, 0, 0);
        return 1;
    }
    MC_RC = syscall(16, MC_FD, 0x8914, &MC_IFR, 0, 0, 0);   # SIOCSIFADDR
    if MC_RC < 0 {
        eprint("monetctl: SIOCSIFADDR failed (need root)");
        eprint_nl();
        syscall(3, MC_FD, 0, 0, 0, 0, 0);
        return 2;
    }
    # netmask: 高 MC_J 位 1，网络序写 sockaddr
    MC_A = 0;
    MC_B = 0;
    while MC_B < MC_J {
        MC_A = MC_A | (1 << (31 - MC_B));
        MC_B = MC_B + 1;
    }
    store8(&MC_IFR + 16, 2);
    store8(&MC_IFR + 17, 0);
    store8(&MC_IFR + 18, 0);
    store8(&MC_IFR + 19, 0);
    store8(&MC_IFR + 20, (MC_A / 16777216) % 256);
    store8(&MC_IFR + 21, (MC_A / 65536) % 256);
    store8(&MC_IFR + 22, (MC_A / 256) % 256);
    store8(&MC_IFR + 23, MC_A % 256);
    MC_RC = syscall(16, MC_FD, 0x891c, &MC_IFR, 0, 0, 0);   # SIOCSIFNETMASK
    if MC_RC < 0 {
        eprint("monetctl: SIOCSIFNETMASK failed (need root)");
        eprint_nl();
        syscall(3, MC_FD, 0, 0, 0, 0, 0);
        return 2;
    }
    syscall(3, MC_FD, 0, 0, 0, 0, 0);
    print(name);
    print(": set ");
    print(cidr);
    print_nl();
    return 0;
}

fn mc_dns(server: i64) -> i64 {
    MC_RC = syscall(2, "/etc/resolv.conf", 577, 438, 0, 0, 0);  # O_WRONLY|CREAT|TRUNC
    if MC_RC < 0 {
        eprint("monetctl: cannot write /etc/resolv.conf");
        eprint_nl();
        return 1;
    }
    strcpy(&MC_BUF, "nameserver ");
    strcat(&MC_BUF, server);
    strcat(&MC_BUF, "\n");
    syscall(1, MC_RC, &MC_BUF, strlen(&MC_BUF), 0, 0, 0);
    syscall(3, MC_RC, 0, 0, 0, 0, 0);
    print("dns: ");
    print(server);
    print_nl();
    return 0;
}

fn main() -> i64 {
    heap_init();
    if argc() < 2 {
        eprint("usage: monetctl list|show <if>|up <if>|down <if>|setip <if> <ip>/<prefix>|dns <server>");
        eprint_nl();
        return 1;
    }
    strcpy(&MC_BUF, argv(1));
    if streq(&MC_BUF, "list") == 1 {
        return mc_list();
    }
    if (streq(&MC_BUF, "show") == 1) && (argc() >= 3) {
        return mc_show(argv(2));
    }
    if (streq(&MC_BUF, "up") == 1) && (argc() >= 3) {
        return mc_flags(argv(2), 1);
    }
    if (streq(&MC_BUF, "down") == 1) && (argc() >= 3) {
        return mc_flags(argv(2), 0);
    }
    if (streq(&MC_BUF, "setip") == 1) && (argc() >= 4) {
        return mc_setip(argv(2), argv(3));
    }
    if (streq(&MC_BUF, "dns") == 1) && (argc() >= 3) {
        return mc_dns(argv(2));
    }
    eprint("monetctl: unknown command");
    eprint_nl();
    return 1;
}
