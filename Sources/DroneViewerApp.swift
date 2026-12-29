import Foundation
import Network

class DroneConnection: ObservableObject {
    private var connection: NWConnection?
    private var heartbeatTimer: Timer?
    private var controlTimer: Timer?
    
    @Published var status: String = "Disconnected"
    @Published var bytesReceived: Int = 0
    @Published var lastPacketHex: String = "None"
    
    // Flight stick values (0 to 255, 128 = center)
    @Published var throttle: UInt8 = 128
    @Published var yaw: UInt8 = 128
    @Published var pitch: UInt8 = 128
    @Published var roll: UInt8 = 128
    
    private var commandFlag: UInt8 = 0x00 // 0x01 = Takeoff, 0x02 = Land, 0x04 = Stop

    func connectToDrone(hostIP: String = "192.168.0.1", port: UInt16 = 8800) {
        disconnect()
        
        let host = NWEndpoint.Host(hostIP)
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        
        connection = NWConnection(host: host, port: nwPort, using: .udp)
        
        connection?.stateUpdateHandler = { [weak self] newState in
            DispatchQueue.main.async {
                switch newState {
                case .ready:
                    self?.status = "Connected to \(hostIP):\(port)"
                    self?.startLoops()
                    self?.receiveStream()
                case .failed(let error):
                    self?.status = "Failed: \(error.localizedDescription)"
                default:
                    break
                }
            }
        }
        connection?.start(queue: .global(qos: .userInteractive))
    }

    func disconnect() {
        heartbeatTimer?.invalidate()
        controlTimer?.invalidate()
        connection?.cancel()
        connection = nil
        DispatchQueue.main.async {
            self.status = "Disconnected"
        }
    }

    func triggerCommand(_ flag: UInt8) {
        commandFlag = flag
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.commandFlag = 0x00
        }
    }

    private func startLoops() {
        sendStartHandshake()
        DispatchQueue.main.async {
            // 1Hz video keep-alive handshake
            self.heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.sendStartHandshake()
            }
            // 20Hz flight control packet loop (every 50ms)
            self.controlTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                self?.sendFlightPacket()
            }
        }
    }

    private func sendStartHandshake() {
        let leweiMagic: [UInt8] = [0x63, 0x63, 0x01, 0x00, 0x00, 0x00, 0x00]
        connection?.send(content: Data(leweiMagic), completion: .idempotent)
    }

    private func sendFlightPacket() {
        // Standard 8-byte LeWei / Drone_ UDP flight control frame:
        // [Header 0x66, Roll, Pitch, Throttle, Yaw, CommandFlag, Checksum, Footer 0x99]
        let checksum = roll ^ pitch ^ throttle ^ yaw ^ commandFlag
        let packet: [UInt8] = [0x66, roll, pitch, throttle, yaw, commandFlag, checksum, 0x99]
        connection?.send(content: Data(packet), completion: .idempotent)
    }

    private func receiveStream() {
        connection?.receiveMessage { [weak self] data, _, _, error in
            if let data = data, !data.isEmpty {
                let preview = data.prefix(8).map { String(format: "%02X", $0) }.joined(separator: " ")
                DispatchQueue.main.async {
                    self?.bytesReceived += data.count
                    self?.lastPacketHex = preview
                }
            }
            if error == nil {
                self?.receiveStream()
            }
        }
    }
}
