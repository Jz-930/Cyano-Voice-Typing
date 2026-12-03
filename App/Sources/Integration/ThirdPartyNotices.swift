import Foundation
import VoiceUI

enum ThirdPartyNotices {
    private struct Entry: Decodable {
        let name: String
        let source: String
        let license: String
        let licenseFile: String
    }

    /// 从签名应用包读取许可全文。调用方在后台执行磁盘读取。
    static func load(in bundle: Bundle = .main) -> [ThirdPartyNotice] {
        guard let directory = bundle.resourceURL?.appending(path: "ThirdParty", directoryHint: .isDirectory) else { return [] }
        let index = directory.appending(path: "ModelNotices.json")
        let entries = (try? Data(contentsOf: index)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
        var notices = entries.compactMap { entry -> ThirdPartyNotice? in
            guard let text = try? String(contentsOf: directory.appending(path: entry.licenseFile), encoding: .utf8) else { return nil }
            return ThirdPartyNotice(name: entry.name, source: entry.source, license: entry.license, text: text)
        }
        let runtime = directory.appending(path: "RuntimeNotices.txt")
        if let text = try? String(contentsOf: runtime, encoding: .utf8) {
            notices.append(ThirdPartyNotice(name: String(localized: "运行库声明"), source: nil, license: "", text: text))
        }
        return notices
    }
}
