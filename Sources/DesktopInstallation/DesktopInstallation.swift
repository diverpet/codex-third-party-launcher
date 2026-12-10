import AppKit
import Darwin
import Foundation
import Security

public enum DesktopInstallationError: LocalizedError {
    case invalidSource
    case invalidManagedCopy(URL)

    public var errorDescription: String? {
        switch self {
        case .invalidSource:
            return "Choose a verified OpenAI ChatGPT app that includes Codex."
        case let .invalidManagedCopy(bundle):
            return "The isolated app could not be verified. Quit it, move the copy at \(bundle.path) out of that folder, then open the launcher again."
        }
    }
}

public struct DesktopInstallation: Sendable {
    public static let officialBundleID = "com.openai.codex"
    public let bundle: URL

    public init(bundle: URL) {
        self.bundle = bundle
    }

    public static func isOfficialApplication(_ url: URL) -> Bool {
        guard let app = Bundle(url: url),
              app.bundleIdentifier == officialBundleID,
              let executable = app.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return false }
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let policy = #"identifier "com.openai.codex" and anchor apple generic and certificate leaf[subject.OU] = "2DC432GLL2""#
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              SecRequirementCreateWithString(policy as CFString, [], &requirement) == errSecSuccess,
              let code, let requirement else { return false }
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    public func installedApplication() throws -> URL? {
        let manager = FileManager.default
        let parent = bundle.deletingLastPathComponent()
        try rejectSymlinks(parent, bundle)
        guard manager.fileExists(atPath: bundle.path) else { return nil }
        guard Self.isOfficialApplication(bundle) else {
            throw DesktopInstallationError.invalidManagedCopy(bundle)
        }
        return bundle
    }

    public var runningApplication: NSRunningApplication? {
        let path = bundle.resolvingSymlinksInPath().path
        return NSRunningApplication.runningApplications(withBundleIdentifier: Self.officialBundleID).first {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == path
        }
    }

    public func hasNewerBuild(at source: URL) -> Bool {
        guard let available = Self.buildVersion(at: source),
              let installed = Self.buildVersion(at: bundle) else { return false }
        return available.compare(installed, options: .numeric) == .orderedDescending
    }

    public func install(from source: URL) throws -> URL {
        let manager = FileManager.default
        let parent = bundle.deletingLastPathComponent()
        try rejectSymlinks(parent, bundle)
        try manager.createDirectory(at: parent, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let lock = parent.appendingPathComponent(".install.lock")
        let descriptor = Darwin.open(lock.path, O_CREAT | O_RDWR | O_NOFOLLOW, mode_t(0o600))
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

        let staging = parent.appendingPathComponent(".installing", isDirectory: true)
        if manager.fileExists(atPath: staging.path) || isSymlink(staging) {
            try manager.removeItem(at: staging)
        }
        let source = source.resolvingSymlinksInPath()
        let isUpdating = try installedApplication() != nil
        if isUpdating && (runningApplication != nil || !hasNewerBuild(at: source)) { return bundle }
        guard Self.isOfficialApplication(source) else { throw DesktopInstallationError.invalidSource }

        try manager.createDirectory(at: staging, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(bundle.lastPathComponent)
        try manager.copyItem(at: source, to: staged)
        guard Self.isOfficialApplication(staged) else { throw DesktopInstallationError.invalidSource }
        if isUpdating {
            guard hasNewerBuild(at: staged), runningApplication == nil else { return bundle }
            // Swap both signed bundles in one filesystem operation, so a failed update keeps the installed app.
            guard renameatx_np(AT_FDCWD, staged.path, AT_FDCWD, bundle.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else {
            try manager.moveItem(at: staged, to: bundle)
        }
        return bundle
    }

    private static func buildVersion(at bundle: URL) -> String? {
        // Read the plist directly since Foundation can cache bundle metadata across a replacement.
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = info["CFBundleVersion"] as? String, !version.isEmpty else { return nil }
        return version
    }

    private func rejectSymlinks(_ parent: URL, _ destination: URL) throws {
        guard !isSymlink(parent), !isSymlink(destination) else {
            throw DesktopInstallationError.invalidManagedCopy(bundle)
        }
    }

    private func isSymlink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }
}
