import AppKit
import SwiftUI

/// MedDeck design tokens.
/// Light mode follows direction A ("Quiet desk": white, ink buttons, one teal accent).
/// Dark mode follows direction B ("Night shift": charcoal, one orange accent).
/// Every color adapts to the system appearance, so views never branch on colorScheme.
enum Theme {
    static let background  = dynamic(light: 0xFAFAF9, dark: 0x111112)
    static let surface     = dynamic(light: 0xFFFFFF, dark: 0x18181A)
    static let border      = dynamic(light: 0xE8E8E6, dark: 0x2A2A2E)
    static let text        = dynamic(light: 0x1D1D1F, dark: 0xF4F4F5)
    static let muted       = dynamic(light: 0x6E6E73, dark: 0xA1A1AA)
    static let accent      = dynamic(light: 0x0F766E, dark: 0xFF6A1A)
    static let accentSoft  = dynamic(light: 0xE6F2F0, dark: 0x2A1A10)
    static let chip        = dynamic(light: 0xF2F2F2, dark: 0x232326)
    static let chipText    = dynamic(light: 0x3A3A3C, dark: 0xD4D4D8)
    static let track       = dynamic(light: 0xECECEA, dark: 0x2A2A2E)
    /// Primary button: near-black ink by day, white by night.
    static let ink         = dynamic(light: 0x1D1D1F, dark: 0xFFFFFF)
    static let onInk       = dynamic(light: 0xFFFFFF, dark: 0x111112)
    static let warning     = dynamic(light: 0xB45309, dark: 0xFBBF24)

    /// Heatmap steps from empty to busiest day.
    static let heat: [Color] = [
        dynamic(light: 0xF0F0EE, dark: 0x1F1F22),
        dynamic(light: 0xCFE5E1, dark: 0x4A2812),
        dynamic(light: 0x8CC5BB, dark: 0x8A4013),
        dynamic(light: 0x3F9B8E, dark: 0xD25A17),
        dynamic(light: 0x0F766E, dark: 0xFF7A33),
    ]

    static let radius: CGFloat = 12

    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

// MARK: - Spacing

/// One 4-pt scale for every gap and padding. Never use raw numbers in views.
///
/// The scale is applied by *proximity*: the more related two things are, the closer they sit,
/// and every level of the hierarchy is strictly wider than the one inside it:
///
///   4   pair      label and its sub-label, eyebrow and heading
///   8   stack     items in one group (bar and its caption, chips)
///   12  group     a card's title to its content; between buttons
///   16  block     between groups inside one card; tiles in a row
///   20  inset     card padding (wider than anything inside the card)
///   24  cards     between cards (wider than the card padding, so cards read as separate)
///   32  section   screen margins; screen header to the first card
///   48  end       breathing room after the last card
///
/// Prefer the semantic names; the raw steps exist for the rare in-between case.
enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let ml: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 48

    static let pair = xs
    static let stack = s
    static let group = m
    static let block = l
    static let inset = ml
    static let cards = xl
    static let section = xxl
    static let end = xxxl
}

enum Layout {
    /// Readable column width for dashboard-style screens.
    static let contentWidth: CGFloat = 880
}

extension View {
    /// Standard screen frame: section margins, a readable max width, centred in the window.
    func screenContainer() -> some View {
        padding(.horizontal, Space.section)
            .padding(.top, Space.section)
            .padding(.bottom, Space.end)
            .frame(maxWidth: Layout.contentWidth + Space.section * 2, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Building blocks

/// A white (or charcoal) card with a hairline border. Replaces GroupBox.
struct MDCard<Content: View>: View {
    var padding: CGFloat = Space.inset
    /// Shorter vertical padding for one-line row cards; the horizontal inset stays the same
    /// so every card's content shares one left edge.
    var verticalPadding: CGFloat? = nil
    var highlighted = false
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content
            .padding(.horizontal, padding)
            .padding(.vertical, verticalPadding ?? padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(highlighted && scheme == .dark ? Theme.accent : Theme.border, lineWidth: 1)
            )
            // Night shift: the card that needs you glows. Quiet desk: a barely-there lift.
            .shadow(color: highlighted && scheme == .dark ? Theme.accent.opacity(0.25) : .black.opacity(scheme == .dark ? 0 : 0.04),
                    radius: highlighted && scheme == .dark ? 16 : 2, y: highlighted && scheme == .dark ? 0 : 1)
    }
}

/// Small rounded status label: "Anatomi 28", "Due Fri", "Locked".
struct Chip: View {
    let text: LocalizedStringKey
    var accent = false
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, Space.s + Space.xxs).padding(.vertical, Space.xs)
            .foregroundStyle(accent ? Theme.accent : Theme.chipText)
            .background(accent ? Theme.accentSoft : Theme.chip, in: Capsule())
    }
}

/// Section heading inside cards.
struct CardTitle: View {
    let text: LocalizedStringKey
    var trailing: LocalizedStringKey? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
            Spacer()
            if let trailing { Text(trailing).font(.caption).foregroundStyle(Theme.muted) }
        }
    }
}

/// Pill buttons: `.primary` is ink-filled, `.secondary` is outlined.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    var kind: Kind = .primary
    var minWidth: CGFloat? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, Space.ml).padding(.vertical, Space.s)
            .frame(minWidth: minWidth, minHeight: 36)
            .foregroundStyle(kind == .primary ? Theme.onInk : Theme.text)
            .background(kind == .primary ? Theme.ink : Theme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(kind == .primary ? .clear : Theme.border))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var pillSecondary: PillButtonStyle { PillButtonStyle(kind: .secondary) }
}

/// Large tight heading used at the top of each screen. `trailing` (chips, a button) is
/// centred on the title line instead of floating on its baseline.
struct ScreenTitle<Trailing: View>: View {
    let title: LocalizedStringKey
    var eyebrow: LocalizedStringKey? = nil
    var subtitle: LocalizedStringKey? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: Space.pair) {
            if let eyebrow { Text(eyebrow).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted) }
            HStack(alignment: .center, spacing: Space.group) {
                Text(title).font(.system(size: 34, weight: .bold)).tracking(-0.6).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: Space.block)
                trailing
            }
            if let subtitle {
                Text(subtitle).foregroundStyle(Theme.muted)
                    .frame(maxWidth: 640, alignment: .leading)
                    .padding(.top, Space.pair)
            }
        }
    }
}

extension ScreenTitle where Trailing == EmptyView {
    init(title: LocalizedStringKey, eyebrow: LocalizedStringKey? = nil, subtitle: LocalizedStringKey? = nil) {
        self.init(title: title, eyebrow: eyebrow, subtitle: subtitle) { EmptyView() }
    }
}

/// Applied app-wide, so every GroupBox (including ones added later) becomes an MDCard.
struct MDGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        MDCard {
            VStack(alignment: .leading, spacing: Space.group) {
                configuration.label.font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                configuration.content
            }
        }
    }
}
