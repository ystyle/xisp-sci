package ystyle::xisp_tests

import ystyle::xisp.*
import ystyle::xisp_sci.*
import ystyle::xisp_bc.*
import ystyle::xisp.types.*
import ystyle::xisp.parser.*

import std.unittest.*
import std.unittest.testmacro.*
import std.collection.ArrayList
import std.fs.*

/**
 * 全符号调用冒烟：112 个符号每个都能被真的调用，并返回预期的类型
 *
 * ## 与 `domain_wiring_test` 的分工
 *
 * 那边验的是「符号名**存在**」（求值到 `#<native-function>` 即通过）；
 * 这边验的是「**调用**它不炸、返回类型对」。两者拦的是不同故障：
 *
 * | 故障 | wiring 抓得到 | 本文件抓得到 |
 * |---|---|---|
 * | 注册函数没被调用 | ✅ | ✅（连名字都没有） |
 * | 注册了但一调用就抛内部异常 | ❌ | ✅ |
 * | 返回类型悄悄变了（External → HashMap） | ❌ | ✅ |
 * | 参数语义搞反（`simpson(y, dx)` 写成 `(y)`） | ❌ | ⚠️ 只有调用样例写对才抓得到 |
 *
 * ## 期望类型是**实测**来的，不是猜的
 *
 * 写这批用例时先跑了一轮探针，把 112 条的实际返回类型打出来，据此填表。
 * 这比凭空猜可靠得多，而且探针本身立刻暴露了两处我一开始写错的调用：
 * `simpson` 的第二个参数是**步长**不是数组、`rk4` 的参数是 `(f y0 t0 t1 h)`
 * 全标量而不是向量。
 *
 * ## CSV 单独一组
 *
 * `csv-*` 有文件副作用和游标状态（`csv-open` 返回的游标被 `csv-next` /
 * `csv-close` 消费）。放进主循环会在第二个后端那里拿到空游标，
 * 制造出假失败。所以它单独一个测试、只在 AST 下跑 —— IO 行为与求值后端无关，
 * 后端影响的是表达式求值路径，而这里要验的正是「能不能调到」。
 */

/** 求值一段代码（可能含多个 form，返回最后一个的值） */
func evalInSciFor(code: String, backend: String): LispValue {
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

/** 把返回值归到一个类型名；错误单独标出来 */
func smokeKindOf(r: LispValue): String {
    match (r) {
        case Float(_) => "Float"
        case Int(_) => "Int"
        case Boolean(_) => "Boolean"
        case Str(_) => "Str"
        case HashMap(_) => "HashMap"
        case External(_) => "External"
        case Cons(_) => "List"
        case Nil => "Nil"
        case Error(e) => "ERROR[" + e.kind.name() + "]: " + e.message
        case _ => "Other"
    }
}

/** 一条冒烟规格 */
class SymbolCase {
    SymbolCase(let name: String, let code: String, let want: String) {}
}

/**
 * 非 CSV 的 104 个符号：符号名 → 合法调用 → 期望返回类型
 *
 * 期望类型全部来自实测（见文件头）。改动任何符号的返回类型都会让这里红，
 * 这是故意的 —— 返回类型是对外契约，静默漂移比报错更难查。
 */
func symbolCases(): Array<SymbolCase> {
    [
        // ───────── array（18）─────────
        SymbolCase("cangjie::array", "(cangjie::array [1 2 3])", "External"),
        SymbolCase("cangjie::zeros", "(cangjie::zeros 3)", "External"),
        SymbolCase("cangjie::ones", "(cangjie::ones 3)", "External"),
        SymbolCase("cangjie::arange", "(cangjie::arange 0 5)", "External"),
        // shape 返回的是 Lisp 列表而不是 ndarray —— 它描述形状，天然是整数序列
        SymbolCase("cangjie::shape", "(cangjie::shape (cangjie::array [1 2 3]))", "List"),
        SymbolCase("cangjie::reshape", "(cangjie::reshape (cangjie::array [1 2 3 4]) [2 2])", "External"),
        SymbolCase("cangjie::transpose",
            "(cangjie::transpose (cangjie::array [[1.0 2.0] [3.0 4.0]]))", "External"),
        SymbolCase("cangjie::slice", "(cangjie::slice (cangjie::array [1 2 3 4]) 1 3)", "External"),
        SymbolCase("cangjie::ndarray?", "(cangjie::ndarray? (cangjie::array [1 2 3]))", "Boolean"),
        SymbolCase("cangjie::sort", "(cangjie::sort (cangjie::array [3.0 1.0 2.0]))", "External"),
        SymbolCase("cangjie::sort-desc", "(cangjie::sort-desc (cangjie::array [3.0 1.0 2.0]))", "External"),
        SymbolCase("cangjie::order", "(cangjie::order (cangjie::array [3.0 1.0 2.0]))", "External"),
        SymbolCase("cangjie::cumsum", "(cangjie::cumsum (cangjie::array [1.0 2.0 3.0]))", "External"),
        SymbolCase("cangjie::ranks", "(cangjie::ranks (cangjie::array [3.0 1.0 2.0]))", "External"),
        SymbolCase("cangjie::rev", "(cangjie::rev (cangjie::array [1.0 2.0 3.0]))", "External"),
        SymbolCase("cangjie::unique", "(cangjie::unique (cangjie::array [1.0 1.0 2.0]))", "External"),
        SymbolCase("cangjie::diff", "(cangjie::diff (cangjie::array [1.0 3.0 6.0]))", "External"),
        SymbolCase("cangjie::cumprod", "(cangjie::cumprod (cangjie::array [1.0 2.0 3.0]))", "External"),
        // ───────── stats：描述统计（18）─────────
        SymbolCase("cangjie::mean", "(cangjie::mean (cangjie::array [1.0 2.0 3.0]))", "Float"),
        SymbolCase("cangjie::median", "(cangjie::median (cangjie::array [1.0 2.0 3.0]))", "Float"),
        SymbolCase("cangjie::std", "(cangjie::std (cangjie::array [1.0 2.0 3.0]))", "Float"),
        SymbolCase("cangjie::std-pop", "(cangjie::std-pop (cangjie::array [1.0 2.0 3.0]))", "Float"),
        SymbolCase("cangjie::var", "(cangjie::var (cangjie::array [1.0 2.0 3.0]))", "Float"),
        SymbolCase("cangjie::quantile", "(cangjie::quantile (cangjie::array [1.0 2.0 3.0]) 0.5)", "Float"),
        SymbolCase("cangjie::cov",
            "(cangjie::cov (cangjie::array [1.0 2.0 3.0]) (cangjie::array [2.0 3.0 5.0]))", "Float"),
        SymbolCase("cangjie::corr",
            "(cangjie::corr (cangjie::array [1.0 2.0 3.0]) (cangjie::array [2.0 3.0 5.0]))", "Float"),
        SymbolCase("cangjie::min", "(cangjie::min (cangjie::array [3.0 1.0 2.0]))", "Float"),
        SymbolCase("cangjie::max", "(cangjie::max (cangjie::array [3.0 1.0 2.0]))", "Float"),
        // group-by / group-agg 返回 alist（有确定顺序），不是 HashMap
        SymbolCase("cangjie::group-by",
            "(cangjie::group-by (cangjie::array [1 1 2]) (cangjie::array [1.0 2.0 3.0]))", "List"),
        SymbolCase("cangjie::group-agg",
            "(cangjie::group-agg (cangjie::array [1 1 2]) (cangjie::array [1.0 2.0 3.0]) cangjie::mean)",
            "List"),
        SymbolCase("cangjie::t-test1",
            "(cangjie::t-test1 (cangjie::array [1.0 2.0 3.0 4.0 5.0]) 3.0)", "HashMap"),
        SymbolCase("cangjie::t-test2",
            "(cangjie::t-test2 (cangjie::array [1.0 2.0 3.0]) (cangjie::array [4.0 5.0 6.0]))", "HashMap"),
        SymbolCase("cangjie::ci", "(cangjie::ci (cangjie::array [1.0 2.0 3.0 4.0 5.0]) 0.95)", "HashMap"),
        SymbolCase("cangjie::five-num", "(cangjie::five-num (cangjie::array [1.0 2.0 3.0 4.0 5.0]))",
            "HashMap"),
        // corr-matrix 直接给 ndarray —— 它是热力图的输入数据，不是带名字的字段集
        SymbolCase("cangjie::corr-matrix",
            "(cangjie::corr-matrix (cangjie::array [[1.0 2.0] [2.0 4.0] [3.0 6.0]]))", "External"),
        SymbolCase("cangjie::histogram",
            "(cangjie::histogram (cangjie::array [1.0 2.0 3.0 4.0 5.0]) 3)", "HashMap"),
        // ───────── stats：分布函数（18）─────────
        SymbolCase("cangjie::norm-pdf", "(cangjie::norm-pdf 0.0 0.0 1.0)", "Float"),
        SymbolCase("cangjie::norm-cdf", "(cangjie::norm-cdf 0.0 0.0 1.0)", "Float"),
        SymbolCase("cangjie::norm-quantile", "(cangjie::norm-quantile 0.5 0.0 1.0)", "Float"),
        SymbolCase("cangjie::t-pdf", "(cangjie::t-pdf 0.0 5)", "Float"),
        SymbolCase("cangjie::t-cdf", "(cangjie::t-cdf 0.0 5)", "Float"),
        SymbolCase("cangjie::t-quantile", "(cangjie::t-quantile 0.5 5)", "Float"),
        SymbolCase("cangjie::chisq-pdf", "(cangjie::chisq-pdf 1.0 2)", "Float"),
        SymbolCase("cangjie::chisq-cdf", "(cangjie::chisq-cdf 1.0 2)", "Float"),
        SymbolCase("cangjie::chisq-quantile", "(cangjie::chisq-quantile 0.95 1)", "Float"),
        SymbolCase("cangjie::f-pdf", "(cangjie::f-pdf 1.0 3 20)", "Float"),
        SymbolCase("cangjie::f-cdf", "(cangjie::f-cdf 1.0 3 20)", "Float"),
        SymbolCase("cangjie::f-quantile", "(cangjie::f-quantile 0.95 3 20)", "Float"),
        SymbolCase("cangjie::pois-pmf", "(cangjie::pois-pmf 2 2.5)", "Float"),
        SymbolCase("cangjie::pois-cdf", "(cangjie::pois-cdf 2 2.5)", "Float"),
        // 离散分布的分位数是整数（最小 k 使 CDF(k) ≥ p）
        SymbolCase("cangjie::pois-quantile", "(cangjie::pois-quantile 0.95 2.5)", "Int"),
        SymbolCase("cangjie::binom-pmf", "(cangjie::binom-pmf 3 10 0.3)", "Float"),
        SymbolCase("cangjie::binom-cdf", "(cangjie::binom-cdf 3 10 0.3)", "Float"),
        SymbolCase("cangjie::binom-quantile", "(cangjie::binom-quantile 0.95 10 0.3)", "Int"),
        // ───────── stats：随机数与多元（7）─────────
        SymbolCase("cangjie::rand-uniform", "(cangjie::rand-uniform 3 42)", "External"),
        SymbolCase("cangjie::rand-normal", "(cangjie::rand-normal 3 0.0 1.0 42)", "External"),
        SymbolCase("cangjie::rand-int", "(cangjie::rand-int 3 0 10 42)", "External"),
        SymbolCase("cangjie::rand-permutation", "(cangjie::rand-permutation 3 42)", "External"),
        SymbolCase("cangjie::rand-sample", "(cangjie::rand-sample 5 2 42)", "External"),
        SymbolCase("cangjie::rand-resample", "(cangjie::rand-resample 3 42)", "External"),
        SymbolCase("cangjie::rand-mvnorm",
            "(cangjie::rand-mvnorm 3 (cangjie::array [0.0 0.0]) " +
            "(cangjie::array [[1.0 0.0] [0.0 1.0]]) 42)", "External"),
        // ───────── stats：假设检验（15）─────────
        SymbolCase("cangjie::cor-test",
            "(cangjie::cor-test (cangjie::array [1.0 2.0 3.0 4.0 5.0]) " +
            "(cangjie::array [2.0 3.0 5.0 4.0 6.0]))", "HashMap"),
        SymbolCase("cangjie::chisq-test", "(cangjie::chisq-test (cangjie::array [10.0 20.0 30.0]))",
            "HashMap"),
        SymbolCase("cangjie::wilcox-test",
            "(cangjie::wilcox-test (cangjie::array [1.0 2.0 3.0]) (cangjie::array [4.0 5.0 6.0]))",
            "HashMap"),
        SymbolCase("cangjie::anova",
            "(cangjie::anova (cangjie::array [1.0 2.0 3.0]) (cangjie::array [4.0 5.0 6.0]))", "HashMap"),
        SymbolCase("cangjie::mad", "(cangjie::mad (cangjie::array [1.0 2.0 3.0 4.0 5.0]))", "Float"),
        SymbolCase("cangjie::range", "(cangjie::range (cangjie::array [1.0 5.0 3.0]))", "Float"),
        SymbolCase("cangjie::var-test",
            "(cangjie::var-test (cangjie::array [1.0 2.0 3.0]) (cangjie::array [4.0 5.0 6.0]))", "HashMap"),
        SymbolCase("cangjie::binom-test", "(cangjie::binom-test 7 10 0.5)", "HashMap"),
        SymbolCase("cangjie::prop-test", "(cangjie::prop-test 45 100 30 100)", "HashMap"),
        SymbolCase("cangjie::signed-rank-test",
            "(cangjie::signed-rank-test (cangjie::array [1.0 2.0 3.0 4.0]) " +
            "(cangjie::array [0.5 1.0 1.5 2.0]))", "HashMap"),
        SymbolCase("cangjie::kruskal-test",
            "(cangjie::kruskal-test (cangjie::array [1.0 2.0 3.0]) (cangjie::array [4.0 5.0 6.0]))",
            "HashMap"),
        SymbolCase("cangjie::friedman-test",
            "(cangjie::friedman-test (cangjie::array [[1.0 2.0 3.0] [2.0 4.0 6.0]]))", "HashMap"),
        SymbolCase("cangjie::fisher-test", "(cangjie::fisher-test (cangjie::array [[3.0 1.0] [1.0 3.0]]))",
            "HashMap"),
        SymbolCase("cangjie::ks-test",
            "(cangjie::ks-test (cangjie::array [1.0 2.0 3.0]) (cangjie::array [4.0 5.0 6.0]))", "HashMap"),
        SymbolCase("cangjie::normality-test",
            "(cangjie::normality-test (cangjie::array [1.0 2.0 3.0 4.0 5.0 6.0 7.0 8.0 9.0 10.0]))",
            "HashMap"),
        // ───────── linalg（15）─────────
        SymbolCase("cangjie::matmul",
            "(cangjie::matmul (cangjie::array [[1.0 2.0] [3.0 4.0]]) " +
            "(cangjie::array [[1.0 0.0] [0.0 1.0]]))", "External"),
        SymbolCase("cangjie::trace", "(cangjie::trace (cangjie::array [[1.0 2.0] [3.0 4.0]]))", "Float"),
        SymbolCase("cangjie::det", "(cangjie::det (cangjie::array [[1.0 2.0] [3.0 4.0]]))", "Float"),
        SymbolCase("cangjie::solve",
            "(cangjie::solve (cangjie::array [[2.0 1.0] [1.0 3.0]]) (cangjie::array [3.0 5.0]))",
            "External"),
        SymbolCase("cangjie::inv", "(cangjie::inv (cangjie::array [[1.0 2.0] [3.0 4.0]]))", "External"),
        SymbolCase("cangjie::cholesky", "(cangjie::cholesky (cangjie::array [[4.0 2.0] [2.0 5.0]]))",
            "External"),
        SymbolCase("cangjie::lu", "(cangjie::lu (cangjie::array [[1.0 2.0] [3.0 4.0]]))", "HashMap"),
        SymbolCase("cangjie::qr", "(cangjie::qr (cangjie::array [[1.0 2.0] [3.0 4.0]]))", "HashMap"),
        // lstsq 直接给系数向量
        SymbolCase("cangjie::lstsq",
            "(cangjie::lstsq (cangjie::array [[1.0 0.0] [0.0 1.0] [1.0 1.0]]) " +
            "(cangjie::array [1.0 2.0 3.0]))", "External"),
        SymbolCase("cangjie::svd", "(cangjie::svd (cangjie::array [[1.0 2.0] [3.0 4.0]]))", "HashMap"),
        SymbolCase("cangjie::eigen", "(cangjie::eigen (cangjie::array [[2.0 1.0] [1.0 2.0]]))", "HashMap"),
        SymbolCase("cangjie::rank", "(cangjie::rank (cangjie::array [[1.0 2.0] [3.0 4.0]]))", "Int"),
        SymbolCase("cangjie::cond", "(cangjie::cond (cangjie::array [[1.0 0.0] [0.0 1.0]]))", "Float"),
        SymbolCase("cangjie::ginv", "(cangjie::ginv (cangjie::array [[1.0 2.0] [3.0 4.0]]))", "External"),
        SymbolCase("cangjie::pca", "(cangjie::pca (cangjie::array [[1.0 2.0] [2.0 4.0] [3.0 6.0]]))",
            "HashMap"),
        // ───────── signal（6）─────────
        SymbolCase("cangjie::fft", "(cangjie::fft (cangjie::array [1.0 2.0 3.0 4.0]))", "HashMap"),
        SymbolCase("cangjie::ifft", "(cangjie::ifft (cangjie::array [1.0 2.0 3.0 4.0]))", "HashMap"),
        SymbolCase("cangjie::fft-magnitude", "(cangjie::fft-magnitude (cangjie::array [1.0 2.0 3.0 4.0]))",
            "External"),
        SymbolCase("cangjie::conv",
            "(cangjie::conv (cangjie::array [1.0 2.0 3.0]) (cangjie::array [1.0 1.0]))", "External"),
        SymbolCase("cangjie::filter",
            "(cangjie::filter (cangjie::array [1.0]) (cangjie::array [1.0]) " +
            "(cangjie::array [1.0 2.0 3.0]))", "External"),
        SymbolCase("cangjie::window", "(cangjie::window \"hann\" 8)", "External"),
        // ───────── num（7）─────────
        SymbolCase("cangjie::interp1",
            "(cangjie::interp1 (cangjie::array [0.0 1.0 2.0]) (cangjie::array [0.0 10.0 20.0]) " +
            "(cangjie::array [0.5]))", "External"),
        SymbolCase("cangjie::polyfit",
            "(cangjie::polyfit (cangjie::array [0.0 1.0 2.0]) (cangjie::array [0.0 10.0 20.0]) 1)",
            "External"),
        SymbolCase("cangjie::polyval", "(cangjie::polyval (cangjie::array [1.0 2.0]) 3.0)", "Float"),
        SymbolCase("cangjie::trapz",
            "(cangjie::trapz (cangjie::array [0.0 1.0 2.0]) (cangjie::array [0.0 1.0 4.0]))", "Float"),
        // simpson 的第二个参数是**步长 dx**，不是 y 数组
        SymbolCase("cangjie::simpson", "(cangjie::simpson (cangjie::array [0.0 1.0 4.0]) 1.0)", "Float"),
        SymbolCase("cangjie::fmin",
            "(cangjie::fmin (lambda (x) (* (- x 2.0) (- x 2.0))) 0.0 4.0)", "Float"),
        // rk4 的参数全是标量：(f y0 t0 t1 h)
        SymbolCase("cangjie::rk4", "(cangjie::rk4 (lambda (t y) y) 1.0 0.0 1.0 0.1)", "HashMap")]
}

/** CSV 系列：需要文件与游标，单独一组 */
func csvCases(): Array<SymbolCase> {
    let p = "\"target/wiring-smoke.csv\""
    [
        SymbolCase("cangjie::csv-parse", "(cangjie::csv-parse \"a,b\\n1,2\")", "HashMap"),
        SymbolCase("cangjie::csv-read", "(cangjie::csv-read ${p})", "HashMap"),
        SymbolCase("cangjie::csv-format",
            "(cangjie::csv-format (cangjie::csv-read ${p}))", "Str"),
        SymbolCase("cangjie::csv-open", "(cangjie::csv-open ${p})", "External"),
        SymbolCase("cangjie::csv-next",
            "(define c (cangjie::csv-open ${p}))\n(cangjie::csv-next c)", "List"),
        SymbolCase("cangjie::csv-each",
            "(define c (cangjie::csv-open ${p}))\n(cangjie::csv-each c (lambda (row) row))", "Int"),
        SymbolCase("cangjie::csv-close",
            "(define c (cangjie::csv-open ${p}))\n(cangjie::csv-close c)", "Nil"),
        SymbolCase("cangjie::csv-write",
            "(cangjie::csv-write \"target/wiring-out.csv\" (cangjie::csv-read ${p}))", "Nil")]
}

@Test
class AllSymbolsSmokeTest {
    /**
     * 104 个非 CSV 符号 × 3 后端，每个都要「能调用 + 返回类型对」
     *
     * 三后端都跑是因为求值路径不同（AST 直接走、BC 编译成指令、JIT 再转机器码），
     * 同一个符号在某一后端上失效是真实发生过的事故类型。
     */
    @TestCase
    func testEverySymbolCallableOnAllBackends() {
        println("\n=== 全符号调用冒烟（104 个 × 3 后端）===")
        let cases = symbolCases()
        println("  用例数：${cases.size}")
        var failures = ArrayList<String>()
        for (c in cases) {
            for (backend in ["AST", "BC", "JIT"]) {
                let got = smokeKindOf(evalInSciFor(c.code, backend))
                if (got != c.want) {
                    failures.add("[${backend}] ${c.name}\n    表达式：${c.code}\n    期望 ${c.want}，实际 ${got}")
                }
            }
        }
        if (failures.size > 0) {
            var detail = ""
            for (f in failures) {
                detail = detail + "\n  " + f
            }
            @Fail("${failures.size} 处不符（共 ${cases.size} 个符号 × 3 后端）：${detail}")
        }
        println("  ✅ ${cases.size} 个符号 × 3 后端全部通过")
    }

    /**
     * CSV 的 8 个符号（只在 AST 下跑，文件与游标状态会让多后端重复执行失真）
     */
    @TestCase
    func testCsvSymbolsCallable() {
        println("\n=== CSV 符号冒烟（8 个）===")
        let smoke = "target/wiring-smoke.csv"
        let outCsv = "target/wiring-out.csv"
        let cases = csvCases()
        var failures = ArrayList<String>()
        for (c in cases) {
            // 每条用例前重建输入文件、清掉输出文件 —— 游标会消费数据，复用会拿到空结果
            if (exists(smoke)) {
                remove(smoke)
            }
            try (w = File.create(smoke)) {
                w.write("a,b\n1,2\n3,4\n".toArray())
            }
            if (exists(outCsv)) {
                remove(outCsv)
            }
            let got = smokeKindOf(evalInSciFor(c.code, "AST"))
            if (got != c.want) {
                failures.add("${c.name}：期望 ${c.want}，实际 ${got}")
            }
        }
        // 收尾
        if (exists(smoke)) {
            remove(smoke)
        }
        if (exists(outCsv)) {
            remove(outCsv)
        }
        if (failures.size > 0) {
            var detail = ""
            for (f in failures) {
                detail = detail + "\n  " + f
            }
            @Fail("${failures.size} 处不符（共 ${cases.size} 个 CSV 符号）：${detail}")
        }
        println("  ✅ ${cases.size} 个 CSV 符号全部通过")
    }

    /**
     * 规格表必须覆盖 `sciDomains()` 声明的**每一个**符号
     *
     * 这条是防「新增符号但忘了加冒烟用例」——否则本文件会随时间悄悄退化成
     * 一份过时的样本，而它看起来一直在跑。
     */
    @TestCase
    func testCaseTableCoversAllDeclaredSymbols() {
        println("\n=== 冒烟表覆盖度 ===")
        let covered = ArrayList<String>()
        for (c in symbolCases()) {
            covered.add(c.name)
        }
        for (c in csvCases()) {
            covered.add(c.name)
        }
        var missing = ArrayList<String>()
        var declared: Int64 = 0
        for (d in sciDomains()) {
            for (sym in d.symbols) {
                declared++
                var found = false
                for (x in covered) {
                    if (x == sym) {
                        found = true
                        break
                    }
                }
                if (!found) {
                    missing.add("${d.name} 域的 ${sym}")
                }
            }
        }
        if (missing.size > 0) {
            var detail = ""
            for (m in missing) {
                detail = detail + "\n  " + m
            }
            @Fail("以下符号声明在域里，但冒烟表没覆盖（新增符号时请同步补一条调用样例）：${detail}")
        }
        println("  域内声明 ${declared} 个，冒烟表覆盖 ${covered.size} 个")
        if (declared != Int64(covered.size)) {
            @Fail("数量对不上：域内 ${declared}，冒烟表 ${covered.size}（冒烟表里有多余条目？）")
        }
    }
}
