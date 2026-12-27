import Testing

@testable import NanovisorCore

@Suite struct TokenTests {
  let token = Token("s3cret")

  @Test func theRightBearerAuthorises() {
    #expect(token.authorises("Bearer s3cret"))
    #expect(token.authorises("bearer s3cret"))
    #expect(token.authorises("Bearer  s3cret "))
  }

  @Test func anythingElseDoesNot() {
    #expect(!token.authorises(nil))
    #expect(!token.authorises(""))
    #expect(!token.authorises("Bearer"))
    #expect(!token.authorises("Bearer s3cre"))
    #expect(!token.authorises("Bearer s3crets"))
    #expect(!token.authorises("Basic s3cret"))
    #expect(!token.authorises("s3cret"))
  }

  @Test func anEmptyTokenAuthorisesNothing() {
    #expect(!Token("").authorises("Bearer "))
    #expect(Token("").isEmpty)
  }

  @Test func theComparisonIsExact() {
    #expect(Token.same([1, 2, 3], [1, 2, 3]))
    #expect(!Token.same([1, 2, 3], [1, 2, 4]))
    #expect(!Token.same([1, 2], [1, 2, 0]))
    #expect(Token.same([], []))
  }
}
