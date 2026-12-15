import Foundation
import CoreGraphics

/// A server ID and its pixel bounds in the shared framebuffer.
public struct DisplayRegion: Identifiable, Equatable, Sendable {
    public let id: UInt32
    public let rect: CGRect

    public init(id: UInt32, rect: CGRect) {
        self.id = id
        self.rect = rect
    }
}

public enum DisplaySelection: Hashable, Codable, Sendable {
    case all
    case monitor(UInt32)
    /// Zero-based half of a user-specified split, independent of server IDs.
    case manual(Int)
    case followCursor
}

public enum DisplayFallback: String, Hashable, Codable, CaseIterable, Sendable {
    case none, sideBySide, stacked
}

/// Store per saved computer. Resolve against the current layout without overwriting
/// a preferred ID while a monitor is absent or the server is renegotiating.
public struct DisplayPreference: Hashable, Codable, Sendable {
    public var selection: DisplaySelection
    public var fallback: DisplayFallback

    public init(selection: DisplaySelection = .all, fallback: DisplayFallback = .none) {
        self.selection = selection
        self.fallback = fallback
    }

    private enum CodingKeys: CodingKey { case selection, fallback }

    public init(from decoder: Decoder) throws {
        guard let values = try? decoder.container(keyedBy: CodingKeys.self) else {
            self.init()
            return
        }
        self.init(selection: (try? values.decode(DisplaySelection.self, forKey: .selection)) ?? .all,
                  fallback: (try? values.decode(DisplayFallback.self, forKey: .fallback)) ?? .none)
    }
}

public struct DisplayLayout: Equatable, Sendable {
    public let bounds: CGRect
    /// Selectable regions only. Empty means show the complete framebuffer.
    public let regions: [DisplayRegion]
    public let isManual: Bool

    public init(framebufferSize: CGSize, reported: [DisplayRegion] = [],
                fallback: DisplayFallback = .none) {
        let width = framebufferSize.width
        let height = framebufferSize.height
        guard Self.isDimension(width), Self.isDimension(height) else {
            bounds = .zero
            regions = []
            isManual = false
            return
        }
        bounds = CGRect(origin: .zero, size: framebufferSize)
        if Self.valid(reported, within: bounds) {
            regions = reported
            isManual = false
            return
        }

        // Never infer a split from aspect ratio. Give the trailing half any odd pixel.
        switch fallback {
        case .sideBySide where width >= 2:
            let x = (width / 2).rounded(.down)
            regions = [
                DisplayRegion(id: 0, rect: CGRect(x: 0, y: 0, width: x, height: height)),
                DisplayRegion(id: 1, rect: CGRect(x: x, y: 0, width: width - x, height: height))
            ]
        case .stacked where height >= 2:
            let y = (height / 2).rounded(.down)
            regions = [
                DisplayRegion(id: 0, rect: CGRect(x: 0, y: 0, width: width, height: y)),
                DisplayRegion(id: 1, rect: CGRect(x: 0, y: y, width: width, height: height - y))
            ]
        default:
            regions = []
        }
        isManual = !regions.isEmpty
    }

    public func selection(for region: DisplayRegion) -> DisplaySelection {
        guard let index = regions.firstIndex(of: region) else { return .all }
        return isManual ? .manual(index) : .monitor(region.id)
    }

    public func resolvedSelection(_ selection: DisplaySelection) -> DisplaySelection {
        switch selection {
        case .all: return .all
        case .followCursor: return regions.isEmpty ? .all : .followCursor
        case .monitor(let id): return !isManual && regions.contains { $0.id == id } ? selection : .all
        case .manual(let index): return isManual && regions.indices.contains(index) ? selection : .all
        }
    }

    public func visibleRect(for selection: DisplaySelection, cursor: CGPoint? = nil,
                            previous: CGRect? = nil) -> CGRect {
        switch selection {
        case .all: return bounds
        case .monitor(let id):
            guard !isManual else { return bounds }
            return regions.first { $0.id == id }?.rect ?? bounds
        case .manual(let index):
            guard isManual, regions.indices.contains(index) else { return bounds }
            return regions[index].rect
        case .followCursor:
            if let cursor, cursor.x.isFinite, cursor.y.isFinite,
               let region = regions.first(where: { $0.rect.contains(cursor) }) {
                return region.rect
            }
            // In a desktop gap keep the current monitor, unless its geometry changed.
            if let previous, regions.contains(where: { $0.rect == previous }) { return previous }
            return bounds
        }
    }

    private static func isDimension(_ value: CGFloat) -> Bool {
        value > 0 && value <= CGFloat(UInt16.max) && value.rounded() == value
    }

    /// RFB uses a byte for the screen count. Reject the entire report on ambiguity,
    /// including mirrors, instead of silently choosing among overlapping screens.
    private static func valid(_ reported: [DisplayRegion], within bounds: CGRect) -> Bool {
        guard (2...Int(UInt8.max)).contains(reported.count) else { return false }
        var ids = Set<UInt32>()
        for (index, region) in reported.enumerated() {
            let rect = region.rect
            guard ids.insert(region.id).inserted,
                  isDimension(rect.size.width), isDimension(rect.size.height),
                  rect.origin.x.isFinite, rect.origin.y.isFinite,
                  rect.origin.x.rounded() == rect.origin.x, rect.origin.y.rounded() == rect.origin.y,
                  bounds.contains(rect),
                  !reported.prefix(index).contains(where: { !$0.rect.intersection(rect).isEmpty })
            else { return false }
        }
        return true
    }
}
