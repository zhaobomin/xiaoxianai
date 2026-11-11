import SwiftUI

enum XiaoXianTheme {
    static let background = Color(red: 0.973, green: 0.977, blue: 0.953)
    static let ink = Color(red: 0.125, green: 0.192, blue: 0.18)
    static let muted = Color(red: 0.42, green: 0.47, blue: 0.44)
    static let accent = Color(red: 0.882, green: 0.961, blue: 0.545)
    static let border = Color(red: 0.898, green: 0.914, blue: 0.875)

    static let field = Color(red: 0.93, green: 0.941, blue: 0.91)

    static func heading(_ style: Font.TextStyle = .title2) -> Font {
        let size: CGFloat = switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 19
        case .title3: 18
        case .headline: 17
        default: 17
        }
        return .custom("PingFangSC-Semibold", size: size, relativeTo: style)
    }
    static func number(_ style: Font.TextStyle = .title3) -> Font { .system(style, design: .rounded, weight: .bold) }
}

struct SoftCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(XiaoXianTheme.border, lineWidth: 1))
    }
}

struct CompactGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(.white, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(XiaoXianTheme.border, lineWidth: 1))
    }
}

struct CompactDivider: View {
    var body: some View { Rectangle().fill(XiaoXianTheme.border).frame(height: 1).padding(.leading, 16) }
}

/// Shared compact action used inside summaries and page action rows.
struct CompactActionButton: View {
    let title: String
    let symbol: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy { ProgressView().controlSize(.small) }
                else { Image(systemName: symbol).font(.subheadline.weight(.semibold)) }
                Text(title).font(.subheadline.weight(.semibold))
            }
            .frame(minWidth: 44, minHeight: 44)
            .padding(.horizontal, 4)
            .foregroundStyle(XiaoXianTheme.ink)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(busy ? "正在更新" : "")
        .disabled(busy)
    }
}


/// One layout contract for compact summaries across tabs.
struct CompactSummary<Content: View, Action: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: Content
    @ViewBuilder let action: Action

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            content.frame(maxWidth: .infinity, alignment: .leading)
            action.fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(XiaoXianTheme.accent, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct XiaoXianPrimaryStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(.white)
            .background(XiaoXianTheme.ink, in: RoundedRectangle(cornerRadius: 12))
            .opacity(!enabled ? 0.35 : configuration.isPressed ? 0.75 : 1)
    }
}
struct FilterChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.caption.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(selected ? XiaoXianTheme.ink : Color.clear, in: Capsule())
                .foregroundStyle(selected ? .white : XiaoXianTheme.muted)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
/// 分段选择器：常规字号用系统分段控件；辅助功能字号下改为横向滚动的胶囊按钮。
/// 系统分段控件的字号不随动态字体缩放，大字号下会被裁切（可访问性审计会报 Text clipped）。
struct SegmentedChoice<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var disabled = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                            FilterChip(title: option.1, selected: selection == option.0) {
                                selection = option.0
                            }
                            .accessibilityLabel(option.1)
                            .accessibilityAddTraits(selection == option.0 ? .isSelected : [])
                        }
                    }
                }
            } else {
                Picker(title, selection: $selection) {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                        Text(option.1).tag(option.0)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .disabled(disabled)
    }
}

enum SubjectNames {
    static func name(_ id: Int) -> String { [1:"语文",2:"数学",3:"英语",4:"物理",5:"化学",6:"生物",7:"政治",8:"历史",9:"地理"][id] ?? "科目 \(id)" }
}
struct InlineMessage: View {
    let text: String
    var body: some View { Label(text, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
}
struct SectionHeading: View {
    let title: String
    var body: some View { Text(title).font(XiaoXianTheme.heading(.headline)).padding(.top, 6).accessibilityAddTraits(.isHeader) }
}

/// Shared labeled input for editing screens; body size stays independent of label size.
struct FormTextRow: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var numeric = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(XiaoXianTheme.muted)
            TextField(placeholder, text: $text, axis: .vertical)
                .font(.subheadline).keyboardType(numeric ? .numberPad : .default)
                .lineLimit(1...3)
                .frame(minHeight: 32).accessibilityLabel(title).accessibilityIdentifier(title)
        }.padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
