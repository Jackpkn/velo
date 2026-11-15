import Foundation
import VeloCore

@main
struct VeloMCPMain {
    static func main() async {
        let directory = resolveDirectory(arguments: CommandLine.arguments)
        let server = VeloMCPServer(libraryDirectory: directory)

        while let line = readLine(strippingNewline: true) {
            if let response = await server.handleLine(line) {
                FileHandle.standardOutput.write(Data((response + "\n").utf8))
                fflush(stdout)
            }
        }
    }

    private static func resolveDirectory(arguments: [String]) -> URL {
        if let index = arguments.firstIndex(of: "--directory"),
           arguments.indices.contains(index + 1) {
            return URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        }
        return RecordingLibrary.defaultDirectory
    }
}
