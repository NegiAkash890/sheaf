import Foundation

/// Where a downloaded file came from. macOS stamps each download with the web address it came from
/// (the "Where from" in Get Info); this reads that stamp and turns it into a plain name like "Gmail".
/// Nothing leaves the Mac: it is read from the file itself and kept in the local index.
public enum SourceTag {
    static let attribute = "com.apple.metadata:kMDItemWhereFroms"

    /// Host fragments and the name each stands for. First match wins, so the more specific come first.
    static let known: [(match: String, name: String)] = [
        ("mail.google.com", "Gmail"), ("mail-attachment.googleusercontent.com", "Gmail"), ("gmail", "Gmail"),
        ("drive.google.com", "Google Drive"), ("docs.google.com", "Google Drive"), ("drive.usercontent.google.com", "Google Drive"),
        ("whatsapp", "WhatsApp"), ("files.slack.com", "Slack"), ("slack.com", "Slack"),
        ("outlook.office", "Outlook"), ("outlook.live", "Outlook"), ("outlook.com", "Outlook"),
        ("teams.microsoft", "Teams"), ("sharepoint.com", "SharePoint"), ("onedrive", "OneDrive"),
        ("dropbox", "Dropbox"), ("github.com", "GitHub"), ("githubusercontent.com", "GitHub"),
        ("telegram", "Telegram"), ("discord", "Discord"), ("icloud.com", "iCloud"),
        ("notion.so", "Notion"), ("linkedin.com", "LinkedIn"), ("zoom.us", "Zoom"),
        ("canva.com", "Canva"), ("figma.com", "Figma"), ("wetransfer", "WeTransfer"),
    ]

    /// Names people type in a search, mapped to the stored name.
    public static let searchNames: [String: String] = [
        "gmail": "Gmail", "google drive": "Google Drive", "drive": "Google Drive", "whatsapp": "WhatsApp", "slack": "Slack",
        "outlook": "Outlook", "teams": "Teams", "sharepoint": "SharePoint", "onedrive": "OneDrive", "dropbox": "Dropbox",
        "github": "GitHub", "telegram": "Telegram", "discord": "Discord", "icloud": "iCloud", "notion": "Notion",
        "linkedin": "LinkedIn", "zoom": "Zoom", "canva": "Canva", "figma": "Figma", "wetransfer": "WeTransfer", "mail": "Mail",
    ]

    /// The stamp on one file, as a name; nil when the file has none (copied in, created here, or AirDropped).
    public static func read(_ path: String) -> String? {
        #if canImport(Darwin)
        let size = getxattr(path, attribute, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard getxattr(path, attribute, &buf, size, 0, 0) == size,
              let list = try? PropertyListSerialization.propertyList(from: Data(buf), options: [], format: nil) as? [String]
        else { return nil }
        return name(fromURLs: list)
        #elseif os(Windows)
        return WindowsRules.stamp(path).flatMap { name(fromURLs: WindowsRules.addresses(inStamp: $0)) }
        #else
        return nil
        #endif
    }

    public static func name(fromURLs urls: [String]) -> String? {
        let lower = urls.map { $0.lowercased() }
        for u in lower {
            if u.hasPrefix("message:") || u.hasPrefix("mailto:") { return "Mail" }
            for k in known where u.contains(k.match) { return k.name }
        }
        // Not a service we know: the site it came from.
        for u in lower {
            guard let host = URL(string: u)?.host, host.contains(".") else { continue }
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return nil
    }
}
