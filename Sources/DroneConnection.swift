import Foundation
import Network

class DroneConnection: ObservableObject {
    private var connection: NWConnection?
    private var heartbeatTimer: Timer?
    @Published var status: String = "Disconnected"
    @Published var bytesReceived: Int = 0
    @Published var lastPacketHex: String = "None"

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
                    self?.startHeartbeat()
                    self?.receiveStream()
                case .failed(let error):
                    self?.status = "Failed: \(error.localizedDescription)"
                case .waiting(let error):
                    self?.status = "Waiting: \(error.localizedDescription)"
                default:
                    break
                }
            }
        }
        connection?.start(queue: .global(qos: .userInteractive))
    }

    func disconnect() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        connection?.cancel()
        connection = nil
        DispatchQueue.main.async {
            self.status = "Disconnected"
        }
    }

    private func startHeartbeat() {
        sendStartHandshake()
        DispatchQueue.main.async {
            self.heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.sendStartHandshake()
            }
        }
    }

    private func sendStartHandshake() {
        // Common LeWei / LW-Pro / Drone_ UDP video trigger packets
        let leweiMagic: [UInt8] = [0x63, 0x63, 0x01, 0x00, 0x00, 0x00, 0x00]
        let bvMagic: [UInt8] = [0x42, 0x76, 0x00, 0x00]
        
        connection?.send(content: Data(leweiMagic), completion: .idempotent)
        connection?.send(content: Data(bvMagic), completion: .idempotent)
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
