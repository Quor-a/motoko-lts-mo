# motoko LTS coreutil: clear — 清屏（ANSI 转义序列）
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
fn main() -> i64 {
    # ESC[2J 清屏 + ESC[H 光标归位 + ESC[3J 清滚动缓冲
    emit("\x1b[2J\x1b[H\x1b[3J");
    return 0;
}
