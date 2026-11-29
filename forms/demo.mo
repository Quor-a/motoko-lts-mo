import "scat.mo";
import "io.mo";
fn add(a: i64, b: i64) -> i64 { return a + b; }
fn fact(n: i64) -> i64 {
    if n <= 1 { return 1; }
    return n * fact(n - 1);
}
fn greet(who: str) -> str { return "hello, " + who; }
fn main() -> i64 {
    print("forms demo\n");
    print("fact(5)=");
    print_i64(fact(5));
    print_nl();
    return 0;
}
