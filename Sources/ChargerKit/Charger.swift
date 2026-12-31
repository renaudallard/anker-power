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

import CryptoKit
import Foundation
import Observation

/// The charger as the user interface sees it. Keeps the connection up and the
/// status current.
@MainActor @Observable package final class Charger {
    package enum State: Equatable {
        case off(RadioProblem)
        /// The user has to choose one of the chargers found.
        case choosing
        /// The charger is known but not in reach.
        case waiting
        case connecting
        /// The dial has to be pressed on the charger.
        case confirming(until: Date)
        case ready
        case failed(Failure)
    }

    package enum Failure: Equatable, Sendable {
        case notConfirmed
        /// The charger speaks in a way this program does not understand.
        case notUnderstood
    }

    /// What went wrong with a change the user made.
    package enum Trouble: Equatable, Sendable {
        case refused
        /// The connection broke before the charger answered.
        case lost
        /// The charger did not take the picture for its clock.
        case noPicture
    }

    struct Timing {
        var answer: Duration = .seconds(10)
        var confirmationGrace: Duration = .seconds(5)
        /// Shorter than the ten seconds for which live readings arrive.
        var poll: Duration = .seconds(8)
        /// How long the charger may leave status requests unanswered.
        var silence: Duration = .seconds(20)
        /// The same for the cloud, which should not have to carry as much.
        var cloudPoll: Duration = .seconds(15)
        var cloudSilence: Duration = .seconds(45)
        var refresh: Duration = .milliseconds(300)
        /// Between two changes of the readings in the menu bar.
        var calm: Duration = .seconds(5)
        /// Between two requests to a charger that needs it.
        var spacing: Duration = .milliseconds(400)
        /// How long the last status stays when the connection is lost.
        var memory: Duration = .seconds(15)
        /// The pause after each part of a picture, as in the original app.
        var part: Duration = .milliseconds(60)
        /// How long the charger may take before it asks for more of a picture.
        var picture: Duration = .seconds(30)
        /// The first pause before connecting again. It doubles every time.
        var retry: Duration = .seconds(1)
    }

    private struct Request {
        let command: Command
        let byUser: Bool
    }

    private enum Key {
        static let charger = "charger"
        static let model = "model"
        static let cloudCharger = "cloudCharger"
        static let sameChargers = "sameChargers"
        static let token = "token"
    }

    private static let maximumDoublings = 6
    private static let unstableAfter = 3
    private static let maximumOddAnswers = 3

    package private(set) var state = State.off(.notReady)
    package private(set) var found: [FoundCharger] = []
    /// Kept for a moment when the connection is lost, so check the state too.
    package private(set) var status: ChargerStatus? {
        didSet { statusChanged() }
    }
    /// The status without readings, for all that need not be drawn again each
    /// second.
    package private(set) var settings: ChargerStatus?
    /// The status for the menu bar, which macOS takes long to draw. It gets new
    /// readings only every few seconds, but the rest at once.
    package private(set) var calmStatus: ChargerStatus?
    /// Of the charger in use, or else of the one used last.
    package private(set) var model = ChargerModel.a2345
    /// The user interface clears this once the user knows.
    package var trouble: Trouble?
    /// Sent to the charger when it needs it for the clock.
    package var picture: ClockPicture?
    /// Tells the number of the Anker account, if the user signed in.
    @ObservationIgnored package var account: (() -> String?)?
    /// Hears of all new readings of the ports.
    @ObservationIgnored package var listener: ((UUID, ChargerStatus) -> Void)?
    /// Hears of the ports the user turns on or off in this app.
    @ObservationIgnored var userSwitched: ((PortGroup, Bool) -> Void)?
    /// Hears of the ports the charger turned off for this app.
    @ObservationIgnored var turnedOff: ((PortGroup) -> Void)?

    /// How often the connection got lost since it was last of use.
    private var failures = 0
    /// How many answers in a row made no sense.
    @ObservationIgnored private var oddAnswers = 0
    private var target: UUID?
    private var transfer: PictureTransfer?
    /// The ports the charger still has to turn on or off.
    private var switching: Set<PortGroup> = []
    private var radio: any Radio

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let timing: Timing
    /// In the order they were sent.
    @ObservationIgnored private var unanswered: [Request] = [] {
        didSet {
            let groups = unanswered.compactMap { request -> PortGroup? in
                if case .switchPort(let group, _) = request.command { group } else { nil }
            }
            if Set(groups) != switching { switching = Set(groups) }
        }
    }
    @ObservationIgnored private var session: Session?
    /// The status without changes the charger may not have got.
    @ObservationIgnored private var confirmed: ChargerStatus?
    /// The last status of this connection, just as the charger told it.
    @ObservationIgnored private var told: ChargerStatus?
    /// Until when the timers in the confirmed status are counted down.
    @ObservationIgnored private var counted = ContinuousClock.now
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    /// Runs while the menu bar waits for new readings.
    @ObservationIgnored private var calming: Task<Void, Never>?
    @ObservationIgnored private var memory: Task<Void, Never>?
    @ObservationIgnored private var sending: Task<Void, Never>?
    /// What the user last chose for the clock on this connection.
    @ObservationIgnored private var choice: (isOn: Bool, face: ClockFace)?

    package convenience init(radio: any Radio) {
        self.init(radio: radio, defaults: .standard, timing: Timing())
    }

    init(radio: any Radio, defaults: UserDefaults, timing: Timing) {
        self.radio = radio
        self.defaults = defaults
        self.timing = timing
        model = rememberedModel
        listen()
    }

    private func listen() {
        radio.listener = { [weak self] in self?.handle($0) }
    }

    // MARK: For the user interface

    package var isUnstable: Bool { failures >= Self.unstableAfter }

    /// How much of a picture the charger has, or nil if it does not get one.
    package var pictureProgress: Double? { transfer?.progress }

    /// Connects to the charger used last, or looks for chargers.
    package func start() {
        reset()
        radio.disconnect()
        failures = 0
        oddAnswers = 0
        if target == nil {
            target = remembered
            model = rememberedModel
        }
        connect()
    }

    /// Whether the way to the charger is the cloud of Anker, not Bluetooth.
    package var isCloud: Bool { radio.isCloud }

    /// Takes another way to the charger from now on.
    package func use(_ radio: any Radio) {
        reset()
        self.radio.listener = nil
        self.radio.disconnect()
        target = nil
        trouble = nil
        state = .off(.notReady)
        self.radio = radio
        model = rememberedModel
        listen()
    }

    package func choose(_ charger: FoundCharger) {
        guard state == .choosing else { return }
        target = charger.id
        model = charger.model
        connect()
    }

    package func forget() {
        defaults.removeObject(forKey: chargerKey)
        if !isCloud { defaults.removeObject(forKey: Key.model) }
        target = nil
        start()
        trouble = nil
    }

    /// Only what the user asked for leads to trouble.
    package func perform(_ command: Command, byUser: Bool = true) {
        let isPossible = state == .ready && status != nil
        if byUser { trouble = isPossible ? nil : .lost }
        guard isPossible else { return }
        if case .setClock(let isOn, let face) = command {
            // The charger asks again if it still needs the picture.
            endTransfer()
            choice = (isOn, face)
        }
        status?.apply(command)
        send(command, byUser: byUser)
        if byUser, case .switchPort(let group, let isOn) = command { userSwitched?(group, isOn) }
    }

    /// Whether a port is on, as the charger confirmed on this connection. Nil if it
    /// did not, or while a switch is under way.
    func confirmedPower(of group: PortGroup) -> Bool? {
        guard state == .ready, told != nil, !isSwitching(group) else { return nil }
        return confirmed?.controls[group]?.isOn
    }

    /// Whether the charger still has to confirm that it turned a port on or off.
    package func isSwitching(_ group: PortGroup) -> Bool { switching.contains(group) }

    private func statusChanged() {
        let settings = status?.settings
        let isNew = settings != self.settings
        if isNew { self.settings = settings }
        if isNew || calming == nil { updateCalmStatus() }
    }

    private func updateCalmStatus() {
        calming?.cancel()
        calming = nil
        guard calmStatus != status else { return }
        calmStatus = status
        calming = Task { [weak self, timing] in
            try? await Task.sleep(for: timing.calm)
            guard !Task.isCancelled else { return }
            self?.updateCalmStatus()
        }
    }

    // MARK: Connection

    private func handle(_ event: RadioEvent) {
        switch event {
        case .on:
            start()
        case .off(let problem):
            reset()
            state = .off(problem)
        case .found(let charger):
            add(charger)
        case .reached:
            guard state == .waiting else { return }
            state = .connecting
            watch(for: timing.answer)
        case .connected:
            open()
        case .received(let packet):
            receive(packet)
        case .disconnected:
            lost()
        }
    }

    private func connect() {
        if let target, radio.connect(to: target) {
            state = .waiting
            return
        }
        target = nil
        model = rememberedModel
        found = []
        state = .choosing
        radio.search()
    }

    private func add(_ charger: FoundCharger) {
        guard state == .choosing else { return }
        if let index = found.firstIndex(where: { $0.id == charger.id }) {
            found[index] = charger
        } else {
            found.append(charger)
        }
        // The system may have lost track of the charger used last.
        if charger.id == remembered { choose(charger) }
    }

    private func open() {
        guard state == .connecting else { return }
        told = nil
        if isCloud {
            session = Session(cloudClock: { .now() })
            return becomeReady()
        }
        let identity = model.knowsAccounts ? account?() ?? tokenLikeAccount : token
        let session = Session(model: model, token: identity) { .now() }
        self.session = session
        do {
            radio.send(try session.opening())
            watch(for: timing.answer)
        } catch {
            fail(.notUnderstood)
        }
    }

    private func receive(_ packet: [UInt8]) {
        do {
            if let output = try session?.receive(packet) { follow(output) }
        } catch {
            switch error as? SessionError {
            case .notAccepted: fail(.notConfirmed)
            case .unsupported: fail(.notUnderstood)
            default: misunderstand()
            }
        }
    }

    private func follow(_ output: Session.Output) {
        if let answer = output.send {
            radio.send(answer)
            watch(for: timing.answer)
        }
        switch output.event {
        case .confirmationNeeded(let seconds):
            forgetStatus()
            state = .confirming(until: .now + TimeInterval(seconds))
            watch(for: .seconds(seconds) + timing.confirmationGrace)
        case .ready:
            becomeReady()
        case .message(let message, let fields):
            let request = takeRequest(answeredBy: message)
            if let report = Report(message, fields, from: model) {
                handle(report, to: request)
            }
        case nil:
            break
        }
    }

    private func becomeReady() {
        defaults.set(target?.uuidString, forKey: chargerKey)
        if !isCloud { defaults.set(model.rawValue, forKey: Key.model) }
        state = .ready
        watch(for: silence)
        let pause = isCloud ? timing.cloudPoll : timing.poll
        let spacing = model.needsPauses ? timing.spacing : nil
        polling = Task { [weak self] in
            while !Task.isCancelled {
                self?.readSettings()
                if let spacing { try? await Task.sleep(for: spacing) }
                guard !Task.isCancelled, self?.send(.readLive) != nil else { return }
                try? await Task.sleep(for: pause)
            }
        }
    }

    private var silence: Duration { isCloud ? timing.cloudSilence : timing.silence }

    private func readSettings() {
        send(.readStatus)
        send(.readClock)
    }

    private func handle(_ report: Report, to request: Request?) {
        switch report {
        case .status(var status):
            oddAnswers = 0
            if let target { link(target) }
            let new = status
            if model.tellsOldSettings, let told {
                countTimers()
                if let confirmed { status.keep(confirmed, unlessChangedSince: told) }
                // It may never send live readings to somebody else than its owner.
                failures = 0
            } else {
                counted = .now
            }
            told = new
            status.clock = confirmed?.clock
            confirmed = status
            self.status = status
            applyUnanswered()
            memory?.cancel()
            memory = nil
            watch(for: silence)
            tellReadings()
        case .badStatus:
            if status == nil { misunderstand() }
        case .clock(var clock):
            if let picture { clock?.recognize(picture) }
            confirmed?.clock = clock
            change { $0.clock = clock }
            applyUnanswered()
        case .live(let fields):
            confirmed?.update(live: fields)
            change { $0.update(live: fields) }
            failures = 0
            tellReadings()
        case .wantsPicture(let id):
            // The cloud would have to carry them in another way.
            guard !isCloud, let picture, picture.id == id, id != transfer?.picture.id,
                  isWanted(picture) else { break }
            let transfer = PictureTransfer(picture, packetLength: radio.maximumPacketLength)
            self.transfer = transfer
            applyUnanswered()
            sendSlowly([transfer.announcement])
        case .expectsPicture:
            sendParts(from: 0)
        case .wantsParts(let index):
            // Without a position this is about the picture before.
            if transfer?.position != nil { sendParts(from: index) }
        case .tookPicture(let id):
            // This may still be about the one before.
            if id == nil || id == transfer?.picture.id { endTransfer() }
            readStatusSoon()
        case .failedPicture(let id):
            if id == nil || id == transfer?.picture.id { endTransfer(.noPicture) }
            readStatusSoon()
        case .accepted:
            countTimers()
            if let request { confirmed?.apply(request.command) }
            if case .switchPort(let group, on: false) = request?.command, !isSwitching(group) {
                turnedOff?(group)
            }
            readStatusSoon()
        case .refused:
            if request?.byUser == true { trouble = .refused }
            readStatusSoon()
        case .changed:
            readStatusSoon()
        }
    }

    /// Changing the status in place would tell all who follow it, even if nothing
    /// is new.
    private func change(_ set: (inout ChargerStatus) -> Void) {
        guard var new = status else { return }
        set(&new)
        status = new
    }

    private func countTimers() {
        guard model.tellsOldSettings else { return }
        let seconds = counted.duration(to: .now).components.seconds
        counted += .seconds(seconds)
        confirmed?.letPass(seconds: seconds)
    }

    /// The charger did not know these yet when it answered.
    private func applyUnanswered() {
        change { status in
            for request in unanswered {
                status.apply(request.command)
            }
            // It may tell the old style until it has all of the picture.
            if let transfer, isChosen(transfer.picture) {
                status.clock?.face = .picture(id: transfer.picture.id)
            }
        }
    }

    private func isChosen(_ picture: ClockPicture) -> Bool {
        choice.map { $0.isOn && $0.face == .picture(id: picture.id) } ?? false
    }

    /// The user may have chosen something else since the charger needed the
    /// picture, but others can turn it on again.
    private func isWanted(_ picture: ClockPicture) -> Bool {
        let clock = status?.clock
        return choice == nil || isChosen(picture)
            || clock?.isOn == true && clock?.face == .picture(id: picture.id)
    }

    private func tellReadings() {
        if let id, let status { listener?(id, status) }
    }

    /// The charger deals with requests in order, so a status also settles all
    /// that came before it.
    private func takeRequest(answeredBy message: UInt16) -> Request? {
        guard let index = unanswered.firstIndex(where: {
            $0.command.message | Frame.response == message
        }) else { return nil }
        let request = unanswered.remove(at: index)
        if request.command == .readStatus { unanswered.removeFirst(index) }
        return request
    }

    /// Several changes in a row lead to one request.
    private func readStatusSoon() {
        guard refresh == nil else { return }
        refresh = Task { [weak self, timing] in
            try? await Task.sleep(for: timing.refresh)
            guard !Task.isCancelled else { return }
            self?.refresh = nil
            self?.readSettings()
        }
    }

    private func send(_ command: Command, byUser: Bool = false) {
        guard transmit(command) else { return }
        unanswered.append(Request(command: command, byUser: byUser))
    }

    private func transmit(_ command: Command) -> Bool {
        guard state == .ready, let packet = try? session?.packet(for: command) else {
            return false
        }
        radio.send(packet)
        return true
    }

    private func sendParts(from index: Int) {
        guard transfer?.goOn(from: index) == true, let transfer else {
            return endTransfer(.noPicture)
        }
        watch(for: timing.silence)
        sendSlowly(transfer.nextParts)
    }

    /// Sends these parts of a picture, then waits for the charger to go on.
    private func sendSlowly(_ commands: [Command]) {
        sending?.cancel()
        sending = Task { [weak self, timing] in
            for command in commands {
                guard !Task.isCancelled, self?.transmit(command) == true else { return }
                try? await Task.sleep(for: timing.part)
            }
            try? await Task.sleep(for: timing.picture)
            guard !Task.isCancelled else { return }
            self?.endTransfer(.noPicture)
        }
    }

    /// The charger may ask for a picture by itself. Only one the user chose
    /// leads to trouble.
    private func endTransfer(_ trouble: Trouble? = nil) {
        if let trouble, let transfer, isChosen(transfer.picture) { self.trouble = trouble }
        sending?.cancel()
        sending = nil
        transfer = nil
    }

    private func watch(for duration: Duration) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.goOnWithoutAnswer()
        }
    }

    private func goOnWithoutAnswer() {
        if state == .connecting, let output = try? session?.skip() {
            return follow(output)
        }
        drop()
    }

    /// A single answer that makes no sense may be an accident, but nobody has to
    /// press the dial twice for it.
    private func misunderstand() {
        if case .confirming = state { return fail(.notUnderstood) }
        oddAnswers += 1
        if oddAnswers < Self.maximumOddAnswers { drop() } else { fail(.notUnderstood) }
    }

    private func drop() {
        radio.disconnect()
        lost()
    }

    private func lost() {
        let last = state
        close()
        switch last {
        case .confirming:
            reset()
            state = .failed(.notConfirmed)
        case .waiting, .connecting, .ready:
            if last == .ready {
                status = confirmed
                forgetStatusLater()
            }
            failures += 1
            state = .waiting
            connectLater()
        case .off, .choosing, .failed:
            break
        }
    }

    /// Most losses are short. The user should not lose what they are doing.
    private func forgetStatusLater() {
        guard memory == nil else { return }
        memory = Task { [weak self, timing] in
            try? await Task.sleep(for: timing.memory)
            guard !Task.isCancelled else { return }
            self?.forgetStatus()
        }
    }

    private func forgetStatus() {
        memory?.cancel()
        memory = nil
        status = nil
        confirmed = nil
    }

    private func connectLater() {
        let pause = timing.retry * (1 << min(failures - 1, Self.maximumDoublings))
        retry = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }

    private func fail(_ failure: Failure) {
        reset()
        radio.disconnect()
        state = .failed(failure)
    }

    private func reset() {
        close()
        forgetStatus()
    }

    private func close() {
        watchdog?.cancel()
        polling?.cancel()
        refresh?.cancel()
        refresh = nil
        retry?.cancel()
        endTransfer(.lost)
        choice = nil
        if unanswered.contains(where: \.byUser) { trouble = .lost }
        unanswered = []
        session = nil
    }

    /// The charger in use, or else the one used last, as `id(of:)` tells.
    package var id: UUID? { (target ?? remembered).map(id) }

    /// The number for all that is kept about a charger. In the cloud this is
    /// the one for Bluetooth if it was connected that way first.
    package func id(of found: UUID) -> UUID {
        isCloud ? sameChargers[found.uuidString].flatMap(UUID.init) ?? found : found
    }

    /// What is kept about a charger must not move once the cloud was in use.
    private func link(_ target: UUID) {
        guard let id = isCloud ? target : session?.serial.map(CloudCharger.id),
              sameChargers[id.uuidString] == nil else { return }
        sameChargers[id.uuidString] = target.uuidString
    }

    /// The numbers of chargers in the cloud, with those of what is kept.
    private var sameChargers: [String: String] {
        get { defaults.dictionary(forKey: Key.sameChargers) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Key.sameChargers) }
    }

    /// The charger that accepted this client last.
    private var remembered: UUID? {
        defaults.string(forKey: chargerKey).flatMap(UUID.init)
    }

    /// Versions that did not keep it only knew one, as does the cloud.
    private var rememberedModel: ChargerModel {
        isCloud ? .a2345
            : defaults.string(forKey: Key.model).flatMap(ChargerModel.init) ?? .a2345
    }

    /// The system and the cloud use different numbers for the same charger.
    private var chargerKey: String { isCloud ? Key.cloudCharger : Key.charger }

    /// The charger knows accepted clients by this.
    private var token: String {
        if let token = defaults.string(forKey: Key.token),
           (1...Int(UInt8.max)).contains(token.utf8.count) { return token }
        let token = UUID().uuidString.lowercased()
        defaults.set(token, forKey: Key.token)
        return token
    }

    /// The 160 W charger refuses what does not look like the number of an account.
    private var tokenLikeAccount: String {
        String(SHA256.hash(data: Data(token.utf8)).hexDigits.prefix(40))
    }
}
