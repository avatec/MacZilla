import Testing
@testable import MacZillaCore

@Suite struct SyncBrowsingTests {
    @Test func mapsSubdirectoriesBothWays() {
        let anchor = SyncBrowsingAnchor(leftRoot: "/Users/dev/site", rightRoot: "/public_html")

        let r1 = anchor.map("/Users/dev/site/css/themes", from: .left)
        #expect(r1?.targetPath == "/public_html/css/themes")
        #expect(r1?.updatedAnchor == anchor)

        let r2 = anchor.map("/public_html/js/app", from: .right)
        #expect(r2?.targetPath == "/Users/dev/site/js/app")
        #expect(r2?.updatedAnchor == anchor)

        let r3 = anchor.map("/Users/dev/site", from: .left)
        #expect(r3?.targetPath == "/public_html")
        #expect(r3?.updatedAnchor == anchor)
    }

    @Test func shiftsAnchorWhenNavigatingAboveRoot() {
        let anchor = SyncBrowsingAnchor(leftRoot: "/Users/dev/site", rightRoot: "/var/www/site")

        let up = anchor.map("/Users/dev", from: .left)
        #expect(up?.targetPath == "/var/www")
        #expect(up?.updatedAnchor == SyncBrowsingAnchor(leftRoot: "/Users/dev", rightRoot: "/var/www"))

        let sibling = anchor.map("/Users/dev/other/assets", from: .left)
        #expect(sibling?.targetPath == "/var/www/other/assets")
        #expect(sibling?.updatedAnchor == SyncBrowsingAnchor(leftRoot: "/Users/dev", rightRoot: "/var/www"))
    }

    @Test func returnsNilWhenTargetWouldGoAboveFilesystemRoot() {
        let anchor = SyncBrowsingAnchor(leftRoot: "/Users/dev/site", rightRoot: "/public_html")

        let toRoot = anchor.map("/Users/dev", from: .left)
        #expect(toRoot?.targetPath == "/")
        #expect(toRoot?.updatedAnchor == SyncBrowsingAnchor(leftRoot: "/Users/dev", rightRoot: "/"))

        let outOfBounds = toRoot?.updatedAnchor.map("/Users", from: .left)
        #expect(outOfBounds == nil)
    }

    @Test func normalizesSlashesAndRootPaths() {
        let anchor = SyncBrowsingAnchor(leftRoot: "/Users/dev/site/", rightRoot: "/")

        let mapped = anchor.map("/Users/dev/site//images/", from: .left)
        #expect(mapped?.targetPath == "/images")
        #expect(mapped?.updatedAnchor == SyncBrowsingAnchor(leftRoot: "/Users/dev/site", rightRoot: "/"))

        let backToRoot = anchor.map("/", from: .right)
        #expect(backToRoot?.targetPath == "/Users/dev/site")
    }
}
