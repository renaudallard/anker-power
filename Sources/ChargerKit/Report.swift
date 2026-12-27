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

/// What a message on the session channel means.
enum Report: Equatable {
    case status(ChargerStatus)
    /// The answer to a status request makes no sense.
    case badStatus
    case live(Fields)
    /// Nil if the charger has none, or one unknown here.
    case clock(ClockDisplay?)
    /// The charger does not have this picture for its clock yet.
    case wantsPicture(id: UInt32?)
    /// The charger agrees to take the picture announced to it.
    case expectsPicture
    case wantsParts(from: Int)
    case tookPicture(id: UInt32?)
    /// Nil if the charger does not say which one.
    case failedPicture(id: UInt32?)
    case accepted
    case refused
    /// Something was changed on the charger itself or by another client.
    case changed

    /// Returns nil for answers that say nothing new.
    init?(_ message: UInt16, _ fields: Fields, from model: ChargerModel) {
        let isAnswer = message & Frame.response != 0
        let isAccepted = fields.status == 0
        switch message & ~Frame.response {
        case Command.readStatus.message where isAnswer:
            guard isAccepted else { return nil }
            self = ChargerStatus(fields, from: model).map(Report.status) ?? .badStatus
        case Command.readLive.message where isAnswer:
            return nil
        case Command.readClock.message where isAnswer:
            self = .clock(isAccepted ? ClockDisplay(fields) : nil)
        case 0x220 where isAnswer:
            self = isAccepted ? .expectsPicture : .failedPicture(id: nil)
        case 0x221 where isAnswer:
            guard isAccepted else { self = .failedPicture(id: nil); return }
            guard let index = fields.number(0xa2) else { return nil }
            self = .wantsParts(from: Int(index))
        case _ where isAnswer:
            self = isAccepted ? .accepted : .refused
        case model.layout.live:
            self = .live(fields)
        case 0x311 where model.supports(.readClock):
            let id = fields.number(0xa2)
            switch fields.byte(0xa3) {
            case 0: self = .failedPicture(id: id)
            case 1: self = .tookPicture(id: id)
            case 4: self = .wantsPicture(id: id)
            default: self = .changed
            }
        default:
            self = .changed
        }
    }
}
