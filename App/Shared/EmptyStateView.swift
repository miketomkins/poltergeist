import SwiftUI

/// The one empty-state pattern used across the app: a dim glyph, a bold one-line title and a
/// single short sentence, with at most one primary action and an optional secondary link.
/// Keep `message` to one sentence; longer explanations belong in a help sheet.
struct EmptyStateView: View {
    enum Size {
        /// Fills the screen, for example an empty library.
        case large
        /// Sits inside a list row, for example an empty group.
        case compact
    }

    let systemImage: String
    let title: String
    let message: String
    var size: Size = .large
    var actionTitle: String?
    var action: (() -> Void)?
    var linkTitle: String?
    var linkAction: (() -> Void)?

    @ScaledMetric(relativeTo: .largeTitle) private var largeGlyph: CGFloat = 52
    @ScaledMetric(relativeTo: .title) private var compactGlyph: CGFloat = 28

    var body: some View {
        switch size {
        case .large:
            // Centered when it fits; scrolls instead of truncating at large text sizes.
            ViewThatFits(in: .vertical) {
                largeBody
                ScrollView { largeBody }
            }
        case .compact:
            compactBody
        }
    }

    private var largeBody: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: largeGlyph, weight: .regular))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .padding(.top, 8)
                    .accessibilityIdentifier(AXID.action(actionTitle))
            }
            if let linkTitle, let linkAction {
                Button(linkTitle, action: linkAction)
                    .font(.subheadline.weight(.medium))
                    .padding(.top, 4)
                    .accessibilityIdentifier(AXID.action(linkTitle))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 320)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var compactBody: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: compactGlyph))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}
