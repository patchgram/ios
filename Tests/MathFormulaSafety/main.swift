import Foundation

// Runs the real Foundation-only SwiftMath parser on a small worker stack, as in
// an app layout queue. A stack overflow terminates this test process.
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func reject(_ source: String, name: String, code: Int = 15) {
    var error: NSError?
    let result = MTMathListBuilder.build(fromString: source, error: &error)
    check(result == nil, "\(name): unsafe input accepted")
    check(error?.domain == "ParseError", "\(name): missing parser error")
    check(error?.code == code, "\(name): wrong error \(String(describing: error))")
}

func valid(_ source: String, name: String) -> MTMathList {
    var error: NSError?
    let result = MTMathListBuilder.build(fromString: source, error: &error)
    check(result != nil && error == nil, "\(name): valid input rejected: \(String(describing: error))")
    return result!
}

func run() {
    if let index = CommandLine.arguments.firstIndex(of: "--payload-json"), index + 1 < CommandLine.arguments.count {
        // Read only the supplied formula; never print or persist message metadata.
        let data = try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        let json = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        let message = json["rich_message"] as! [String: Any]
        let blocks = message["blocks"] as! [[String: Any]]
        reject(blocks[0]["source"] as! String, name: "supplied JSON formula")
        print("PASS: supplied JSON formula")
    }
    if CommandLine.arguments.contains("--crash-payload-only") {
        // Exact TestFlight 61 source: 5,000 ASCII opening braces, no other bytes.
        reject(String(repeating: "{", count: 5_000), name: "TestFlight 61 payload")
        print("PASS: exact TestFlight 61 payload")
        return
    }

    // Removing the depth guard must fail even for balanced, syntactically valid input.
    reject(String(repeating: "{", count: 128) + "x" + String(repeating: "}", count: 128), name: "balanced deep braces")
    reject(String(repeating: "{", count: 5_000), name: "TestFlight 61 payload")
    // These paths do not depend on brace nesting.
    reject(String(repeating: "\\sqrt ", count: 128) + "x", name: "unbraced radicals")
    reject(String(repeating: "\\frac ", count: 128) + "x" + String(repeating: " y", count: 128), name: "unbraced fractions")
    reject(String(repeating: "\\mathbf ", count: 128) + "x", name: "unbraced font arguments")
    reject(String(repeating: "\\hat ", count: 128) + "x", name: "unbraced accents")
    reject(String(repeating: "\\overline ", count: 128) + "x", name: "unbraced overlines")
    reject(String(repeating: "\\color{red}", count: 128) + "x", name: "nested color arguments")
    reject(String(repeating: "x \\over ", count: 128) + "x", name: "infix fraction denominators")
    reject(String(repeating: "\\left(", count: 128) + "x" + String(repeating: "\\right)", count: 128), name: "nested delimiters")
    reject(String(repeating: "x^{", count: 128) + "x" + String(repeating: "}", count: 128), name: "nested scripts")
    reject(String(repeating: "\\begin{matrix}", count: 128) + "x" + String(repeating: "\\end{matrix}", count: 128), name: "nested tables")
    // Work must also be bounded when parsing many shallow lists or a long flat input.
    reject(String(repeating: "{}", count: 5_000), name: "shallow argument work")
    reject(String(repeating: "x", count: 16_385), name: "flat oversized source")
    reject("\\text{" + String(repeating: "🙂", count: 5_000) + "}", name: "UTF-8 byte budget")
    reject(String(repeating: " ", count: 16_385) + "$x$", name: "budget before whitespace stripping")

    reject("}", name: "unmatched close brace", code: 1)
    reject("{x", name: "unmatched open brace", code: 1)
    reject("\\unknowncommand " + String(repeating: "{", count: 128), name: "first syntax error preserved", code: 2)
    reject("\\sqrt[x", name: "missing degree delimiter", code: 3)

    let fraction = valid("\\frac{a+b}{c}", name: "fraction").atoms.first as? MTFraction
    check(fraction?.numerator?.atoms.count == 3 && fraction?.denominator?.atoms.first?.nucleus == "c", "fraction structure changed")
    let radical = valid("\\sqrt[3]{x^2}", name: "radical").atoms.first as? MTRadical
    check(radical?.degree?.atoms.first?.nucleus == "3" && radical?.radicand?.atoms.first?.superScript?.atoms.first?.nucleus == "2", "radical structure changed")
    let matrix = valid("\\begin{matrix}a&b\\\\c&d\\end{matrix}", name: "matrix").atoms.first as? MTMathTable
    check(matrix?.numRows == 2 && matrix?.numColumns == 2, "matrix structure changed")
    _ = valid("\\left(\\frac{1}{\\sqrt{x}}\\right)", name: "mixed nesting")
    _ = valid(String(repeating: "{", count: 24) + "x" + String(repeating: "}", count: 24), name: "ordinary nested groups")
    _ = valid(String(repeating: "\\sqrt ", count: 24) + "x", name: "ordinary nested commands")
    _ = valid(String(repeating: "x+", count: 2_000) + "1", name: "long flat formula")
    let inline = MTMathListBuilder.buildWithStyle(fromString: "$x+1$")
    check(inline.mathList != nil && inline.style == .text && inline.mathList?.atoms.first is MTMathStyle, "inline style changed")
    let display = MTMathListBuilder.buildWithStyle(fromString: "\\[x+1\\]")
    check(display.mathList != nil && display.style == .display, "display style changed")
    var styleError: NSError?
    check(MTMathListBuilder.buildWithStyle(fromString: String(repeating: "{", count: 128), error: &styleError).mathList == nil && styleError?.code == 15, "style entry point bypassed limits")
    check(MTMathListBuilder.build(fromString: "") != nil, "empty input semantics changed")
    for _ in 0..<100 {
        reject(String(repeating: "\\sqrt ", count: 128) + "x", name: "sequential unsafe request")
        _ = valid("\\frac{1}{2}", name: "valid request after rejection")
    }
    var builder = MTMathListBuilder(string: String(repeating: "{}", count: 1_500) + "x")
    for _ in 0..<4 {
        check(builder.build()?.atoms.first?.nucleus == "x", "work budget leaked across repeated builds")
    }
    print("PASS: parser safety, valid formula structures, syntax errors, styles, and repeated requests")
}

let finished = DispatchSemaphore(value: 0)
let worker = Thread {
    run()
    finished.signal()
}
worker.stackSize = 512 * 1024
worker.start()
check(finished.wait(timeout: .now() + 20) == .success, "parser exceeded 20 second deadline")
