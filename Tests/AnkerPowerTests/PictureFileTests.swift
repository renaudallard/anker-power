/*
 * Copyright (c) 2026 Renaud Allard <renaud@allard.it>
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 */

import ChargerKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AnkerPower

@Suite final class PictureFileTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "PictureFileTests-\(UUID())")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Red on the left, blue on the right, green in the middle, or only noise.
    private func image(width: Int, height: Int, isNoise: Bool = false) throws -> URL {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4 * width,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let pixels = try #require(context.data)
            .bindMemory(to: UInt8.self, capacity: 4 * width * height)
        for y in 0..<height {
            for x in 0..<width {
                let part = 4 * x / width
                for color in 0..<3 {
                    let isLit = color == [0, 1, 1, 2][part]
                    pixels[4 * (y * width + x) + color] =
                        isNoise ? .random(in: 0...255) : isLit ? 200 : 0
                }
            }
        }
        let url = folder.appending(path: "image.png")
        let destination = try #require(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        return url
    }

    /// The colors along the middle of the picture.
    private func colors(of picture: ClockPicture) throws -> [[UInt8]] {
        let source = try #require(CGImageSourceCreateWithData(Data(picture.jpeg) as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 480)
        #expect(image.height == 200)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: 480, height: 200, bitsPerComponent: 8, bytesPerRow: 4 * 480,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 480, height: 200))
        let pixels = try #require(context.data).bindMemory(to: UInt8.self, capacity: 4 * 480 * 200)
        return [20, 240, 460].map { x in
            (0..<3).map { pixels[4 * (100 * 480 + x) + $0] }
        }
    }

    /// Wide ones lose their sides, high ones their top and bottom.
    @Test(arguments: [(480, 200, true), (4000, 3000, true), (48, 20, true), (4000, 400, false)])
    func fillsDisplay(width: Int, height: Int, showsSides: Bool) throws {
        let url = try image(width: width, height: height)
        let picture = try #require(ClockPicture(imageAt: url))
        let colors = try colors(of: picture)
        // Three quarters of 200 are left.
        let green = colors[1]
        #expect((130...170).contains(green[1]) && green[0] < 40 && green[2] < 40)
        if showsSides {
            #expect(colors[0][0] > 120 && colors[0][1] < 50)
            #expect(colors[2][2] > 120 && colors[2][1] < 50)
        } else {
            #expect(colors[0][1] > 120 && colors[2][1] > 120)
        }
    }

    /// The charger may not know the progressive kind.
    @Test func makesPlainFile() throws {
        let picture = try #require(ClockPicture(imageAt: image(width: 480, height: 200)))
        let markers = zip(picture.jpeg, picture.jpeg.dropFirst())
        #expect(markers.contains { $0 == 0xff && $1 == 0xc0 })
        #expect(!markers.contains { $0 == 0xff && $1 == 0xc2 })
    }

    @Test func keepsDetailedPictureSmall() throws {
        let url = try image(width: 480, height: 200, isNoise: true)
        let picture = try #require(ClockPicture(imageAt: url))
        #expect(picture.jpeg.count <= ClockPicture.maximumLength)
    }

    @Test func refusesOtherFiles() throws {
        let file = folder.appending(path: "text.png")
        #expect(ClockPicture(imageAt: file) == nil)
        try Data("not a picture".utf8).write(to: file)
        #expect(ClockPicture(imageAt: file) == nil)
        #expect(ClockPicture(savedAt: file) == nil)
    }

    @Test func keepsPicture() throws {
        let file = folder.appending(path: "a/clock.jpg")
        #expect(ClockPicture(savedAt: file) == nil)
        let first = try #require(ClockPicture(jpeg: [0xff, 0xd8, 1]))
        try first.save(to: file)
        #expect(ClockPicture(savedAt: file) == first)
        let second = try #require(ClockPicture(jpeg: [0xff, 0xd8, 2]))
        try second.save(to: file)
        #expect(ClockPicture(savedAt: file) == second)
    }
}
