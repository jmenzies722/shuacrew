import Foundation

/// The Dock's own settings (the com.apple.dock domain, as a property-list dictionary), edited without losing anything
/// the Dock keeps that we don't understand: tiles we leave alone keep every key they had.
public struct DockLayout {
    public var domain: [String: Any]
    public init(_ domain: [String: Any]) { self.domain = domain }

    public struct Tile: Equatable { public let label: String; public let path: String; public let folder: Bool }

    private static func tile(_ t: [String: Any]) -> Tile? {
        guard let data = t["tile-data"] as? [String: Any], let file = data["file-data"] as? [String: Any],
              let s = file["_CFURLString"] as? String else { return nil }
        let path = (URL(string: s)?.path ?? s).replacingOccurrences(of: "file://", with: "")
        let label = data["file-label"] as? String ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return Tile(label: label, path: path, folder: (t["tile-type"] as? String) == "directory-tile")
    }

    public var apps: [Tile] { (domain["persistent-apps"] as? [[String: Any]] ?? []).compactMap(Self.tile) }
    public var others: [Tile] { (domain["persistent-others"] as? [[String: Any]] ?? []).compactMap(Self.tile) }

    /// Finds a tile by a spoken name or a path: exact label first, then a label that starts with it, then contains it.
    public func index(of name: String, in key: String = "persistent-apps") -> Int? {
        let tiles = (domain[key] as? [[String: Any]] ?? []).map(Self.tile)
        let q = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nil }
        let labels = tiles.map { ($0?.label.lowercased() ?? "", $0?.path.lowercased() ?? "") }
        return labels.firstIndex { $0.0 == q || $0.1 == q || $0.1 == q + "/" }
            ?? labels.firstIndex { $0.0.hasPrefix(q) }
            ?? labels.firstIndex { $0.0.contains(q) }
    }

    static func newTile(path: String, folder: Bool) -> [String: Any] {
        let clean = path.hasSuffix("/") ? String(path.dropLast()) : path
        let url = URL(fileURLWithPath: clean, isDirectory: true).absoluteString
        var data: [String: Any] = ["file-data": ["_CFURLString": url, "_CFURLStringType": 15],
                                   "file-label": ((clean as NSString).lastPathComponent as NSString).deletingPathExtension,
                                   "file-type": folder ? 2 : 41]
        // Folders: shown as a stack, sorted by date added, opened as a grid.
        if folder { data["arrangement"] = 2; data["displayas"] = 0; data["showas"] = 2 }
        return ["tile-data": data, "tile-type": folder ? "directory-tile" : "file-tile"]
    }

    /// Adds an app (or a folder, to the right of the divider). Already there: nothing changes. Returns whether it added.
    @discardableResult
    public mutating func add(path: String, folder: Bool = false, at position: Int? = nil) -> Bool {
        let key = folder ? "persistent-others" : "persistent-apps"
        var tiles = domain[key] as? [[String: Any]] ?? []
        let clean = path.hasSuffix("/") ? String(path.dropLast()) : path
        if tiles.compactMap(Self.tile).contains(where: { $0.path.trimmingCharacters(in: ["/"]) == clean.trimmingCharacters(in: ["/"]) }) { return false }
        let i = min(max(position ?? tiles.count, 0), tiles.count)
        tiles.insert(Self.newTile(path: clean, folder: folder), at: i)
        domain[key] = tiles
        return true
    }

    @discardableResult
    public mutating func remove(_ name: String) -> Tile? {
        for key in ["persistent-apps", "persistent-others"] {
            guard let i = index(of: name, in: key), var tiles = domain[key] as? [[String: Any]] else { continue }
            let gone = Self.tile(tiles.remove(at: i))
            domain[key] = tiles
            return gone
        }
        return nil
    }

    @discardableResult
    public mutating func move(_ name: String, to position: Int) -> Bool {
        guard let i = index(of: name), var tiles = domain["persistent-apps"] as? [[String: Any]] else { return false }
        let t = tiles.remove(at: i)
        tiles.insert(t, at: min(max(position, 0), tiles.count))
        domain["persistent-apps"] = tiles
        return true
    }

    /// Keeps only these apps, in this order: tiles already in the Dock are reused as they are, new ones are added.
    public mutating func setApps(_ paths: [String]) {
        let old = domain["persistent-apps"] as? [[String: Any]] ?? []
        domain["persistent-apps"] = paths.map { p in
            old.first { Self.tile($0)?.path.trimmingCharacters(in: ["/"]) == p.trimmingCharacters(in: ["/"]) } ?? Self.newTile(path: p, folder: false)
        }
    }

    public mutating func setFolders(_ paths: [String]) {
        let old = domain["persistent-others"] as? [[String: Any]] ?? []
        domain["persistent-others"] = paths.map { p in
            old.first { Self.tile($0)?.path.trimmingCharacters(in: ["/"]) == p.trimmingCharacters(in: ["/"]) } ?? Self.newTile(path: p, folder: true)
        }
    }

    // MARK: look and behaviour

    public var size: Int { get { (domain["tilesize"] as? NSNumber)?.intValue ?? 48 } set { domain["tilesize"] = min(max(newValue, 16), 128) } }
    public var autohide: Bool { get { (domain["autohide"] as? Bool) ?? false } set { domain["autohide"] = newValue } }
    public var magnification: Bool { get { (domain["magnification"] as? Bool) ?? false } set { domain["magnification"] = newValue } }
    public var largeSize: Int { get { (domain["largesize"] as? NSNumber)?.intValue ?? 64 } set { domain["largesize"] = min(max(newValue, 16), 128) } }
    public var showRecents: Bool { get { (domain["show-recents"] as? Bool) ?? true } set { domain["show-recents"] = newValue } }
    /// bottom, left or right.
    public var position: String {
        get { domain["orientation"] as? String ?? "bottom" }
        set { if ["bottom", "left", "right"].contains(newValue) { domain["orientation"] = newValue } }
    }

    /// The whole Dock in a few lines, for Shua to read back.
    public var summary: String {
        let a = apps.map(\.label), o = others.map(\.label)
        return "Apps: \(a.isEmpty ? "none" : a.joined(separator: ", ")).\nFolders: \(o.isEmpty ? "none" : o.joined(separator: ", ")).\n"
            + "Size \(size), \(position), \(autohide ? "hides" : "always shown"), magnification \(magnification ? "on (\(largeSize))" : "off"), recent apps \(showRecents ? "shown" : "hidden")."
    }
}

/// A saved Dock: which apps and folders, and how it looks. Switching profile rebuilds the Dock from it.
public struct DockProfile: Codable, Equatable {
    public var name: String
    public var apps: [String]
    public var folders: [String]
    public var size: Int
    public var autohide: Bool
    public var magnification: Bool
    public var position: String
    public var showRecents: Bool

    public init(name: String, from d: DockLayout) {
        self.name = name; apps = d.apps.map(\.path); folders = d.others.map(\.path)
        size = d.size; autohide = d.autohide; magnification = d.magnification; position = d.position; showRecents = d.showRecents
    }

    public func apply(to d: inout DockLayout) {
        d.setApps(apps); d.setFolders(folders)
        d.size = size; d.autohide = autohide; d.magnification = magnification; d.position = position; d.showRecents = showRecents
    }
}
