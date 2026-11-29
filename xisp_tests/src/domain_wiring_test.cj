package ystyle::xisp_tests

import ystyle::xisp.*
import ystyle::xisp_sci.*
import ystyle::xisp_bc.*
import ystyle::xisp.types.*
import ystyle::xisp.parser.*

import std.unittest.*
import std.unittest.testmacro.*
import std.collection.ArrayList

/**
 * 清单与接线的一致性：**声明了就必须能在 Lisp 层求值到**
 *
 * ## 这条测试是为什么加的
 *
 * `LispCapability.symbols` 是沙箱审计、文档生成、重名检出的唯一来源，但它只是
 * 一张**声明**。真正的注册发生在 `registerStats(ctx)` 这类函数里调用的若干
 * `registerXxx(ctx)`。两者漏接时，编译能过、单元测试能过（那些测试直接调用
 * 仓颉内部函数 `binomialTest` / `varTest`），而 Lisp 层调用任何一个都是
 * `Undefined variable`。
 *
 * 这正是本仓一直在防的东西：「看起来在跑，实际没跑」。0.6.0 就这样把一个
 * 有 16 个符号声明了却完全不可达的版本发到了中心仓 —— 因为那时只有一条
 * 「符号数对不对」的断言，而它数字刚好也改错了，反而没暴露问题。
 *
 * ## 为什么是「遍历清单」而不是「逐个手写」
 *
 * 手写用例只能覆盖写用例时想到的东西；而遍历清单**自动覆盖未来新增的每一个符号**，
 * 不需要有人记得补测试。代价是它只能验「可求值」，不能验「算得对」——
 * 但这两个问题的性质不同：算得对要靠各模块的白盒测试，
 * 而「能不能被调到」是接线问题，恰好可以用一条机械检查兜住。
 *
 * ## 三后端都跑
 *
 * 域装配在不同后端下的路径不同（BC/JIT 走编译后的全局槽位），所以三个后端都要过。
 */

func evalInSci(code: String, backend: String): LispValue {
    let opts = ArrayList<InterpreterOption>()
    opts.add(withQuietMode())
    opts.add(withStdLib())
    opts.add(withSci())
    if (backend != "AST") {
        opts.add(withBytecodeCompiler())
    }
    if (backend == "JIT") {
        opts.add(withJit())
    }
    let it = LispInterpreter(opts.toArray())
    var r: LispValue = Nil
    for (e in Parser.parseFromString(code)) {
        r = it.evalExpr(e)
    }
    r
}

/** 求值一个符号名；未定义时返回错误文案，已定义时返回空串 */
func unboundOf(code: String, backend: String): String {
    match (evalInSci(code, backend)) {
        case Error(e) => e.kind.name() + ": " + e.message
        case _ => ""
    }
}

@Test
class DomainWiringTest {
    /**
     * 六个域声明的每个符号，在 `withSci()` 装配后都能求值到
     *
     * 装配用的是门面（一次装齐全族），所以这条同时验证了「域之间没有互相顶掉」。
     */
    @TestCase
    func testEveryDeclaredSymbolIsReachable() {
        println("\n=== 清单里的每个符号都能在 Lisp 层求值到 ===")
        let domains = sciDomains()
        var total: Int64 = 0
        var failures = ArrayList<String>()
        for (d in domains) {
            println("  域 ${d.name}：${d.symbols.size} 个符号")
            for (sym in d.symbols) {
                total++
                for (backend in ["AST", "BC", "JIT"]) {
                    let msg = unboundOf(sym, backend)
                    if (msg.size > 0) {
                        failures.add("[${backend}] ${d.name} 域的 ${sym} → ${msg}")
                    }
                }
            }
        }
        println("  合计 ${total} 个符号 × 3 后端")
        if (failures.size > 0) {
            var detail = ""
            for (f in failures) {
                detail = detail + "\n  " + f
            }
            @Fail("以下符号声明在 LispCapability.symbols 里，但 Lisp 层求值不到" +
                "（多半是 registerXxx(ctx) 没被调用，或 STATS_SYMBOLS 这类清单漏了条目）：" +
                detail)
        }
    }

    /**
     * 符号总数 = 六个域之和，且**没有跨域重名**
     *
     * 重名会让后装的域悄悄顶掉先装的域里的同名符号 —— 那时清单还是对的，
     * 但实际行为已经换了。`cangjie::min` / `cangjie::max` 这种名字在 stats 与
     * 其它域之间最容易撞，所以单独钉住。
     */
    @TestCase
    func testNoDuplicateAcrossDomains() {
        println("\n=== 跨域无重名 ===")
        let seen = ArrayList<String>()
        var dup = ArrayList<String>()
        for (d in sciDomains()) {
            for (sym in d.symbols) {
                for (old in seen) {
                    if (old == sym) {
                        dup.add(sym)
                    }
                }
                seen.add(sym)
            }
        }
        if (dup.size > 0) {
            var detail = ""
            for (x in dup) {
                detail = detail + "\n  " + x
            }
            @Fail("以下符号在多个域里重复声明：${detail}")
        }
        println("  合计 ${seen.size} 个唯一符号")
    }

    /**
     * `stats` 域的关键符号必须可用 —— 尤其是历史上漏接线的那几批
     *
     * 上面两条是机械检查，这条是**人写的锚点**：即使将来有人把清单整体删掉一半，
     * 机械检查也会「一致地通过」，而这里会红。
     */
    @TestCase
    func testKeyStatsSymbolsReachable() {
        println("\n=== stats 域关键符号冒烟 ===")
        let must = [
            "cangjie::mean", "cangjie::std", "cangjie::corr",
            // 第二批
            "cangjie::cor-test", "cangjie::chisq-test", "cangjie::wilcox-test",
            "cangjie::anova", "cangjie::mad", "cangjie::range",
            // 分布函数
            "cangjie::norm-cdf", "cangjie::t-cdf", "cangjie::chisq-quantile",
            // 随机数
            "cangjie::rand-uniform", "cangjie::rand-mvnorm",
            // 第三批
            "cangjie::var-test", "cangjie::binom-test", "cangjie::prop-test",
            "cangjie::signed-rank-test", "cangjie::kruskal-test",
            "cangjie::friedman-test", "cangjie::fisher-test",
            "cangjie::ks-test", "cangjie::normality-test"]
        for (sym in must) {
            let msg = unboundOf(sym, "AST")
            if (msg.size > 0) {
                @Fail("${sym} 不可用：${msg}")
            }
        }
        println("  ${must.size} 个关键符号全部可用")
    }

    /**
     * 实际调用一次，确认能拿到数值结果（不只是「变量存在」）
     *
     * 变量存在但一调用就抛内部异常，与完全不存在是两种不同的故障。
     * 这里每个域各挑一个便宜的代表调用一遍。
     */
    @TestCase
    func testRepresentativeCallsReturnValues() {
        println("\n=== 各域代表性调用 ===")
        let cases: Array<(String, String)> = [
            ("(cangjie::mean (cangjie::array [1.0 2.0 3.0]))", "Float"),
            ("(cangjie::std (cangjie::array [1.0 2.0 3.0]))", "Float"),
            ("(cangjie::norm-cdf 0.0 0.0 1.0)", "Float"),
            ("(cangjie::chisq-quantile 0.95 1)", "Float"),
            ("(cangjie::var-test (cangjie::array [1.0 2.0 3.0]) (cangjie::array [2.0 3.0 4.0]))", "HashMap"),
            ("(cangjie::binom-test 7 10 0.5)", "HashMap"),
            ("(cangjie::fisher-test (cangjie::array [[3.0 1.0] [1.0 3.0]]))", "HashMap"),
            ("(cangjie::normality-test (cangjie::array [1.0 2.0 3.0 4.0 5.0 6.0 7.0 8.0 9.0 10.0]))", "HashMap"),
            ("(cangjie::ks-test (cangjie::array [1.0 2.0 3.0]) (cangjie::array [4.0 5.0 6.0]))", "HashMap"),
            ("(cangjie::rand-normal 3 0.0 1.0 42)", "External"),
            ("(cangjie::matmul (cangjie::array [[1.0 2.0] [3.0 4.0]]) (cangjie::array [[1.0 0.0] [0.0 1.0]]))", "External"),
            ("(cangjie::fft (cangjie::array [1.0 2.0 3.0 4.0]))", "HashMap"),
            ("(cangjie::interp1 (cangjie::array [0.0 1.0 2.0]) (cangjie::array [0.0 10.0 20.0]) (cangjie::array [0.5]))", "External")]
        for ((code, wantKind) in cases) {
            let r = evalInSci(code, "AST")
            let kind = match (r) {
                case Float(_) => "Float"
                case Int(_) => "Int"
                case HashMap(_) => "HashMap"
                case External(_) => "External"
                case Boolean(_) => "Boolean"
                case Str(_) => "Str"
                case Error(e) => "Error:" + e.kind.name() + ":" + e.message
                case _ => "Other"
            }
            if (kind != wantKind) {
                @Fail("${code}\n  期望 ${wantKind}，实际 ${kind}")
            }
        }
        println("  ${cases.size} 个调用全部返回预期类型")
    }
}
