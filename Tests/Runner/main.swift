import Foundation

@main
struct TestRunner {
    static func main() {
        let code = runAllTests()
        if code != 0 {
            Darwin.exit(code)
        }
    }
}
