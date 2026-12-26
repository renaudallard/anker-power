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

import Testing
@testable import ChargerKit

@Suite struct FieldsTests {
    @Test func readsAnswer() throws {
        let fields = try #require(Fields(hex("00 a10102 a202fd00 a30144")))
        #expect(fields.status == 0)
        #expect(fields.raw(0xa1) == [0x02])
        #expect(fields.raw(0xa2) == [0xfd, 0x00])
        #expect(fields.raw(0xa4) == nil)
    }

    @Test func readsPushWithoutStatus() throws {
        let fields = try #require(Fields(hex("a10121 a2020105 a303024408 a4050378563412")))
        #expect(fields.status == nil)
        #expect(fields.number(0xa2) == 5)
        #expect(fields.number(0xa3) == 2116)
        #expect(fields.number(0xa4) == 0x1234_5678)
    }

    @Test func givesNoNumberForOtherSizes() throws {
        let fields = try #require(Fields(hex("a100 a20104 a306040102030405")))
        #expect(fields.number(0xa1) == nil)
        #expect(fields.typed(0xa1) == nil)
        #expect(fields.number(0xa2) == nil)
        #expect(fields.typed(0xa2) == [])
        #expect(fields.number(0xa3) == nil)
        #expect(fields.typed(0xa3) == [1, 2, 3, 4, 5])
    }

    @Test func readsEmptyAndStatusOnly() throws {
        #expect(try #require(Fields([])).status == nil)
        #expect(try #require(Fields([0x09])).status == 9)
    }

    @Test(arguments: ["a1", "a102", "a10221", "00a1", "a10121a2", "a10121a2ff00"])
    func rejectsTruncated(_ text: String) {
        #expect(Fields(hex(text)) == nil)
    }

    @Test func choosesTypeBySize() {
        var writer = FieldWriter()
        writer.raw(0xa1, [0x21])
        writer.typed(0xa2, [0])
        writer.typed(0xa3, [1, 0x2c, 1, 0, 0])
        writer.typed(0xa4, Array("BE".utf8))
        writer.typed(0xa5, [1, 22, 30, 0x7f])
        #expect(writer.bytes == hex("a10121 a2020100 a306040 12c010000 a403024245 a50503 01161e7f"))
    }
}
