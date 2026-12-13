import Foundation

/// What a `<source>-config` command prints and exits with: the status to
/// exit with (0 with the new settings document printed, 1 with a refusal
/// printed) and the JSON to print on standard output.
public struct SettingsConfigOutcome: Equatable, Sendable {
    public var status: Int32
    public var output: Data

    public init(status: Int32, output: Data) {
        self.status = status
        self.output = output
    }
}

/// The small entry point a Bar's `<source>-config` command calls with its
/// own read and write functions. It handles `get`, `set`, the atomic write
/// of the Bar's settings file and the exit codes, so every Bar's config
/// command behaves the same way:
///
/// - `get` prints the settings document `read` returns, and exits 0.
/// - `set` reads `{ schema, values }` on stdin, checks every value against
///   the document's fields, and on success writes the bytes `write` returns
///   for the new document to the settings file atomically (written beside
///   it, then renamed over it), exits 0 and prints the new document. On a
///   refusal it changes nothing, exits 1 and prints
///   `{ schema, error: { field, text } }`.
///
/// A Bar's command is then only a few lines: read stdin, call `run`, print
/// `outcome.output`, and exit with `outcome.status`. `read` turns the Bar's
/// own settings file into the document to show; `write` turns the checked
/// new document back into the Bar's own file bytes. Neither touches SwiftUI,
/// so the command starts without it.
public enum SettingsConfigCommand {
    public static func run(
        arguments: [String],
        input: Data,
        settingsFile: URL,
        read: () throws -> SettingsDocument,
        write: (SettingsDocument) throws -> Data
    ) -> SettingsConfigOutcome {
        let command = arguments.dropFirst().first
        switch command {
        case "get":
            return outcome {
                try read().encodedData()
            }
        case "set":
            return outcome {
                let document = try read()
                let setInput = try checkedSetInput(input)
                let newDocument = try document.applying(setInput.values)
                let fileBytes = try write(newDocument)
                try writeAtomically(fileBytes, to: settingsFile)
                return try newDocument.encodedData()
            }
        default:
            return refusalOutcome(SettingsRefusal(
                field: nil,
                text: "Say get to print the settings, or set to change them."
            ))
        }
    }

    /// A set input decoded from stdin, its schema checked. A malformed input
    /// is refused as a whole, in plain words, rather than crashing the
    /// command the settings window is waiting on.
    private static func checkedSetInput(_ input: Data) throws -> SettingsSetInput {
        do {
            return try SettingsSetInput.decode(input)
        } catch let refusal as SettingsRefusal {
            throw refusal
        } catch {
            throw SettingsRefusal(
                field: nil,
                text: "The settings sent could not be read."
            )
        }
    }

    /// Runs one command body, printing its document and exiting 0, or
    /// printing the refusal it threw and exiting 1.
    private static func outcome(_ body: () throws -> Data) -> SettingsConfigOutcome {
        do {
            return SettingsConfigOutcome(status: 0, output: try body())
        } catch let refusal as SettingsRefusal {
            return refusalOutcome(refusal)
        } catch let schemaError as SettingsSchemaError {
            return refusalOutcome(SettingsRefusal(field: nil, text: schemaError.message))
        } catch {
            return refusalOutcome(SettingsRefusal(
                field: nil,
                text: "The settings could not be read or written."
            ))
        }
    }

    private static func refusalOutcome(_ refusal: SettingsRefusal) -> SettingsConfigOutcome {
        let output = try? SettingsRefusalDocument(
            schema: SettingsDocument.schema,
            error: refusal
        ).encodedData()
        return SettingsConfigOutcome(status: 1, output: output ?? Data())
    }

    /// Replaces a settings file whole and atomically: the new bytes are
    /// written beside the file, then renamed over it, creating the folder
    /// when missing. A reader never sees half a file, and a failed write
    /// leaves the old file as it was and no temporary file behind.
    private static func writeAtomically(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent(
            ".\(url.lastPathComponent).tmp-\(UUID().uuidString)"
        )
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary, options: [.withoutOverwriting])
        // Renaming beside the file over it is the atomic replace: a reader
        // sees the old file whole or the new file whole, never half of either.
        guard rename(temporary.path, url.path) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
