import Darwin
import Foundation

enum TaskPhase: String {
    case working, finished, failed, interrupted

    var title: String {
        switch self {
        case .working: return "工作中"
        case .finished: return "本轮已结束"
        case .failed: return "运行失败"
        case .interrupted: return "连接中断"
        }
    }

    static func fromCodexLine(_ data: Data) -> TaskPhase? {
        guard data.count <= 1_048_576,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        switch type {
        case "turn.started": return .working
        case "turn.completed": return .finished
        case "turn.failed": return .failed
        default: return nil
        }
    }
}

enum CodexLink {
    private static let directory = "/tmp/xiyan-desktop-pet-\(getuid())"
    private static let socketPath = directory + "/agent.sock"

    private static func prepareDirectory() -> Bool {
        if mkdir(directory, 0o700) != 0 && errno != EEXIST { return false }
        var info = stat()
        return lstat(directory, &info) == 0 && info.st_uid == getuid() &&
            info.st_mode & S_IFMT == S_IFDIR && info.st_mode & 0o077 == 0
    }

    private static func withAddress(_ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        let path = Array(socketPath.utf8)
        let maxPathLength = MemoryLayout.size(ofValue: address.sun_path)
        guard path.count < maxPathLength else { return -1 }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { bytes in
            for (index, byte) in path.enumerated() { bytes[index] = byte }
        }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    private static func ownedPeer(_ fd: Int32) -> Bool {
        var peerUser: uid_t = 0
        var peerGroup: gid_t = 0
        return getpeereid(fd, &peerUser, &peerGroup) == 0 && peerUser == getuid()
    }

    private static func makeSocket() -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        if fd >= 0 {
            var silence: Int32 = 1
            _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &silence, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        }
        return fd
    }

    private static func connectToApp() -> Int32 {
        guard prepareDirectory() else { return -1 }
        let fd = makeSocket()
        guard fd >= 0 else { return -1 }
        guard withAddress({ connect(fd, $0, $1) }) == 0, ownedPeer(fd) else {
            close(fd)
            return -1
        }
        return fd
    }

    static func bridgeStandardInput() {
        var fd: Int32 = -1
        var active = false
        var warned = false
        defer { if fd >= 0 { close(fd) } }

        func send(_ phase: TaskPhase) {
            if fd < 0 { fd = connectToApp() }
            if fd >= 0 {
                let bytes = Array("v1 \(phase.rawValue)\n".utf8)
                let count = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
                if count == bytes.count { return }
                close(fd)
                fd = -1
            }
            if !warned {
                fputs("溪言桌宠未连接。Codex 输出继续传递到终端。\n", stderr)
                warned = true
            }
        }

        while let line = readLine(strippingNewline: false) {
            let data = Data(line.utf8)
            FileHandle.standardOutput.write(data)
            guard let phase = TaskPhase.fromCodexLine(data) else { continue }
            if phase == .working {
                if !active || fd < 0 { send(.working) }
                active = true
            } else if active {
                send(phase)
                active = false
            }
        }
        if active { send(.interrupted) }
    }

    final class Receiver {
        private var lock: Int32 = -1
        private var listener: Int32 = -1
        private let slots = DispatchSemaphore(value: 24)
        private let onEvent: (UUID, TaskPhase) -> Void

        init(onEvent: @escaping (UUID, TaskPhase) -> Void) { self.onEvent = onEvent }

        @discardableResult
        func start() -> Bool {
            guard listener < 0, prepareDirectory() else { return false }
            let ownLock = open(directory + "/receiver.lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard ownLock >= 0 else { return false }
            var info = stat()
            guard fstat(ownLock, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
                  flock(ownLock, LOCK_EX | LOCK_NB) == 0 else {
                close(ownLock)
                return false
            }
            let fd = makeSocket()
            guard fd >= 0 else {
                close(ownLock)
                return false
            }
            if lstat(socketPath, &info) == 0 {
                guard info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK, unlink(socketPath) == 0 else {
                    close(fd)
                    close(ownLock)
                    return false
                }
            }
            guard withAddress({ bind(fd, $0, $1) }) == 0 else {
                close(fd)
                close(ownLock)
                return false
            }
            guard chmod(socketPath, 0o600) == 0, listen(fd, 16) == 0 else {
                unlink(socketPath)
                close(fd)
                close(ownLock)
                return false
            }
            listener = fd
            lock = ownLock
            DispatchQueue.global(qos: .utility).async { [self] in acceptClients(fd) }
            return true
        }

        func stop() {
            guard listener >= 0 else { return }
            shutdown(listener, SHUT_RDWR)
            close(listener)
            unlink(socketPath)
            close(lock)
            listener = -1
            lock = -1
        }

        private func acceptClients(_ fd: Int32) {
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 {
                    if errno == EINTR { continue }
                    return
                }
                guard ownedPeer(client), slots.wait(timeout: .now()) == .success else {
                    close(client)
                    continue
                }
                DispatchQueue.global(qos: .utility).async { [self] in
                    consume(client)
                    slots.signal()
                }
            }
        }

        private func consume(_ fd: Int32) {
            let id = UUID()
            var active = false
            var line: [UInt8] = []
            var buffer = [UInt8](repeating: 0, count: 256)
            defer {
                if active { dispatch(id, .interrupted) }
                close(fd)
            }
            while true {
                let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return }
                for byte in buffer.prefix(count) {
                    if byte != 10 {
                        guard line.count < 64 else { return }
                        line.append(byte)
                        continue
                    }
                    let message = String(decoding: line, as: UTF8.self)
                    line.removeAll(keepingCapacity: true)
                    guard message.hasPrefix("v1 "), let phase = TaskPhase(rawValue: String(message.dropFirst(3))) else {
                        return
                    }
                    if phase == .working {
                        if !active { dispatch(id, phase) }
                        active = true
                    } else if active {
                        dispatch(id, phase)
                        active = false
                    }
                }
            }
        }

        private func dispatch(_ id: UUID, _ phase: TaskPhase) {
            DispatchQueue.main.async { [onEvent] in onEvent(id, phase) }
        }
    }
}
