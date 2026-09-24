import Foundation
import UIKit
import Testing
@testable import PedometerPOC
struct AvatarTests {
    @Test @MainActor func squareAndMetadataFreeEncoding() throws {
        let raw = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
        }.jpegData(compressionQuality: 1)!
        let clean = try AvatarProcessor.prepare(raw)
        let image = try #require(UIImage(data: clean))
        #expect(image.size == CGSize(width: 512, height: 512))
        #expect(clean.count < 1048576)
        #expect(throws: (any Error).self) { try AvatarProcessor.prepare(Data([0, 1, 2])) }
    }
    @Test @MainActor func demoCannotCreateBackend() {
        #expect(SocialModel(isDemo: true).client == nil)
    }
}
