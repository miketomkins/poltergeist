import XCTest
@testable import PoltergeistCore

final class CredentialStoreTests: XCTestCase {
    func testMissingPasswordIsNil() throws {
        let store = InMemoryCredentialStore()
        XCTAssertNil(try store.password(for: UUID()))
    }

    func testSetGetOverwriteDelete() throws {
        let store = InMemoryCredentialStore()
        let id = UUID()
        try store.setPassword("one", for: id)
        XCTAssertEqual(try store.password(for: id), "one")
        try store.setPassword("two", for: id)
        XCTAssertEqual(try store.password(for: id), "two")
        try store.setPassword(nil, for: id)
        XCTAssertNil(try store.password(for: id))
    }

    func testPasswordsAreIsolatedPerScreen() throws {
        let store = InMemoryCredentialStore()
        let a = UUID()
        let b = UUID()
        try store.setPassword("a", for: a)
        try store.setPassword("b", for: b)
        XCTAssertEqual(try store.password(for: a), "a")
        XCTAssertEqual(try store.password(for: b), "b")
    }

    func testUsableAsCredentialStoreExistential() throws {
        let store: CredentialStore = InMemoryCredentialStore()
        let id = UUID()
        try store.setPassword("x", for: id)
        XCTAssertEqual(try store.password(for: id), "x")
    }
}
