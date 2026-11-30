# motoko LTS coreutil: httpget —— 纯墨 HTTP/1.1 GET 客户端（软件源基础设施）
# httpget [-o out] http://host[:port]/path
# 网络能力在 src/net.mo（与 mpkg 共享）。限制：仅 HTTP 明文、Content-Length、不跟随重定向。
import "mpknet.mo";

fn main() -> i64 {
    net_heapinit();
    let out: [256] byte;
    net_scpy(&out, "download.out");
    let url: i64 = 0;
    let i: i64 = 1;
    while i < argc() {
        let a: i64 = argv(i);
        if load8(a) == 45 && load8(a + 1) == 111 {   # -o
            if i + 1 >= argc() { net_emiterr("httpget: -o needs file\n"); return 2; }
            net_scpy(&out, argv(i + 1));
            i = i + 2;
            continue;
        }
        if load8(a) == 45 { net_emiterr("httpget: unknown option\n"); return 2; }
        url = a;
        i = i + 1;
    }
    if url == 0 {
        net_emiterr("usage: httpget [-o FILE] http://host[:port]/path\n");
        return 2;
    }
    let body: i64 = net_fetch(url, &out);
    if body < 0 { return 1; }
    net_emit("saved ");
    net_emitn(body);
    net_emit(" bytes -> ");
    net_emit(&out);
    net_emit("\n");
    return 0;
}
