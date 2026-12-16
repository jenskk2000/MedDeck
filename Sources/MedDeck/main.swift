import Foundation
import MedDeckCore

// Command-line and agent entry points. With no arguments, the app opens normally.
//   MedDeck mcp                      run an MCP server on stdio (for Claude, Cursor, etc.)
//   MedDeck tool <name> ['<json>']   call one agent tool and print JSON
//   MedDeck tools                    list agent tools
//   MedDeck import <file.apkg> [--premade]
var args = Array(CommandLine.arguments.dropFirst())
// `--library <dir>` may come anywhere, including before the command.
var libraryDir: URL?
if let i = args.firstIndex(of: "--library"), i + 1 < args.count {
    libraryDir = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath)
    args.removeSubrange(i...(i + 1))
}
let cliCommands: Set<String> = ["mcp", "tool", "tools", "import", "--help", "help"]

if let cmd = args.first, cliCommands.contains(cmd) {
    do {
        let dir = libraryDir ?? Library.defaultDirectory()
        let library = try Library(directory: dir)
        let api = AgentAPI(library: library)
        switch cmd {
        case "mcp":
            api.runMCPServer()
        case "tools":
            for t in api.tools { print("\(t.name)\n    \(t.description)") }
        case "tool":
            guard args.count >= 2 else { print("usage: MedDeck tool <name> '<json args>'"); exit(2) }
            let json = args.count >= 3 && !args[2].hasPrefix("--") ? args[2] : "{}"
            let parsed = (try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:]
            print(AgentAPI.json(try api.call(args[1], parsed)))
        case "import":
            guard args.count >= 2 else { print("usage: MedDeck import <file.apkg> [--premade]"); exit(2) }
            let r = try ApkgImporter(library: library).importPackage(at: URL(fileURLWithPath: args[1]), premade: args.contains("--premade")) {
                FileHandle.standardError.write(Data(($0 + "\n").utf8))
            }
            print("Imported \(r.notes) notes, \(r.cards) cards, \(r.decks) decks, \(r.media) media files.")
        default:
            print("""
            MedDeck: spaced repetition for medical students

              MedDeck                          open the app
              MedDeck mcp                      MCP server on stdio for AI agents
              MedDeck tools                    list agent tools
              MedDeck tool <name> '<json>'     call an agent tool, prints JSON
              MedDeck import <file.apkg> [--premade]
              --library <dir>                  use another library folder
            """)
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

// MedDeck is Danish only: force Danish text, dates and numbers whatever the Mac's language is.
// The argument domain has the highest priority, so this wins over system settings.
var argDomain = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
argDomain["AppleLanguages"] = ["da"]
argDomain["AppleLocale"] = "da_DK"
UserDefaults.standard.setVolatileDomain(argDomain, forName: UserDefaults.argumentDomain)

if let d = libraryDir { setenv("MEDDECK_LIBRARY", d.path, 1) }
MedDeckApp.main()
