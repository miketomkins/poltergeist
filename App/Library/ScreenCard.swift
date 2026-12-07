import SwiftUI
import UIKit
import PoltergeistCore

/// One Mac in the library grid: its last frame (or a gradient when it has never connected),
/// a small OS glyph, and the name with a short caption underneath.
struct ScreenCard: View {
    /// Picks the gradient for cards without a thumbnail.
    let seed: String
    let name: String
    let caption: String
    let symbolName: String
    let thumbnail: UIImage?
    /// Small terminal badge for computers that also offer a terminal.
    var showsTerminalBadge = false
    /// Terminal-only computers have no picture: a large terminal glyph instead.
    var isTerminalOnly = false
    var onSave: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            tile
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
    }

    private var tile: some View {
        Color.clear
            .aspectRatio(16.0 / 10.0, contentMode: .fit)
            .overlay {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    CardGradient(seed: seed)
                        .overlay {
                            Image(systemName: isTerminalOnly ? "apple.terminal" : symbolName)
                                .font(.system(size: isTerminalOnly ? 34 : 30, weight: .light))
                                .foregroundStyle(.white.opacity(isTerminalOnly ? 0.55 : 0.4))
                        }
                }
            }
            .overlay(alignment: .topLeading) {
                Image(systemName: symbolName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(7)
            }
            .overlay(alignment: .bottomLeading) {
                if showsTerminalBadge && !isTerminalOnly {
                    Image(systemName: "apple.terminal")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 22, height: 22)
                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(7)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let onSave {
                    Button(action: onSave) {
                        Image(systemName: "plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color(.systemBackground))
                            .frame(width: 26, height: 26)
                            .background(Color.accentColor, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .accessibilityLabel("Save \(name)")
                    .accessibilityIdentifier(AXID.Library.saveNearby(name))
                }
            }
            // The tile is a picture; keep its badges from growing with body text.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// A gradient picked from a stable seed (the screen ID), so a Mac keeps the same colours across launches.
struct CardGradient: View {
    let seed: String

    private static let palettes: [(Color, Color)] = [
        (Color(red: 0.17, green: 0.35, blue: 0.46), Color(red: 0.31, green: 0.26, blue: 0.46)),
        (Color(red: 0.07, green: 0.31, blue: 0.37), Color(red: 0.44, green: 0.70, blue: 0.50)),
        (Color(red: 0.38, green: 0.26, blue: 0.52), Color(red: 0.32, green: 0.39, blue: 0.58)),
        (Color(red: 0.20, green: 0.24, blue: 0.30), Color(red: 0.45, green: 0.55, blue: 0.60)),
        (Color(red: 0.42, green: 0.22, blue: 0.30), Color(red: 0.75, green: 0.45, blue: 0.40)),
    ]

    var body: some View {
        let pair = Self.palettes[Self.index(for: seed)]
        LinearGradient(colors: [pair.0, pair.1], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Stable across launches, unlike `hashValue`.
    private static func index(for seed: String) -> Int {
        seed.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF } % palettes.count
    }
}

extension SavedScreen {
    /// Caption under a library card.
    var cardCaption: String {
        if let last = lastConnectedAt {
            return AddressFormatter.relative(last)
        }
        return "Never connected"
    }
}
