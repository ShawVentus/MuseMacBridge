import Testing

func checkEqual<T: Equatable>(_ actual: T, _ expected: T, source: SourceLocation = #_sourceLocation) {
    #expect(actual == expected, sourceLocation:source)
}
func checkTrue(_ value:Bool, source: SourceLocation = #_sourceLocation) {
    #expect(value,sourceLocation:source)
}
func checkFalse(_ value:Bool, source: SourceLocation = #_sourceLocation) {
    #expect(!value,sourceLocation:source)
}
func checkError<T>(_ block:@autoclosure () throws -> T, source: SourceLocation = #_sourceLocation, _ inspect:(Error)->Void = {_ in}) {
    do { _ = try block(); Issue.record("Should have failed",sourceLocation:source) }
    catch { inspect(error) }
}
