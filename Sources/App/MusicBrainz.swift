import Foundation
import CryptoKit

// MARK: - MusicBrainz 元数据（参考 XLD 的元数据检索能力）

struct MusicBrainzMatch {
    let releaseID: String
    let album: String
    let artist: String
    let year: String
    let genre: String
    let label: String
    let upc: String
    let trackTitles: [Int: String]
}

enum MusicBrainzError: LocalizedError {
    case noTOC
    case notFound
    case http(Int)
    case parse
    case network(String)

    var errorDescription: String? {
        switch self {
        case .noTOC:        return "无法计算 Disc ID：TOC 不完整（LBA / lead-out 缺失）"
        case .notFound:     return "MusicBrainz 中没有这张光盘的记录"
        case .http(let code): return "MusicBrainz 请求失败（HTTP \(code)）"
        case .parse:        return "MusicBrainz 返回数据无法解析"
        case .network(let text): return "网络错误：\(text)"
        }
    }
}

enum MusicBrainz {

    static let userAgent = "ExtractCD/1.6.1 (https://github.com/guhong-gu/extract-cd)"

    // MARK: Disc ID

    static func discID(for disc: Disc) -> String? {
        let tracks = disc.tracks.filter(\.isAudio).sorted { $0.number < $1.number }
        guard let first = tracks.first, let last = tracks.last else { return nil }
        guard disc.leadoutLBA > 0 else { return nil }
        guard tracks.allSatisfy({ $0.startLBA > 0 || $0.number == first.number }) else { return nil }

        var text = String(format: "%02X%02X%08X", first.number, last.number, disc.leadoutLBA + 150)
        for number in 1...99 {
            if let track = tracks.first(where: { $0.number == number }) {
                text += String(format: "%08X", track.startLBA + 150)
            } else {
                text += "00000000"
            }
        }

        let digest = Insecure.SHA1.hash(data: Data(text.utf8))
        /* MusicBrainz 变体：+ -> .  / -> _  = -> -（固定 28 字符） */
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: ".")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "-")
    }

    // MARK: 查询

    static func lookup(disc: Disc) async throws -> MusicBrainzMatch {
        guard let id = discID(for: disc) else { throw MusicBrainzError.noTOC }
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        guard let url = URL(string: "https://musicbrainz.org/ws/2/discid/\(encoded)?fmt=json&inc=recordings%2Bartist-credits%2Blabels%2Bgenres") else {
            throw MusicBrainzError.parse
        }

        let data = try await get(url)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MusicBrainzError.parse
        }
        guard let releases = json["releases"] as? [[String: Any]], !releases.isEmpty else {
            throw MusicBrainzError.notFound
        }

        let audioCount = disc.audioTracks.count
        let release = releases.first(where: { release in
            let media = release["media"] as? [[String: Any]] ?? []
            let total = media.reduce(0) { partial, medium in
                partial + ((medium["track-count"] as? Int) ?? 0)
            }
            return total == audioCount
        }) ?? releases[0]

        let album = release["title"] as? String ?? ""
        var artist = ""
        if let credits = release["artist-credit"] as? [[String: Any]] {
            for credit in credits {
                artist += credit["name"] as? String ?? ""
                artist += credit["joinphrase"] as? String ?? ""
            }
        }
        if artist.isEmpty {
            artist = (release["artist"] as? [String: Any])?["name"] as? String ?? ""
        }

        var titles: [Int: String] = [:]
        if let media = release["media"] as? [[String: Any]] {
            var fallback = 1
            for medium in media {
                guard let tracks = medium["tracks"] as? [[String: Any]] else { continue }
                for track in tracks {
                    let number = Int(track["number"] as? String ?? "") ?? fallback
                    let title = (track["title"] as? String)
                        ?? ((track["recording"] as? [String: Any])?["title"] as? String)
                        ?? ""
                    if !title.isEmpty { titles[number] = title }
                    fallback += 1
                }
            }
        }

        var year = ""
        if let date = release["date"] as? String, date.count >= 4 {
            year = String(date.prefix(4))
        }
        var genre = ""
        if let genres = release["genres"] as? [[String: Any]],
           let name = genres.first?["name"] as? String, !name.isEmpty {
            genre = name
        } else if let tags = release["tags"] as? [[String: Any]],
                  let name = tags.first?["name"] as? String, !name.isEmpty {
            genre = name
        }
        var label = ""
        if let labels = release["label-info"] as? [[String: Any]],
           let info = labels.first,
           let name = (info["label"] as? [String: Any])?["name"] as? String {
            label = name
        }
        let upc = release["barcode"] as? String ?? ""

        guard !album.isEmpty else { throw MusicBrainzError.parse }
        return MusicBrainzMatch(releaseID: release["id"] as? String ?? "",
                                album: album,
                                artist: artist,
                                year: year,
                                genre: genre,
                                label: label,
                                upc: upc,
                                trackTitles: titles)
    }

    // MARK: 封面

    static func fetchCover(releaseID: String) async -> Data? {
        guard !releaseID.isEmpty,
              let url = URL(string: "https://coverartarchive.org/release/\(releaseID)/front-500") else {
            return nil
        }
        return try? await get(url)
    }

    // MARK: HTTP

    private static func get(_ url: URL) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            URLSession.shared.dataTask(with: request) { data, response, error in
                if let error {
                    continuation.resume(throwing: MusicBrainzError.network(error.localizedDescription))
                    return
                }
                guard let http = response as? HTTPURLResponse else {
                    continuation.resume(throwing: MusicBrainzError.network("没有响应"))
                    return
                }
                if http.statusCode == 404 {
                    continuation.resume(throwing: MusicBrainzError.notFound)
                    return
                }
                guard (200..<300).contains(http.statusCode) else {
                    continuation.resume(throwing: MusicBrainzError.http(http.statusCode))
                    return
                }
                continuation.resume(returning: data ?? Data())
            }.resume()
        }
    }
}
