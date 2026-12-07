import Foundation

public enum SyncSide: Sendable, Equatable {
    case left, right
}

public struct SyncMappingResult: Sendable, Equatable {
    public let targetPath: String
    public let updatedAnchor: SyncBrowsingAnchor

    public init(targetPath: String, updatedAnchor: SyncBrowsingAnchor) {
        self.targetPath = targetPath
        self.updatedAnchor = updatedAnchor
    }
}

/// Para katalogów bazowych dla synchronicznego przeglądania obu paneli.
public struct SyncBrowsingAnchor: Sendable, Equatable {
    public var leftRoot: String
    public var rightRoot: String

    public init(leftRoot: String, rightRoot: String) {
        self.leftRoot = Self.normalize(leftRoot)
        self.rightRoot = Self.normalize(rightRoot)
    }

    public static func components(of path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    public static func normalize(_ path: String) -> String {
        let comps = components(of: path)
        return comps.isEmpty ? "/" : "/" + comps.joined(separator: "/")
    }

    /// Wyznacza odpowiadającą ścieżkę w drugim panelu po przejściu do `newPath` po stronie `side`.
    /// Zwraca `nil`, gdy ruch w górę wyszedłby powyżej katalogu głównego `/` drugiego panelu.
    public func map(_ newPath: String, from side: SyncSide) -> SyncMappingResult? {
        let srcRoot = side == .left ? leftRoot : rightRoot
        let dstRoot = side == .left ? rightRoot : leftRoot

        let srcRootComps = Self.components(of: srcRoot)
        let newComps = Self.components(of: newPath)
        let dstRootComps = Self.components(of: dstRoot)

        var common = 0
        while common < srcRootComps.count, common < newComps.count, srcRootComps[common] == newComps[common] {
            common += 1
        }

        let levelsUp = srcRootComps.count - common
        guard dstRootComps.count >= levelsUp else { return nil }

        let dstBaseComps = Array(dstRootComps.dropLast(levelsUp))
        let downComps = Array(newComps[common...])
        let targetComps = dstBaseComps + downComps
        let targetPath = targetComps.isEmpty ? "/" : "/" + targetComps.joined(separator: "/")

        let updatedAnchor: SyncBrowsingAnchor
        if levelsUp > 0 {
            let srcBase = common == 0 ? "/" : "/" + srcRootComps.prefix(common).joined(separator: "/")
            let dstBase = dstBaseComps.isEmpty ? "/" : "/" + dstBaseComps.joined(separator: "/")
            updatedAnchor = side == .left
                ? SyncBrowsingAnchor(leftRoot: srcBase, rightRoot: dstBase)
                : SyncBrowsingAnchor(leftRoot: dstBase, rightRoot: srcBase)
        } else {
            updatedAnchor = self
        }

        return SyncMappingResult(targetPath: targetPath, updatedAnchor: updatedAnchor)
    }
}
