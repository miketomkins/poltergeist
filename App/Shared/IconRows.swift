import SwiftUI

// Reusable building blocks for settings-style sheets: inset rounded groups of rows, each row
// led by a small tinted icon tile and a label, with its value right-aligned. Used by the
// connection editor and the credential prompt; a future settings page should use them too.

/// A titled group of rows with an optional footnote, drawn as one inset rounded card.
struct IconRowGroup<Content: View, Footer: View>: View {
    let title: String?
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    init(_ title: String? = nil,
         @ViewBuilder content: () -> Content,
         @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.footnote.weight(.medium))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                content
            }
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            footer
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension IconRowGroup where Footer == EmptyView {
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, content: content, footer: { EmptyView() })
    }
}

/// Hairline between two rows of a group, inset past the icon tile like the system lists do.
struct RowDivider: View {
    @ScaledMetric(relativeTo: .body) private var inset: CGFloat = 52

    var body: some View {
        Divider().padding(.leading, inset)
    }
}

/// The small rounded-square tile at the start of a row: the symbol in the accent colour on a
/// faint accent wash.
struct IconTile: View {
    let systemImage: String
    var tint: Color = .accentColor

    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 28

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// One row: icon tile, label, and trailing content. At accessibility text sizes the trailing
/// content moves under the label so neither gets truncated.
struct IconRow<Trailing: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let trailing: Trailing

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: String, systemImage: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = trailing()
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    IconTile(systemImage: systemImage)
                    VStack(alignment: .leading, spacing: 6) {
                        label
                        trailing
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .multilineTextAlignment(.leading)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    IconTile(systemImage: systemImage)
                    label
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    trailing
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 46)
        .contentShape(Rectangle())
    }

    private var label: some View {
        Text(title)
            .foregroundStyle(.primary)
            .accessibilityHidden(true)
    }
}

/// A text entry row. The field is right-aligned and carries the row label for VoiceOver.
struct IconTextFieldRow: View {
    let title: String
    let systemImage: String
    let prompt: String
    @Binding var text: String
    var isSecure = false

    var body: some View {
        IconRow(title, systemImage: systemImage) {
            Group {
                if isSecure {
                    SecureField(title, text: $text, prompt: Text(prompt))
                } else {
                    TextField(title, text: $text, prompt: Text(prompt))
                }
            }
            .accessibilityLabel(title)
            .accessibilityIdentifier(AXID.field(title))
        }
    }
}

/// A picker row whose current value is shown in the accent colour and opens a menu.
struct IconPickerRow<Value: Hashable, Options: View>: View {
    let title: String
    let systemImage: String
    @Binding var selection: Value
    let valueLabel: String
    @ViewBuilder let options: Options

    var body: some View {
        IconRow(title, systemImage: systemImage) {
            Menu {
                Picker(title, selection: $selection) { options }
            } label: {
                HStack(spacing: 4) {
                    Text(valueLabel)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Color.accentColor)
            }
            .accessibilityLabel(title)
            .accessibilityValue(valueLabel)
            .accessibilityIdentifier(AXID.picker(title))
        }
    }
}

/// A switch row.
struct IconToggleRow: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool

    var body: some View {
        IconRow(title, systemImage: systemImage) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .tint(.accentColor)
                .accessibilityIdentifier(AXID.toggle(title))
        }
    }
}

/// A full-width action row, for example a destructive "Remove" action inside a group.
struct ActionRow: View {
    let title: String
    var role: ButtonRole?
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 46)
                .contentShape(Rectangle())
        }
        .foregroundStyle(role == .destructive ? Color.red : Color.accentColor)
        .accessibilityIdentifier(AXID.action(title))
    }
}

/// Round close and confirm buttons for the top corners of a sheet.
struct SheetCircleButton: View {
    enum Kind {
        case close
        case confirm
    }

    let kind: Kind
    let accessibilityTitle: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 32

    var body: some View {
        Button(action: action) {
            Image(systemName: kind == .close ? "xmark" : "checkmark")
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background(background, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityIdentifier(kind == .close ? AXID.Sheet.close : AXID.Sheet.confirm)
    }

    private var foreground: Color {
        switch kind {
        case .close: return .secondary
        case .confirm: return isEnabled ? Color(.systemBackground) : Color(.tertiaryLabel)
        }
    }

    private var background: Color {
        switch kind {
        case .close: return Color(.tertiarySystemFill)
        case .confirm: return isEnabled ? .accentColor : Color(.tertiarySystemFill)
        }
    }
}

/// Scrolling page that holds row groups on the grouped background, without `Form` chrome.
struct IconRowPage<Content: View>: View {
    @ViewBuilder let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}
