import Foundation
import AudioToolbox

// MARK: - 硬件错误

struct CDHardwareError: LocalizedError {
    let code: Int32
    let message: String

    var errorDescription: String? { message }

    static func from(_ code: Int32) -> CDHardwareError {
        let detail = String(cString: cd_last_error())
        switch code {
        case CD_ERR_NO_DRIVE:   return .init(code: code, message: "没有找到可用的光驱")
        case CD_ERR_INTERFACE:  return .init(code: code, message: "该光驱不支持直接访问：\(detail)")
        case CD_ERR_BUSY:       return .init(code: code, message: "光驱正被占用：\(detail)")
        case CD_ERR_ACCESS:     return .init(code: code, message: "无法取得光驱独占访问：\(detail)")
        case CD_ERR_NO_MEDIA:   return .init(code: code, message: "光驱里没有光盘")
        case CD_ERR_NO_TOC:     return .init(code: code, message: "读取 TOC 失败：\(detail)")
        case CD_ERR_READ:       return .init(code: code, message: "读取音频失败：\(detail)")
        default:                return .init(code: code, message: detail.isEmpty ? "未知错误（\(code)）" : detail)
        }
    }
}

struct AudioChunk {
    var data: [UInt8]
    var sectorStride: Int
    var c2Enabled: Bool
    var badSectors: Int
    var badMap: [UInt8]
}

// MARK: - 直接访问光驱

protocol AudioReadDevice {
    func readAudio(lba: Int, sectors: Int) throws -> AudioChunk
    func setSpeed(multiple: Int) throws
}

final class CDHardware: AudioReadDevice {
    private(set) var opened = false

    static func drives() -> [Drive] {
        cd_drives_rescan()
        let count = Int(cd_drive_count())
        guard count > 0 else { return [] }
        return (0..<count).map { index in
            Drive(index: index,
                  vendor: Self.string(cd_drive_vendor(Int32(index))),
                  product: Self.string(cd_drive_product(Int32(index))),
                  revision: Self.string(cd_drive_revision(Int32(index))),
                  bsd: Self.string(cd_drive_bsd(Int32(index))),
                  hasMedia: cd_drive_media_present(Int32(index)) != 0)
        }
    }

    private static func string(_ pointer: UnsafePointer<CChar>?) -> String {
        guard let pointer else { return "" }
        return String(cString: pointer)
    }

    func open(index: Int) throws {
        if opened { close() }
        let status = cd_open(Int32(index))
        guard status == CD_OK else { throw CDHardwareError.from(status) }
        opened = true
    }

    func close() {
        guard opened else { return }
        cd_close()
        opened = false
    }

    func testReady() -> Bool {
        var present: Int32 = 0
        guard cd_test_ready(&present) == CD_OK else { return false }
        return present != 0
    }

    func readTOC() throws -> [Track] {
        try readTOCWithLeadout().tracks
    }

    func readTOCWithLeadout() throws -> (tracks: [Track], leadout: Int) {
        var toc = cd_toc()
        let status = cd_read_toc(&toc)
        guard status == CD_OK else { throw CDHardwareError.from(status) }

        let count = Int(cd_toc_count(&toc))
        guard count > 0 else {
            throw CDHardwareError(code: CD_ERR_NO_TOC, message: "光盘上没有音轨")
        }

        var tracks: [Track] = []
        for index in 0..<count {
            let number = Int(cd_toc_number(&toc, Int32(index)))
            let start = Int(cd_toc_start(&toc, Int32(index)))
            let end = Int(cd_toc_end(&toc, Int32(index)))
            let audio = cd_toc_is_audio(&toc, Int32(index)) != 0
            tracks.append(Track(number: number,
                                title: String(format: "Track %02d", number),
                                startLBA: start,
                                frames: max(0, end - start + 1),
                                isAudio: audio))
        }
        return (tracks, Int(cd_toc_leadout(&toc)))
    }

    func setSpeed(multiple: Int) throws {
        let kbps: Int32 = multiple <= 0 ? 0 : Int32(max(1, multiple) * 176)
        let status = cd_set_speed(kbps)
        guard status == CD_OK else { throw CDHardwareError.from(status) }
    }

    /// 光驱当前报告的读取速度（KB/s）
    func currentSpeed() -> Int {
        Int(cd_get_speed())
    }

    func readAudio(lba: Int, sectors: Int) throws -> AudioChunk {
        guard sectors > 0 else {
            return AudioChunk(data: [], sectorStride: Int(CD_SECTOR_RAW), c2Enabled: false, badSectors: 0, badMap: [])
        }
        let perSector = Int(CD_SECTOR_RAW) + Int(CD_C2_BYTES)
        var buffer = [UInt8](repeating: 0, count: sectors * Int(CD_SECTOR_RAW))
        var badMap = [UInt8](repeating: 0, count: sectors)
        var bad: Int32 = 0
        var c2: Int32 = 0

        let status = buffer.withUnsafeMutableBufferPointer { buf in
            badMap.withUnsafeMutableBufferPointer { map in
                cd_read_audio(UInt32(lba), Int32(sectors), buf.baseAddress,
                              Int32(buf.count), &bad, &c2, map.baseAddress)
            }
        }
        guard status == CD_OK else { throw CDHardwareError.from(status) }

        let stride = c2 != 0 ? perSector : Int(CD_SECTOR_RAW)
        return AudioChunk(data: buffer,
                          sectorStride: stride,
                          c2Enabled: c2 != 0,
                          badSectors: Int(bad),
                          badMap: badMap)
    }
}

// MARK: - 系统挂载的音频 CD

struct MountedAudioCD: Equatable {
    let mountPath: String
    let device: String
    let volumeName: String

    var bsd: String { (device as NSString).lastPathComponent }
}

enum MountScanner {
    static func audioCDs() -> [MountedAudioCD] {
        var pointer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&pointer, MNT_NOWAIT)
        guard count > 0, let pointer else { return [] }

        var result: [MountedAudioCD] = []
        for index in 0..<Int(count) {
            let fs = pointer[index]
            let type = cString(fs.f_fstypename, capacity: 16)
            guard type == "cddafs" || type == "cdda" else { continue }
            let path = cString(fs.f_mntonname, capacity: Int(MAXPATHLEN))
            let device = cString(fs.f_mntfromname, capacity: Int(MAXPATHLEN))
            result.append(MountedAudioCD(mountPath: path,
                                         device: device,
                                         volumeName: (path as NSString).lastPathComponent))
        }
        return result
    }

    private static func cString<T>(_ tuple: T, capacity: Int) -> String {
        var value = tuple
        return withUnsafeBytes(of: &value) { raw in
            guard let base = raw.baseAddress else { return "" }
            let text = base.assumingMemoryBound(to: CChar.self)
            return String(cString: text)
        }
    }
}

// MARK: - 最小的进程调用

enum Shell {
    struct Result {
        let status: Int32
        let output: String
        var succeeded: Bool { status == 0 }
    }

    private final class Box: @unchecked Sendable {
        var data = Data()
        let lock = NSLock()
        func set(_ new: Data) { lock.lock(); data = new; lock.unlock() }
        func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    @discardableResult
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 20) -> Result {
        guard FileManager.default.isExecutableFile(atPath: path) else {
            return Result(status: -1, output: "找不到 \(path)")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return Result(status: -1, output: error.localizedDescription)
        }

        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            box.set(data)
            semaphore.signal()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            usleep(20_000)
        }
        if process.isRunning {
            process.terminate()
            usleep(150_000)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        _ = semaphore.wait(timeout: .now() + 2)

        let text = String(decoding: box.get(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Result(status: process.terminationStatus, output: text)
    }
}

// MARK: - 卸载 / 重新挂载 / 弹出

enum DiscMounter {
    @discardableResult
    static func eject(bsd: String?, mountPath: String?) -> Bool {
        if let bsd, !bsd.isEmpty {
            if Shell.run("/usr/sbin/diskutil", ["eject", bsd], timeout: 30).succeeded { return true }
        }
        if let mountPath {
            if Shell.run("/usr/sbin/diskutil", ["eject", mountPath], timeout: 30).succeeded { return true }
        }
        if Shell.run("/usr/bin/drutil", ["eject", "-drive", "1"], timeout: 30).succeeded { return true }
        return false
    }
}

// MARK: - 音频文件时长

enum AudioFileInfo {
    static func duration(of url: URL) -> Double {
        var fileID: AudioFileID?
        var status = AudioFileOpenURL(url as CFURL, .readPermission, 0, &fileID)
        if status != noErr {
            /* 有些文件需要显式声明格式才能打开 */
            status = AudioFileOpenURL(url as CFURL, .readPermission, kAudioFileAIFFType, &fileID)
        }
        guard status == noErr, let fileID else { return 0 }
        defer { AudioFileClose(fileID) }

        var duration: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioFileGetProperty(fileID, kAudioFilePropertyEstimatedDuration, &size, &duration) == noErr else {
            return 0
        }
        return duration.isFinite ? duration : 0
    }
}
