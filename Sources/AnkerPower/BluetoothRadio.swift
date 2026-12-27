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
import CoreBluetooth

/// The Bluetooth of the Mac.
@MainActor final class BluetoothRadio: NSObject, Radio {
    private static let advertised = CBUUID(string: "FF09")
    private static let service = CBUUID(string: "8C850001-0302-41C5-B46E-CF057C562025")
    private static let input = CBUUID(string: "8C850002-0302-41C5-B46E-CF057C562025")
    private static let output = CBUUID(string: "8C850003-0302-41C5-B46E-CF057C562025")
    /// Anybody can advertise a charger.
    private static let maximumSeen = 20

    var listener: ((RadioEvent) -> Void)?
    let isCloud = false

    private var central: CBCentralManager!
    private var seen: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var input: CBCharacteristic?
    private var isConnected = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func search() {
        seen = [:]
        central.scanForPeripherals(withServices: [Self.advertised])
    }

    func connect(to id: UUID) -> Bool {
        central.stopScan()
        guard let peripheral = seen[id]
                ?? central.retrievePeripherals(withIdentifiers: [id]).first
        else { return false }
        self.peripheral = peripheral
        peripheral.delegate = self
        central.connect(peripheral)
        return true
    }

    var maximumPacketLength: Int {
        // For writes with an answer the system tells what it can split.
        peripheral?.maximumWriteValueLength(for: .withoutResponse) ?? 0
    }

    func send(_ packet: [UInt8]) {
        guard let peripheral, let input else { return }
        peripheral.writeValue(Data(packet), for: input, type: .withResponse)
    }

    func disconnect() {
        guard central.state == .poweredOn else { return release() }
        central.stopScan()
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
        release()
    }

    private func release() {
        peripheral?.delegate = nil
        peripheral = nil
        input = nil
        isConnected = false
    }

    /// Nothing seen before can be used after Bluetooth was away.
    private func forget() {
        release()
        seen = [:]
    }

    private func lose(_ lost: CBPeripheral) {
        guard lost === peripheral else { return }
        disconnect()
        listener?(.disconnected)
    }
}

extension BluetoothRadio: @MainActor CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            listener?(.on)
        case .poweredOff:
            forget()
            listener?(.off(.off))
        case .unauthorized:
            forget()
            listener?(.off(.notAllowed))
        case .unsupported:
            forget()
            listener?(.off(.unsupported))
        default:
            forget()
            listener?(.off(.notReady))
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        guard let name = advertisedName ?? found.name,
              let model = ChargerModel(name: name, manufacturerData: Array(data ?? Data()))
        else { return }
        guard seen[found.identifier] != nil || seen.count < Self.maximumSeen else { return }
        seen[found.identifier] = found
        listener?(.found(FoundCharger(id: found.identifier, name: name, model: model)))
    }

    func centralManager(_ central: CBCentralManager, didConnect connected: CBPeripheral) {
        guard connected === peripheral else { return }
        isConnected = true
        listener?(.reached)
        connected.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect failed: CBPeripheral,
                        error: (any Error)?) {
        lose(failed)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral lost: CBPeripheral,
                        error: (any Error)?) {
        guard lost === peripheral else { return }
        // Without a connection this is still about the one before.
        guard isConnected else { return central.connect(lost) }
        lose(lost)
    }
}

extension BluetoothRadio: @MainActor CBPeripheralDelegate {
    func peripheral(_ sender: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard sender === peripheral else { return }
        guard let service = sender.services?.first(where: { $0.uuid == Self.service }) else {
            return lose(sender)
        }
        sender.discoverCharacteristics([Self.input, Self.output], for: service)
    }

    func peripheral(_ sender: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                    error: (any Error)?) {
        guard sender === peripheral else { return }
        guard let input = service.characteristics?.first(where: { $0.uuid == Self.input }),
              let output = service.characteristics?.first(where: { $0.uuid == Self.output })
        else { return lose(sender) }
        self.input = input
        sender.setNotifyValue(true, for: output)
    }

    func peripheral(_ sender: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: (any Error)?) {
        guard sender === peripheral else { return }
        guard error == nil, characteristic.isNotifying else { return lose(sender) }
        listener?(.connected)
    }

    func peripheral(_ sender: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                    error: (any Error)?) {
        guard sender === peripheral, error == nil, let value = characteristic.value else { return }
        listener?(.received(Array(value)))
    }

    func peripheral(_ sender: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic,
                    error: (any Error)?) {
        if error != nil { lose(sender) }
    }
}
