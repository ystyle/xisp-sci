package ystyle::xisp_tests

import ystyle::xisp.*
import ystyle::xisp_sci.*
import ystyle::xisp_array.*
import ystyle::xisp_bc.*
import ystyle::xisp.types.*
import ystyle::xisp.parser.*

import std.unittest.*
import std.unittest.testmacro.*
import std.collection.ArrayList

/**
 * 高阶函数对 ndarray 的遍历（真实场景）
 *
 * ## 这个缺口是怎么发现的
 *
 * `xisp_array` 的 ndarray 一直实现了 `LispExternalIndexable`，所以
 * `(length arr)` / `(nth arr 0)` 都能用。但把它喂给 `map` / `for-each` 时：
 *
 * ```
 * (for-each (lambda (x) (set! n (+ n 1))) arr)   →  n 仍是 0，一次都没执行
 * (map (lambda (x) x) arr)                        →  nil
 * ```
 *
 * 两个都是**静默跳过** —— 最糟的失败方式，因为"什么都没发生"看起来像"执行成功"。
 *
 * 根因是高阶函数只认 `Cons` 链。0.9.5 让它们按 `LispExternalIndexable` 协议摊平
 * （`iterableAsList`），非集合输入改为报 `TypeError`。
 *
 * ## 为什么单独在这里测
 *
 * core 侧用了一个最小的自定义 `External` 验证协议通路
 * （`higher_order_iterable_test.cj`）；这里用**真正的 ndarray** 验证端到端 ——
 * 包括多维数组摊平后的元素顺序，那是协议实现里最容易错的地方。
 */

func evalSciIter(code: String, backend: String): LispValue {
    let opts = ArrayList<InterpreterOption>()
    opts.add(withQuietMode())
    opts.add(withStdLib())
    opts.add(withArray())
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

func listStr(v: LispValue): String {
    var parts = ArrayList<String>()
    var cur = v
    while (let Cons(c) <- cur) {
        parts.add(c.car.toString())
        cur = c.cdr
    }
    parts.toArray().toString()
}

func kindSci(v: LispValue): String {
    match (v) {
        case Error(e) => e.kind.name()
        case _ => ""
    }
}

@Test
class NdarrayIterationTest {
    /** `for-each` 真的遍历 ndarray（修之前一次都不执行） */
    @TestCase
    func testForEach() {
        println("\n=== for-each 遍历 ndarray ===")
        let r = evalSciIter(
            "(define n 0)\n" +
            "(for-each (lambda (x) (set! n (+ n 1))) " +
            "(cangjie::array [1.0 2.0 3.0 4.0]))\n" +
            "n", "AST")
        match (r) {
            case Int(i) => if (i != 4) {
                @Fail("应遍历 4 次，实际 ${i}（修复前是 0）")
            }
            case other => @Fail("应返回 4，实际 ${other.toString()}")
        }
        println("  ✓ 遍历 4 次")
    }

    /** `map` 对 ndarray 逐元素求值 */
    @TestCase
    func testMap() {
        println("\n=== map 遍历 ndarray ===")
        let r = evalSciIter(
            "(map (lambda (x) (* x x)) (cangjie::array [1.0 2.0 3.0]))", "AST")
        // ndarray 是 Float64，`toString` 是 6 位小数 —— 断言按实际格式写，
        // 不用 "[1, 4, 9]" 那种整数形式（那是把 Float 当 Int 看的错觉）
        let s = listStr(r)
        if (s != "[1.000000, 4.000000, 9.000000]") {
            @Fail("应得到 [1.000000, 4.000000, 9.000000]，实际 ${s}")
        }
        println("  ✓ map → ${s}")
    }

    /** `filter` 对 ndarray 筛选 */
    @TestCase
    func testFilter() {
        println("\n=== filter 遍历 ndarray ===")
        let r = evalSciIter(
            "(filter (lambda (x) (> x 2.0)) (cangjie::array [1.0 2.0 3.0 4.0]))", "AST")
        let s = listStr(r)
        if (s != "[3.000000, 4.000000]") {
            @Fail("应得到 [3.000000, 4.000000]，实际 ${s}")
        }
        println("  ✓ filter → ${s}")
    }

    /** `reduce` 对 ndarray 折叠 */
    @TestCase
    func testReduce() {
        println("\n=== reduce 遍历 ndarray ===")
        let r = evalSciIter(
            "(reduce + 0.0 (cangjie::array [1.0 2.0 3.0 4.0]))", "AST")
        match (r) {
            case Float(f) => if (f != 10.0) {
                @Fail("1+2+3+4 应为 10，实际 ${f}")
            }
            case other => @Fail("应返回 10，实际 ${other.toString()}")
        }
        println("  ✓ reduce → 10")
    }

    /**
     * 二维数组的摊平顺序：**行优先**
     *
     * `LispExternalIndexable.at(i)` 走的是底层缓冲区顺序，与 ndarray 的行优先布局
     * 一致。这条钉住顺序，否则"遍历到了"却顺序错，结果一样是错的。
     */
    @TestCase
    func testFlattenOrderRowMajor() {
        println("\n=== 二维数组摊平顺序 ===")
        let r = evalSciIter(
            "(map (lambda (x) x) (cangjie::array [[1.0 2.0] [3.0 4.0]]))", "AST")
        let s = listStr(r)
        if (s != "[1.000000, 2.000000, 3.000000, 4.000000]") {
            @Fail("行优先应为 [1.000000, 2.000000, 3.000000, 4.000000]，实际 ${s}")
        }
        println("  ✓ 行优先摊平 → ${s}")
    }

    /** 循环 + 索引访问能替代手写遍历（配合 while 的实际用法） */
    @TestCase
    func testWhileWithNth() {
        println("\n=== while + nth 遍历数组 ===")
        let r = evalSciIter(
            "(define arr (cangjie::array [10.0 20.0 30.0]))\n" +
            "(define i 0)\n" +
            "(define sum 0.0)\n" +
            "(while (< i (length arr))\n" +
            "  (set! sum (+ sum (nth arr i)))\n" +
            "  (set! i (+ i 1)))\n" +
            "sum", "AST")
        match (r) {
            case Float(f) => if (f != 60.0) {
                @Fail("10+20+30 应为 60，实际 ${f}")
            }
            case other => @Fail("应返回 60，实际 ${other.toString()}")
        }
        println("  ✓ while + length + nth 正确求和 60")
    }

    /** 三后端一致 */
    @TestCase
    func testThreeBackends() {
        println("\n=== 三后端一致 ===")
        let code = "(map (lambda (x) (+ x 1.0)) (cangjie::array [1.0 2.0]))"
        var baseline = ""
        for (backend in ["AST", "BC", "JIT"]) {
            let s = listStr(evalSciIter(code, backend))
            if (baseline == "") {
                baseline = s
            } else if (s != baseline) {
                @Fail("${backend} 得到 ${s}，与 AST 的 ${baseline} 不一致")
            }
        }
        println("  ✓ 三后端一致：${baseline}")
    }
}
