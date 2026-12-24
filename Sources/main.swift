import Foundation

// `jira2tab --mcp` is the MCP server for coding agents; without arguments it is the app.
do {
    let store = try Store()
    if CommandLine.arguments.contains("--mcp") {
        MCPServer(store: store).run()
        exit(0)
    }
    #if canImport(AppKit)
    MainActor.assumeIsolated { MacApp.start(store: store) }
    #endif
} catch {
    FileHandle.standardError.write(Data("jira2tab could not open its data folder: \(error.localizedDescription)\n".utf8))
    exit(1)
}
