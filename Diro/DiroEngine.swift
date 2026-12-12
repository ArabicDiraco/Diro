import Foundation

/// Swift layer that calls into the C++ core and the C# (NativeAOT) library.
/// Both expose plain C functions, imported through Diro-Bridging-Header.h.
enum DiroEngine {

    // MARK: C++

    static func cppFibonacci(_ n: Int) -> UInt64 {
        diro_cpp_fibonacci(Int32(n))
    }

    static func cppCountPrimes(upTo limit: Int) -> Int {
        Int(diro_cpp_count_primes(Int32(limit)))
    }

    static func cppReverse(_ text: String) -> String {
        guard let raw = diro_cpp_reverse(text) else { return "" }
        defer { diro_cpp_free(raw) }
        return String(cString: raw)
    }

    // MARK: C#

    static func csAdd(_ a: Int, _ b: Int) -> Int {
        Int(diro_cs_add(Int32(a), Int32(b)))
    }

    static func csGreeting(_ name: String) -> String {
        guard let raw = diro_cs_greeting(name) else { return "" }
        defer { diro_cs_free(raw) }
        return String(cString: raw)
    }

    static func csRuntimeDescription() -> String {
        guard let raw = diro_cs_runtime() else { return "" }
        defer { diro_cs_free(raw) }
        return String(cString: raw)
    }

    // MARK: Demo

    static func runDemo() {
        print("=== Diro: Swift + C++ + C# ===")
        print("[C++] fibonacci(50)       = \(cppFibonacci(50))")
        print("[C++] primes <= 1_000_000 = \(cppCountPrimes(upTo: 1_000_000))")
        print("[C++] reverse(\"Diro\")     = \(cppReverse("Diro"))")
        print("[C#]  add(40, 2)          = \(csAdd(40, 2))")
        print("[C#]  greeting            = \(csGreeting("Swift"))")
        print("[C#]  runtime             = \(csRuntimeDescription())")

        // Mixed: a C++ result handed to C#.
        let fib = Int(cppFibonacci(20))
        print("[Mix] C# add(C++ fib(20), 1) = \(csAdd(fib, 1))")
    }
}
