import SwiftUI

@main
struct AccountApp: App {
  @StateObject private var account = Account()
  var body: some Scene {
    WindowGroup {
      Form {
        Section("Customer account") {
          Button("Sign in") { account.run { try await account.signIn() } }
          Button("Call the protected API") { account.run { try await account.callAPI() } }
          Button("Refresh session") { account.run { try await account.refresh() } }
          Button("Sign out") { account.run { try await account.signOut() } }
        }.disabled(account.busy)
        if !account.message.isEmpty { Text(account.message) }
      }
    }
  }
}
