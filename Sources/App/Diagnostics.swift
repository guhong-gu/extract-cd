import Foundation

/// 硬件自检：在真实光驱上验证接口是否可用。
/// 不需要光驱也能运行，用于确认「未检测到光驱」是设备问题还是软件问题。
enum HardwareDiagnostics {
    static func run(report: (String) -> Void) {
        let drives = CDHardware.drives()
        report("光驱数量：\(drives.count)")

        guard !drives.isEmpty else {
            report("未检测到光驱。若使用外置 USB 光驱，请确认已连接并已安装驱动（macOS 免驱）。")
            return
        }

        for drive in drives {
            report("[\(drive.index)] \(drive.displayName)  bsd=\(drive.bsd.isEmpty ? "-" : drive.bsd)  media=\(drive.hasMedia ? "有光盘" : "无光盘")")
        }

        guard let drive = drives.first(where: { $0.hasMedia }) else {
            report("光驱中没有光盘，插入音频 CD 后可继续测试。")
            return
        }

        let hardware = CDHardware()
        do {
            try hardware.open(index: drive.index)
        } catch {
            report("打开直读设备失败：\(error.localizedDescription)")
            return
        }
        defer { hardware.close() }
        report("打开直读设备成功：/dev/r\(drive.bsd)")

        do {
            let tracks = try hardware.readTOC()
            let total = tracks.reduce(0.0) { $0 + $1.duration }
            report("TOC 读取成功：\(tracks.count) 条轨道，总时长 \(Fmt.duration(total))")
            for track in tracks.prefix(30) {
                report(String(format: "  %02d  LBA %7d  %@  %@",
                              track.number, track.startLBA, track.durationText,
                              track.isAudio ? "音频" : "数据"))
            }
        } catch {
            report("TOC 读取失败：\(error.localizedDescription)")
        }

        for multiple in [4, 8, 16, 0] {
            do {
                try hardware.setSpeed(multiple: multiple)
                let actual = hardware.currentSpeed()
                let label = multiple == 0 ? "最大" : "\(multiple)×"
                report("设置倍速 \(label)：成功" + (actual > 0 ? "，光驱报告 \(actual) KB/s" : ""))
            } catch {
                report("设置倍速 \(multiple == 0 ? "最大" : "\(multiple)×")：失败 \(error.localizedDescription)")
            }
        }

        let hardware2 = CDHardware()
        do {
            try hardware2.open(index: drive.index)
            let tracks = try hardware2.readTOC().filter(\.isAudio)
            if let first = tracks.first(where: { $0.frames > 0 }) {
                let chunk = try hardware2.readAudio(lba: first.startLBA, sectors: 4)
                let sampleCount = Int(CD_SECTOR_RAW) * 4
                let nonZero = chunk.data.prefix(sampleCount).reduce(0) { $1 != 0 ? $0 + 1 : $0 }
                report("音频读取测试：\(chunk.data.count) 字节，非零字节 \(nonZero) 个（\(first.title)）")
            }
        } catch {
            report("音频读取测试失败：\(error.localizedDescription)")
        }
        hardware2.close()
    }
}
